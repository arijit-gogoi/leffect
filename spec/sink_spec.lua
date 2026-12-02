-- Sink (specifications/105-time.md §106) and running a stream into a sink
-- (specifications/99-stream.md §100.3). Ground truth: m12-sink.mjs under
-- effect@4.1.5; its log is the `expected` table at the end, in the format of
-- spec/stream_helpers.lua.

local leffect = require("leffect")
local Cause = leffect.Cause
local Effect = leffect.Effect
local Exit = leffect.Exit
local Sink = leffect.Sink
local Stream = leffect.Stream
local H = require("spec.stream_helpers")

local expected

-- Runs the sink's transform directly on the stream's pull, to see the
-- leftover, as the ground truth does.
local function ends(ctx, sink, stream)
  stream = stream or ctx.chunks({ { 1, 2 }, { 3, 4, 5 } }, "src")
  return Effect.scoped(Effect.gen(function(run)
    local pull = run(Stream.toPull(stream))
    local scope = run(Effect.scope)
    local e = run(Effect.exit(sink.transform(pull, scope)))
    if Exit.isSuccess(e) then
      run(ctx.log("value " .. H.show(e.value[1]) .. " leftover " .. H.show(e.value[2])))
    else
      run(ctx.log("failed " .. H.exitStr(e)))
    end
  end))
end

local function each(ctx)
  return function(a)
    return ctx.log("each " .. a)
  end
end

local function sum(s, a)
  return s + a
end

local function sumEffect(s, a)
  return Effect.succeed(s + a)
end

local function zero()
  return 0
end

local function pair(a, b)
  return H.list(a, b)
end

-- name -> function(ctx) returning the sink, or the effect to run.
local sinkCases = {
  {
    "drain",
    function()
      return Sink.drain
    end,
  },
  {
    "forEach",
    function(ctx)
      return Sink.forEach(each(ctx))
    end,
  },
  {
    "forEach fails at 3",
    function(ctx)
      return Sink.forEach(function(a)
        if a == 3 then
          return Effect.fail("f3")
        end
        return ctx.log("each " .. a)
      end)
    end,
  },
  {
    "forEachWhile < 2",
    function(ctx)
      return Sink.forEachWhile(function(a)
        return Effect.as(ctx.log("each " .. a), a < 2)
      end)
    end,
  },
  {
    "forEachWhile < 4",
    function(ctx)
      return Sink.forEachWhile(function(a)
        return Effect.as(ctx.log("each " .. a), a < 4)
      end)
    end,
  },
  {
    "fold sum while < 3",
    function()
      return Sink.fold(zero, function(s)
        return s < 3
      end, sumEffect)
    end,
  },
  {
    "fold sum while < 100",
    function()
      return Sink.fold(zero, function(s)
        return s < 100
      end, sumEffect)
    end,
  },
  {
    "fold contFn false on initial",
    function()
      return Sink.fold(zero, function(s)
        return s > 0
      end, sumEffect)
    end,
  },
  {
    "foldUntil 3",
    function()
      return Sink.foldUntil(zero, 3, sumEffect)
    end,
  },
  {
    "foldUntil 0",
    function()
      return Sink.foldUntil(zero, 0, sumEffect)
    end,
  },
  {
    "foldUntil 10",
    function()
      return Sink.foldUntil(zero, 10, sumEffect)
    end,
  },
  {
    "reduce",
    function()
      return Sink.reduce(zero, sum)
    end,
  },
  {
    "reduceEffect",
    function()
      return Sink.reduceEffect(zero, sumEffect)
    end,
  },
  {
    "reduceWhile < 4",
    function()
      return Sink.reduceWhile(zero, function(s)
        return s < 4
      end, sum)
    end,
  },
  {
    "reduceWhile false initially",
    function()
      return Sink.reduceWhile(function()
        return 10
      end, function(s)
        return s < 4
      end, sum)
    end,
  },
  {
    "reduceWhileEffect < 4",
    function()
      return Sink.reduceWhileEffect(zero, function(s)
        return s < 4
      end, sumEffect)
    end,
  },
  {
    "sum",
    function()
      return Sink.sum
    end,
  },
  {
    "count",
    function()
      return Sink.count
    end,
  },
  {
    "collect",
    function()
      return Sink.collect()
    end,
  },
  {
    "head",
    function()
      return Sink.head()
    end,
  },
  {
    "last",
    function()
      return Sink.last()
    end,
  },
  {
    "find 2",
    function()
      return Sink.find(function(a)
        return a == 2
      end)
    end,
  },
  {
    "find 4",
    function()
      return Sink.find(function(a)
        return a == 4
      end)
    end,
  },
  {
    "find 9",
    function()
      return Sink.find(function(a)
        return a == 9
      end)
    end,
  },
  {
    "take 0",
    function()
      return Sink.take(0)
    end,
  },
  {
    "take 1",
    function()
      return Sink.take(1)
    end,
  },
  {
    "take 2",
    function()
      return Sink.take(2)
    end,
  },
  {
    "take 3",
    function()
      return Sink.take(3)
    end,
  },
  {
    "take 9",
    function()
      return Sink.take(9)
    end,
  },
  {
    "takeWhile < 3",
    function()
      return Sink.takeWhile(function(a)
        return a < 3
      end)
    end,
  },
  {
    "takeWhile < 4",
    function()
      return Sink.takeWhile(function(a)
        return a < 4
      end)
    end,
  },
  {
    "takeWhile < 9",
    function()
      return Sink.takeWhile(function(a)
        return a < 9
      end)
    end,
  },
  {
    "takeUntil == 3",
    function()
      return Sink.takeUntil(function(a)
        return a == 3
      end)
    end,
  },
  {
    "takeUntil == 2",
    function()
      return Sink.takeUntil(function(a)
        return a == 2
      end)
    end,
  },
  {
    "every < 3",
    function()
      return Sink.every(function(a)
        return a < 3
      end)
    end,
  },
  {
    "every < 9",
    function()
      return Sink.every(function(a)
        return a < 9
      end)
    end,
  },
  {
    "some == 4",
    function()
      return Sink.some(function(a)
        return a == 4
      end)
    end,
  },
  {
    "some == 9",
    function()
      return Sink.some(function(a)
        return a == 9
      end)
    end,
  },
  {
    "succeed",
    function()
      return Sink.succeed(7, H.list(8, 9))
    end,
  },
  {
    "sync",
    function()
      return Sink.sync(function()
        return 7
      end)
    end,
  },
  {
    "fromEffect",
    function()
      return Sink.fromEffect(Effect.succeed(7))
    end,
  },
  {
    "fail",
    function()
      return Sink.fail("e")
    end,
  },
  {
    "die",
    function()
      return Sink.die("d")
    end,
  },
  {
    "map",
    function()
      return Sink.map(Sink.take(3), function(l)
        return l.n
      end)
    end,
  },
  {
    "as",
    function()
      return Sink.as(Sink.take(3), "x")
    end,
  },
  {
    "mapEffect",
    function()
      return Sink.mapEffect(Sink.take(3), function(l)
        return Effect.succeed(l.n)
      end)
    end,
  },
  {
    "mapEffect fails",
    function()
      return Sink.mapEffect(Sink.take(3), function()
        return Effect.fail("me")
      end)
    end,
  },
  {
    "mapError",
    function()
      return Sink.mapError(Sink.fail("e"), function(e)
        return e .. "!"
      end)
    end,
  },
  {
    "mapInput",
    function()
      return Sink.mapInput(Sink.take(3), function(a)
        return a * 10
      end)
    end,
  },
  {
    "mapInputEffect",
    function()
      return Sink.mapInputEffect(Sink.take(3), function(a)
        return Effect.succeed(a * 10)
      end)
    end,
  },
  {
    "mapInputEffect fails",
    function()
      return Sink.mapInputEffect(Sink.take(3), function(a)
        if a == 4 then
          return Effect.fail("mi")
        end
        return Effect.succeed(a * 10)
      end)
    end,
  },
  {
    "ignoreLeftover",
    function()
      return Sink.ignoreLeftover(Sink.take(3))
    end,
  },
  {
    "flatMap take2 then collect",
    function()
      return Sink.flatMap(Sink.take(1), function(a)
        return Sink.map(Sink.collect(), function(l)
          return pair(a, l)
        end)
      end)
    end,
  },
  {
    "flatMap take3 then take2",
    function()
      return Sink.flatMap(Sink.take(3), function(a)
        return Sink.map(Sink.take(2), function(l)
          return pair(a, l)
        end)
      end)
    end,
  },
  {
    "flatMap take3 then take1",
    function()
      return Sink.flatMap(Sink.take(3), function(a)
        return Sink.map(Sink.take(1), function(l)
          return pair(a, l)
        end)
      end)
    end,
  },
  {
    "flatMap collect then collect",
    function()
      return Sink.flatMap(Sink.collect(), function(a)
        return Sink.map(Sink.collect(), function(l)
          return pair(a, l)
        end)
      end)
    end,
  },
  {
    "orElse",
    function()
      local failing = Sink.flatMap(Sink.take(3), function()
        return Sink.fail("o")
      end)
      return Sink.orElse(failing, function(e)
        return Sink.map(Sink.collect(), function(l)
          return pair(e, l)
        end)
      end)
    end,
  },
  {
    "catch",
    function()
      local failing = Sink.flatMap(Sink.take(1), function()
        return Sink.fail("c")
      end)
      return Sink.catchAll(failing, function(e)
        return Effect.succeed("caught " .. e)
      end)
    end,
  },
  {
    "catchCause",
    function()
      return Sink.catchCause(Sink.die("d"), function(c)
        return Effect.succeed("caught " .. c.reasons[1]._tag)
      end)
    end,
  },
  {
    "onExit take 3",
    function(ctx)
      return Sink.onExit(Sink.take(3), function(e)
        return ctx.log("onExit " .. H.exitStr(e))
      end)
    end,
  },
  {
    "onExit fail",
    function(ctx)
      return Sink.onExit(Sink.fail("x"), function(e)
        return ctx.log("onExit " .. H.exitStr(e))
      end)
    end,
  },
  {
    "ensuring",
    function(ctx)
      return Sink.ensuring(Sink.take(3), ctx.log("ensuring"))
    end,
  },
  {
    "unwrap",
    function(ctx)
      return Sink.unwrap(Effect.as(ctx.log("unwrap runs"), Sink.take(1)))
    end,
  },
  {
    "suspend",
    function()
      return Sink.suspend(function()
        return Sink.take(1)
      end)
    end,
  },
  {
    "never take",
    function()
      return Sink.flatMap(Sink.take(1), function()
        return Sink.succeed(1)
      end)
    end,
  },
}

-- The ground truth concatenates Stream.fail; the log is the same.
local function failing(ctx)
  return ctx.timed({ { 0, { 1, 2 } }, { 0, "fail", "boom" } }, "src")
end

local function srcExit(ctx)
  return ctx.chunks({ { 1, 2, 3 } }, "src"):onExit(function(e)
    return ctx.log("src exit " .. H.exitStr(e))
  end)
end

-- name -> function(ctx) returning the effect to run.
local runCases = {
  {
    "run: catch doesn't see a stream error",
    function(ctx)
      return Stream.run(
        failing(ctx),
        Sink.catchAll(Sink.collect(), function(e)
          return Effect.succeed("caught " .. e)
        end)
      )
    end,
  },
  {
    "run: orElse doesn't see a stream error",
    function(ctx)
      return Stream.run(
        failing(ctx),
        Sink.orElse(Sink.collect(), function(e)
          return Sink.succeed("else " .. e)
        end)
      )
    end,
  },
  {
    "run: mapError doesn't see a stream error",
    function(ctx)
      return Stream.run(
        failing(ctx),
        Sink.mapError(Sink.collect(), function(e)
          return "mapped " .. e
        end)
      )
    end,
  },
  {
    "run: catchCause doesn't see a stream error",
    function(ctx)
      return Stream.run(
        failing(ctx),
        Sink.catchCause(Sink.collect(), function(c)
          return Effect.succeed("caught " .. H.exitStr(Exit.failCause(c)))
        end)
      )
    end,
  },
  {
    "run: onExit sees an interrupt for a stream error",
    function(ctx)
      return Stream.run(
        failing(ctx),
        Sink.onExit(Sink.collect(), function(e)
          return ctx.log("onExit " .. H.exitStr(e))
        end)
      )
    end,
  },
  {
    "run: sink's own failure is caught",
    function(ctx)
      local sink = Sink.flatMap(Sink.take(1), function()
        return Sink.fail("own")
      end)
      return Stream.run(
        ctx.chunks({ { 1, 2 } }, "src"),
        Sink.catchAll(sink, function(e)
          return Effect.succeed("caught " .. e)
        end)
      )
    end,
  },
  {
    "run: take(2) stops; stream's finalizer sees the value",
    function(ctx)
      return Stream.run(
        srcExit(ctx),
        Sink.onExit(Sink.take(2), function(e)
          return ctx.log("sink exit " .. H.exitStr(e))
        end)
      )
    end,
  },
  {
    "run: drain; stream ended first",
    function(ctx)
      return Stream.run(
        srcExit(ctx),
        Sink.onExit(Sink.drain, function(e)
          return ctx.log("sink exit " .. H.exitStr(e))
        end)
      )
    end,
  },
  {
    "run: stream dies",
    function()
      return Stream.run(
        Stream.die("dd"),
        Sink.catchCause(Sink.collect(), function()
          return Effect.succeed("caught")
        end)
      )
    end,
  },
}

describe("Sink (§106)", function()
  for _, case in ipairs(sinkCases) do
    local name, make = case[1], case[2]
    it(name, function()
      local ctx = H.case()
      ---@diagnostic disable-next-line: redundant-parameter
      local lines = ctx.run(ends(ctx, make(ctx)))
      assert.are.same(expected[name], lines)
    end)
  end

  it("isSink tells sinks apart", function()
    assert.is_true(Sink.isSink(Sink.drain))
    assert.is_true(Sink.isSink(Sink.take(1)))
    assert.is_false(Sink.isSink({ transform = function() end }))
    assert.is_false(Sink.isSink(Stream.empty))
  end)

  it("fromTransform's failure fails the sink at once", function()
    local sink = Sink.fromTransform(function()
      return Effect.fail("t")
    end)
    local exit = H.exit(Stream.run(Stream.make(1), sink))
    assert.are.equal('Failure[Fail("t")]', H.exitStr(exit))
  end)

  it("never needs an interrupt", function()
    local ctx = H.case()
    local lines = ctx.run(Stream.run(Stream.make(1), Sink.never), { adjust = 100 })
    assert.are.same({
      "t=100 still running; interrupting",
      "t=100 end Failure[Interrupt]",
      "t=100 exit after interrupt Failure[Interrupt]",
    }, lines)
  end)

  it("a method equals its function", function()
    local sink = Sink.take(1)
    assert.are.equal(Sink.map, sink.map)
    assert.are.equal(Sink.catchAll, sink.catchAll)
    assert.are.equal(Sink.flatMap, sink.flatMap)
  end)

  it("checks its arguments", function()
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Sink.map(nil, function() end)
    end, "Sink.map: expected a sink, got nil")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Sink.forEach(1)
    end, "Sink.forEach: expected a function, got 1")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Sink.fromEffect("x")
    end, "Sink.fromEffect: expected an effect, got x")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Sink.failCause("x")
    end, "Sink.failCause: expected a Cause, got x")
  end)

  it("sum of a non-number is a defect", function()
    local exit = H.exit(Stream.run(Stream.make(1, "x"), Sink.sum))
    assert.are.equal("Die", H.causeOf(exit).reasons[1]._tag)
  end)
end)

describe("Stream.run (§100.3)", function()
  for _, case in ipairs(runCases) do
    local name, make = case[1], case[2]
    it(name, function()
      local ctx = H.case()
      local lines = ctx.run(make(ctx))
      assert.are.same(expected[name], lines)
    end)
  end

  it("a stream failure reaches the sink as Die(Done(cause))", function()
    local seen
    local sink = Sink.fromTransform(function(upstream)
      return Effect.flatMap(Effect.exit(upstream), function(e)
        seen = e
        return Effect.failCause(e.cause)
      end)
    end)
    local exit = H.exit(Stream.run(Stream.fail("boom"), sink))
    assert.are.equal("Failure[Die(Done(...))]", H.exitStr(seen))
    assert.is_true(Cause.isCause(seen.cause.reasons[1].defect.value))
    assert.are.equal('Failure[Fail("boom")]', H.exitStr(exit))
  end)
end)

expected = {
  ["drain"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value nil leftover nil",
    "t=0 end Success(nil)",
  },
  ["forEach"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 each 1",
    "t=0 each 2",
    "t=0 src pull#2",
    "t=0 each 3",
    "t=0 each 4",
    "t=0 each 5",
    "t=0 src pull#3",
    "t=0 value nil leftover nil",
    "t=0 end Success(nil)",
  },
  ["forEach fails at 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 each 1",
    "t=0 each 2",
    "t=0 src pull#2",
    't=0 failed Failure[Fail("f3")]',
    "t=0 end Success(nil)",
  },
  ["forEachWhile < 2"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 each 1",
    "t=0 each 2",
    "t=0 value nil leftover nil",
    "t=0 end Success(nil)",
  },
  ["forEachWhile < 4"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 each 1",
    "t=0 each 2",
    "t=0 src pull#2",
    "t=0 each 3",
    "t=0 each 4",
    "t=0 value nil leftover nil",
    "t=0 end Success(nil)",
  },
  ["fold sum while < 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 value 3 leftover nil",
    "t=0 end Success(nil)",
  },
  ["fold sum while < 100"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value 15 leftover nil",
    "t=0 end Success(nil)",
  },
  ["fold contFn false on initial"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value 15 leftover nil",
    "t=0 end Success(nil)",
  },
  ["foldUntil 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value 6 leftover [4,5]",
    "t=0 end Success(nil)",
  },
  ["foldUntil 0"] = {
    "t=0 src start",
    "t=0 value 0 leftover nil",
    "t=0 end Success(nil)",
  },
  ["foldUntil 10"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value 15 leftover nil",
    "t=0 end Success(nil)",
  },
  ["reduce"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value 15 leftover nil",
    "t=0 end Success(nil)",
  },
  ["reduceEffect"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value 15 leftover nil",
    "t=0 end Success(nil)",
  },
  ["reduceWhile < 4"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value 6 leftover [4,5]",
    "t=0 end Success(nil)",
  },
  ["reduceWhile false initially"] = {
    "t=0 src start",
    "t=0 value 10 leftover nil",
    "t=0 end Success(nil)",
  },
  ["reduceWhileEffect < 4"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value 6 leftover [4,5]",
    "t=0 end Success(nil)",
  },
  ["sum"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value 15 leftover nil",
    "t=0 end Success(nil)",
  },
  ["count"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value 5 leftover nil",
    "t=0 end Success(nil)",
  },
  ["collect"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value [1,2,3,4,5] leftover nil",
    "t=0 end Success(nil)",
  },
  ["head"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 value some(1) leftover [2]",
    "t=0 end Success(nil)",
  },
  ["last"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value some(5) leftover nil",
    "t=0 end Success(nil)",
  },
  ["find 2"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 value some(2) leftover nil",
    "t=0 end Success(nil)",
  },
  ["find 4"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value some(4) leftover [5]",
    "t=0 end Success(nil)",
  },
  ["find 9"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value none leftover nil",
    "t=0 end Success(nil)",
  },
  ["take 0"] = {
    "t=0 src start",
    "t=0 value [] leftover nil",
    "t=0 end Success(nil)",
  },
  ["take 1"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 value [1] leftover [2]",
    "t=0 end Success(nil)",
  },
  ["take 2"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 value [1,2] leftover nil",
    "t=0 end Success(nil)",
  },
  ["take 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value [1,2,3] leftover [4,5]",
    "t=0 end Success(nil)",
  },
  ["take 9"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value [1,2,3,4,5] leftover nil",
    "t=0 end Success(nil)",
  },
  ["takeWhile < 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value [1,2] leftover [4,5]",
    "t=0 end Success(nil)",
  },
  ["takeWhile < 4"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value [1,2,3] leftover [5]",
    "t=0 end Success(nil)",
  },
  ["takeWhile < 9"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value [1,2,3,4,5] leftover nil",
    "t=0 end Success(nil)",
  },
  ["takeUntil == 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value [1,2,3] leftover [4,5]",
    "t=0 end Success(nil)",
  },
  ["takeUntil == 2"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 value [1,2] leftover nil",
    "t=0 end Success(nil)",
  },
  ["every < 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value false leftover [4,5]",
    "t=0 end Success(nil)",
  },
  ["every < 9"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value true leftover nil",
    "t=0 end Success(nil)",
  },
  ["some == 4"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value true leftover [5]",
    "t=0 end Success(nil)",
  },
  ["some == 9"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value false leftover nil",
    "t=0 end Success(nil)",
  },
  ["succeed"] = {
    "t=0 src start",
    "t=0 value 7 leftover [8,9]",
    "t=0 end Success(nil)",
  },
  ["sync"] = {
    "t=0 src start",
    "t=0 value 7 leftover nil",
    "t=0 end Success(nil)",
  },
  ["fromEffect"] = {
    "t=0 src start",
    "t=0 value 7 leftover nil",
    "t=0 end Success(nil)",
  },
  ["fail"] = {
    "t=0 src start",
    't=0 failed Failure[Fail("e")]',
    "t=0 end Success(nil)",
  },
  ["die"] = {
    "t=0 src start",
    't=0 failed Failure[Die("d")]',
    "t=0 end Success(nil)",
  },
  ["map"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value 3 leftover [4,5]",
    "t=0 end Success(nil)",
  },
  ["as"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 value "x" leftover [4,5]',
    "t=0 end Success(nil)",
  },
  ["mapEffect"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value 3 leftover [4,5]",
    "t=0 end Success(nil)",
  },
  ["mapEffect fails"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 failed Failure[Fail("me")]',
    "t=0 end Success(nil)",
  },
  ["mapError"] = {
    "t=0 src start",
    't=0 failed Failure[Fail("e!")]',
    "t=0 end Success(nil)",
  },
  ["mapInput"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value [10,20,30] leftover [40,50]",
    "t=0 end Success(nil)",
  },
  ["mapInputEffect"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value [10,20,30] leftover [40,50]",
    "t=0 end Success(nil)",
  },
  ["mapInputEffect fails"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 failed Failure[Fail("mi")]',
    "t=0 end Success(nil)",
  },
  ["ignoreLeftover"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value [1,2,3] leftover nil",
    "t=0 end Success(nil)",
  },
  ["flatMap take2 then collect"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value [[1],[2,3,4,5]] leftover nil",
    "t=0 end Success(nil)",
  },
  ["flatMap take3 then take2"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value [[1,2,3],[4,5]] leftover nil",
    "t=0 end Success(nil)",
  },
  ["flatMap take3 then take1"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value [[1,2,3],[4]] leftover [5]",
    "t=0 end Success(nil)",
  },
  ["flatMap collect then collect"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value [[1,2,3,4,5],[]] leftover nil",
    "t=0 end Success(nil)",
  },
  ["orElse"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    't=0 value ["o",[]] leftover nil',
    "t=0 end Success(nil)",
  },
  ["catch"] = {
    "t=0 src start",
    "t=0 src pull#1",
    't=0 value "caught c" leftover nil',
    "t=0 end Success(nil)",
  },
  ["catchCause"] = {
    "t=0 src start",
    't=0 value "caught Die" leftover nil',
    "t=0 end Success(nil)",
  },
  ["onExit take 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 onExit Success([1,2,3])",
    "t=0 value [1,2,3] leftover [4,5]",
    "t=0 end Success(nil)",
  },
  ["onExit fail"] = {
    "t=0 src start",
    't=0 onExit Failure[Fail("x")]',
    't=0 failed Failure[Fail("x")]',
    "t=0 end Success(nil)",
  },
  ["ensuring"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 ensuring",
    "t=0 value [1,2,3] leftover [4,5]",
    "t=0 end Success(nil)",
  },
  ["unwrap"] = {
    "t=0 src start",
    "t=0 unwrap runs",
    "t=0 src pull#1",
    "t=0 value [1] leftover [2]",
    "t=0 end Success(nil)",
  },
  ["suspend"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 value [1] leftover [2]",
    "t=0 end Success(nil)",
  },
  ["never take"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 value 1 leftover [2]",
    "t=0 end Success(nil)",
  },
  ["run: catch doesn't see a stream error"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 end Failure[Fail("boom")]',
  },
  ["run: orElse doesn't see a stream error"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 end Failure[Fail("boom")]',
  },
  ["run: mapError doesn't see a stream error"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 end Failure[Fail("boom")]',
  },
  ["run: catchCause doesn't see a stream error"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 end Failure[Fail("boom")]',
  },
  ["run: onExit sees an interrupt for a stream error"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 onExit Failure[Interrupt]",
    't=0 end Failure[Fail("boom")]',
  },
  ["run: sink's own failure is caught"] = {
    "t=0 src start",
    "t=0 src pull#1",
    't=0 end Success("caught own")',
  },
  ["run: take(2) stops; stream's finalizer sees the value"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 sink exit Success([1,2])",
    "t=0 src exit Success([1,2])",
    "t=0 end Success([1,2])",
  },
  ["run: drain; stream ended first"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src exit Success(nil)",
    "t=0 sink exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["run: stream dies"] = {
    't=0 end Failure[Die("dd")]',
  },
}
