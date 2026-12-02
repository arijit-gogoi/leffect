-- SubscriptionRef (specifications/107-more-streams.md §107.9): a Ref whose
-- changes are a stream. The expected lines are the ground truth's:
-- m12-subref.mjs and its .out, run under effect@4.1.5 (§109). v4 prints its
-- `undefined` as `"undefined"`; here it is nil.

local leffect = require("leffect")
local Effect = leffect.Effect
local Option = leffect.Option
local Ref = leffect.Ref
local Stream = leffect.Stream
local SynchronizedRef = leffect.SynchronizedRef
local SubscriptionRef = require("leffect.subscriptionref")
local H = require("spec.stream_helpers")

local show = H.show

--- Runs `changes`, logging each chunk as `<name> emit [..]`. `n` limits it
--- with `take`.
local function emitter(ctx, name, ref, n)
  local stream = SubscriptionRef.changes(ref)
  if n then
    stream = Stream.take(stream, n)
  end
  return Stream.runForEachArray(stream, function(chunk)
    return ctx.log(name .. " emit " .. show(chunk))
  end)
end

--- Runs `changes`, appending each value to `seen`, a list with `n`.
local function watcher(ref, seen)
  return Stream.runForEach(SubscriptionRef.changes(ref), function(a)
    return Effect.sync(function()
      seen.n = seen.n + 1
      seen[seen.n] = a
    end)
  end)
end

local function plus(k)
  return function(n)
    return n + k
  end
end

local function times(k)
  return function(n)
    return n * k
  end
end

local cases = {
  {
    "changes: subscriber before the changes",
    function(ctx)
      return Effect.gen(function(run)
        local ref = run(SubscriptionRef.make(0))
        local fiber = run(Effect.fork(emitter(ctx, "A", ref, 4)))
        run(Effect.sleep(100))
        run(SubscriptionRef.set(ref, 1))
        run(Effect.sleep(100))
        run(SubscriptionRef.update(ref, plus(10)))
        run(Effect.sleep(100))
        run(SubscriptionRef.set(ref, 2))
        run(fiber:join())
      end)
    end,
  },
  {
    "changes: subscriber after two changes",
    function(ctx)
      return Effect.gen(function(run)
        local ref = run(SubscriptionRef.make(0))
        run(SubscriptionRef.set(ref, 1))
        run(SubscriptionRef.set(ref, 2))
        local fiber = run(Effect.fork(emitter(ctx, "B", ref, 3)))
        run(Effect.sleep(100))
        run(SubscriptionRef.set(ref, 3))
        run(Effect.sleep(100))
        run(SubscriptionRef.set(ref, 4))
        run(fiber:join())
      end)
    end,
  },
  {
    "changes: two subscribers, before and after a change",
    function(ctx)
      return Effect.gen(function(run)
        local ref = run(SubscriptionRef.make("a"))
        local early = run(Effect.fork(emitter(ctx, "early", ref, 3)))
        run(Effect.sleep(100))
        run(SubscriptionRef.set(ref, "b"))
        run(Effect.sleep(50))
        local late = run(Effect.fork(emitter(ctx, "late", ref, 2)))
        run(Effect.sleep(50))
        run(SubscriptionRef.set(ref, "c"))
        run(early:join())
        run(late:join())
      end)
    end,
  },
  {
    "changes: a slow subscriber gets the waiting values in one chunk",
    function(ctx)
      return Effect.gen(function(run)
        local ref = run(SubscriptionRef.make(0))
        local stream = Stream.take(SubscriptionRef.changes(ref), 4)
        local fiber = run(Effect.fork(Stream.runForEachArray(stream, function(chunk)
          return Effect.flatMap(ctx.log("emit " .. show(chunk)), function()
            return Effect.sleep(100)
          end)
        end)))
        run(Effect.sleep(10))
        run(SubscriptionRef.set(ref, 1))
        run(Effect.sleep(10))
        run(SubscriptionRef.set(ref, 2))
        run(Effect.sleep(10))
        run(SubscriptionRef.set(ref, 3))
        run(fiber:join())
      end)
    end,
  },
  {
    "changes: setting the same value publishes it again",
    function(ctx)
      return Effect.gen(function(run)
        local ref = run(SubscriptionRef.make(5))
        local fiber = run(Effect.fork(emitter(ctx, "A", ref, 3)))
        run(Effect.sleep(100))
        run(SubscriptionRef.set(ref, 5))
        run(Effect.sleep(100))
        run(SubscriptionRef.set(ref, 5))
        run(fiber:join())
      end)
    end,
  },
  {
    "changes: each run subscribes anew",
    function(ctx)
      return Effect.gen(function(run)
        local ref = run(SubscriptionRef.make(1))
        local changes = SubscriptionRef.changes(ref)
        local first = run(Stream.runCollect(Stream.take(changes, 1)))
        run(ctx.log("first run " .. show(first)))
        run(SubscriptionRef.set(ref, 2))
        local second = run(Stream.runCollect(Stream.take(changes, 1)))
        run(ctx.log("second run " .. show(second)))
      end)
    end,
  },
  {
    "changes: subscriber during a running updateEffect",
    function(ctx)
      return Effect.gen(function(run)
        local ref = run(SubscriptionRef.make("old"))
        local upd = run(Effect.fork(SubscriptionRef.updateEffect(ref, function()
          return Effect.sleep(100):as("new")
        end)))
        run(Effect.sleep(50))
        local fiber = run(Effect.fork(emitter(ctx, "A", ref, 2)))
        run(upd:join())
        run(fiber:join())
      end)
    end,
  },
  {
    "changes: nil values",
    function(ctx)
      return Effect.gen(function(run)
        local ref = run(SubscriptionRef.make(nil))
        local fiber = run(Effect.fork(emitter(ctx, "A", ref, 3)))
        run(Effect.sleep(100))
        run(SubscriptionRef.set(ref, 1))
        run(Effect.sleep(100))
        run(SubscriptionRef.set(ref, nil))
        run(fiber:join())
      end)
    end,
  },
  {
    "two updateEffects run one after the other",
    function(ctx)
      return Effect.gen(function(run)
        local ref = run(SubscriptionRef.make(0))
        local seen = { n = 0 }
        local sub = run(Effect.fork(watcher(ref, seen)))
        local function slow(name, add)
          return SubscriptionRef.updateEffect(ref, function(n)
            return Effect.flatMap(ctx.log(name .. " sees " .. n), function()
              return Effect.sleep(100):as(n + add)
            end)
          end)
        end
        local a = run(Effect.fork(slow("a", 1)))
        local b = run(Effect.fork(slow("b", 10)))
        run(b:join())
        local value = SubscriptionRef.getUnsafe(ref)
        run(ctx.log("b done, value " .. value .. ", a " .. H.exitStr(a.exit)))
        run(Effect.sleep(10))
        run(sub:interrupt())
        run(ctx.log("seen " .. show(seen)))
      end)
    end,
  },
  {
    "set waits for a running updateEffect",
    function(ctx)
      return Effect.gen(function(run)
        local ref = run(SubscriptionRef.make(0))
        local seen = { n = 0 }
        local sub = run(Effect.fork(watcher(ref, seen)))
        run(Effect.fork(SubscriptionRef.updateEffect(ref, function(n)
          return Effect.sleep(100):as(n + 1)
        end)))
        run(Effect.sleep(50))
        run(SubscriptionRef.set(ref, 100))
        run(ctx.log("set done, value " .. SubscriptionRef.getUnsafe(ref)))
        run(Effect.sleep(10))
        run(sub:interrupt())
        run(ctx.log("seen " .. show(seen)))
      end)
    end,
  },
  {
    "get doesn't wait for a running update",
    function(ctx)
      return Effect.gen(function(run)
        local ref = run(SubscriptionRef.make("old"))
        run(Effect.fork(SubscriptionRef.updateEffect(ref, function()
          return Effect.sleep(100):as("new")
        end)))
        run(Effect.sleep(50))
        local got = run(SubscriptionRef.get(ref))
        run(ctx.log("get " .. show(got) .. ", getUnsafe " .. show(SubscriptionRef.getUnsafe(ref))))
        run(Effect.sleep(100))
        got = run(SubscriptionRef.get(ref))
        run(ctx.log("get " .. show(got) .. ", getUnsafe " .. show(SubscriptionRef.getUnsafe(ref))))
      end)
    end,
  },
  {
    "an interrupted updateEffect changes nothing, and the next update runs",
    function(ctx)
      return Effect.gen(function(run)
        local ref = run(SubscriptionRef.make(1))
        local seen = { n = 0 }
        local sub = run(Effect.fork(watcher(ref, seen)))
        local slow = run(Effect.fork(SubscriptionRef.updateEffect(ref, function()
          return Effect.never
        end)))
        local queued = run(Effect.fork(SubscriptionRef.updateAndGet(ref, plus(10))))
        run(Effect.sleep(50))
        local done = tostring(queued.exit ~= nil)
        run(ctx.log("queued done: " .. done .. ", value " .. SubscriptionRef.getUnsafe(ref)))
        run(slow:interrupt())
        run(ctx.log("slow " .. H.exitStr(run(slow:await()))))
        run(ctx.log("queued " .. H.exitStr(run(queued:await()))))
        run(ctx.log("value " .. SubscriptionRef.getUnsafe(ref)))
        run(Effect.sleep(10))
        run(sub:interrupt())
        run(ctx.log("seen " .. show(seen)))
      end)
    end,
  },
  {
    "make, getUnsafe and isSubscriptionRef",
    function(ctx)
      return Effect.gen(function(run)
        local ref = run(SubscriptionRef.make(42))
        local plain = run(Ref.make(42))
        local is = SubscriptionRef.isSubscriptionRef
        run(ctx.log("getUnsafe " .. show(SubscriptionRef.getUnsafe(ref))))
        run(ctx.log("get " .. show(run(SubscriptionRef.get(ref)))))
        run(ctx.log("isSubscriptionRef ref " .. tostring(is(ref))))
        run(ctx.log("isSubscriptionRef {} " .. tostring(is({}))))
        run(ctx.log("isSubscriptionRef Ref " .. tostring(is(plain))))
        run(ctx.log("isSubscriptionRef 42 " .. tostring(is(42))))
        local make = SubscriptionRef.make(0)
        local r1 = run(make)
        local r2 = run(make)
        run(SubscriptionRef.set(r1, 1))
        local same = rawequal(r1, r2) and "same" or "two refs"
        local values = SubscriptionRef.getUnsafe(r1) .. " " .. SubscriptionRef.getUnsafe(r2)
        run(ctx.log("one make, two runs: " .. same .. ", " .. values))
      end)
    end,
  },
}

local expected = {
  ["changes: subscriber before the changes"] = {
    "t=0 A emit [0]",
    "t=100 A emit [1]",
    "t=200 A emit [11]",
    "t=300 A emit [2]",
    "t=300 end Success(nil)",
  },
  -- The replay holds only the last value.
  ["changes: subscriber after two changes"] = {
    "t=0 B emit [2]",
    "t=100 B emit [3]",
    "t=200 B emit [4]",
    "t=200 end Success(nil)",
  },
  ["changes: two subscribers, before and after a change"] = {
    't=0 early emit ["a"]',
    't=100 early emit ["b"]',
    't=150 late emit ["b"]',
    't=200 early emit ["c"]',
    't=200 late emit ["c"]',
    "t=200 end Success(nil)",
  },
  ["changes: a slow subscriber gets the waiting values in one chunk"] = {
    "t=0 emit [0]",
    "t=100 emit [1,2,3]",
    "t=200 end Success(nil)",
  },
  ["changes: setting the same value publishes it again"] = {
    "t=0 A emit [5]",
    "t=100 A emit [5]",
    "t=200 A emit [5]",
    "t=200 end Success(nil)",
  },
  ["changes: each run subscribes anew"] = {
    "t=0 first run [1]",
    "t=0 second run [2]",
    "t=0 end Success(nil)",
  },
  ["changes: subscriber during a running updateEffect"] = {
    't=50 A emit ["old"]',
    't=100 A emit ["new"]',
    "t=100 end Success(nil)",
  },
  ["changes: nil values"] = {
    "t=0 A emit [nil]",
    "t=100 A emit [1]",
    "t=200 A emit [nil]",
    "t=200 end Success(nil)",
  },
  ["two updateEffects run one after the other"] = {
    "t=0 a sees 0",
    "t=100 b sees 1",
    "t=200 b done, value 11, a Success(nil)",
    "t=210 seen [0,1,11]",
    "t=210 end Success(nil)",
  },
  ["set waits for a running updateEffect"] = {
    "t=100 set done, value 100",
    "t=110 seen [0,1,100]",
    "t=110 end Success(nil)",
  },
  ["get doesn't wait for a running update"] = {
    't=50 get "old", getUnsafe "old"',
    't=150 get "new", getUnsafe "new"',
    "t=150 end Success(nil)",
  },
  ["an interrupted updateEffect changes nothing, and the next update runs"] = {
    "t=50 queued done: false, value 1",
    "t=50 slow Failure[Interrupt]",
    "t=50 queued Success(11)",
    "t=50 value 11",
    "t=60 seen [1,11]",
    "t=60 end Success(nil)",
  },
  ["make, getUnsafe and isSubscriptionRef"] = {
    "t=0 getUnsafe 42",
    "t=0 get 42",
    "t=0 isSubscriptionRef ref true",
    "t=0 isSubscriptionRef {} false",
    "t=0 isSubscriptionRef Ref false",
    "t=0 isSubscriptionRef 42 false",
    "t=0 one make, two runs: two refs, 1 0",
    "t=0 end Success(nil)",
  },
}

local function some(f)
  return function(n)
    return Option.some(f(n))
  end
end

local function none()
  return Option.none()
end

local function boom()
  return Effect.fail("boom")
end

local function succeedWith(f)
  return function(n)
    return Effect.succeed(f(n))
  end
end

--- Each form on a ref holding 10, with a subscriber running: its exit, the
--- value after it, and every value the subscriber saw.
local forms = {
  {
    "set",
    function(ref)
      return SubscriptionRef.set(ref, 20)
    end,
    "exit Success(nil), value 20, seen [10,20]",
  },
  {
    "getAndSet",
    function(ref)
      return SubscriptionRef.getAndSet(ref, 20)
    end,
    "exit Success(10), value 20, seen [10,20]",
  },
  {
    "setAndGet",
    function(ref)
      return SubscriptionRef.setAndGet(ref, 20)
    end,
    "exit Success(20), value 20, seen [10,20]",
  },
  {
    "update",
    function(ref)
      return SubscriptionRef.update(ref, times(2))
    end,
    "exit Success(nil), value 20, seen [10,20]",
  },
  {
    "getAndUpdate",
    function(ref)
      return SubscriptionRef.getAndUpdate(ref, times(2))
    end,
    "exit Success(10), value 20, seen [10,20]",
  },
  {
    "updateAndGet",
    function(ref)
      return SubscriptionRef.updateAndGet(ref, times(2))
    end,
    "exit Success(20), value 20, seen [10,20]",
  },
  {
    "modify",
    function(ref)
      return SubscriptionRef.modify(ref, function(n)
        return "was " .. n, n * 2
      end)
    end,
    'exit Success("was 10"), value 20, seen [10,20]',
  },
  {
    "updateEffect",
    function(ref)
      return SubscriptionRef.updateEffect(ref, succeedWith(plus(5)))
    end,
    "exit Success(nil), value 15, seen [10,15]",
  },
  {
    "getAndUpdateEffect",
    function(ref)
      return SubscriptionRef.getAndUpdateEffect(ref, succeedWith(plus(5)))
    end,
    "exit Success(10), value 15, seen [10,15]",
  },
  {
    "updateAndGetEffect",
    function(ref)
      return SubscriptionRef.updateAndGetEffect(ref, succeedWith(plus(5)))
    end,
    "exit Success(15), value 15, seen [10,15]",
  },
  {
    "modifyEffect",
    function(ref)
      return SubscriptionRef.modifyEffect(ref, function(n)
        return Effect.succeed({ "was " .. n, n + 5 })
      end)
    end,
    'exit Success("was 10"), value 15, seen [10,15]',
  },
  {
    "updateSome some",
    function(ref)
      return SubscriptionRef.updateSome(ref, some(times(2)))
    end,
    "exit Success(nil), value 20, seen [10,20]",
  },
  {
    "updateSome none",
    function(ref)
      return SubscriptionRef.updateSome(ref, none)
    end,
    "exit Success(nil), value 10, seen [10]",
  },
  {
    "getAndUpdateSome some",
    function(ref)
      return SubscriptionRef.getAndUpdateSome(ref, some(times(2)))
    end,
    "exit Success(10), value 20, seen [10,20]",
  },
  {
    "getAndUpdateSome none",
    function(ref)
      return SubscriptionRef.getAndUpdateSome(ref, none)
    end,
    "exit Success(10), value 10, seen [10]",
  },
  {
    "updateSomeAndGet some",
    function(ref)
      return SubscriptionRef.updateSomeAndGet(ref, some(times(2)))
    end,
    "exit Success(20), value 20, seen [10,20]",
  },
  {
    "updateSomeAndGet none",
    function(ref)
      return SubscriptionRef.updateSomeAndGet(ref, none)
    end,
    "exit Success(10), value 10, seen [10]",
  },
  {
    "modifySome some",
    function(ref)
      return SubscriptionRef.modifySome(ref, function(n)
        return "was " .. n, Option.some(n * 2)
      end)
    end,
    'exit Success("was 10"), value 20, seen [10,20]',
  },
  {
    "modifySome none",
    function(ref)
      return SubscriptionRef.modifySome(ref, function(n)
        return "was " .. n, Option.none()
      end)
    end,
    'exit Success("was 10"), value 10, seen [10]',
  },
  {
    "updateSomeEffect some",
    function(ref)
      return SubscriptionRef.updateSomeEffect(ref, succeedWith(some(plus(5))))
    end,
    "exit Success(nil), value 15, seen [10,15]",
  },
  {
    "updateSomeEffect none",
    function(ref)
      return SubscriptionRef.updateSomeEffect(ref, succeedWith(none))
    end,
    "exit Success(nil), value 10, seen [10]",
  },
  {
    "getAndUpdateSomeEffect some",
    function(ref)
      return SubscriptionRef.getAndUpdateSomeEffect(ref, succeedWith(some(plus(5))))
    end,
    "exit Success(10), value 15, seen [10,15]",
  },
  {
    "getAndUpdateSomeEffect none",
    function(ref)
      return SubscriptionRef.getAndUpdateSomeEffect(ref, succeedWith(none))
    end,
    "exit Success(10), value 10, seen [10]",
  },
  {
    "updateSomeAndGetEffect some",
    function(ref)
      return SubscriptionRef.updateSomeAndGetEffect(ref, succeedWith(some(plus(5))))
    end,
    "exit Success(15), value 15, seen [10,15]",
  },
  {
    "updateSomeAndGetEffect none",
    function(ref)
      return SubscriptionRef.updateSomeAndGetEffect(ref, succeedWith(none))
    end,
    "exit Success(10), value 10, seen [10]",
  },
  {
    "modifySomeEffect some",
    function(ref)
      return SubscriptionRef.modifySomeEffect(ref, function(n)
        return Effect.succeed({ "was " .. n, Option.some(n + 5) })
      end)
    end,
    'exit Success("was 10"), value 15, seen [10,15]',
  },
  {
    "modifySomeEffect none",
    function(ref)
      return SubscriptionRef.modifySomeEffect(ref, function(n)
        return Effect.succeed({ "was " .. n, Option.none() })
      end)
    end,
    'exit Success("was 10"), value 10, seen [10]',
  },
  -- Failures: the value doesn't change, and nothing is published.
  {
    "updateEffect fails",
    function(ref)
      return SubscriptionRef.updateEffect(ref, boom)
    end,
    'exit Failure[Fail("boom")], value 10, seen [10]',
  },
  {
    "getAndUpdateEffect fails",
    function(ref)
      return SubscriptionRef.getAndUpdateEffect(ref, boom)
    end,
    'exit Failure[Fail("boom")], value 10, seen [10]',
  },
  {
    "updateAndGetEffect fails",
    function(ref)
      return SubscriptionRef.updateAndGetEffect(ref, boom)
    end,
    'exit Failure[Fail("boom")], value 10, seen [10]',
  },
  {
    "modifyEffect fails",
    function(ref)
      return SubscriptionRef.modifyEffect(ref, boom)
    end,
    'exit Failure[Fail("boom")], value 10, seen [10]',
  },
  {
    "updateSomeEffect fails",
    function(ref)
      return SubscriptionRef.updateSomeEffect(ref, boom)
    end,
    'exit Failure[Fail("boom")], value 10, seen [10]',
  },
  {
    "getAndUpdateSomeEffect fails",
    function(ref)
      return SubscriptionRef.getAndUpdateSomeEffect(ref, boom)
    end,
    'exit Failure[Fail("boom")], value 10, seen [10]',
  },
  {
    "updateSomeAndGetEffect fails",
    function(ref)
      return SubscriptionRef.updateSomeAndGetEffect(ref, boom)
    end,
    'exit Failure[Fail("boom")], value 10, seen [10]',
  },
  {
    "modifySomeEffect fails",
    function(ref)
      return SubscriptionRef.modifySomeEffect(ref, boom)
    end,
    'exit Failure[Fail("boom")], value 10, seen [10]',
  },
  {
    "updateEffect dies",
    function(ref)
      return SubscriptionRef.updateEffect(ref, function()
        return Effect.die("d")
      end)
    end,
    'exit Failure[Die("d")], value 10, seen [10]',
  },
  {
    "update throws",
    function(ref)
      return SubscriptionRef.update(ref, function()
        error("bad")
      end)
    end,
    'exit Failure[Die("bad")], value 10, seen [10]',
  },
  {
    "updateEffect after a failure",
    function(ref)
      return Effect.flatMap(Effect.exit(SubscriptionRef.updateEffect(ref, boom)), function()
        return SubscriptionRef.updateAndGet(ref, plus(1))
      end)
    end,
    "exit Success(11), value 11, seen [10,11]",
  },
}

--- The ground truth's `form`: the op on a ref holding 10, with a subscriber
--- started first and stopped after.
local function form(ctx, op)
  return Effect.gen(function(run)
    local ref = run(SubscriptionRef.make(10))
    local seen = { n = 0 }
    local sub = run(Effect.fork(watcher(ref, seen)))
    run(Effect.sleep(10))
    local exit = run(Effect.exit(op(ref)))
    local value = SubscriptionRef.getUnsafe(ref)
    run(Effect.sleep(10))
    run(sub:interrupt())
    local line = "exit " .. H.exitStr(exit) .. ", value " .. show(value)
    run(ctx.log(line .. ", seen " .. show(seen)))
  end)
end

--- A case's lines, with a time on each.
local function lines(effect)
  local ctx = H.case()
  return (ctx.run(effect(ctx)))
end

local NAMES = {
  "changes",
  "get",
  "getUnsafe",
  "set",
  "getAndSet",
  "setAndGet",
  "update",
  "getAndUpdate",
  "updateAndGet",
  "modify",
  "updateEffect",
  "getAndUpdateEffect",
  "updateAndGetEffect",
  "modifyEffect",
  "updateSome",
  "getAndUpdateSome",
  "updateSomeAndGet",
  "modifySome",
  "updateSomeEffect",
  "getAndUpdateSomeEffect",
  "updateSomeAndGetEffect",
  "modifySomeEffect",
}

-- The functions that take an `f`.
local TAKES_F = {
  "update",
  "getAndUpdate",
  "updateAndGet",
  "modify",
  "updateEffect",
  "getAndUpdateEffect",
  "updateAndGetEffect",
  "modifyEffect",
  "updateSome",
  "getAndUpdateSome",
  "updateSomeAndGet",
  "modifySome",
  "updateSomeEffect",
  "getAndUpdateSomeEffect",
  "updateSomeAndGetEffect",
  "modifySomeEffect",
}

describe("SubscriptionRef (§107.9)", function()
  for _, case in ipairs(cases) do
    local name, build = case[1], case[2]
    it(name, function()
      assert.are.same(expected[name], lines(build))
    end)
  end

  -- v4 emits [1], [2] and [3]: its publish resumes the waiting subscriber at
  -- once. Leffect's wakeups are scheduled (decision 163), so the chunks may
  -- differ; the values and the times don't.
  it("changes: three sets in a row", function()
    local ctx = H.case()
    local seen = { n = 0 }
    local result = ctx.run(Effect.gen(function(run)
      local ref = run(SubscriptionRef.make(0))
      local stream = Stream.take(SubscriptionRef.changes(ref), 4)
      local fiber = run(Effect.fork(Stream.runForEach(stream, function(a)
        return Effect.flatMap(ctx.log("got " .. a), function()
          return Effect.sync(function()
            seen.n = seen.n + 1
            seen[seen.n] = a
          end)
        end)
      end)))
      run(Effect.sleep(100))
      run(SubscriptionRef.set(ref, 1))
      run(SubscriptionRef.set(ref, 2))
      run(SubscriptionRef.set(ref, 3))
      run(fiber:join())
    end))
    assert.are.equal("[0,1,2,3]", show(seen))
    assert.are.same({
      "t=0 got 0",
      "t=100 got 1",
      "t=100 got 2",
      "t=100 got 3",
      "t=100 end Success(nil)",
    }, result)
  end)

  describe("each form", function()
    for _, case in ipairs(forms) do
      local name, op, line = case[1], case[2], case[3]
      it(name, function()
        assert.are.same(
          { "t=20 " .. line, "t=20 end Success(nil)" },
          lines(function(ctx)
            return form(ctx, op)
          end)
        )
      end)
    end
  end)

  describe("Lua's checks", function()
    it("has every function as a method, and changes is a stream", function()
      local ref = Effect.runSync(SubscriptionRef.make(1))
      for _, name in ipairs(NAMES) do
        assert.are.equal(SubscriptionRef[name], ref[name], name)
      end
      assert.is_true(Stream.isStream(ref:changes()))
      assert.are.equal(1, ref:getUnsafe())
      assert.is_false(SubscriptionRef.isSubscriptionRef(SynchronizedRef.makeUnsafe(1)))
    end)

    it("raises at the caller on a non-SubscriptionRef or a non-function", function()
      local ref = Effect.runSync(SubscriptionRef.make(1))
      -- No tail calls below: the raise names the caller's line.
      for _, name in ipairs(NAMES) do
        local f = SubscriptionRef[name]
        local ok, err = pcall(function()
          local _ = f(1, function() end)
        end)
        assert.is_false(ok)
        assert.are.equal(
          "SubscriptionRef." .. name .. ": expected a SubscriptionRef, got 1",
          tostring(err):match("subscriptionref_spec%.lua:%d+: (.*)$"),
          name
        )
      end
      for _, name in ipairs(TAKES_F) do
        local f = SubscriptionRef[name]
        local ok, err = pcall(function()
          local _ = f(ref, 1)
        end)
        assert.is_false(ok)
        assert.are.equal(
          "SubscriptionRef." .. name .. ": expected a function, got 1",
          tostring(err):match("subscriptionref_spec%.lua:%d+: (.*)$"),
          name
        )
      end
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        SubscriptionRef.changes(1)
      end, "SubscriptionRef.changes: expected a SubscriptionRef, got 1")
    end)

    -- What a bad `f` does: a defect, with the value unchanged and nothing
    -- published.
    local bad = {
      {
        "modify with one value",
        function(ref)
          return SubscriptionRef.modify(ref, function()
            return "only one"
          end)
        end,
        "SubscriptionRef.modify: f must return the result and the new value",
      },
      {
        "modifySome without an Option",
        function(ref)
          return SubscriptionRef.modifySome(ref, function()
            ---@diagnostic disable-next-line: return-type-mismatch
            return "r", 2
          end)
        end,
        "SubscriptionRef.modifySome: f must return the result and an Option",
      },
      {
        "updateSome without an Option",
        function(ref)
          return SubscriptionRef.updateSome(ref, function()
            ---@diagnostic disable-next-line: return-type-mismatch
            return 2
          end)
        end,
        "SubscriptionRef.updateSome: f must return an Option",
      },
      {
        "getAndUpdateSome without an Option",
        function(ref)
          return SubscriptionRef.getAndUpdateSome(ref, function()
            ---@diagnostic disable-next-line: return-type-mismatch
            return 2
          end)
        end,
        "SubscriptionRef.getAndUpdateSome: f must return an Option",
      },
      {
        "updateSomeAndGet without an Option",
        function(ref)
          return SubscriptionRef.updateSomeAndGet(ref, function()
            ---@diagnostic disable-next-line: return-type-mismatch
            return 2
          end)
        end,
        "SubscriptionRef.updateSomeAndGet: f must return an Option",
      },
      {
        "updateEffect without an effect",
        function(ref)
          return SubscriptionRef.updateEffect(ref, function()
            ---@diagnostic disable-next-line: return-type-mismatch
            return 2
          end)
        end,
        "SubscriptionRef.updateEffect: f must return an effect, got 2",
      },
      {
        "modifyEffect without a pair",
        function(ref)
          return SubscriptionRef.modifyEffect(ref, succeedWith(plus(1)))
        end,
        "SubscriptionRef.modifyEffect: the effect must succeed with a pair { result, newValue }, got 11",
      },
      {
        "updateSomeEffect without an Option",
        function(ref)
          return SubscriptionRef.updateSomeEffect(ref, succeedWith(plus(1)))
        end,
        "SubscriptionRef.updateSomeEffect: the effect must succeed with an Option, got 11",
      },
      {
        "modifySomeEffect without a pair",
        function(ref)
          return SubscriptionRef.modifySomeEffect(ref, succeedWith(plus(1)))
        end,
        "SubscriptionRef.modifySomeEffect: the effect must succeed with a pair { result, option }, got 11",
      },
      -- The message ends with the pair's address.
      {
        "modifySomeEffect without an Option",
        function(ref)
          return SubscriptionRef.modifySomeEffect(ref, function(n)
            return Effect.succeed({ "r", n })
          end)
        end,
        "SubscriptionRef.modifySomeEffect: the effect must succeed with a pair { result, option }, got table: ",
        true,
      },
    }
    for _, case in ipairs(bad) do
      local name, op, message, prefixOnly = case[1], case[2], case[3], case[4]
      it(name .. " is a defect, and changes nothing", function()
        local result = lines(function(ctx)
          return form(ctx, op)
        end)
        local head, tail = 't=20 exit Failure[Die("' .. message, '")], value 10, seen [10]'
        if prefixOnly then
          assert.are.equal(head, result[1]:sub(1, #head))
          assert.are.equal(tail, result[1]:sub(-#tail))
        else
          assert.are.equal(head .. tail, result[1])
        end
        assert.are.same({ "t=20 end Success(nil)" }, { result[2], result[3] })
      end)
    end
  end)
end)
