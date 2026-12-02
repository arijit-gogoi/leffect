-- Stream: the model and running a stream (specifications/99-stream.md §99.5
-- to §99.7, §100). Ground truth: ctl-hooks.mjs and m12-model.mjs under
-- effect@4.1.5; their logs are the `expected` table at the end, in the
-- format of spec/stream_helpers.lua.

local leffect = require("leffect")
local Cause = leffect.Cause
local Context = leffect.Context
local Effect = leffect.Effect
local Exit = leffect.Exit
local Option = leffect.Option
local Scope = leffect.Scope
local Sink = leffect.Sink
local Stream = leffect.Stream
local H = require("spec.stream_helpers")

local expected

local function src3(ctx)
  return ctx.chunks({ { 1, 2, 3 } }, "src")
end

local function src(ctx)
  return ctx.chunks({ { 1, 2 }, { 3, 4, 5 } }, "src")
end

local function failing(ctx)
  return ctx.timed({ { 0, { 1, 2 } }, { 0, "fail", "boom" } }, "src")
end

-- src |> fin below |> take(2) |> fin above
local function withFins(ctx)
  return ctx.fin(ctx.fin(src3(ctx), "below"):take(2), "above")
end

local function below3(ctx, stream)
  return ctx.fin(stream, "below"):take(3)
end

local function hundred()
  return 100
end

local function add(a, b)
  return a + b
end

local function acq(ctx, n)
  return Effect.acquireRelease(Effect.as(ctx.log("acquire " .. n), n), function(_, e)
    return ctx.log("release " .. n .. " " .. H.exitStr(e))
  end)
end

-- name -> function(ctx) returning the effect to run, and the run's options.
local cases = {
  -- ctl-hooks.mjs: the exits finalizers see (§100.2)
  {
    "1a runCollect: src [1,2,3] |> fin below |> take(2) |> fin above",
    function(ctx)
      return ctx.returned(Stream.runCollect(withFins(ctx)), "runCollect")
    end,
  },
  {
    "1b runHead",
    function(ctx)
      return ctx.returned(Stream.runHead(withFins(ctx)), "runHead")
    end,
  },
  {
    "1c run(Sink.take(2))",
    function(ctx)
      return ctx.returned(Stream.run(withFins(ctx), Sink.take(2)), "run")
    end,
  },
  {
    "1d runForEach",
    function(ctx)
      return Stream.runForEach(withFins(ctx), function(x)
        return ctx.log("got " .. x)
      end)
    end,
  },
  {
    "1e runCollect, natural end, no take",
    function(ctx)
      return ctx.returned(Stream.runCollect(ctx.fin(src3(ctx), "only")), "runCollect")
    end,
  },
  {
    "2a source fails after [1,2]",
    function(ctx)
      local stream = ctx.fin(
        ctx.fin(failing(ctx), "below"):map(function(x)
          return x * 10
        end),
        "above"
      )
      return Stream.runCollect(stream)
    end,
  },
  {
    "2b runForEach callback fails at 2 (downstream failure)",
    function(ctx)
      return Stream.runForEach(ctx.fin(src3(ctx), "src"), function(x)
        if x == 2 then
          return Effect.fail("cb")
        end
        return ctx.log("got " .. x)
      end)
    end,
  },
  {
    "2c interrupt at t=500 while waiting for the element at t=1000",
    function(ctx)
      local stream = ctx.fin(ctx.timed({ { 0, { 1 } }, { 1000, { 2 } } }, "src"), "src")
      stream = stream:onError(function(c)
        return ctx.log("onError " .. H.exitStr(Exit.failCause(c)))
      end)
      return Stream.runForEach(stream, function(x)
        return ctx.log("got " .. x)
      end),
        { adjust = 500 }
    end,
  },
  {
    "2d defect from Stream.map throw",
    function(ctx)
      local stream = src3(ctx):map(function(x)
        if x == 2 then
          error("bad")
        end
        return x
      end)
      return Stream.runCollect(ctx.fin(stream, "above"))
    end,
  },
  {
    "3a ensuring A inside B, natural end",
    function(ctx)
      local stream = src3(ctx):ensuring(ctx.log("A")):ensuring(ctx.log("B"))
      return ctx.returned(Stream.runCollect(stream), "runCollect")
    end,
  },
  {
    "3b ensuring A inside B, take(2) between",
    function(ctx)
      local stream = src3(ctx):ensuring(ctx.log("A")):take(2):ensuring(ctx.log("B"))
      return ctx.returned(Stream.runCollect(stream), "runCollect")
    end,
  },
  {
    "4a unwrap(acquireRelease as make(1,2)) |> runCollect",
    function(ctx)
      local stream = Stream.unwrap(Effect.map(acq(ctx, 1), function(n)
        return Stream.make(n, n + 1)
      end))
      return ctx.returned(Stream.runCollect(stream), "runCollect")
    end,
  },
  {
    "4b scoped(fromEffect(acquireRelease)) |> runCollect",
    function(ctx)
      local stream = Stream.scoped(Stream.fromEffect(acq(ctx, 1)))
      return ctx.returned(Stream.runCollect(stream), "runCollect")
    end,
  },
  {
    "4c fromEffect(acquireRelease) |> runCollect inside Effect.scoped",
    function(ctx)
      local run = ctx.returned(Stream.runCollect(Stream.fromEffect(acq(ctx, 1))), "runCollect")
      return ctx.returned(Effect.scoped(run), "Effect.scoped")
    end,
  },
  {
    "4e unwrap is lazy: built at first pull",
    function(ctx)
      return ctx.returned(
        Effect.gen(function(run)
          local s = Stream.unwrap(Effect.as(ctx.log("unwrap effect runs"), Stream.make(1)))
          run(ctx.log("stream built"))
          return run(Stream.runCollect(s))
        end),
        "gen"
      )
    end,
  },
  {
    "5a transformPullBracket: finalizers on scope and forkedScope",
    function(ctx)
      local stream = Stream.transformPullBracket(src3(ctx), function(pull, scope, forked)
        return Effect.gen(function(run)
          run(Scope.addFinalizerExit(scope, function(e)
            return ctx.log("scope fin " .. H.exitStr(e))
          end))
          run(Scope.addFinalizerExit(forked, function(e)
            return ctx.log("forkedScope fin " .. H.exitStr(e))
          end))
          return pull
        end)
      end)
      return ctx.returned(Stream.runCollect(stream), "runCollect")
    end,
  },
  {
    "5b transformPull: finalizer on scope",
    function(ctx)
      local stream = Stream.transformPull(src3(ctx), function(pull, scope)
        return Effect.as(
          Scope.addFinalizerExit(scope, function(e)
            return ctx.log("scope fin " .. H.exitStr(e))
          end),
          pull
        )
      end)
      return ctx.returned(Stream.runCollect(stream), "runCollect")
    end,
  },
  {
    "5c transformPull: f fails at setup",
    function(ctx)
      return Stream.runCollect(Stream.transformPull(ctx.fin(src3(ctx), "src"), function()
        return Effect.fail("setup")
      end))
    end,
  },
  {
    "7a toPull: pull until Done, then close scope",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local pull = run(Stream.toPull(ctx.fin(ctx.chunks({ { 1, 2 }, { 3 } }, "src"), "src")))
        for i = 1, 4 do
          local ex = run(Effect.exit(pull))
          run(ctx.log("pull " .. i .. " -> " .. H.exitStr(ex)))
        end
        run(ctx.log("closing scope"))
      end))
    end,
  },
  {
    "7b toPull: stop early, finalizer at scope close",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local pull = run(Stream.toPull(ctx.fin(ctx.chunks({ { 1, 2 }, { 3 } }, "src"), "src")))
        local ex = run(Effect.exit(pull))
        run(ctx.log("pull 1 -> " .. H.exitStr(ex)))
        run(ctx.log("closing scope"))
      end))
    end,
  },

  -- m12-model.mjs: each runner stopped early by take(3)
  {
    "runCollect stopped early",
    function(ctx)
      return ctx.returned(Stream.runCollect(below3(ctx, src(ctx))), "runCollect")
    end,
  },
  {
    "runCount stopped early",
    function(ctx)
      return ctx.returned(Stream.runCount(below3(ctx, src(ctx))), "runCount")
    end,
  },
  {
    "runSum stopped early",
    function(ctx)
      return ctx.returned(Stream.runSum(below3(ctx, src(ctx))), "runSum")
    end,
  },
  {
    "runFold stopped early",
    function(ctx)
      return ctx.returned(Stream.runFold(below3(ctx, src(ctx)), hundred, add), "runFold")
    end,
  },
  {
    "runFoldEffect stopped early",
    function(ctx)
      local stream = below3(ctx, src(ctx))
      return ctx.returned(
        Stream.runFoldEffect(stream, hundred, function(s, a)
          return Effect.succeed(s + a)
        end),
        "runFoldEffect"
      )
    end,
  },
  {
    "runLast stopped early",
    function(ctx)
      return ctx.returned(Stream.runLast(below3(ctx, src(ctx))), "runLast")
    end,
  },
  {
    "runDrain stopped early",
    function(ctx)
      return ctx.returned(Stream.runDrain(below3(ctx, src(ctx))), "runDrain")
    end,
  },
  {
    "runForEachArray stopped early",
    function(ctx)
      local stream = below3(ctx, src(ctx))
      return ctx.returned(
        Stream.runForEachArray(stream, function(c)
          return ctx.log("chunk " .. H.show(c))
        end),
        "runForEachArray"
      )
    end,
  },
  {
    "mkString stopped early",
    function(ctx)
      local stream = below3(ctx, ctx.chunks({ { "a", "b" }, { "c", "d" } }, "src"))
      return ctx.returned(Stream.mkString(stream), "mkString")
    end,
  },
  {
    "run(collect) stopped early",
    function(ctx)
      return ctx.returned(Stream.run(below3(ctx, src(ctx)), Sink.collect()), "run")
    end,
  },
  {
    "runForEachWhile stops at 3",
    function(ctx)
      local stream = ctx.fin(src(ctx), "src")
      return ctx.returned(
        Stream.runForEachWhile(stream, function(a)
          return Effect.as(ctx.log("saw " .. a), a < 3)
        end),
        "runForEachWhile"
      )
    end,
  },
  {
    "runForEachWhile never stops",
    function(ctx)
      local stream = ctx.fin(src(ctx), "src")
      return ctx.returned(
        Stream.runForEachWhile(stream, function()
          return Effect.succeed(true)
        end),
        "runForEachWhile"
      )
    end,
  },
  {
    "runFoldEffect f fails at 3",
    function(ctx)
      local stream = ctx.fin(src(ctx), "src")
      return ctx.returned(
        Stream.runFoldEffect(stream, function()
          return 0
        end, function(s, a)
          if a == 3 then
            return Effect.fail("f3")
          end
          return Effect.succeed(s + a)
        end),
        "runFoldEffect"
      )
    end,
  },
  {
    "runForEach f fails at 3",
    function(ctx)
      return Stream.runForEach(ctx.fin(src(ctx), "src"), function(a)
        if a == 3 then
          return Effect.fail("f3")
        end
        return ctx.log("each " .. a)
      end)
    end,
  },
  {
    "mkString mixed",
    function(ctx)
      return ctx.returned(Stream.mkString(Stream.make("a", 1, "b")), "mkString")
    end,
  },
  {
    "runHead pulls one chunk",
    function(ctx)
      return ctx.returned(Stream.runHead(ctx.fin(src(ctx), "src")), "runHead")
    end,
  },
  {
    "runLast to the end",
    function(ctx)
      return ctx.returned(Stream.runLast(ctx.fin(src(ctx), "src")), "runLast")
    end,
  },
  {
    "toPull build fails: the first pull fails",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local stream = Stream.transformPull(Stream.make(1), function()
          return Effect.fail("build")
        end)
        local pull = run(Stream.toPull(stream))
        run(ctx.log("toPull succeeded"))
        local ex = run(Effect.exit(pull))
        run(ctx.log("pull -> " .. H.exitStr(ex)))
      end))
    end,
  },
  {
    "finalizers in reverse order",
    function(ctx)
      local stream = Stream.transformPull(Stream.make(1), function(pull, scope)
        return Effect.gen(function(run)
          run(Scope.addFinalizer(scope, ctx.log("first added")))
          run(Scope.addFinalizer(scope, ctx.log("second added")))
          return pull
        end)
      end)
      return ctx.returned(Stream.runCollect(stream), "runCollect")
    end,
  },
}

-- Each runner on an empty and on a failing stream.
local runners = {
  runCollect = Stream.runCollect,
  runCount = Stream.runCount,
  runSum = Stream.runSum,
  runFold = function(s)
    return Stream.runFold(s, hundred, add)
  end,
  runHead = Stream.runHead,
  runLast = Stream.runLast,
  runDrain = Stream.runDrain,
  mkString = Stream.mkString,
}
for _, name in ipairs({
  "runCollect",
  "runCount",
  "runSum",
  "runFold",
  "runHead",
  "runLast",
  "runDrain",
  "mkString",
}) do
  local run = runners[name]
  cases[#cases + 1] = {
    name .. " empty",
    function(ctx)
      return ctx.returned(run(Stream.empty), name)
    end,
  }
  cases[#cases + 1] = {
    name .. " failing",
    function(ctx)
      return ctx.returned(run(ctx.fin(failing(ctx), "src")), name)
    end,
  }
end

describe("Stream: the model and runners (§99, §100)", function()
  for _, case in ipairs(cases) do
    local name, make = case[1], case[2]
    it(name, function()
      local ctx = H.case()
      local effect, opts = make(ctx)
      local lines = ctx.run(effect, opts)
      assert.are.same(expected[name], lines)
    end)
  end

  it("isStream tells streams apart", function()
    assert.is_true(Stream.isStream(Stream.empty))
    assert.is_true(Stream.isStream(Stream.make(1):map(tostring)))
    assert.is_false(Stream.isStream({ channel = {} }))
    assert.is_false(Stream.isStream(Sink.drain))
  end)

  it("each method equals its function", function()
    local s = Stream.make(1)
    for _, name in ipairs({ "map", "take", "runCollect", "run", "toPull", "onExit", "ensuring" }) do
      assert.are.equal(Stream[name], s[name], name)
    end
  end)

  it("an operator returns a new stream", function()
    local s = Stream.make(1, 2)
    local t = s:map(tostring)
    assert.are_not.equal(s, t)
    assert.are.equal("[1,2]", H.collect(s))
    assert.are.equal('["1","2"]', H.collect(t))
  end)

  it("checks arguments at the caller", function()
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Stream.map(1, tostring)
    end, "Stream.map: expected a stream, got 1")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Stream.make(1):map(nil)
    end, "Stream.map: expected a function, got nil")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Stream.fromEffect(1)
    end, "Stream.fromEffect: expected an effect, got 1")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Stream.range("a", 2)
    end, "Stream.range: expected a number, got a")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Stream.run(Stream.empty, 1)
    end, "Stream.run: expected a sink, got 1")
    local ok, err = pcall(Stream.map, 1, tostring)
    assert.is_false(ok)
    assert.are.equal("string", type(err))
  end)

  it("nil elements survive make, map and runCollect", function()
    local list = Effect.runSync(Stream.make(1, nil, 3)
      :map(function(a)
        return a
      end)
      :runCollect())
    assert.are.equal(3, list.n)
    assert.are.equal(1, list[1])
    assert.is_nil(list[2])
    assert.are.equal(3, list[3])
    assert.are.equal("[nil]", H.chunks(Stream.make(nil)):match("^%S+"))
  end)

  it("a list without n is read with #", function()
    local list = { 1, 2, 3 }
    assert.are.equal("[1,2,3]", H.collect(Stream.fromIterable(list)))
    assert.is_nil(list.n)
  end)

  it("a stream runs again from scratch", function()
    local counting = Stream.suspend(function()
      local i = 0
      return Stream.map(Stream.make(1, 2), function(a)
        local r = a + i * 10
        i = i + 1
        return r
      end)
    end)
    assert.are.equal("[1,12]", H.collect(counting))
    assert.are.equal("[1,12]", H.collect(counting))
  end)

  it("map's index counts elements across chunks, from 1, on each run", function()
    local indexed = Stream.map(Stream.fromArrays({ 1, 2 }, { 3 }), function(a, i)
      return a .. "@" .. i
    end)
    assert.are.equal('["1@1","2@2","3@3"]', H.collect(indexed))
    assert.are.equal('["1@1","2@2","3@3"]', H.collect(indexed))
  end)

  it("mapping a chunk twice leaves the source's chunk as it was", function()
    local s = Stream.make(1, 2, 3):map(function(a)
      return a * 2
    end)
    assert.are.equal("[2,4,6]", H.collect(s))
    assert.are.equal("[2,4,6]", H.collect(s))
  end)

  it("runHead pulls one chunk", function()
    local pulls = 0
    local s = Stream.fromPull(Effect.succeed(Effect.sync(function()
      pulls = pulls + 1
      return H.list(pulls, pulls)
    end)))
    assert.are.equal("some(1)", H.show(Effect.runSync(Stream.runHead(s))))
    assert.are.equal(1, pulls)
  end)

  it("runSum of a non-number is a defect", function()
    local exit = H.exit(Stream.runSum(Stream.make(1, "x")))
    assert.are.equal("Die", H.causeOf(exit).reasons[1]._tag)
  end)

  it("mkString of a table is a defect", function()
    local exit = H.exit(Stream.mkString(Stream.make("a", {})))
    assert.are.equal("Die", H.causeOf(exit).reasons[1]._tag)
  end)

  it("a run closes its scope with nil at a natural end", function()
    local seen
    local stream = Stream.transformPull(Stream.make(1), function(pull, scope)
      return Effect.as(
        Scope.addFinalizerExit(scope, function(e)
          seen = e
        end),
        pull
      )
    end)
    assert.are.equal("Success(nil)", H.exitStr(H.exit(Stream.runDrain(stream))))
    assert.are.equal("Success(nil)", H.exitStr(seen))
  end)

  it("a long stream doesn't overflow either stack", function()
    local s = Stream.iterate(1, function(a)
      return a + 1
    end):take(100000)
    assert.are.equal(100000, Effect.runSync(Stream.runCount(s)))
    local chunks = Stream.range(1, 200000, 1)
    assert.are.equal(200000, Effect.runSync(Stream.runCount(chunks)))
  end)

  it("toPull reads the context it saw", function()
    local Svc = Context.Service("Svc")
    local ctx = H.case()
    local lines = ctx.run(Effect.scoped(Effect.gen(function(run)
      local toPull = Stream.toPull(Stream.fromEffect(Effect.service(Svc)))
      local pull = run(Effect.provideService(toPull, Svc, "outer"))
      local ex = run(Effect.exit(Effect.provideService(pull, Svc, "inner")))
      run(ctx.log("pull -> " .. H.exitStr(ex)))
    end)))
    assert.are.same(expected["toPull reads the context it saw"], lines)
  end)

  it("toPull needs a Scope: its pull dies without one", function()
    local exit = H.exit(Effect.flatMap(Stream.toPull(Stream.make(1)), function(pull)
      return pull
    end))
    assert.are.equal("Die", H.causeOf(exit).reasons[1]._tag)
  end)

  it("toPull lets one fiber in at a time", function()
    local ctx = H.case()
    -- A pull that reads a counter, waits, then moves it on.
    local n = 0
    local stream = Stream.fromPull(Effect.succeed(Effect.gen(function(run)
      local mine = n + 1
      run(Effect.sleep(100))
      n = mine
      return H.list(mine)
    end)))
    local lines = ctx.run(Effect.scoped(Effect.gen(function(run)
      local pull = run(Stream.toPull(stream))
      local a = run(Effect.fork(pull))
      local b = run(Effect.fork(pull))
      local ea, eb = run(a:await()), run(b:await())
      run(ctx.log("a " .. H.exitStr(ea) .. " b " .. H.exitStr(eb)))
    end)))
    assert.are.same({ "t=200 a Success([1]) b Success([2])", "t=200 end Success(nil)" }, lines)
  end)

  it("Option results are Options", function()
    local head = Effect.runSync(Stream.runHead(Stream.make(7)))
    assert.is_true(Option.isOption(head))
    assert.are.equal(Option.none(), Effect.runSync(Stream.runLast(Stream.empty)))
  end)

  it("the end value of a pull reaches the runner", function()
    local s = Stream.fromPull(Effect.succeed(Cause.done(42)))
    assert.are.equal(42, Effect.runSync(Stream.runDrain(s)))
  end)
end)

expected = {
  ["1a runCollect: src [1,2,3] |> fin below |> take(2) |> fin above"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 above exit Success(nil)",
    "t=0 below exit Success([1,2])",
    "t=0 runCollect returned [1,2]",
    "t=0 end Success([1,2])",
  },
  ["1b runHead"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 below exit Success(some([1,2]))",
    "t=0 above exit Success(some([1,2]))",
    "t=0 runHead returned some(1)",
    "t=0 end Success(some(1))",
  },
  ["1c run(Sink.take(2))"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 below exit Success([1,2])",
    "t=0 above exit Success([1,2])",
    "t=0 run returned [1,2]",
    "t=0 end Success([1,2])",
  },
  ["1d runForEach"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 got 1",
    "t=0 got 2",
    "t=0 above exit Success(nil)",
    "t=0 below exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["1e runCollect, natural end, no take"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 only exit Success(nil)",
    "t=0 runCollect returned [1,2,3]",
    "t=0 end Success([1,2,3])",
  },
  ["2a source fails after [1,2]"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 below exit Failure[Fail("boom")]',
    't=0 above exit Failure[Fail("boom")]',
    't=0 end Failure[Fail("boom")]',
  },
  ["2b runForEach callback fails at 2 (downstream failure)"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 got 1",
    't=0 src exit Failure[Fail("cb")]',
    't=0 end Failure[Fail("cb")]',
  },
  ["2c interrupt at t=500 while waiting for the element at t=1000"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 got 1",
    "t=0 src pull#2",
    "t=500 still running; interrupting",
    "t=500 src exit Failure[Interrupt]",
    "t=500 onError Failure[Interrupt]",
    "t=500 end Failure[Interrupt]",
    "t=500 exit after interrupt Failure[Interrupt]",
  },
  ["2d defect from Stream.map throw"] = {
    "t=0 src start",
    "t=0 src pull#1",
    't=0 above exit Failure[Die("bad")]',
    't=0 end Failure[Die("bad")]',
  },
  ["3a ensuring A inside B, natural end"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 A",
    "t=0 B",
    "t=0 runCollect returned [1,2,3]",
    "t=0 end Success([1,2,3])",
  },
  ["3b ensuring A inside B, take(2) between"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 B",
    "t=0 A",
    "t=0 runCollect returned [1,2]",
    "t=0 end Success([1,2])",
  },
  ["4a unwrap(acquireRelease as make(1,2)) |> runCollect"] = {
    "t=0 acquire 1",
    "t=0 release 1 Success([1,2])",
    "t=0 runCollect returned [1,2]",
    "t=0 end Success([1,2])",
  },
  ["4b scoped(fromEffect(acquireRelease)) |> runCollect"] = {
    "t=0 acquire 1",
    "t=0 release 1 Success(nil)",
    "t=0 runCollect returned [1]",
    "t=0 end Success([1])",
  },
  ["4c fromEffect(acquireRelease) |> runCollect inside Effect.scoped"] = {
    "t=0 acquire 1",
    "t=0 runCollect returned [1]",
    "t=0 release 1 Success([1])",
    "t=0 Effect.scoped returned [1]",
    "t=0 end Success([1])",
  },
  ["4e unwrap is lazy: built at first pull"] = {
    "t=0 stream built",
    "t=0 unwrap effect runs",
    "t=0 gen returned [1]",
    "t=0 end Success([1])",
  },
  ["5a transformPullBracket: finalizers on scope and forkedScope"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 forkedScope fin Success(nil)",
    "t=0 scope fin Success([1,2,3])",
    "t=0 runCollect returned [1,2,3]",
    "t=0 end Success([1,2,3])",
  },
  ["5b transformPull: finalizer on scope"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 scope fin Success([1,2,3])",
    "t=0 runCollect returned [1,2,3]",
    "t=0 end Success([1,2,3])",
  },
  ["5c transformPull: f fails at setup"] = {
    "t=0 src start",
    't=0 src exit Failure[Fail("setup")]',
    't=0 end Failure[Fail("setup")]',
  },
  ["7a toPull: pull until Done, then close scope"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 pull 1 -> Success([1,2])",
    "t=0 src pull#2",
    "t=0 pull 2 -> Success([3])",
    "t=0 src pull#3",
    "t=0 src exit Success(nil)",
    "t=0 pull 3 -> Failure[Fail(Done(nil))]",
    "t=0 src pull#3",
    "t=0 pull 4 -> Failure[Fail(Done(nil))]",
    "t=0 closing scope",
    "t=0 end Success(nil)",
  },
  ["7b toPull: stop early, finalizer at scope close"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 pull 1 -> Success([1,2])",
    "t=0 closing scope",
    "t=0 src exit Success(nil)",
    "t=0 end Success(nil)",
  },
  ["runCollect stopped early"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 below exit Success([1,2,3])",
    "t=0 runCollect returned [1,2,3]",
    "t=0 end Success([1,2,3])",
  },
  ["runCount stopped early"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 below exit Success(3)",
    "t=0 runCount returned 3",
    "t=0 end Success(3)",
  },
  ["runSum stopped early"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 below exit Success(6)",
    "t=0 runSum returned 6",
    "t=0 end Success(6)",
  },
  ["runFold stopped early"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 below exit Success(106)",
    "t=0 runFold returned 106",
    "t=0 end Success(106)",
  },
  ["runFoldEffect stopped early"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 below exit Success(106)",
    "t=0 runFoldEffect returned 106",
    "t=0 end Success(106)",
  },
  ["runLast stopped early"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 below exit Success(some([3]))",
    "t=0 runLast returned some(3)",
    "t=0 end Success(some(3))",
  },
  ["runDrain stopped early"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 below exit Success(nil)",
    "t=0 runDrain returned nil",
    "t=0 end Success(nil)",
  },
  ["runForEachArray stopped early"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 chunk [1,2]",
    "t=0 src pull#2",
    "t=0 chunk [3]",
    "t=0 below exit Success(nil)",
    "t=0 runForEachArray returned nil",
    "t=0 end Success(nil)",
  },
  ["mkString stopped early"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 below exit Success("abc")',
    't=0 mkString returned "abc"',
    't=0 end Success("abc")',
  },
  ["run(collect) stopped early"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 below exit Success([1,2,3])",
    "t=0 run returned [1,2,3]",
    "t=0 end Success([1,2,3])",
  },
  ["runForEachWhile stops at 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 saw 1",
    "t=0 saw 2",
    "t=0 src pull#2",
    "t=0 saw 3",
    "t=0 src exit Success(nil)",
    "t=0 runForEachWhile returned nil",
    "t=0 end Success(nil)",
  },
  ["runForEachWhile never stops"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 src exit Success(nil)",
    "t=0 runForEachWhile returned nil",
    "t=0 end Success(nil)",
  },
  ["runCollect empty"] = {
    "t=0 runCollect returned []",
    "t=0 end Success([])",
  },
  ["runCollect failing"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 src exit Failure[Fail("boom")]',
    't=0 end Failure[Fail("boom")]',
  },
  ["runCount empty"] = {
    "t=0 runCount returned 0",
    "t=0 end Success(0)",
  },
  ["runCount failing"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 src exit Failure[Fail("boom")]',
    't=0 end Failure[Fail("boom")]',
  },
  ["runSum empty"] = {
    "t=0 runSum returned 0",
    "t=0 end Success(0)",
  },
  ["runSum failing"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 src exit Failure[Fail("boom")]',
    't=0 end Failure[Fail("boom")]',
  },
  ["runFold empty"] = {
    "t=0 runFold returned 100",
    "t=0 end Success(100)",
  },
  ["runFold failing"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 src exit Failure[Fail("boom")]',
    't=0 end Failure[Fail("boom")]',
  },
  ["runHead empty"] = {
    "t=0 runHead returned none",
    "t=0 end Success(none)",
  },
  ["runHead failing"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src exit Success(some([1,2]))",
    "t=0 runHead returned some(1)",
    "t=0 end Success(some(1))",
  },
  ["runLast empty"] = {
    "t=0 runLast returned none",
    "t=0 end Success(none)",
  },
  ["runLast failing"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 src exit Failure[Fail("boom")]',
    't=0 end Failure[Fail("boom")]',
  },
  ["runDrain empty"] = {
    "t=0 runDrain returned nil",
    "t=0 end Success(nil)",
  },
  ["runDrain failing"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 src exit Failure[Fail("boom")]',
    't=0 end Failure[Fail("boom")]',
  },
  ["mkString empty"] = {
    't=0 mkString returned ""',
    't=0 end Success("")',
  },
  ["mkString failing"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 src exit Failure[Fail("boom")]',
    't=0 end Failure[Fail("boom")]',
  },
  ["runFoldEffect f fails at 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 src exit Failure[Fail("f3")]',
    't=0 end Failure[Fail("f3")]',
  },
  ["runForEach f fails at 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 each 1",
    "t=0 each 2",
    "t=0 src pull#2",
    't=0 src exit Failure[Fail("f3")]',
    't=0 end Failure[Fail("f3")]',
  },
  ["mkString mixed"] = {
    't=0 mkString returned "a1b"',
    't=0 end Success("a1b")',
  },
  ["runHead pulls one chunk"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src exit Success(some([1,2]))",
    "t=0 runHead returned some(1)",
    "t=0 end Success(some(1))",
  },
  ["runLast to the end"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 src exit Success(nil)",
    "t=0 runLast returned some(5)",
    "t=0 end Success(some(5))",
  },
  ["toPull reads the context it saw"] = {
    't=0 pull -> Success(["outer"])',
    "t=0 end Success(nil)",
  },
  ["toPull build fails: the first pull fails"] = {
    "t=0 toPull succeeded",
    't=0 pull -> Failure[Fail("build")]',
    "t=0 end Success(nil)",
  },
  ["finalizers in reverse order"] = {
    "t=0 second added",
    "t=0 first added",
    "t=0 runCollect returned [1]",
    "t=0 end Success([1])",
  },
}
