-- repeat_, retry, schedule and their OrElse forms
-- (specifications/62-repetition.md §62). The expected values come from v4
-- (4.1.5) under Node where noted (§63, decision 97).

local leffect = require("leffect")
local Cause = leffect.Cause
local Clock = leffect.Clock
local Duration = leffect.Duration
local Effect = leffect.Effect
local Option = leffect.Option
local Schedule = leffect.Schedule
local TestScheduler = require("leffect.scheduler.test")
local h = require("spec.helpers")

-- A virtual clock whose sleep records the delay in ms and moves `now`.
local function virtualClock()
  local state = { now = 0, sleeps = {} }
  local clock = {}
  function clock.currentTimeMillisUnsafe()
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
      local ms = Duration.toMillis(d)
      state.sleeps[#state.sleeps + 1] = ms
      state.now = state.now + ms
    end)
  end
  return state, clock
end

local function runWith(eff)
  local state, clock = virtualClock()
  return Effect.runSyncExit(eff:provideService(Clock.Clock, clock)), state
end

-- An effect that counts its runs, and succeeds with the count.
local function counter()
  local box = { n = 0 }
  return box, Effect.sync(function()
    box.n = box.n + 1
    return box.n
  end)
end

-- An effect that fails with "e<n>" on its nth run, until `succeedOn`.
local function flaky(succeedOn)
  local box = { n = 0 }
  return box,
    Effect.suspend(function()
      box.n = box.n + 1
      if succeedOn and box.n >= succeedOn then
        return Effect.succeed("ok" .. box.n)
      end
      return Effect.fail("e" .. box.n)
    end)
end

local function errorOf(exit)
  local found, err = Cause.findError(h.causeOf(exit))
  assert.is_true(found)
  return err
end

describe("repeat_", function()
  it("runs the effect once, then once per step, and succeeds with the last output", function()
    local box, eff = counter()
    local exit = runWith(Effect.repeat_(eff, Schedule.recurs(2)))
    assert.are.equal(3, box.n)
    assert.are.equal(2, h.valueOf(exit))
  end)

  it("runs at 0, 100 and 200 on the test scheduler", function()
    local scheduler = TestScheduler.new()
    local runs = {}
    local eff = Effect.sync(function()
      runs[#runs + 1] = scheduler:now()
    end)
    local fiber = h.started(scheduler, eff:repeat_(Schedule.spaced(100):upTo({ times = 2 })))
    scheduler:advance(99)
    assert.are.same({ 0 }, runs)
    scheduler:advance(101)
    assert.are.same({ 0, 100, 200 }, runs)
    assert.are.equal(2, h.valueOf(fiber.exit))
  end)

  it("gives the effect the metadata of each step", function()
    local seen = {}
    local _, eff = counter()
    local body = Effect.service(Schedule.CurrentMetadata):flatMap(function(meta)
      seen[#seen + 1] = {
        meta.attempt,
        meta.elapsed,
        Duration.toMillis(meta.duration),
        meta.elapsedSincePrevious,
        meta.now,
        meta.input,
        meta.output,
      }
      return eff
    end)
    local exit, state = runWith(body:repeat_(Schedule.spaced(100):upTo({ times = 3 })))
    -- From v4: attempt, elapsed, delay, the time since the previous step, now,
    -- input and output.
    assert.are.same({
      { 0, 0, 0, 0, 0, nil, nil },
      { 1, 0, 100, 0, 0, 1, 0 },
      { 2, 100, 100, 100, 100, 2, 1 },
      { 3, 200, 100, 100, 200, 3, 2 },
    }, seen)
    assert.are.equal(3, h.valueOf(exit))
    assert.are.same({ 100, 100, 100 }, state.sleeps)
  end)

  it("stops at a failure, and fails with it", function()
    local box, eff = flaky()
    local exit = runWith(eff:repeat_(Schedule.forever))
    assert.are.equal(1, box.n)
    assert.are.equal("e1", errorOf(exit))
  end)

  it("lets a defect and an interrupt through unchanged", function()
    local died = runWith(Effect.die("bug"):repeat_(Schedule.forever))
    local found, defect = Cause.findDefect(h.causeOf(died))
    assert.is_true(found)
    assert.are.equal("bug", defect)
    local interrupted = runWith(Effect.interrupt:repeat_(Schedule.forever))
    h.assertInterrupted(interrupted)
  end)

  describe("repeatOrElse", function()
    it("gives orElse the error and none() when the first run fails (decision 105)", function()
      local exit =
        runWith(Effect.repeatOrElse(Effect.fail("first"), Schedule.recurs(5), function(err, option)
          return Effect.succeed({ err, option })
        end))
      local value = h.valueOf(exit)
      assert.are.equal("first", value[1])
      assert.are.equal(Option.none(), value[2])
    end)

    it("gives orElse the metadata when a later run fails", function()
      local n = 0
      local eff = Effect.suspend(function()
        n = n + 1
        return n == 2 and Effect.fail("boom") or Effect.succeed(n)
      end)
      local exit = runWith(eff:repeatOrElse(Schedule.recurs(5), function(err, option)
        return Effect.succeed(err .. "/" .. option._tag .. "/" .. option.value.attempt)
      end))
      -- From v4: "boom/Some/1".
      assert.are.equal("boom/Some/1", h.valueOf(exit))
    end)

    it("gives some metadata with attempt 2 when the third run fails, as in v4", function()
      local n = 0
      local eff = Effect.suspend(function()
        n = n + 1
        return n >= 3 and Effect.fail("e" .. n) or Effect.succeed(n)
      end)
      local exit = runWith(eff:repeatOrElse(Schedule.spaced(10), function(err, option)
        return Effect.succeed({ err, Option.isSome(option), option.value.attempt })
      end))
      assert.are.same({ "e3", true, 2 }, h.valueOf(exit))
    end)
  end)

  describe("with options", function()
    it("times", function()
      local box, eff = counter()
      local exit = runWith(eff:repeat_({ times = 2 }))
      assert.are.equal(3, box.n)
      assert.are.equal(3, h.valueOf(exit))
    end)

    it("while_ and until_, with a boolean or an effect", function()
      local cases = {
        {
          {
            while_ = function(x)
              return x < 3
            end,
          },
          3,
        },
        {
          {
            while_ = function(x)
              return Effect.succeed(x < 3)
            end,
          },
          3,
        },
        {
          {
            until_ = function(x)
              return x >= 4
            end,
          },
          4,
        },
        {
          {
            until_ = function(x)
              return Effect.succeed(x >= 4)
            end,
          },
          4,
        },
      }
      for _, case in ipairs(cases) do
        local box, eff = counter()
        local exit = runWith(eff:repeat_(case[1]))
        assert.are.equal(case[2], box.n)
        assert.are.equal(case[2], h.valueOf(exit))
      end
    end)

    it("schedule", function()
      local box, eff = counter()
      local exit = runWith(eff:repeat_({ schedule = Schedule.recurs(1) }))
      assert.are.equal(2, box.n)
      assert.are.equal(2, h.valueOf(exit))
    end)
  end)

  it("is a method", function()
    assert.are.equal(Effect.repeat_, Effect.void.repeat_)
    assert.are.equal(Effect.repeatOrElse, Effect.void.repeatOrElse)
  end)
end)

describe("retry", function()
  it("runs the effect until the schedule is done, and fails with the last error", function()
    local box, eff = flaky()
    local exit, state = runWith(Effect.retry(eff, Schedule.recurs(2)))
    assert.are.equal(3, box.n)
    assert.are.equal("e3", errorOf(exit))
    assert.are.same({ 0, 0 }, state.sleeps)
  end)

  it("succeeds as soon as the effect does", function()
    local box, eff = flaky(2)
    local exit = runWith(eff:retry(Schedule.recurs(5)))
    assert.are.equal(2, box.n)
    assert.are.equal("ok2", h.valueOf(exit))
  end)

  it("waits 10, 20 and 40 with exponential(10)", function()
    local box, eff = flaky(4)
    local exit, state = runWith(eff:retry(Schedule.exponential(10)))
    assert.are.equal(4, box.n)
    assert.are.equal("ok4", h.valueOf(exit))
    assert.are.same({ 10, 20, 40 }, state.sleeps)
  end)

  it("retryOrElse gets the last error and the schedule's output", function()
    local _, eff = flaky()
    local exit = runWith(Effect.retryOrElse(eff, Schedule.recurs(2), function(err, output)
      return Effect.succeed(err .. "/" .. output)
    end))
    assert.are.equal("e3/2", h.valueOf(exit))
  end)

  describe("with options, on the error", function()
    local function failing()
      local box = { n = 0 }
      return box,
        Effect.suspend(function()
          box.n = box.n + 1
          return Effect.fail(box.n)
        end)
    end

    it("times, while_, until_ and schedule", function()
      local cases = {
        { { times = 2 }, 3 },
        {
          {
            while_ = function(e)
              return e < 3
            end,
          },
          3,
        },
        {
          {
            until_ = function(e)
              return Effect.succeed(e >= 2)
            end,
          },
          2,
        },
        { { schedule = Schedule.recurs(1) }, 2 },
      }
      for _, case in ipairs(cases) do
        local box, eff = failing()
        local exit = runWith(eff:retry(case[1]))
        assert.are.equal(case[2], box.n)
        assert.are.equal(case[2], errorOf(exit))
      end
    end)
  end)

  it("never retries a defect or an interrupt", function()
    local n = 0
    local dies = Effect.sync(function()
      n = n + 1
      error("bug")
    end)
    local exit = runWith(dies:retry(Schedule.forever))
    assert.are.equal(1, n)
    assert.is_true(Cause.hasDies(h.causeOf(exit)))
    n = 0
    local interrupts = Effect.sync(function()
      n = n + 1
    end):flatMap(function()
      return Effect.interrupt
    end)
    exit = runWith(interrupts:retry(Schedule.forever))
    assert.are.equal(1, n)
    h.assertInterrupted(exit)
  end)

  it("raises for an argument that is neither a schedule nor an options table", function()
    for _, bad in ipairs({ 5, "often", Effect.void }) do
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Effect.retry(Effect.void, bad)
      end)
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Effect.repeat_(Effect.void, bad)
      end)
    end
  end)

  it("is a method", function()
    assert.are.equal(Effect.retry, Effect.void.retry)
    assert.are.equal(Effect.retryOrElse, Effect.void.retryOrElse)
  end)
end)

describe("schedule and scheduleFrom", function()
  it("schedule runs the effect only after each delay", function()
    local state, clock = virtualClock()
    local runs = {}
    local n = 0
    local eff = Effect.sync(function()
      runs[#runs + 1] = state.now
      n = n + 1
      return n
    end)
    local exit = Effect.runSyncExit(
      eff:schedule(Schedule.spaced(100):upTo({ times = 2 })):provideService(Clock.Clock, clock)
    )
    assert.are.same({ 100, 200 }, runs)
    assert.are.equal(2, h.valueOf(exit))
  end)

  it("scheduleFrom gives the schedule the initial input first", function()
    local inputs = {}
    local s = Schedule.identity:upTo({ times = 2 }):tap(function(meta)
      return Effect.sync(function()
        inputs[#inputs + 1] = meta.input
      end)
    end)
    local exit = runWith(Effect.scheduleFrom(Effect.succeed("y"), "x", s))
    assert.are.same({ "x", "y" }, inputs)
    assert.are.equal("y", h.valueOf(exit))
  end)

  it("are methods", function()
    assert.are.equal(Effect.schedule, Effect.void.schedule)
    assert.are.equal(Effect.scheduleFrom, Effect.void.scheduleFrom)
  end)
end)

describe("the stack while repeating", function()
  local function depth()
    return Effect.withFiber(function(fiber)
      return Effect.succeed(fiber.top)
    end)
  end

  it("stays the same for repeat_ over 10000 steps", function()
    local tops = {}
    local eff = depth():map(function(top)
      tops[#tops + 1] = top
    end)
    local scheduler = TestScheduler.new()
    local exit = scheduler:run(eff:repeat_(Schedule.recurs(10000)))
    assert.are.equal(10000, h.valueOf(exit))
    assert.are.equal(10001, #tops)
    assert.are.equal(tops[2], tops[#tops])
  end)

  it("stays the same for retry over 10000 steps", function()
    local tops = {}
    local eff = depth():flatMap(function(top)
      tops[#tops + 1] = top
      return Effect.fail("again")
    end)
    local scheduler = TestScheduler.new()
    local exit = scheduler:run(eff:retry(Schedule.recurs(10000)))
    assert.are.equal("again", errorOf(exit))
    assert.are.equal(10001, #tops)
    assert.are.equal(tops[2], tops[#tops])
  end)
end)
