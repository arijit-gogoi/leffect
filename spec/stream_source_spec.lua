-- Stream sources (specifications/101-sources.md §101). Ground truth:
-- ctl-sources.mjs and m12-sources.mjs under effect@4.1.5; their logs are the
-- `expected` table at the end, in the format of spec/stream_helpers.lua.

local leffect = require("leffect")
local Cause = leffect.Cause
local Context = leffect.Context
local Effect = leffect.Effect
local Option = leffect.Option
local PubSub = leffect.PubSub
local Queue = leffect.Queue
local Stream = leffect.Stream
local H = require("spec.stream_helpers")

local expected

local Svc = Context.Service("Svc")

-- The values a stream emits, then the end, without the times and chunks.
local function values(lines)
  local out = {}
  for _, line in ipairs(lines) do
    local chunk = line:match("^t=%d+ emit %[(.*)%]$")
    if chunk then
      for v in chunk:gmatch("[^,]+") do
        out[#out + 1] = v
      end
    else
      out[#out + 1] = line:match("^t=%d+ (.*)$")
    end
  end
  return out
end

-- name -> function(ctx) returning the stream to run with `emits`, and options.
local cases = {
  -- ctl-sources.mjs
  {
    "callback: offerUnsafe 1..100 then endUnsafe (default buffer)",
    function()
      return Stream.callback(function(q)
        return Effect.sync(function()
          for i = 1, 100 do
            Queue.offerUnsafe(q, i)
          end
          Queue.finishUnsafe(q)
        end)
      end):mapArray(function(c)
        return H.list("chunk of " .. c.n .. ": " .. c[1] .. ".." .. c[c.n])
      end)
    end,
  },
  { "callback bufferSize 2, sliding: offerUnsafe 1..5 then end", "sliding" },
  { "callback bufferSize 2, dropping: offerUnsafe 1..5 then end", "dropping" },
  { "callback bufferSize 2, suspend: offerUnsafe 1..5 then end", "suspend" },
  {
    "callback bufferSize 2, sliding: effectful Queue.offer 1..5 then end",
    function()
      return Stream.callback(function(q)
        return Effect.gen(function(run)
          for i = 1, 5 do
            run(Queue.offer(q, i))
          end
          run(Queue.finish(q))
        end)
      end, { bufferSize = 2, strategy = "sliding" })
    end,
  },
  {
    "callback: f returns without ending (horizon 300)",
    function()
      return Stream.callback(function(q)
        return Effect.sync(function()
          Queue.offerUnsafe(q, 1)
        end)
      end),
        { adjust = 300 }
    end,
  },
  {
    "callback: f offers 1,2 then fails",
    function()
      return Stream.callback(function(q)
        return Effect.gen(function(run)
          run(Queue.offer(q, 1))
          run(Queue.offer(q, 2))
          return run(Effect.fail("ferr"))
        end)
      end)
    end,
  },
  {
    "callback: Queue.fail(q, e) after offering 1,2",
    function()
      return Stream.callback(function(q)
        return Effect.gen(function(run)
          run(Queue.offer(q, 1))
          run(Queue.offer(q, 2))
          run(Queue.fail(q, "qfail"))
        end)
      end)
    end,
  },
  {
    "callback: f dies",
    function()
      return Stream.callback(function()
        return Effect.die("fdie")
      end)
    end,
  },
  {
    "callback: offers every 100 ms from a loop, end after 3",
    function()
      return Stream.callback(function(q)
        return Effect.gen(function(run)
          for i = 1, 3 do
            run(Effect.sleep(100))
            run(Queue.offer(q, i))
          end
          run(Queue.finish(q))
        end)
      end)
    end,
  },
  {
    "callback: acquireRelease in f, natural end at 200",
    function(ctx)
      local res = Effect.acquireRelease(ctx.log("acquire"), function(_, e)
        return ctx.log("release " .. e._tag)
      end)
      return Stream.callback(function(q)
        return Effect.gen(function(run)
          run(res)
          run(Effect.sleep(100))
          run(Queue.offer(q, 1))
          run(Effect.sleep(100))
          run(Queue.finish(q))
        end)
      end):onExit(function()
        return ctx.log("outer onExit")
      end)
    end,
  },

  -- m12-sources.mjs
  {
    "range(1.5, 3)",
    function()
      return Stream.range(1.5, 3)
    end,
  },
  {
    "range(1, NaN)",
    function()
      return Stream.range(1, 0 / 0)
    end,
  },
  {
    "range(1, 3, NaN)",
    function()
      return Stream.range(1, 3, 0 / 0)
    end,
  },
  {
    "range(-2, 2, 2)",
    function()
      return Stream.range(-2, 2, 2)
    end,
  },
  {
    "make()",
    function()
      return Stream.make()
    end,
  },
  {
    "make(1, undefined, 3)",
    function()
      return Stream.make(1, nil, 3)
    end,
  },
  {
    "fail",
    function()
      return Stream.fail("e")
    end,
  },
  {
    "failSync",
    function()
      return Stream.failSync(function()
        return "e2"
      end)
    end,
  },
  {
    "failCause interrupt",
    function()
      return Stream.failCause(Cause.interrupt(7))
    end,
  },
  {
    "die",
    function()
      return Stream.die("d")
    end,
  },
  {
    "failCauseSync",
    function()
      return Stream.failCauseSync(function()
        return Cause.die("d2")
      end)
    end,
  },
  {
    "never (horizon 100)",
    function()
      return Stream.never, { adjust = 100 }
    end,
  },
  {
    "empty",
    function()
      return Stream.empty
    end,
  },
  {
    "unfold to undefined",
    function()
      return Stream.unfold(1, function(n)
        if n <= 3 then
          return Effect.succeed({ n, n + 1 })
        end
        return Effect.succeed(nil)
      end)
    end,
  },
  {
    "unfold fails",
    function()
      return Stream.unfold(1, function(n)
        if n <= 2 then
          return Effect.succeed({ n, n + 1 })
        end
        return Effect.fail("uf")
      end)
    end,
  },
  {
    "iterate next runs before emit",
    function()
      return Stream.iterate(1, function(n)
        if n == 2 then
          error("next")
        end
        return n + 1
      end):take(3)
    end,
  },
  {
    "paginate empty first page",
    function()
      return Stream.paginate(0, function(n)
        if n == 0 then
          return Effect.succeed({ {}, Option.some(1) })
        elseif n == 1 then
          return Effect.succeed({ { 1, 2 }, Option.some(2) })
        end
        return Effect.succeed({ { 3 }, Option.none() })
      end)
    end,
  },
  {
    "paginate fails",
    function()
      return Stream.paginate(0, function(n)
        if n == 0 then
          return Effect.succeed({ { 1 }, Option.some(1) })
        end
        return Effect.fail("pf")
      end)
    end,
  },
  {
    "fromEffect",
    function()
      return Stream.fromEffect(Effect.succeed(1))
    end,
  },
  {
    "fromEffect fails",
    function()
      return Stream.fromEffect(Effect.fail("fe"))
    end,
  },
  {
    "fromEffectDrain",
    function(ctx)
      return Stream.fromEffectDrain(ctx.log("drained"))
    end,
  },
  {
    "fromEffectRepeat fails",
    function()
      return Stream.fromEffectRepeat(Effect.fail("rf")):take(3)
    end,
  },
  {
    "fromIterableEffect",
    function()
      return Stream.fromIterableEffect(Effect.succeed({ 1, 2, 3 }))
    end,
  },
  {
    "fromArrayEffect",
    function()
      return Stream.fromArrayEffect(Effect.succeed({ 1, 2 }))
    end,
  },
  {
    "fromArrayEffect empty",
    function()
      return Stream.fromArrayEffect(Effect.succeed({}))
    end,
  },
  {
    "fromArrayEffect Done",
    function()
      return Stream.fromArrayEffect(Cause.done())
    end,
  },
  {
    "fromArrayEffect fails",
    function()
      return Stream.fromArrayEffect(Effect.fail("af"))
    end,
  },
  {
    "service missing",
    function()
      return Stream.service(Svc)
    end,
  },
  {
    "serviceOption missing",
    function()
      return Stream.serviceOption(Svc)
    end,
  },
  {
    "when true",
    function(ctx)
      return Stream.when(Stream.make(1, 2), Effect.as(ctx.log("test"), true))
    end,
  },
  {
    "when false",
    function(ctx)
      return Stream.when(Stream.make(1, 2), Effect.as(ctx.log("test"), false))
    end,
  },
  {
    "when fails",
    function()
      return Stream.when(Stream.make(1, 2), Effect.fail("wf"))
    end,
  },
  {
    "unwrap fails",
    function()
      return Stream.unwrap(Effect.fail("uw"))
    end,
  },
  {
    "unwrap then fails at pull",
    function()
      return Stream.unwrap(Effect.succeed(Stream.fail("inner")))
    end,
  },
  {
    "fromQueue after finish",
    function()
      return Stream.unwrap(Effect.gen(function(run)
        local q = run(Queue.unbounded())
        run(Queue.offerAll(q, { 1, 2, 3 }))
        run(Queue.finish(q))
        return Stream.fromQueue(q)
      end))
    end,
  },
  {
    "fromQueue after fail",
    function()
      return Stream.unwrap(Effect.gen(function(run)
        local q = run(Queue.unbounded())
        run(Queue.offerAll(q, { 1, 2 }))
        run(Queue.fail(q, "qf"))
        return Stream.fromQueue(q)
      end))
    end,
  },
  {
    "fromQueue shutdown",
    function()
      return Stream.unwrap(Effect.gen(function(run)
        local q = run(Queue.unbounded())
        run(Queue.offerAll(q, { 1, 2 }))
        run(Effect.fork(Effect.delay(Queue.shutdown(q), 100)))
        return Stream.fromQueue(q)
      end))
    end,
  },
  {
    "fromQueue offers over time",
    function()
      return Stream.unwrap(Effect.gen(function(run)
        local q = run(Queue.unbounded())
        run(Effect.fork(Effect.gen(function(run2)
          run2(Effect.sleep(100))
          run2(Queue.offerAll(q, { 1, 2 }))
          run2(Effect.sleep(100))
          run2(Queue.offer(q, 3))
          run2(Queue.finish(q))
        end)))
        return Stream.fromQueue(q)
      end))
    end,
  },
  {
    "fromPubSub subscribes at first pull",
    function()
      return Stream.unwrap(Effect.gen(function(run)
        local ps = run(PubSub.unbounded())
        run(PubSub.publish(ps, 0))
        run(Effect.fork(Effect.gen(function(run2)
          run2(Effect.sleep(100))
          run2(PubSub.publish(ps, 1))
          run2(PubSub.shutdown(ps))
        end)))
        return Stream.fromPubSub(ps)
      end))
    end,
  },
}

local function strategyCase(strategy)
  return function(ctx)
    return Stream.callback(function(q)
      return Effect.sync(function()
        local rs = {}
        for i = 1, 5 do
          rs[i] = tostring(Queue.offerUnsafe(q, i))
        end
        -- The ground truth prints this line without a time.
        ctx.lines[#ctx.lines + 1] = "offerUnsafe results [" .. table.concat(rs, ",") .. "]"
        Queue.finishUnsafe(q)
      end)
    end, { bufferSize = 2, strategy = strategy })
  end
end

describe("Stream sources (§101)", function()
  for _, case in ipairs(cases) do
    local name, make = case[1], case[2]
    if type(make) == "string" then
      make = strategyCase(make)
    end
    it(name, function()
      local ctx = H.case()
      local stream, opts = make(ctx)
      local lines = ctx.emits(stream, opts)
      assert.are.same(expected[name], lines)
    end)
  end

  describe("chunks", function()
    local big = {}
    for i = 1, 5000 do
      big[i] = i
    end
    local function sizes(stream)
      local list = Effect.runSync(Stream.runCollect(stream:mapArray(function(c)
        return H.list(c.n)
      end)))
      local out = {}
      for i = 1, list.n do
        out[i] = list[i]
      end
      return table.concat(out, ",")
    end

    it("fromIterable without chunkSize is one chunk", function()
      assert.are.equal("5000", sizes(Stream.fromIterable(big)))
    end)

    it("fromIterable with chunkSize", function()
      assert.are.equal(
        "[1,2] [3,4] [5] end Success(nil)",
        H.chunks(Stream.fromIterable({ 1, 2, 3, 4, 5 }, { chunkSize = 2 }))
      )
      assert.are.equal(
        "[1] [2] [3] [4] [5] end Success(nil)",
        H.chunks(Stream.fromIterable({ 1, 2, 3, 4, 5 }, { chunkSize = 0 }))
      )
      assert.are.equal("4096,904", sizes(Stream.fromIterable(big, { chunkSize = 4096 })))
    end)

    it("fromArray, make and fromArrays", function()
      assert.are.equal("[1,2,3] end Success(nil)", H.chunks(Stream.fromArray({ 1, 2, 3 })))
      assert.are.equal("end Success(nil)", H.chunks(Stream.fromArray({})))
      assert.are.equal("[1,2,3] end Success(nil)", H.chunks(Stream.make(1, 2, 3)))
      assert.are.equal(
        "[1,2] [3] end Success(nil)",
        H.chunks(Stream.fromArrays({ 1, 2 }, {}, { 3 }))
      )
      assert.are.equal("[1,nil] end Success(nil)", H.chunks(Stream.fromArray({ 1, nil, n = 2 })))
    end)

    it("a list with n is shared, a list without n is copied", function()
      local withN = { 1, 2, n = 2 }
      local seen
      Effect.runSync(Stream.runForEachArray(Stream.fromArray(withN), function(c)
        seen = c
        return Effect.void
      end))
      assert.are.equal(withN, seen)
      local withoutN = { 1, 2 }
      Effect.runSync(Stream.runForEachArray(Stream.fromArray(withoutN), function(c)
        seen = c
        return Effect.void
      end))
      assert.are_not.equal(withoutN, seen)
      assert.is_nil(withoutN.n)
      assert.are.equal(2, seen.n)
    end)

    it("mapArray skips an empty list and pulls again (decision 165)", function()
      local s = Stream.fromArrays({ 1, 2 }, { 3 }, { 4, 5 }):mapArray(function(c, i)
        if i == 2 then
          return {}
        end
        return c
      end)
      assert.are.equal("[1,2] [4,5] end Success(nil)", H.chunks(s))
      local none = Stream.make(1, 2, 3):mapArray(function()
        return { n = 0 }
      end)
      assert.are.equal("end Success(nil)", H.chunks(none))
    end)

    it("range", function()
      assert.are.equal(
        "[1,2,3] [4,5,6] [7,8,9] [10] end Success(nil)",
        H.chunks(Stream.range(1, 10, 3))
      )
      assert.are.equal("[1,2,3,4,5] end Success(nil)", H.chunks(Stream.range(1, 5)))
      assert.are.equal("end Success(nil)", H.chunks(Stream.range(5, 1)))
      assert.are.equal("[3] end Success(nil)", H.chunks(Stream.range(3, 3)))
      assert.are.equal("4096,904", sizes(Stream.range(1, 5000)))
      assert.are.equal("[1] [2] [3] end Success(nil)", H.chunks(Stream.range(1, 3, 0)))
      assert.are.equal("[1,2] [3] end Success(nil)", H.chunks(Stream.range(1, 3, 2.5)))
    end)

    it("range with a NaN min emits it once", function()
      local list = Effect.runSync(Stream.runCollect(Stream.range(0 / 0, 3)))
      assert.are.equal(1, list.n)
      assert.is_true(list[1] ~= list[1])
    end)

    it("iterate, unfold and paginate", function()
      local doubling = Stream.iterate(1, function(x)
        return x * 2
      end)
      assert.are.equal("[1] [2] [4] [8] end Success(nil)", H.chunks(doubling:take(4)))
      local pages = Stream.paginate(1, function(n)
        if n == 1 then
          return Effect.succeed({ { 1, 2 }, Option.some(2) })
        elseif n == 2 then
          return Effect.succeed({ {}, Option.some(3) })
        end
        return Effect.succeed({ { 3 }, Option.none() })
      end)
      assert.are.equal("[1,2] [3] end Success(nil)", H.chunks(pages))
      local lastEmpty = Stream.paginate(1, function(n)
        if n == 1 then
          return Effect.succeed({ { 1 }, Option.some(2) })
        end
        return Effect.succeed({ {}, Option.none() })
      end)
      assert.are.equal("[1] end Success(nil)", H.chunks(lastEmpty))
    end)

    it("fromIteratorSucceed reads up to maxChunkSize per pull", function()
      local function upTo(n)
        return function(_, i)
          if i < n then
            return i + 1
          end
        end
      end
      assert.are.equal(
        "[1,2] [3,4] [5] end Success(nil)",
        H.chunks(Stream.fromIteratorSucceed(upTo(5), nil, 0, 2))
      )
      assert.are.equal(
        "[1,2,3,4,5] end Success(nil)",
        H.chunks(Stream.fromIteratorSucceed(upTo(5), nil, 0))
      )
    end)

    it("fromIteratorSucceed shares its iterator across runs", function()
      local list = { 1, 2, 3, 4, 5 }
      local function iter(t, i)
        i = (i or 0) + 1
        return t[i] and i or nil
      end
      local s = Stream.fromIteratorSucceed(iter, list, nil, 2)
      assert.are.equal("[1,2,3]", H.collect(s:take(3)))
      assert.are.equal("[5]", H.collect(s))
      assert.are.equal("[]", H.collect(s))
    end)

    it("fromIteratorSucceed doesn't call an iterator again after its end", function()
      local calls = 0
      local s = Stream.fromIteratorSucceed(function(_, i)
        calls = calls + 1
        if i < 2 then
          return i + 1
        end
      end, nil, 0)
      assert.are.equal("[1,2]", H.collect(s))
      assert.are.equal("[]", H.collect(s))
      assert.are.equal(3, calls)
    end)
  end)

  describe("effects", function()
    it("sync calls f on each run", function()
      local n = 0
      local s = Stream.sync(function()
        n = n + 1
        return n
      end)
      assert.are.equal("[1]", H.collect(s))
      assert.are.equal("[2]", H.collect(s))
    end)

    it("suspend calls f when the stream is built", function()
      local n = 0
      local s = Stream.suspend(function()
        n = n + 1
        return Stream.make(n)
      end)
      assert.are.equal(0, n)
      assert.are.equal("[1]", H.collect(s))
      assert.are.equal("[2]", H.collect(s))
    end)

    it("fromEffectRepeat ends at a Done", function()
      local n = 0
      local s = Stream.fromEffectRepeat(Effect.suspend(function()
        n = n + 1
        if n <= 3 then
          return Effect.succeed(n)
        end
        return Cause.done()
      end))
      assert.are.equal("[1,2,3]", H.collect(s))
    end)

    it("service and serviceOption read the run's context", function()
      local run = Effect.provideService(Stream.runCollect(Stream.service(Svc)), Svc, "svc")
      assert.are.equal('["svc"]', H.show(Effect.runSync(run)))
      local option = Effect.provideService(Stream.runCollect(Stream.serviceOption(Svc)), Svc, "svc")
      assert.are.equal('[some("svc")]', H.show(Effect.runSync(option)))
    end)
  end)

  describe("queues and pubsubs", function()
    it("callback with suspend and effectful offers keeps the values in order", function()
      local ctx = H.case()
      local stream = Stream.callback(function(q)
        return Effect.gen(function(run)
          for i = 1, 5 do
            local r = run(Queue.offer(q, i))
            run(ctx.log("offer " .. i .. " -> " .. tostring(r)))
          end
          run(Queue.finish(q))
        end)
      end, { bufferSize = 2 })
      local lines = ctx.emits(stream)
      local emitted, offers = {}, 0
      for _, line in ipairs(lines) do
        local chunk = line:match("^t=0 emit %[(.*)%]$")
        if chunk then
          local count = 0
          for v in chunk:gmatch("[^,]+") do
            emitted[#emitted + 1] = v
            count = count + 1
          end
          assert.is_true(count <= 2)
        elseif line:match("^t=0 offer %d %-> true$") then
          offers = offers + 1
        end
      end
      assert.are.same({ "1", "2", "3", "4", "5" }, emitted)
      assert.are.equal(5, offers)
      assert.are.equal("t=0 end Success(nil)", lines[#lines])
    end)

    it("callback: closing the stream's scope interrupts f and releases its resources", function()
      local ctx = H.case()
      local res = Effect.acquireRelease(ctx.log("acquire"), function(_, e)
        return ctx.log("release " .. e._tag)
      end)
      local stream = Stream.callback(function(q)
        return Effect.onInterrupt(
          Effect.gen(function(run)
            run(res)
            for i = 1, 5 do
              run(Effect.sleep(100))
              run(ctx.log("f offers " .. i))
              run(Queue.offer(q, i))
            end
          end),
          function()
            return ctx.log("f interrupted")
          end
        )
      end)
      local lines = ctx.emits(stream:take(1))
      assert.are.same({
        "t=0 acquire",
        "t=100 f offers 1",
        "t=100 emit [1]",
        "t=100 f interrupted",
        "t=100 release Success",
        "t=100 end Success(nil)",
      }, lines)
    end)

    it("fromQueue doesn't end the queue", function()
      local q = Effect.runSync(Queue.unbounded())
      Effect.runSync(Queue.offerAll(q, { 1, 2, 3 }))
      assert.are.equal("[1]", H.collect(Stream.fromQueue(q):take(1)))
      assert.are.equal(0, Effect.runSync(Queue.size(q)))
      assert.is_true(Effect.runSync(Queue.offer(q, 4)))
    end)

    it("fromPubSub ends when the PubSub shuts down", function()
      local ctx = H.case()
      local stream = Stream.unwrap(Effect.gen(function(run)
        local ps = run(PubSub.unbounded())
        run(Effect.fork(Effect.gen(function(run2)
          run2(Effect.sleep(100))
          run2(PubSub.publish(ps, 1))
          run2(PubSub.publish(ps, 2))
          run2(Effect.sleep(100))
          run2(PubSub.shutdown(ps))
        end)))
        return Stream.fromPubSub(ps)
      end))
      -- v4 emits [1] and [2]; Leffect's wakeups are scheduled (decision 163).
      assert.are.same({ "1", "2", "end Success(nil)" }, values(ctx.emits(stream)))
      assert.are.equal("t=200 end Success(nil)", ctx.lines[#ctx.lines])
    end)

    it("fromSubscription reads a subscription the caller owns", function()
      local ctx = H.case()
      local lines = ctx.run(Effect.scoped(Effect.gen(function(run)
        local ps = run(PubSub.unbounded())
        local sub = run(PubSub.subscribe(ps))
        run(PubSub.publish(ps, 1))
        run(Effect.fork(Effect.gen(function(run2)
          run2(Effect.sleep(100))
          run2(PubSub.publish(ps, 2))
          run2(PubSub.shutdown(ps))
        end)))
        run(ctx.log(H.show(run(Stream.runCollect(Stream.fromSubscription(sub))))))
      end)))
      assert.are.same({ "t=100 [1,2]", "t=100 end Success(nil)" }, lines)
    end)

    it("checks its arguments", function()
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Stream.fromQueue(1)
      end, "Stream.fromQueue: expected a Queue, got 1")
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Stream.fromPubSub(1)
      end, "Stream.fromPubSub: expected a PubSub, got 1")
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Stream.callback(1)
      end, "Stream.callback: expected a function, got 1")
    end)
  end)
end)

expected = {
  ["callback: offerUnsafe 1..100 then endUnsafe (default buffer)"] = {
    't=0 emit ["chunk of 100: 1..100"]',
    "t=0 end Success(nil)",
  },
  ["callback bufferSize 2, sliding: offerUnsafe 1..5 then end"] = {
    "offerUnsafe results [true,true,true,true,true]",
    "t=0 emit [4,5]",
    "t=0 end Success(nil)",
  },
  ["callback bufferSize 2, dropping: offerUnsafe 1..5 then end"] = {
    "offerUnsafe results [true,true,false,false,false]",
    "t=0 emit [1,2]",
    "t=0 end Success(nil)",
  },
  ["callback bufferSize 2, suspend: offerUnsafe 1..5 then end"] = {
    "offerUnsafe results [true,true,false,false,false]",
    "t=0 emit [1,2]",
    "t=0 end Success(nil)",
  },
  ["callback bufferSize 2, sliding: effectful Queue.offer 1..5 then end"] = {
    "t=0 emit [4,5]",
    "t=0 end Success(nil)",
  },
  ["callback: f returns without ending (horizon 300)"] = {
    "t=0 emit [1]",
    "t=300 still running; interrupting",
    "t=300 end Failure[Interrupt]",
    "t=300 exit after interrupt Failure[Interrupt]",
  },
  ["callback: f offers 1,2 then fails"] = {
    "t=0 emit [1,2]",
    't=0 end Failure[Fail("ferr")]',
  },
  ["callback: Queue.fail(q, e) after offering 1,2"] = {
    "t=0 emit [1,2]",
    't=0 end Failure[Fail("qfail")]',
  },
  ["callback: f dies"] = {
    't=0 end Failure[Die("fdie")]',
  },
  ["callback: offers every 100 ms from a loop, end after 3"] = {
    "t=100 emit [1]",
    "t=200 emit [2]",
    "t=300 emit [3]",
    "t=300 end Success(nil)",
  },
  ["callback: acquireRelease in f, natural end at 200"] = {
    "t=0 acquire",
    "t=100 emit [1]",
    "t=200 outer onExit",
    "t=200 release Success",
    "t=200 end Success(nil)",
  },
  ["range(1.5, 3)"] = {
    "t=0 emit [1.5,2.5]",
    "t=0 end Success(nil)",
  },
  ["range(1, NaN)"] = {
    "t=0 emit [1]",
    "t=0 end Success(nil)",
  },
  ["range(1, 3, NaN)"] = {
    "t=0 emit [1]",
    "t=0 emit [2]",
    "t=0 emit [3]",
    "t=0 end Success(nil)",
  },
  ["range(-2, 2, 2)"] = {
    "t=0 emit [-2,-1]",
    "t=0 emit [0,1]",
    "t=0 emit [2]",
    "t=0 end Success(nil)",
  },
  ["make()"] = {
    "t=0 end Success(nil)",
  },
  ["make(1, undefined, 3)"] = {
    "t=0 emit [1,nil,3]",
    "t=0 end Success(nil)",
  },
  ["fail"] = {
    't=0 end Failure[Fail("e")]',
  },
  ["failSync"] = {
    't=0 end Failure[Fail("e2")]',
  },
  ["failCause interrupt"] = {
    "t=0 end Failure[Interrupt]",
  },
  ["die"] = {
    't=0 end Failure[Die("d")]',
  },
  ["failCauseSync"] = {
    't=0 end Failure[Die("d2")]',
  },
  ["never (horizon 100)"] = {
    "t=100 still running; interrupting",
    "t=100 end Failure[Interrupt]",
    "t=100 exit after interrupt Failure[Interrupt]",
  },
  ["empty"] = {
    "t=0 end Success(nil)",
  },
  ["unfold to undefined"] = {
    "t=0 emit [1]",
    "t=0 emit [2]",
    "t=0 emit [3]",
    "t=0 end Success(nil)",
  },
  ["unfold fails"] = {
    "t=0 emit [1]",
    "t=0 emit [2]",
    't=0 end Failure[Fail("uf")]',
  },
  ["iterate next runs before emit"] = {
    "t=0 emit [1]",
    't=0 end Failure[Die("next")]',
  },
  ["paginate empty first page"] = {
    "t=0 emit [1,2]",
    "t=0 emit [3]",
    "t=0 end Success(nil)",
  },
  ["paginate fails"] = {
    "t=0 emit [1]",
    't=0 end Failure[Fail("pf")]',
  },
  ["fromEffect"] = {
    "t=0 emit [1]",
    "t=0 end Success(nil)",
  },
  ["fromEffect fails"] = {
    't=0 end Failure[Fail("fe")]',
  },
  ["fromEffectDrain"] = {
    "t=0 drained",
    "t=0 end Success(nil)",
  },
  ["fromEffectRepeat fails"] = {
    't=0 end Failure[Fail("rf")]',
  },
  ["fromIterableEffect"] = {
    "t=0 emit [1,2,3]",
    "t=0 end Success(nil)",
  },
  ["fromArrayEffect"] = {
    "t=0 emit [1,2]",
    "t=0 end Success(nil)",
  },
  ["fromArrayEffect empty"] = {
    "t=0 end Success(nil)",
  },
  ["fromArrayEffect Done"] = {
    "t=0 end Success(nil)",
  },
  ["fromArrayEffect fails"] = {
    't=0 end Failure[Fail("af")]',
  },
  ["serviceOption missing"] = {
    "t=0 emit [none]",
    "t=0 end Success(nil)",
  },
  ["service missing"] = {
    't=0 end Failure[Die("Service not found: Svc")]',
  },
  ["when true"] = {
    "t=0 test",
    "t=0 emit [1,2]",
    "t=0 end Success(nil)",
  },
  ["when false"] = {
    "t=0 test",
    "t=0 end Success(nil)",
  },
  ["when fails"] = {
    't=0 end Failure[Fail("wf")]',
  },
  ["unwrap fails"] = {
    't=0 end Failure[Fail("uw")]',
  },
  ["unwrap then fails at pull"] = {
    't=0 end Failure[Fail("inner")]',
  },
  ["fromQueue after finish"] = {
    "t=0 emit [1,2,3]",
    "t=0 end Success(nil)",
  },
  ["fromQueue after fail"] = {
    "t=0 emit [1,2]",
    't=0 end Failure[Fail("qf")]',
  },
  ["fromQueue shutdown"] = {
    "t=0 emit [1,2]",
    "t=100 end Failure[Interrupt]",
  },
  ["fromQueue offers over time"] = {
    "t=100 emit [1,2]",
    "t=200 emit [3]",
    "t=200 end Success(nil)",
  },
  ["fromPubSub subscribes at first pull"] = {
    "t=100 emit [1]",
    "t=100 end Success(nil)",
  },
}
