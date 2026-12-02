-- Sink extras (specifications/107-more-streams.md §107.8, group H). Ground
-- truth: m12-sinkmore.mjs under effect@4.1.5; its log is the `expected` table
-- at the end, in the format of spec/stream_helpers.lua. Durations are logged
-- in milliseconds.

local leffect = require("leffect")
local Context = leffect.Context
local Duration = leffect.Duration
local Effect = leffect.Effect
local Exit = leffect.Exit
local PubSub = leffect.PubSub
local Queue = leffect.Queue
local Result = leffect.Result
local Sink = leffect.Sink
local Stream = leffect.Stream
local H = require("spec.stream_helpers")

local expected

local function src(ctx)
  return ctx.chunks({ { 1, 2 }, { 3, 4, 5 } }, "src")
end

-- Chunks at 100 and 300 ms.
local function slow(ctx)
  return ctx.timed({ { 100, { 1, 2 } }, { 300, { 3, 4, 5 } } }, "src")
end

-- The ground truth concatenates Stream.fail; the log is the same.
local function failing(ctx)
  return ctx.timed({ { 0, { 1, 2 } }, { 0, "fail", "boom" } }, "src")
end

-- Runs the sink's transform directly on the stream's pull, to see the
-- leftover, as the ground truth does.
local function ends(ctx, sink, stream)
  stream = stream or src(ctx)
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

local function zero()
  return 0
end

local function ten()
  return 10
end

local function emptyList()
  return { n = 0 }
end

local function total(chunk)
  local s = 0
  for i = 1, chunk.n do
    s = s + chunk[i]
  end
  return s
end

local function lessThan(k)
  return function(s)
    return s < k
  end
end

local function addChunk(s, chunk)
  return s + total(chunk)
end

local function addChunkEffect(s, chunk)
  return Effect.succeed(s + total(chunk))
end

-- Fails with `e` on the chunk that starts with 3.
local function failAtThree(e, f)
  return function(s, chunk)
    if chunk[1] == 3 then
      return Effect.fail(e)
    end
    return f(s, chunk)
  end
end

local function folded(ctx)
  return function(s, chunk)
    return Effect.as(ctx.log("fold " .. H.show(chunk)), s + total(chunk))
  end
end

local function appendChunk(s, chunk)
  local k = s.n + 1
  s[k] = chunk
  s.n = k
  return s
end

local function testing(ctx, k)
  return function(a)
    return Effect.as(ctx.log("test " .. a), a == k)
  end
end

local function below(k)
  return function(a)
    if a < k then
      return Result.succeed(a * 10)
    end
    return Result.fail(a)
  end
end

local function chunkLog(ctx)
  return function(chunk)
    return ctx.log("chunk " .. H.show(chunk))
  end
end

local function reversed(chunk)
  local out = { n = chunk.n }
  for i = 1, chunk.n do
    out[i] = chunk[chunk.n - i + 1]
  end
  return out
end

local function times10(a)
  return a * 10
end

local function counter(ctx)
  local n = 0
  return Effect.suspend(function()
    n = n + 1
    return Effect.as(ctx.log("summary " .. n), n)
  end)
end

local function pair(a, b)
  return H.list(a, b)
end

local function ms(p)
  return { p[1], Duration.toMillis(p[2]) }
end

local function takeThree(s)
  return Stream.runCollect(Stream.take(s, 3))
end

local Svc = Context.Service("Svc")

-- name -> function(ctx) returning the sink, and the stream if it isn't src.
local sinkCases = {
  {
    "foldArray while < 3",
    function(ctx)
      return Sink.foldArray(zero, lessThan(3), folded(ctx))
    end,
  },
  {
    "foldArray while < 100",
    function(ctx)
      return Sink.foldArray(zero, lessThan(100), folded(ctx))
    end,
  },
  {
    "foldArray contFn false on initial",
    function(ctx)
      return Sink.foldArray(zero, lessThan(0), folded(ctx))
    end,
  },
  {
    "foldArray fails",
    function()
      return Sink.foldArray(zero, lessThan(100), failAtThree("fa", addChunkEffect))
    end,
  },
  {
    "foldArray on an empty stream",
    function(ctx)
      return Sink.foldArray(zero, lessThan(100), folded(ctx)), ctx.chunks({}, "src")
    end,
  },
  {
    "reduceArray",
    function()
      return Sink.reduceArray(emptyList, appendChunk)
    end,
  },
  {
    "reduceArray on an empty stream",
    function(ctx)
      return Sink.reduceArray(emptyList, appendChunk), ctx.chunks({}, "src")
    end,
  },
  {
    "reduceWhileArray < 3",
    function()
      return Sink.reduceWhileArray(zero, lessThan(3), addChunk)
    end,
  },
  {
    "reduceWhileArray < 4",
    function()
      return Sink.reduceWhileArray(zero, lessThan(4), addChunk)
    end,
  },
  {
    "reduceWhileArray < 100",
    function()
      return Sink.reduceWhileArray(zero, lessThan(100), addChunk)
    end,
  },
  {
    "reduceWhileArray false initially",
    function()
      return Sink.reduceWhileArray(ten, lessThan(4), addChunk)
    end,
  },
  {
    "reduceWhileArrayEffect < 4",
    function()
      return Sink.reduceWhileArrayEffect(zero, lessThan(4), addChunkEffect)
    end,
  },
  {
    "reduceWhileArrayEffect false initially",
    function()
      return Sink.reduceWhileArrayEffect(ten, lessThan(4), addChunkEffect)
    end,
  },
  {
    "reduceWhileArrayEffect fails",
    function()
      return Sink.reduceWhileArrayEffect(zero, lessThan(100), failAtThree("rw", addChunkEffect))
    end,
  },
  {
    "findEffect == 2",
    function(ctx)
      return Sink.findEffect(testing(ctx, 2))
    end,
  },
  {
    "findEffect == 4",
    function(ctx)
      return Sink.findEffect(testing(ctx, 4))
    end,
  },
  {
    "findEffect == 9",
    function(ctx)
      return Sink.findEffect(testing(ctx, 9))
    end,
  },
  {
    "findEffect fails at 3",
    function()
      return Sink.findEffect(function(a)
        if a == 3 then
          return Effect.fail("fe")
        end
        return Effect.succeed(false)
      end)
    end,
  },
  {
    "takeWhileFilter < 2",
    function()
      return Sink.takeWhileFilter(below(2))
    end,
  },
  {
    "takeWhileFilter < 3",
    function()
      return Sink.takeWhileFilter(below(3))
    end,
  },
  {
    "takeWhileFilter < 4",
    function()
      return Sink.takeWhileFilter(below(4))
    end,
  },
  {
    "takeWhileFilter < 9",
    function()
      return Sink.takeWhileFilter(below(9))
    end,
  },
  {
    "takeWhileFilterEffect < 3",
    function(ctx)
      local filter = below(3)
      return Sink.takeWhileFilterEffect(function(a)
        return Effect.as(ctx.log("test " .. a), filter(a))
      end)
    end,
  },
  {
    "takeWhileFilterEffect < 4",
    function()
      local filter = below(4)
      return Sink.takeWhileFilterEffect(function(a)
        return Effect.succeed(filter(a))
      end)
    end,
  },
  {
    "takeWhileFilterEffect < 9",
    function()
      local filter = below(9)
      return Sink.takeWhileFilterEffect(function(a)
        return Effect.succeed(filter(a))
      end)
    end,
  },
  {
    "takeWhileFilterEffect fails at 4",
    function()
      return Sink.takeWhileFilterEffect(function(a)
        if a == 4 then
          return Effect.fail("tf")
        end
        return Effect.succeed(Result.succeed(a * 10))
      end)
    end,
  },
  {
    "takeWhileEffect < 3",
    function(ctx)
      return Sink.takeWhileEffect(function(a)
        return Effect.as(ctx.log("test " .. a), a < 3)
      end)
    end,
  },
  {
    "takeWhileEffect < 4",
    function()
      return Sink.takeWhileEffect(function(a)
        return Effect.succeed(a < 4)
      end)
    end,
  },
  {
    "takeWhileEffect < 9",
    function()
      return Sink.takeWhileEffect(function(a)
        return Effect.succeed(a < 9)
      end)
    end,
  },
  {
    "takeWhileEffect fails at 4",
    function()
      return Sink.takeWhileEffect(function(a)
        if a == 4 then
          return Effect.fail("tw")
        end
        return Effect.succeed(true)
      end)
    end,
  },
  {
    "takeUntilEffect == 2",
    function()
      return Sink.takeUntilEffect(function(a)
        return Effect.succeed(a == 2)
      end)
    end,
  },
  {
    "takeUntilEffect == 3",
    function(ctx)
      return Sink.takeUntilEffect(testing(ctx, 3))
    end,
  },
  {
    "takeUntilEffect == 9",
    function()
      return Sink.takeUntilEffect(function(a)
        return Effect.succeed(a == 9)
      end)
    end,
  },
  {
    "takeUntilEffect fails at 2",
    function()
      return Sink.takeUntilEffect(function(a)
        if a == 2 then
          return Effect.fail("tu")
        end
        return Effect.succeed(false)
      end)
    end,
  },
  {
    "forEachArray",
    function(ctx)
      return Sink.forEachArray(chunkLog(ctx))
    end,
  },
  {
    "forEachArray fails",
    function(ctx)
      local each = chunkLog(ctx)
      return Sink.forEachArray(function(chunk)
        if chunk[1] == 3 then
          return Effect.fail("fa")
        end
        return each(chunk)
      end)
    end,
  },
  {
    "forEachWhileArray length < 3",
    function(ctx)
      local each = chunkLog(ctx)
      return Sink.forEachWhileArray(function(chunk)
        return Effect.as(each(chunk), chunk.n < 3)
      end)
    end,
  },
  {
    "forEachWhileArray always",
    function(ctx)
      local each = chunkLog(ctx)
      return Sink.forEachWhileArray(function(chunk)
        return Effect.as(each(chunk), true)
      end)
    end,
  },
  {
    "forEachWhileArray fails",
    function(ctx)
      local each = chunkLog(ctx)
      return Sink.forEachWhileArray(function(chunk)
        if chunk[1] == 3 then
          return Effect.fail("fw")
        end
        return Effect.as(each(chunk), true)
      end)
    end,
  },
  {
    "mapInputArray reverse",
    function()
      return Sink.mapInputArray(Sink.take(3), reversed)
    end,
  },
  {
    "mapInputArray collect",
    function()
      return Sink.mapInputArray(Sink.collect(), function(chunk)
        local out = { n = chunk.n }
        for i = 1, chunk.n do
          out[i] = chunk[i] * 10
        end
        return out
      end)
    end,
  },
  {
    "mapInputArrayEffect reverse",
    function()
      return Sink.mapInputArrayEffect(Sink.take(3), function(chunk)
        return Effect.succeed(reversed(chunk))
      end)
    end,
  },
  {
    "mapInputArrayEffect fails",
    function()
      return Sink.mapInputArrayEffect(Sink.take(3), function(chunk)
        if chunk[1] == 3 then
          return Effect.fail("mia")
        end
        return Effect.succeed(chunk)
      end)
    end,
  },
  {
    "mapEnd swap",
    function()
      return Sink.mapEnd(Sink.take(3), function(e)
        return { e[2], e[1] }
      end)
    end,
  },
  {
    "mapEnd drops the leftover",
    function()
      return Sink.mapEnd(Sink.take(3), function(e)
        return { e[1].n }
      end)
    end,
  },
  {
    "mapEffectEnd swap",
    function()
      return Sink.mapEffectEnd(Sink.take(3), function(e)
        return Effect.succeed({ e[2], e[1] })
      end)
    end,
  },
  {
    "mapEffectEnd fails",
    function()
      return Sink.mapEffectEnd(Sink.take(3), function()
        return Effect.fail("mee")
      end)
    end,
  },
  {
    "mapLeftover",
    function()
      return Sink.mapLeftover(Sink.take(3), times10)
    end,
  },
  {
    "mapLeftover without a leftover",
    function()
      return Sink.mapLeftover(Sink.take(2), times10)
    end,
  },
  {
    "summarized take 3",
    function(ctx)
      return Sink.summarized(Sink.take(3), counter(ctx), pair)
    end,
  },
  {
    "summarized drain",
    function(ctx)
      return Sink.summarized(Sink.drain, counter(ctx), function(a, b)
        return b - a
      end)
    end,
  },
  {
    "summarized sink fails",
    function(ctx)
      return Sink.summarized(Sink.fail("sf"), counter(ctx), pair)
    end,
  },
  {
    "summarized first summary fails",
    function()
      return Sink.summarized(Sink.take(3), Effect.fail("sum"), pair)
    end,
  },
  {
    "summarized second summary fails",
    function()
      local calls = 0
      local secondFails = Effect.suspend(function()
        calls = calls + 1
        if calls == 2 then
          return Effect.fail("late")
        end
        return Effect.succeed(calls)
      end)
      return Sink.summarized(Sink.take(3), secondFails, pair)
    end,
  },
  {
    "withDuration collect",
    function(ctx)
      return Sink.map(Sink.withDuration(Sink.collect()), ms), slow(ctx)
    end,
  },
  {
    "withDuration take 3",
    function(ctx)
      return Sink.map(Sink.withDuration(Sink.take(3)), ms), slow(ctx)
    end,
  },
  {
    "timed",
    function(ctx)
      return Sink.map(Sink.timed, Duration.toMillis), slow(ctx)
    end,
  },
  {
    "fromEffectEnd",
    function()
      return Sink.fromEffectEnd(Effect.succeed({ 7, H.list(8, 9) }))
    end,
  },
  {
    "fromEffectEnd fails",
    function()
      return Sink.fromEffectEnd(Effect.fail("fe"))
    end,
  },
  {
    "make runCollect",
    function()
      return Sink.make(Stream.runCollect)
    end,
  },
  {
    "make take 3",
    function()
      return Sink.make(takeThree)
    end,
  },
  {
    "make fails",
    function()
      return Sink.make(function()
        return Effect.fail("mk")
      end)
    end,
  },
  {
    "make take 3 then collect loses the rest of the chunk",
    function(ctx)
      local sink = Sink.flatMap(Sink.make(takeThree), function(a)
        return Sink.map(Sink.collect(), function(l)
          return pair(a, l)
        end)
      end)
      return sink, ctx.chunks({ { 1, 2 }, { 3, 4, 5 }, { 6 } }, "src")
    end,
  },
  {
    "provideService: the sink sees it",
    function()
      return Sink.provideService(Sink.fromEffect(Effect.service(Svc)), Svc, "svc")
    end,
  },
  {
    "provideContext: the sink sees it",
    function()
      return Sink.provideContext(Sink.fromEffect(Effect.service(Svc)), Context.make(Svc, "ctx"))
    end,
  },
}

-- name -> function(ctx) returning the effect to run.
local runCases = {
  {
    "run: withDuration counts from the sink's start",
    function(ctx)
      local sink = Sink.map(Sink.withDuration(Sink.count), ms)
      return Effect.flatMap(Effect.sleep(50), function()
        return Stream.run(slow(ctx), sink)
      end)
    end,
  },
  {
    "fromQueue offers each chunk and ends the queue",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(Queue.unbounded())
        local r = run(Stream.run(src(ctx), Sink.fromQueue(q)))
        run(ctx.log("run " .. H.show(r)))
        local ok = run(Queue.offer(q, 9))
        run(ctx.log("offer after " .. H.show(ok)))
        local all = run(Queue.collect(q))
        run(ctx.log("collected " .. H.show(all)))
      end)
    end,
  },
  {
    "fromQueue: a stream failure leaves the queue open",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(Queue.unbounded())
        local e = run(Effect.exit(Stream.run(failing(ctx), Sink.fromQueue(q))))
        run(ctx.log("run " .. H.exitStr(e)))
        local ok = run(Queue.offer(q, 9))
        run(ctx.log("offer after " .. H.show(ok)))
        local all = run(Queue.takeAll(q))
        run(ctx.log("taken " .. H.show(all)))
      end)
    end,
  },
  {
    "fromQueue: an ended queue drops the chunks, and the sink drains",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(Queue.unbounded())
        run(Queue.finish(q))
        local r = run(Stream.run(src(ctx), Sink.fromQueue(q)))
        run(ctx.log("run " .. H.show(r)))
        local all = run(Queue.collect(q))
        run(ctx.log("collected " .. H.show(all)))
      end)
    end,
  },
  {
    "fromQueue waits for room in a bounded queue",
    function(ctx)
      return Effect.gen(function(run)
        local q = run(Queue.bounded(2))
        local fiber = run(Effect.fork(Stream.run(src(ctx), Sink.fromQueue(q))))
        run(Effect.sleep(100))
        local size = run(Queue.size(q))
        local all = run(Queue.collect(q))
        run(fiber:join())
        run(ctx.log("size at 100 " .. H.show(size) .. ", collected " .. H.show(all)))
      end)
    end,
  },
  {
    "fromPubSub publishes each chunk; the PubSub stays open",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local ps = run(PubSub.unbounded())
        local sub = run(PubSub.subscribe(ps))
        local r = run(Stream.run(src(ctx), Sink.fromPubSub(ps)))
        run(ctx.log("run " .. H.show(r)))
        local all = run(PubSub.takeAll(sub))
        run(ctx.log("taken " .. H.show(all)))
        local ok = run(PubSub.publish(ps, 9))
        run(ctx.log("publish after " .. H.show(ok)))
        local down = run(PubSub.isShutdown(ps))
        run(ctx.log("shutdown " .. H.show(down)))
      end))
    end,
  },
  {
    "fromPubSub: a shut-down PubSub drops the chunks, and the sink drains",
    function(ctx)
      return Effect.gen(function(run)
        local ps = run(PubSub.unbounded())
        run(PubSub.shutdown(ps))
        local r = run(Stream.run(src(ctx), Sink.fromPubSub(ps)))
        run(ctx.log("run " .. H.show(r)))
      end)
    end,
  },
  {
    "run: make's effect gets the run's scope",
    function(ctx)
      local sink = Sink.make(function(s)
        return Effect.flatMap(
          Effect.addFinalizer(function()
            return ctx.log("make finalizer")
          end),
          function()
            return Stream.runCollect(s)
          end
        )
      end)
      return Effect.scoped(Effect.gen(function(run)
        local r = run(Stream.run(src(ctx), sink))
        run(ctx.log("run " .. H.show(r)))
      end))
    end,
  },
  {
    "run: make passes a stream error",
    function(ctx)
      return Stream.run(failing(ctx), Sink.make(Stream.runCollect))
    end,
  },
  {
    "run: make's effect sees a stream error as a defect",
    function(ctx)
      return Stream.run(
        failing(ctx),
        Sink.make(function(s)
          return Effect.catchCause(Stream.runCollect(s), function(c)
            return Effect.succeed("caught " .. H.causeStr(c))
          end)
        end)
      )
    end,
  },
  {
    "run: provideService reaches the stream's pulls",
    function()
      return Stream.run(
        Stream.fromEffect(Effect.serviceOption(Svc)),
        Sink.provideService(Sink.collect(), Svc, "svc")
      )
    end,
  },
  {
    "run: provideContext reaches the stream's pulls",
    function()
      local stream = Stream.mapEffect(Stream.make(1, 2), function(a)
        return Effect.map(Effect.service(Svc), function(s)
          return s .. a
        end)
      end)
      return Stream.run(stream, Sink.provideContext(Sink.collect(), Context.make(Svc, "ctx")))
    end,
  },
  {
    "run: without them the stream sees none",
    function()
      return Stream.run(Stream.fromEffect(Effect.serviceOption(Svc)), Sink.collect())
    end,
  },
}

describe("Sink extras (§107.8)", function()
  for _, case in ipairs(sinkCases) do
    local name, make = case[1], case[2]
    it(name, function()
      local ctx = H.case()
      ---@diagnostic disable-next-line: redundant-parameter
      local lines = ctx.run(ends(ctx, make(ctx)))
      assert.are.same(expected[name], lines)
    end)
  end

  for _, case in ipairs(runCases) do
    local name, make = case[1], case[2]
    it(name, function()
      local ctx = H.case()
      ---@diagnostic disable-next-line: redundant-parameter
      local lines = ctx.run(make(ctx))
      assert.are.same(expected[name], lines)
    end)
  end

  it("every case has its ground truth, and every ground truth its case", function()
    local names, missing, extra = {}, {}, {}
    for _, cases in ipairs({ sinkCases, runCases }) do
      for _, case in ipairs(cases) do
        names[case[1]] = true
        if not expected[case[1]] then
          missing[#missing + 1] = case[1]
        end
      end
    end
    for name in pairs(expected) do
      if not names[name] then
        extra[#extra + 1] = name
      end
    end
    assert.are.same({}, missing)
    assert.are.same({}, extra)
  end)

  it("timed is a sink, not a function", function()
    assert.is_true(Sink.isSink(Sink.timed))
  end)

  it("a method equals its function", function()
    local sink = Sink.take(1)
    for _, name in ipairs({
      "mapInputArray",
      "mapInputArrayEffect",
      "mapEnd",
      "mapEffectEnd",
      "mapLeftover",
      "summarized",
      "withDuration",
      "provideContext",
      "provideService",
    }) do
      assert.are.equal(Sink[name], sink[name], name)
    end
  end)

  it("each run starts again from the initial state and an empty list", function()
    local folds = Sink.reduceArray(emptyList, appendChunk)
    local takes = Sink.takeWhileEffect(function(a)
      return Effect.succeed(a < 3)
    end)
    for _ = 1, 2 do
      assert.are.equal("Success([[1,2]])", H.exitStr(H.exit(Stream.run(Stream.make(1, 2), folds))))
      assert.are.equal("Success([1,2])", H.exitStr(H.exit(Stream.run(Stream.make(1, 2, 3), takes))))
    end
  end)

  it("make dies when f doesn't return an effect", function()
    local sink = Sink.make(function()
      ---@diagnostic disable-next-line: return-type-mismatch
      return 1
    end)
    local exit = H.exit(Stream.run(Stream.make(1), sink))
    assert.are.equal('Failure[Die("Sink.make: f must return an effect, got 1")]', H.exitStr(exit))
  end)

  it("checks its arguments", function()
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Sink.foldArray(zero, lessThan(1), 1)
    end, "Sink.foldArray: expected a function, got 1")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Sink.reduceArray(nil, addChunk)
    end, "Sink.reduceArray: expected a function, got nil")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Sink.mapEnd(nil, function(e)
        return e
      end)
    end, "Sink.mapEnd: expected a sink, got nil")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Sink.withDuration("x")
    end, "Sink.withDuration: expected a sink, got x")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Sink.summarized(Sink.drain, "x", pair)
    end, "Sink.summarized: expected an effect, got x")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Sink.fromEffectEnd("x")
    end, "Sink.fromEffectEnd: expected an effect, got x")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Sink.fromQueue("x")
    end, "Sink.fromQueue: expected a Queue, got x")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Sink.fromPubSub("x")
    end, "Sink.fromPubSub: expected a PubSub, got x")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Sink.make("x")
    end, "Sink.make: expected a function, got x")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Sink.provideContext(Sink.drain, "x")
    end, "Sink.provideContext: expected a Context, got x")
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      Sink.provideService(Sink.drain, "x", 1)
    end, "Sink.provideService: expected a key, got x")
  end)
end)

expected = {
  ["foldArray while < 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 fold [1,2]",
    "t=0 value 3 leftover nil",
    "t=0 end Success(nil)",
  },
  ["foldArray while < 100"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 fold [1,2]",
    "t=0 src pull#2",
    "t=0 fold [3,4,5]",
    "t=0 src pull#3",
    "t=0 value 15 leftover nil",
    "t=0 end Success(nil)",
  },
  ["foldArray contFn false on initial"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 fold [1,2]",
    "t=0 value 3 leftover nil",
    "t=0 end Success(nil)",
  },
  ["foldArray fails"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 failed Failure[Fail("fa")]',
    "t=0 end Success(nil)",
  },
  ["foldArray on an empty stream"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 value 0 leftover nil",
    "t=0 end Success(nil)",
  },
  ["reduceArray"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value [[1,2],[3,4,5]] leftover nil",
    "t=0 end Success(nil)",
  },
  ["reduceArray on an empty stream"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 value [] leftover nil",
    "t=0 end Success(nil)",
  },
  ["reduceWhileArray < 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 value 3 leftover nil",
    "t=0 end Success(nil)",
  },
  ["reduceWhileArray < 4"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value 15 leftover nil",
    "t=0 end Success(nil)",
  },
  ["reduceWhileArray < 100"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value 15 leftover nil",
    "t=0 end Success(nil)",
  },
  ["reduceWhileArray false initially"] = {
    "t=0 src start",
    "t=0 value 10 leftover nil",
    "t=0 end Success(nil)",
  },
  ["reduceWhileArrayEffect < 4"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value 15 leftover nil",
    "t=0 end Success(nil)",
  },
  ["reduceWhileArrayEffect false initially"] = {
    "t=0 src start",
    "t=0 value 10 leftover nil",
    "t=0 end Success(nil)",
  },
  ["reduceWhileArrayEffect fails"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 failed Failure[Fail("rw")]',
    "t=0 end Success(nil)",
  },
  ["findEffect == 2"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 test 1",
    "t=0 test 2",
    "t=0 value some(2) leftover nil",
    "t=0 end Success(nil)",
  },
  ["findEffect == 4"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 test 1",
    "t=0 test 2",
    "t=0 src pull#2",
    "t=0 test 3",
    "t=0 test 4",
    "t=0 value some(4) leftover [5]",
    "t=0 end Success(nil)",
  },
  ["findEffect == 9"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 test 1",
    "t=0 test 2",
    "t=0 src pull#2",
    "t=0 test 3",
    "t=0 test 4",
    "t=0 test 5",
    "t=0 src pull#3",
    "t=0 value none leftover nil",
    "t=0 end Success(nil)",
  },
  ["findEffect fails at 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 failed Failure[Fail("fe")]',
    "t=0 end Success(nil)",
  },
  ["takeWhileFilter < 2"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 value [10] leftover nil",
    "t=0 end Success(nil)",
  },
  ["takeWhileFilter < 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value [10,20] leftover [4,5]",
    "t=0 end Success(nil)",
  },
  ["takeWhileFilter < 4"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value [10,20,30] leftover [5]",
    "t=0 end Success(nil)",
  },
  ["takeWhileFilter < 9"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value [10,20,30,40,50] leftover nil",
    "t=0 end Success(nil)",
  },
  ["takeWhileFilterEffect < 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 test 1",
    "t=0 test 2",
    "t=0 src pull#2",
    "t=0 test 3",
    "t=0 value [10,20] leftover [4,5]",
    "t=0 end Success(nil)",
  },
  ["takeWhileFilterEffect < 4"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value [10,20,30] leftover [5]",
    "t=0 end Success(nil)",
  },
  ["takeWhileFilterEffect < 9"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value [10,20,30,40,50] leftover nil",
    "t=0 end Success(nil)",
  },
  ["takeWhileFilterEffect fails at 4"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 failed Failure[Fail("tf")]',
    "t=0 end Success(nil)",
  },
  ["takeWhileEffect < 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 test 1",
    "t=0 test 2",
    "t=0 src pull#2",
    "t=0 test 3",
    "t=0 value [1,2] leftover [4,5]",
    "t=0 end Success(nil)",
  },
  ["takeWhileEffect < 4"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value [1,2,3] leftover [5]",
    "t=0 end Success(nil)",
  },
  ["takeWhileEffect < 9"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value [1,2,3,4,5] leftover nil",
    "t=0 end Success(nil)",
  },
  ["takeWhileEffect fails at 4"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 failed Failure[Fail("tw")]',
    "t=0 end Success(nil)",
  },
  ["takeUntilEffect == 2"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 value [1,2] leftover nil",
    "t=0 end Success(nil)",
  },
  ["takeUntilEffect == 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 test 1",
    "t=0 test 2",
    "t=0 src pull#2",
    "t=0 test 3",
    "t=0 value [1,2,3] leftover [4,5]",
    "t=0 end Success(nil)",
  },
  ["takeUntilEffect == 9"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value [1,2,3,4,5] leftover nil",
    "t=0 end Success(nil)",
  },
  ["takeUntilEffect fails at 2"] = {
    "t=0 src start",
    "t=0 src pull#1",
    't=0 failed Failure[Fail("tu")]',
    "t=0 end Success(nil)",
  },
  ["forEachArray"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 chunk [1,2]",
    "t=0 src pull#2",
    "t=0 chunk [3,4,5]",
    "t=0 src pull#3",
    "t=0 value nil leftover nil",
    "t=0 end Success(nil)",
  },
  ["forEachArray fails"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 chunk [1,2]",
    "t=0 src pull#2",
    't=0 failed Failure[Fail("fa")]',
    "t=0 end Success(nil)",
  },
  ["forEachWhileArray length < 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 chunk [1,2]",
    "t=0 src pull#2",
    "t=0 chunk [3,4,5]",
    "t=0 value nil leftover nil",
    "t=0 end Success(nil)",
  },
  ["forEachWhileArray always"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 chunk [1,2]",
    "t=0 src pull#2",
    "t=0 chunk [3,4,5]",
    "t=0 src pull#3",
    "t=0 value nil leftover nil",
    "t=0 end Success(nil)",
  },
  ["forEachWhileArray fails"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 chunk [1,2]",
    "t=0 src pull#2",
    't=0 failed Failure[Fail("fw")]',
    "t=0 end Success(nil)",
  },
  ["mapInputArray reverse"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value [2,1,5] leftover [4,3]",
    "t=0 end Success(nil)",
  },
  ["mapInputArray collect"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value [10,20,30,40,50] leftover nil",
    "t=0 end Success(nil)",
  },
  ["mapInputArrayEffect reverse"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value [2,1,5] leftover [4,3]",
    "t=0 end Success(nil)",
  },
  ["mapInputArrayEffect fails"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 failed Failure[Fail("mia")]',
    "t=0 end Success(nil)",
  },
  ["mapEnd swap"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value [4,5] leftover [1,2,3]",
    "t=0 end Success(nil)",
  },
  ["mapEnd drops the leftover"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value 3 leftover nil",
    "t=0 end Success(nil)",
  },
  ["mapEffectEnd swap"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value [4,5] leftover [1,2,3]",
    "t=0 end Success(nil)",
  },
  ["mapEffectEnd fails"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 failed Failure[Fail("mee")]',
    "t=0 end Success(nil)",
  },
  ["mapLeftover"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value [1,2,3] leftover [40,50]",
    "t=0 end Success(nil)",
  },
  ["mapLeftover without a leftover"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 value [1,2] leftover nil",
    "t=0 end Success(nil)",
  },
  ["summarized take 3"] = {
    "t=0 src start",
    "t=0 summary 1",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 summary 2",
    "t=0 value [[1,2,3],[1,2]] leftover [4,5]",
    "t=0 end Success(nil)",
  },
  ["summarized drain"] = {
    "t=0 src start",
    "t=0 summary 1",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 summary 2",
    "t=0 value [nil,1] leftover nil",
    "t=0 end Success(nil)",
  },
  ["summarized sink fails"] = {
    "t=0 src start",
    "t=0 summary 1",
    't=0 failed Failure[Fail("sf")]',
    "t=0 end Success(nil)",
  },
  ["summarized first summary fails"] = {
    "t=0 src start",
    't=0 failed Failure[Fail("sum")]',
    "t=0 end Success(nil)",
  },
  ["summarized second summary fails"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 failed Failure[Fail("late")]',
    "t=0 end Success(nil)",
  },
  ["withDuration collect"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=100 src pull#2",
    "t=300 src pull#3",
    "t=300 value [[1,2,3,4,5],300] leftover nil",
    "t=300 end Success(nil)",
  },
  ["withDuration take 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=100 src pull#2",
    "t=300 value [[1,2,3],300] leftover [4,5]",
    "t=300 end Success(nil)",
  },
  ["timed"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=100 src pull#2",
    "t=300 src pull#3",
    "t=300 value 300 leftover nil",
    "t=300 end Success(nil)",
  },
  ["run: withDuration counts from the sink's start"] = {
    "t=50 src start",
    "t=50 src pull#1",
    "t=100 src pull#2",
    "t=300 src pull#3",
    "t=300 end Success([5,250])",
  },
  ["fromQueue offers each chunk and ends the queue"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 run nil",
    "t=0 offer after false",
    "t=0 collected [1,2,3,4,5]",
    "t=0 end Success(nil)",
  },
  ["fromQueue: a stream failure leaves the queue open"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 run Failure[Fail("boom")]',
    "t=0 offer after true",
    "t=0 taken [1,2,9]",
    "t=0 end Success(nil)",
  },
  ["fromQueue: an ended queue drops the chunks, and the sink drains"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 run nil",
    "t=0 collected []",
    "t=0 end Success(nil)",
  },
  ["fromQueue waits for room in a bounded queue"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=100 src pull#3",
    "t=100 size at 100 2, collected [1,2,3,4,5]",
    "t=100 end Success(nil)",
  },
  ["fromPubSub publishes each chunk; the PubSub stays open"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 run nil",
    "t=0 taken [1,2,3,4,5]",
    "t=0 publish after true",
    "t=0 shutdown false",
    "t=0 end Success(nil)",
  },
  ["fromPubSub: a shut-down PubSub drops the chunks, and the sink drains"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 run nil",
    "t=0 end Success(nil)",
  },
  ["fromEffectEnd"] = {
    "t=0 src start",
    "t=0 value 7 leftover [8,9]",
    "t=0 end Success(nil)",
  },
  ["fromEffectEnd fails"] = {
    "t=0 src start",
    't=0 failed Failure[Fail("fe")]',
    "t=0 end Success(nil)",
  },
  ["make runCollect"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 value [1,2,3,4,5] leftover nil",
    "t=0 end Success(nil)",
  },
  ["make take 3"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 value [1,2,3] leftover nil",
    "t=0 end Success(nil)",
  },
  ["make fails"] = {
    "t=0 src start",
    't=0 failed Failure[Fail("mk")]',
    "t=0 end Success(nil)",
  },
  ["make take 3 then collect loses the rest of the chunk"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 src pull#4",
    "t=0 value [[1,2,3],[6]] leftover nil",
    "t=0 end Success(nil)",
  },
  ["run: make's effect gets the run's scope"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    "t=0 src pull#3",
    "t=0 make finalizer",
    "t=0 run [1,2,3,4,5]",
    "t=0 end Success(nil)",
  },
  ["run: make passes a stream error"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 end Failure[Fail("boom")]',
  },
  ["run: make's effect sees a stream error as a defect"] = {
    "t=0 src start",
    "t=0 src pull#1",
    "t=0 src pull#2",
    't=0 end Success("caught [Die(Done(...))]")',
  },
  ["provideService: the sink sees it"] = {
    "t=0 src start",
    't=0 value "svc" leftover nil',
    "t=0 end Success(nil)",
  },
  ["provideContext: the sink sees it"] = {
    "t=0 src start",
    't=0 value "ctx" leftover nil',
    "t=0 end Success(nil)",
  },
  ["run: provideService reaches the stream's pulls"] = {
    't=0 end Success([some("svc")])',
  },
  ["run: provideContext reaches the stream's pulls"] = {
    't=0 end Success(["ctx1","ctx2"])',
  },
  ["run: without them the stream sees none"] = {
    "t=0 end Success([none])",
  },
}
