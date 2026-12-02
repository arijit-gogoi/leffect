-- Time (specifications/105-time.md §105.1 to §105.4). Ground truth:
-- time-ops.mjs under effect@4.1.5; its log is the `expected` table at the
-- end, in the format of spec/stream_helpers.lua.

local leffect = require("leffect")
local Cause = leffect.Cause
local Duration = leffect.Duration
local Effect = leffect.Effect
local Schedule = leffect.Schedule
local Stream = leffect.Stream
local H = require("spec.stream_helpers")
local TestScheduler = require("leffect.scheduler.test")

local expected

local function spaced(ms, times)
  if times == nil then
    return Schedule.spaced(ms)
  end
  return Schedule.upTo(Schedule.spaced(ms), { times = times })
end

local function src3(ctx)
  return ctx.fin(ctx.timed({ { 0, { 1 } }, { 1000, { 2 } }, { 2000, { 3 } } }, "src"), "src")
end

-- name -> { "emits"|"run", function(ctx) returning the stream or the effect,
-- options }.
local cases = {
  {
    "repeat(spaced 100, upTo 2) of [1,2],[3]",
    "emits",
    function(ctx)
      return ctx.fin(ctx.chunks({ { 1, 2 }, { 3 } }, "src"), "run"):repeat_(spaced(100, 2))
    end,
  },
  {
    "repeat(recurs(2)) of [1]",
    "emits",
    function(ctx)
      return ctx.fin(ctx.chunks({ { 1 } }, "src"), "run"):repeat_(Schedule.recurs(2))
    end,
  },
  {
    "repeat: second run fails",
    "emits",
    function()
      local n = 0
      return Stream.suspend(function()
        n = n + 1
        if n == 2 then
          return Stream.fail("boom")
        end
        return Stream.make(n)
      end):repeat_(spaced(100, 5))
    end,
  },
  {
    "forever of make(1,2) |> take(5)",
    "emits",
    function(ctx)
      return ctx.fin(Stream.make(1, 2), "run"):forever():take(5)
    end,
  },
  {
    "repeat(spaced 100) of a 250 ms run: delay counts from run end",
    "emits",
    function(ctx)
      return ctx.timed({ { 250, { 1 } } }):repeat_(spaced(100, 2))
    end,
  },
  {
    "schedule(spaced 100) of [1,2,3]",
    "emits",
    function(ctx)
      return ctx.chunks({ { 1, 2, 3 } }, "src"):schedule(spaced(100))
    end,
  },
  {
    "schedule(recurs(2)) of [1,2,3,4]",
    "emits",
    function(ctx)
      return ctx.fin(ctx.chunks({ { 1, 2, 3, 4 } }, "src"), "src"):schedule(Schedule.recurs(2))
    end,
  },
  {
    "schedule(spaced 100, upTo 2) of [1,2,3,4]",
    "emits",
    function(ctx)
      return ctx.chunks({ { 1, 2, 3, 4 } }, "src"):schedule(spaced(100, 2))
    end,
  },
  {
    "tick(1s) |> take(4), fast consumer",
    "emits",
    function()
      return Stream.tick(1000):take(4)
    end,
  },
  {
    "tick(1s) |> take(4), consumer sleeps 500 ms per element",
    "run",
    function(ctx)
      return Stream.runForEach(Stream.tick(1000):take(4), function()
        return Effect.flatMap(ctx.log("got tick"), function()
          return Effect.sleep(500)
        end)
      end)
    end,
  },
  {
    "tick(1s) |> take(3), consumer sleeps 1500 ms per element",
    "run",
    function(ctx)
      return Stream.runForEach(Stream.tick(1000):take(3), function()
        return Effect.flatMap(ctx.log("got tick"), function()
          return Effect.sleep(1500)
        end)
      end)
    end,
    { adjust = 10000 },
  },
  {
    "fromSchedule(spaced 100, upTo 3)",
    "emits",
    function()
      return Stream.fromSchedule(spaced(100, 3))
    end,
  },
  {
    "fromSchedule(recurs(3))",
    "emits",
    function()
      return Stream.fromSchedule(Schedule.recurs(3))
    end,
  },
  {
    "fromSchedule(exponential 100) |> take(4)",
    "emits",
    function()
      -- v4 shows the Durations; here their milliseconds.
      return Stream.fromSchedule(Schedule.exponential(100)):take(4):map(Duration.toMillis)
    end,
  },
  {
    "fromEffectRepeat(counter) |> take(3)",
    "emits",
    function()
      local n = 0
      return Stream.fromEffectRepeat(Effect.sync(function()
        n = n + 1
        return n
      end)):take(3)
    end,
  },
  {
    "fromEffectRepeat: effect returns Cause.done() on 3rd call",
    "emits",
    function()
      local n = 0
      return Stream.fromEffectRepeat(Effect.suspend(function()
        n = n + 1
        if n == 3 then
          return Cause.done()
        end
        return Effect.succeed(n)
      end))
    end,
  },
  {
    "timeout(1s): element every 500 ms, end at 1500",
    "emits",
    function(ctx)
      local s = ctx.timed({ { 0, { 1 } }, { 500, { 2 } }, { 1000, { 3 } }, { 1500, "end" } }, "src")
      return ctx.fin(s, "src"):timeout(1000)
    end,
  },
  {
    "timeout(1s): gap 500->2000",
    "emits",
    function(ctx)
      local s = ctx.timed({ { 0, { 1 } }, { 500, { 2 } }, { 2000, { 3 } } }, "src")
      return ctx.fin(s, "src"):timeout(1000)
    end,
  },
  {
    "timeout(1s): items ready, consumer sleeps 2000 per element",
    "run",
    function(ctx)
      local s = ctx.chunks({ { 1 }, { 2 }, { 3 } }, "src"):timeout(1000)
      return Stream.runForEach(s, function(x)
        return Effect.flatMap(ctx.log("got " .. x), function()
          return Effect.sleep(2000)
        end)
      end)
    end,
    { adjust = 10000 },
  },
  {
    "timeoutOrElse(1s, make(99)): first element late",
    "emits",
    function(ctx)
      local s = ctx.fin(ctx.timed({ { 1500, { 1 } } }, "src"), "src")
      return s:timeoutOrElse({
        duration = 1000,
        orElse = function()
          return Stream.make(99)
        end,
      })
    end,
  },
  {
    "timeout(0)",
    "emits",
    function(ctx)
      return ctx.chunks({ { 1 } }, "src"):timeout(0)
    end,
  },
  {
    "timeout(infinity)",
    "emits",
    function(ctx)
      return ctx.chunks({ { 1 } }, "src"):timeout(math.huge)
    end,
  },
  {
    "timeout(1s): source fails at 300",
    "emits",
    function(ctx)
      return ctx.timed({ { 0, { 1 } }, { 300, "fail", "boom" } }, "src"):timeout(1000)
    end,
  },
  {
    "interruptWhen(sleep 500)",
    "emits",
    function(ctx)
      return src3(ctx):interruptWhen(Effect.flatMap(Effect.sleep(500), function()
        return ctx.log("signal")
      end))
    end,
  },
  {
    "interruptWhen(fail at 500)",
    "emits",
    function(ctx)
      return src3(ctx):interruptWhen(Effect.flatMap(Effect.sleep(500), function()
        return Effect.fail("sig")
      end))
    end,
  },
  {
    "haltWhen(sleep 500)",
    "emits",
    function(ctx)
      return src3(ctx):haltWhen(Effect.flatMap(Effect.sleep(500), function()
        return ctx.log("signal")
      end))
    end,
  },
  {
    "haltWhen(fail at 500)",
    "emits",
    function(ctx)
      return src3(ctx):haltWhen(Effect.flatMap(Effect.sleep(500), function()
        return Effect.fail("sig")
      end))
    end,
  },
  {
    "interruptWhen(never): source end ends the stream",
    "emits",
    function(ctx)
      return ctx.fin(ctx.chunks({ { 1 } }, "src"), "src"):interruptWhen(Effect.never)
    end,
  },
}

describe("Time (§105.1 to §105.4)", function()
  for _, case in ipairs(cases) do
    local name, kind, make, opts = case[1], case[2], case[3], case[4]
    it(name, function()
      local ctx = H.case()
      local lines
      if kind == "run" then
        lines = ctx.run(make(ctx), opts)
      else
        lines = ctx.emits(make(ctx), opts)
      end
      assert.are.same(expected[name], lines)
    end)
  end

  it("haltWhen sees an effect that ends at once once its fiber has run", function()
    -- v4 starts the fiber at once and halts before the first pull. Here the
    -- fiber runs when the pulling fiber first waits (decision 163).
    local ctx = H.case()
    local s = Stream.make(1):concat(Stream.make(2)):haltWhen(Effect.void)
    local lines = ctx.run(Stream.runForEach(s, function(a)
      return Effect.flatMap(ctx.log("got " .. a), function()
        return Effect.sleep(10)
      end)
    end))
    assert.are.same({ "t=0 got 1", "t=10 end Success(nil)" }, lines)
  end)

  it("forever of an empty stream lets other fibers run", function()
    -- It never waits, so the test scheduler's livelock check stops it; the op
    -- budget has let the other fiber run by then.
    local scheduler = TestScheduler.new({ maxTasks = 100 })
    local ran = false
    local looping = scheduler:fork(Stream.runDrain(Stream.empty:forever()))
    scheduler:fork(Effect.sync(function()
      ran = true
    end))
    assert.has_error(function()
      scheduler:flush()
    end)
    assert.is_true(ran)
    looping:interruptUnsafe(nil)
    scheduler.maxTasks = 1000000
    scheduler:flush()
    assert.are.equal("Failure[Interrupt]", H.exitStr(looping.exit))
  end)

  it("the runners return a schedule's output as the end value", function()
    local s = Stream.make(1, 2, 3, 4):schedule(Schedule.recurs(2))
    assert.are.equal(2, Effect.runSync(Stream.runDrain(s)))
  end)
end)

expected = {
  ["repeat(spaced 100, upTo 2) of [1,2],[3]"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1,2]",
    "t=0 src pull#2",
    "t=0 emit [3]",
    "t=0 src pull#3",
    "t=0 run exit Success(nil)",
    "t=100 src start",
    "t=100 src pull#1",
    "t=100 emit [1,2]",
    "t=100 src pull#2",
    "t=100 emit [3]",
    "t=100 src pull#3",
    "t=100 run exit Success(nil)",
    "t=200 src start",
    "t=200 src pull#1",
    "t=200 emit [1,2]",
    "t=200 src pull#2",
    "t=200 emit [3]",
    "t=200 src pull#3",
    "t=200 run exit Success(nil)",
    "t=200 end Success(nil)",
  },
  ["repeat(recurs(2)) of [1]"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 src pull#2",
    "t=0 run exit Success(nil)",
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 src pull#2",
    "t=0 run exit Success(nil)",
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 src pull#2",
    "t=0 run exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["repeat: second run fails"] = {
    "t=0 emit [1]",
    't=100 end Failure[Fail("boom")]',
  },
  ["forever of make(1,2) |> take(5)"] = {
    "t=0 emit [1,2]",
    "t=0 run exit Success(nil)",
    "t=0 emit [1,2]",
    "t=0 run exit Success(nil)",
    "t=0 emit [1]",
    "t=0 run exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["repeat(spaced 100) of a 250 ms run: delay counts from run end"] = {
    "t=250 emit [1]",
    "t=350 emit [1]",
    "t=450 emit [1]",
    "t=450 end Success(nil)",
  },
  ["schedule(spaced 100) of [1,2,3]"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=100 emit [1]",
    "t=200 emit [2]",
    "t=300 emit [3]",
    "t=300 src pull#2",
    "t=300 end Success(nil)",
  },
  ["schedule(recurs(2)) of [1,2,3,4]"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 emit [2]",
    "t=0 src exit Success(2)",
    "t=0 end Success(2)",
  },
  ["schedule(spaced 100, upTo 2) of [1,2,3,4]"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=100 emit [1]",
    "t=200 emit [2]",
    "t=200 end Success(2)",
  },
  ["tick(1s) |> take(4), fast consumer"] = {
    "t=0 emit [nil]",
    "t=1000 emit [nil]",
    "t=2000 emit [nil]",
    "t=3000 emit [nil]",
    "t=3000 end Success(nil)",
  },
  ["tick(1s) |> take(4), consumer sleeps 500 ms per element"] = {
    "t=0 got tick",
    "t=1500 got tick",
    "t=3000 got tick",
    "t=4500 got tick",
    "t=5000 end Success(nil)",
  },
  ["tick(1s) |> take(3), consumer sleeps 1500 ms per element"] = {
    "t=0 got tick",
    "t=2500 got tick",
    "t=5000 got tick",
    "t=6500 end Success(nil)",
  },
  ["fromSchedule(spaced 100, upTo 3)"] = {
    "t=100 emit [0]",
    "t=200 emit [1]",
    "t=300 emit [2]",
    "t=300 end Success(nil)",
  },
  ["fromSchedule(recurs(3))"] = {
    "t=0 emit [0]",
    "t=0 emit [1]",
    "t=0 emit [2]",
    "t=0 end Success(nil)",
  },
  ["fromSchedule(exponential 100) |> take(4)"] = {
    "t=100 emit [100]",
    "t=300 emit [200]",
    "t=700 emit [400]",
    "t=1500 emit [800]",
    "t=1500 end Success(nil)",
  },
  ["fromEffectRepeat(counter) |> take(3)"] = {
    "t=0 emit [1]",
    "t=0 emit [2]",
    "t=0 emit [3]",
    "t=0 end Success(nil)",
  },
  ["fromEffectRepeat: effect returns Cause.done() on 3rd call"] = {
    "t=0 emit [1]",
    "t=0 emit [2]",
    "t=0 end Success(nil)",
  },
  ["timeout(1s): element every 500 ms, end at 1500"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 src pull#2",
    "t=500 emit [2]",
    "t=500 src pull#3",
    "t=1000 emit [3]",
    "t=1000 src pull#4",
    "t=1500 src exit Success(nil)",
    "t=1500 end Success(nil)",
  },
  ["timeout(1s): gap 500->2000"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 src pull#2",
    "t=500 emit [2]",
    "t=500 src pull#3",
    "t=1500 src exit Failure[Interrupt]",
    "t=1500 end Success(nil)",
  },
  ["timeout(1s): items ready, consumer sleeps 2000 per element"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 got 1",
    "t=0 src pull#2",
    "t=2000 got 2",
    "t=2000 src pull#3",
    "t=4000 got 3",
    "t=4000 src pull#4",
    "t=6000 end Success(nil)",
  },
  ["timeoutOrElse(1s, make(99)): first element late"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=1000 src exit Failure[Interrupt]",
    "t=1000 emit [99]",
    "t=1000 end Success(nil)",
  },
  ["timeout(0)"] = {
    "t=0 end Success(nil)",
  },
  ["timeout(infinity)"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 src pull#2",
    "t=0 end Success(nil)",
  },
  ["timeout(1s): source fails at 300"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 src pull#2",
    't=300 end Failure[Fail("boom")]',
  },
  ["interruptWhen(sleep 500)"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 src pull#2",
    "t=500 signal",
    "t=500 src exit Failure[Interrupt]",
    "t=500 end Success(nil)",
  },
  ["interruptWhen(fail at 500)"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 src pull#2",
    "t=500 src exit Failure[Interrupt]",
    't=500 end Failure[Fail("sig")]',
  },
  ["haltWhen(sleep 500)"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 src pull#2",
    "t=500 signal",
    "t=1000 emit [2]",
    "t=1000 src exit Success(nil)",
    "t=1000 end Success(nil)",
  },
  ["haltWhen(fail at 500)"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 src pull#2",
    "t=1000 emit [2]",
    't=1000 src exit Failure[Fail("sig")]',
    't=1000 end Failure[Fail("sig")]',
  },
  ["interruptWhen(never): source end ends the stream"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 emit [1]",
    "t=0 src pull#2",
    "t=0 src exit Success(nil)",
    "t=0 end Success(nil)",
  },
}
