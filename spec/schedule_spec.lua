-- Schedule: the model, constructors and combinators
-- (specifications/60-schedule.md §60–§61). Unless a spec says otherwise, the
-- expected outputs and delays come from v4 (4.1.5) under Node, with the same
-- virtual clock (§63, decision 97).

local leffect = require("leffect")
local Cause = leffect.Cause
local Clock = leffect.Clock
local Duration = leffect.Duration
local Effect = leffect.Effect
local Exit = leffect.Exit
local Random = leffect.Random
local Schedule = leffect.Schedule

-- A value as the Node script writes it: Durations as M<millis> or N<nanos>,
-- strings quoted, nil as nothing.
local function show(value)
  if Duration.isDuration(value) then
    local v = value.value
    if v._tag == "Millis" then
      return "M" .. string.format("%.0f", v.millis)
    elseif v._tag == "Nanos" then
      return "N" .. string.format("%.0f", v.nanos)
    end
    return v._tag
  elseif type(value) == "number" and value == math.floor(value) then
    return string.format("%.0f", value)
  elseif type(value) == "string" then
    return '"' .. value .. '"'
  elseif value == nil then
    return ""
  end
  return tostring(value)
end

-- A virtual clock, as in the Node script: `sleep` records the delay and moves
-- `now`. With `times`, the clock reads those times in turn instead.
local function virtualClock(times)
  local state = { now = 0, sleeps = {} }
  local clock = {}
  function clock.currentTimeMillisUnsafe()
    if times then
      return table.remove(times, 1)
    end
    return state.now
  end
  function clock.currentTimeNanosUnsafe()
    return state.now * 1e6
  end
  function clock.monotonicTimeNanosUnsafe()
    return state.now * 1e6
  end
  clock.currentTimeMillis = Effect.sync(clock.currentTimeMillisUnsafe)
  clock.currentTimeNanos = Effect.sync(clock.currentTimeNanosUnsafe)
  clock.monotonicTimeNanos = Effect.sync(clock.monotonicTimeNanosUnsafe)
  function clock.sleep(_, d)
    return Effect.sync(function()
      state.sleeps[#state.sleeps + 1] = show(d)
      state.now = state.now + Duration.toMillis(d)
    end)
  end
  return state, clock
end

local function runWith(eff, times, seed)
  local state, clock = virtualClock(times)
  local program = eff:provideService(Clock.Clock, clock)
  if seed ~= nil then
    program = Random.withSeed(program, seed)
  end
  return state, Effect.runSyncExit(program)
end

-- The done value of a cause, or nil.
local function doneOf(cause)
  for _, reason in ipairs(cause.reasons) do
    if reason._tag == "Fail" and Cause.isDone(reason.error) then
      return true, reason.error.value
    end
  end
  return false
end

-- Steps `schedule` up to `n` times through toStepWithSleep. Returns the
-- outputs, ending with "END Done(x)" if it ends, and the delays slept.
local function steps(schedule, n, inputs, times, seed)
  local program = Schedule.toStepWithSleep(schedule):flatMap(function(step)
    return Effect.gen(function(run)
      local outs = {}
      for i = 1, n do
        local exit = run(step(inputs and inputs[i] or (i - 1)):exit())
        if exit._tag == "Success" then
          outs[#outs + 1] = show(exit.value)
        else
          local isDone, value = doneOf(exit.cause)
          assert(isDone, "the step failed")
          outs[#outs + 1] = "END Done(" .. show(value) .. ")"
          break
        end
      end
      return table.concat(outs, " ")
    end)
  end)
  local state, exit = runWith(program, times, seed)
  assert.are.equal("Success", exit._tag)
  return exit.value, table.concat(state.sleeps, " ")
end

local function assertSteps(expectedOuts, expectedSleeps, ...)
  local outs, sleeps = steps(...)
  assert.are.equal(expectedOuts, outs)
  assert.are.equal(expectedSleeps, sleeps)
end

-- Repeats `eff` with `schedule`, recording the time of each run.
local function runTimes(eff, schedule)
  local state, clock = virtualClock()
  local runs = {}
  local body = Effect.sync(function()
    runs[#runs + 1] = show(state.now)
  end):flatMap(function()
    return eff
  end)
  local exit = Effect.runSyncExit(body:repeat_(schedule):provideService(Clock.Clock, clock))
  return table.concat(runs, " "), table.concat(state.sleeps, " "), exit
end

local function assertRuns(expectedRuns, expectedSleeps, expectedValue, eff, schedule)
  local runs, sleeps, exit = runTimes(eff, schedule)
  assert.are.equal(expectedRuns, runs)
  assert.are.equal(expectedSleeps, sleeps)
  assert.are.equal("Success", exit._tag)
  assert.are.equal(expectedValue, show(exit.value))
end

describe("Schedule", function()
  describe("the model", function()
    it("tells schedules apart", function()
      assert.is_true(Schedule.isSchedule(Schedule.forever))
      assert.is_false(Schedule.isSchedule({ step = Effect.void }))
      assert.is_false(Schedule.isSchedule(Effect.void))
    end)

    it("continues when the output is nil", function()
      local s = Schedule.map(Schedule.recurs(3), function()
        return nil
      end)
      assertSteps("   END Done()", "M0 M0 M0", s, 5)
    end)

    it("turns a failing step effect into a step function that fails", function()
      local s = Schedule.fromStep(Effect.fail("broken"))
      local exit = Effect.runSyncExit(Schedule.toStep(s):flatMap(function(step)
        return step(0, nil)
      end))
      local found, err = Cause.findError(exit.cause)
      assert.is_true(found)
      assert.are.equal("broken", err)
    end)

    it("starts each run fresh", function()
      local log = {}
      local s = Schedule.tap(Schedule.recurs(2), function(meta)
        return Effect.sync(function()
          log[#log + 1] = meta.attempt .. ":" .. show(meta.output)
        end)
      end)
      local program = Effect.void:repeat_(s)
      runWith(program)
      runWith(program)
      assert.are.same({ "1:0", "2:1", "1:0", "2:1" }, log)
    end)

    describe("Done", function()
      local filterDone = Schedule._filterDone

      it("is done with the first Done's value", function()
        local isDone, value = filterDone(Cause.fail(Cause.Done("x")))
        assert.is_true(isDone)
        assert.are.equal("x", value)
      end)

      it("is still done beside an interruption", function()
        local cause = Cause.combine(Cause.fail(Cause.Done("x")), Cause.interrupt(1))
        local isDone, value = filterDone(cause)
        assert.is_true(isDone)
        assert.are.equal("x", value)
      end)

      it("is a failure, without the Done, beside another Fail or a Die", function()
        for _, other in ipairs({ Cause.fail("boom"), Cause.die("bug") }) do
          local isDone, cause = filterDone(Cause.combine(Cause.fail(Cause.Done("x")), other))
          assert.is_false(isDone)
          assert.are.equal(1, #cause.reasons)
          assert.are.equal(other.reasons[1]._tag, cause.reasons[1]._tag)
        end
      end)

      it("is the cause itself with no Done", function()
        local cause = Cause.fail("boom")
        local isDone, same = filterDone(cause)
        assert.is_false(isDone)
        assert.are.equal(cause, same)
      end)

      it("ends a schedule whose step fails with Done", function()
        local s = Schedule.fromStep(Effect.succeed(function()
          return Effect.fail(Cause.Done("last"))
        end))
        assertSteps('END Done("last")', "", s, 2)
      end)
    end)

    it("has CurrentMetadata's default outside a schedule", function()
      local meta = Effect.runSync(Effect.service(Schedule.CurrentMetadata))
      assert.are.equal(0, meta.attempt)
      assert.are.equal(0, meta.elapsed)
      assert.is_true(Duration.isZero(meta.duration))
      assert.is_nil(meta.input)
      assert.is_nil(meta.output)
    end)

    it("gives each combinator its own counter", function()
      local inner = Schedule.map(Schedule.spaced(100), function(meta)
        return "inner" .. meta.attempt
      end)
      local s = Schedule.map(Schedule.concat(Schedule.recurs(1), inner), function(meta)
        return meta.attempt .. ":" .. tostring(meta.output)
      end)
      assertSteps('"1:0" "2:inner1" "3:inner2" "4:inner3"', "M0 M100 M100 M100", s, 4)
    end)
  end)

  describe("constructors", function()
    it("forever, spaced, recurs and once", function()
      assertSteps("0 1 2 3", "M0 M0 M0 M0", Schedule.forever, 4)
      assertSteps("0 1 2", "M100 M100 M100", Schedule.spaced(100), 3)
      assertSteps("0 1", "M1000 M1000", Schedule.spaced("1 second"), 2)
      assertSteps("0 1", "M1000 M1000", Schedule.spaced(Duration.seconds(1)), 2)
      assertSteps("0 1 2 END Done(3)", "M0 M0 M0", Schedule.recurs(3), 6)
      assertSteps(" END Done()", "M0", Schedule.once, 3)
    end)

    it("exponential and fibonacci", function()
      assertSteps("M10 M20 M40 M80", "M10 M20 M40 M80", Schedule.exponential(10), 4)
      assertSteps("M10 M30 M90", "M10 M30 M90", Schedule.exponential(10, 3), 3)
      assertSteps("N1500000 M3 M6", "N1500000 M3 M6", Schedule.exponential(1.5), 3)
      assertSteps("M10 M10 M20 M30 M50", "M10 M10 M20 M30 M50", Schedule.fibonacci(10), 5)
    end)

    it("duration, identity and during", function()
      assertSteps("M50 END Done(M0)", "M50", Schedule.duration(50), 3)
      assertSteps('"a" "b" "c"', "M0 M0 M0", Schedule.identity, 3, { "a", "b", "c" })
      assertRuns(
        "0 100 200 300",
        "M100 M0 M100 M0 M100 M0 M100",
        "M300",
        Effect.sleep(100),
        Schedule.during(250)
      )
    end)

    it("fixed", function()
      local function upTo3(s)
        return s:upTo({ times = 3 })
      end
      assertRuns(
        "0 130 230 330",
        "M30 M100 M30 M70 M30 M70 M30",
        "3",
        Effect.sleep(30),
        upTo3(Schedule.fixed(100))
      )
      -- Running behind: the next run starts at once.
      assertRuns(
        "0 350 600 850",
        "M250 M100 M250 M0 M250 M0 M250",
        "3",
        Effect.sleep(250),
        upTo3(Schedule.fixed(100))
      )
      assertRuns(
        "0 200 400 600",
        "M100 M100 M100 M100 M100 M100 M100",
        "3",
        Effect.sleep(100),
        upTo3(Schedule.fixed(100))
      )
      assertSteps("0 1 2", "M0 M0 M0", Schedule.fixed(0), 3)
    end)

    it("windowed", function()
      local function upTo3(s)
        return s:upTo({ times = 3 })
      end
      assertRuns(
        "0 130 230 330",
        "M30 M100 M30 M70 M30 M70 M30",
        "3",
        Effect.sleep(30),
        upTo3(Schedule.windowed(100))
      )
      assertRuns(
        "0 200 400 600",
        "M100 M100 M100 M100 M100 M100 M100",
        "3",
        Effect.sleep(100),
        upTo3(Schedule.windowed(100))
      )
      assertRuns(
        "0 350 650 950",
        "M250 M100 M250 M50 M250 M50 M250",
        "3",
        Effect.sleep(250),
        upTo3(Schedule.windowed(100))
      )
      assertSteps("0 1 2", "M0 M0 M0", Schedule.windowed(0), 3)
    end)

    it("fixed and windowed take remainders with the dividend's sign", function()
      assertSteps(
        "0 1 2 3",
        "M100 M150 M100 M0",
        Schedule.fixed(100),
        4,
        nil,
        { 1000, 950, 900, 1300 }
      )
      assertSteps(
        "0 1 2 3",
        "M100 M150 M100 M100",
        Schedule.windowed(100),
        4,
        nil,
        { 1000, 950, 900, 1300 }
      )
    end)
  end)

  describe("combinators", function()
    it("map, with a value, an effect or an Exit, and on done", function()
      local s = Schedule.map(Schedule.recurs(2), function(meta)
        return meta.attempt * 10
      end)
      assertSteps("10 20 END Done(30)", "M0 M0", s, 4)
      s = Schedule.map(Schedule.recurs(2), function(meta)
        return Effect.succeed(meta.output + 100)
      end)
      assertSteps("100 101 END Done(102)", "M0 M0", s, 4)
      s = Schedule.map(Schedule.recurs(1), function(meta)
        return Exit.succeed("x" .. meta.output)
      end)
      assertSteps('"x0" END Done("x1")', "M0", s, 3)
    end)

    it("passthrough emits the inputs, also on done", function()
      assertSteps(
        '"a" "b" END Done("c")',
        "M0 M0",
        Schedule.passthrough(Schedule.recurs(2)),
        4,
        { "a", "b", "c", "d" }
      )
    end)

    it("while_, with a boolean or an effect", function()
      local s = Schedule.while_(Schedule.forever, function(meta)
        return meta.output < 2
      end)
      assertSteps("0 1 END Done(2)", "M0 M0", s, 5)
      s = Schedule.while_(Schedule.forever, function(meta)
        return Effect.succeed(meta.attempt <= 2)
      end)
      assertSteps("0 1 END Done(2)", "M0 M0", s, 5)
    end)

    it("upTo, by times and by duration", function()
      assertSteps("0 1 END Done(2)", "M0 M0", Schedule.upTo(Schedule.forever, { times = 2 }), 4)
      assertRuns(
        "0 100 200",
        "M100 M100",
        "2",
        Effect.void,
        Schedule.spaced(100):upTo({ times = 2 })
      )
      -- At exactly 150 it continues; past it, it ends.
      assertRuns(
        "0 50 100 150 200",
        "M50 M50 M50 M50",
        "4",
        Effect.void,
        Schedule.spaced(50):upTo({ duration = 150 })
      )
      assertRuns(
        "0 50 100 150 200",
        "M50 M50 M50 M50",
        "4",
        Effect.void,
        Schedule.spaced(50):upTo({ duration = "150 millis" })
      )
    end)

    it("addDelay adds, and modifyDelay replaces", function()
      local s = Schedule.addDelay(Schedule.spaced(100), function(meta)
        return Effect.succeed(meta.attempt * 10)
      end)
      assertSteps("0 1 2", "M110 M120 M130", s, 3)
      s = Schedule.modifyDelay(Schedule.spaced(100), function()
        return Effect.succeed("5 millis")
      end)
      assertSteps("0 1", "M5 M5", s, 2)
    end)

    describe("jittered", function()
      local function scripted(r)
        return {
          nextDoubleUnsafe = function()
            return r
          end,
          nextIntUnsafe = function()
            return 0
          end,
        }
      end

      it("stays between 80% and 120%", function()
        for _, case in ipairs({ { 0, "M80" }, { 1 - 2 ^ -53, "M120" }, { 0.5, "M100" } }) do
          local program = Schedule.toStepWithSleep(Schedule.jittered(Schedule.spaced(100)))
            :flatMap(function(step)
              return step(nil)
            end)
          local state = runWith(program:provideService(Random.Random, scripted(case[1])))
          assert.are.equal(case[2], state.sleeps[1])
        end
      end)

      it("gives v4's delays under withSeed", function()
        assertSteps(
          "0 1 2 3 4",
          "N118540235 N112477146 N110726991 N104256248 N84651739",
          Schedule.jittered(Schedule.spaced(100)),
          5,
          nil,
          nil,
          "leffect"
        )
        assertSteps(
          "M10 M20 M40 M80 M160",
          "N8750464 N22849742 N39918896 N95659013 N142247538",
          Schedule.jittered(Schedule.exponential(10)),
          5,
          nil,
          nil,
          0
        )
      end)
    end)

    it("tap runs its effect at each step that continues", function()
      local log = {}
      local s = Schedule.tap(Schedule.recurs(1), function(meta)
        return Effect.sync(function()
          log[#log + 1] = { meta.attempt, show(meta.output), show(meta.duration) }
        end)
      end)
      assertSteps("0 END Done(1)", "M0", s, 3)
      assert.are.same({ { 1, "0", "M0" } }, log)
    end)

    it("fails the step when a tap or a user function fails", function()
      local failing = {
        Schedule.tap(Schedule.forever, function()
          return Effect.fail("tap failed")
        end),
        Schedule.map(Schedule.forever, function()
          return Effect.fail("map failed")
        end),
        Schedule.while_(Schedule.forever, function()
          return Effect.fail("while failed")
        end),
        Schedule.modifyDelay(Schedule.forever, function()
          return Effect.fail("modifyDelay failed")
        end),
      }
      for _, s in ipairs(failing) do
        local _, exit = runWith(Effect.void:repeat_(s))
        local found, err = Cause.findError(exit.cause)
        assert.is_true(found)
        assert.matches("failed$", err)
      end
    end)

    it("are methods", function()
      assertSteps(
        "M10 M20 END Done(M40)",
        "N11707576 N20609661",
        Schedule.exponential(10):jittered():upTo({ times = 2 }),
        4,
        nil,
        nil,
        7
      )
      local s = Schedule.forever
      for _, name in ipairs({
        "addDelay",
        "concat",
        "jittered",
        "map",
        "modifyDelay",
        "passthrough",
        "tap",
        "upTo",
        "while_",
      }) do
        assert.are.equal(Schedule[name], s[name])
      end
    end)
  end)

  describe("combining schedules", function()
    it("concat runs one, then the other", function()
      assertSteps(
        "0 0 1 2",
        "M0 M100 M100 M100",
        Schedule.concat(Schedule.recurs(1), Schedule.spaced(100)),
        4
      )
      assertSteps("0 0 END Done(1)", "M0 M0", Schedule.recurs(1):concat(Schedule.recurs(1)), 4)
    end)

    it("max ends when any ends, with the largest delay", function()
      assertSteps(
        "M100 M100 END Done(M0)",
        "M100 M100",
        Schedule.max({ Schedule.spaced(100), Schedule.recurs(2) }),
        4
      )
    end)

    it("min ends when all end, with the smallest delay of those that continue", function()
      assertSteps(
        "M0 M100 M100 M100",
        "M0 M100 M100 M100",
        Schedule.min({ Schedule.spaced(100), Schedule.recurs(1) }),
        4
      )
      assertSteps(
        "M0 M0 END Done(M0)",
        "M0 M0",
        Schedule.min({ Schedule.recurs(1), Schedule.recurs(2) }),
        4
      )
    end)

    it("max and min raise for an empty list", function()
      assert.has_error(function()
        Schedule.max({})
      end)
      assert.has_error(function()
        Schedule.min({})
      end)
    end)
  end)

  describe("concatResult (below the cut line)", function()
    it("tags each side's outputs, as measured under Node", function()
      local outs = {}
      local schedule = Schedule.concatResult(
        Schedule.spaced(10):upTo({ times = 2 }),
        Schedule.spaced(20):upTo({ times = 1 })
      ):tap(function(meta)
        outs[#outs + 1] = tostring(meta.output)
        return Effect.void
      end)
      local state, exit = runWith(Effect.void:repeat_(schedule))
      assert.are.same({ "failure(0)", "failure(1)", "success(0)" }, outs)
      assert.are.equal("Success", exit._tag)
      assert.are.equal("success(1)", tostring(exit.value))
      assert.are.equal(40, state.now)
    end)
  end)
end)
