-- TxPubSub (specifications/120-more-tx.md §120.1). The expected lines are
-- the ground truth's: the TxPubSub cases of m13-more.mjs, with its .out,
-- run under effect@4.1.5 (§122). v4's Infinity is math.huge, a list's
-- length is its n, and v4's internal TxRefs are private fields (§112.6).

local leffect = require("leffect")
local Effect = leffect.Effect
local Exit = leffect.Exit
local Scope = leffect.Scope
local TxPubSub = require("leffect.txpubsub")
local TxQueue = require("leffect.txqueue")
local H = require("spec.stream_helpers")

local show = H.show

local function str(value)
  if type(value) == "number" then
    if value == math.huge then
      return "Infinity"
    end
    return show(value)
  end
  return tostring(value)
end

local function exitOf(run, effect)
  return H.exitStr(run(Effect.exit(effect)))
end

local cases = {
  {
    "TxPubSub: unbounded",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local p = run(TxPubSub.unbounded())
        run(ctx.log("no subscribers publish " .. str(run(TxPubSub.publish(p, 0)))))
        local a = run(TxPubSub.subscribe(p))
        local b = run(TxPubSub.subscribe(p))
        local one = run(TxPubSub.publish(p, 1))
        local all = run(TxPubSub.publishAll(p, { 2, 3 }))
        run(ctx.log("publish " .. str(one) .. " publishAll " .. str(all)))
        local size = run(TxPubSub.size(p))
        local empty = run(TxPubSub.isEmpty(p))
        local full = run(TxPubSub.isFull(p))
        run(
          ctx.log(
            "size "
              .. str(size)
              .. " empty "
              .. str(empty)
              .. " full "
              .. str(full)
              .. " capacity "
              .. str(TxPubSub.capacity(p))
          )
        )
        local fromA = run(TxQueue.takeAll(a))
        local fromB = run(TxQueue.takeN(b, 1))
        local size2 = run(TxPubSub.size(p))
        local nonEmpty = run(TxPubSub.isNonEmpty(p))
        run(
          ctx.log(
            "a "
              .. show(fromA)
              .. " b "
              .. show(fromB)
              .. " size "
              .. str(size2)
              .. " nonEmpty "
              .. str(nonEmpty)
          )
        )
        local c = run(TxPubSub.subscribe(p))
        run(TxPubSub.publish(p, 4))
        run(ctx.log("late c " .. show(run(TxQueue.takeAll(c)))))
        run(ctx.log("is " .. str(TxPubSub.isTxPubSub(p)) .. " " .. str(TxPubSub.isTxPubSub(a))))
      end))
    end,
    {
      "t=0 no subscribers publish true",
      "t=0 publish true publishAll true",
      "t=0 size 3 empty false full false capacity Infinity",
      "t=0 a [1,2,3] b [1] size 2 nonEmpty true",
      "t=0 late c [4]",
      "t=0 is true false",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxPubSub: bounded publish waits for every subscriber",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local p = run(TxPubSub.bounded(1))
        local a = run(TxPubSub.subscribe(p))
        local b = run(TxPubSub.subscribe(p))
        run(TxPubSub.publish(p, 1))
        run(ctx.log("full " .. str(run(TxPubSub.isFull(p)))))
        local f = run(Effect.fork(Effect.flatMap(TxPubSub.publish(p, 2), function(ok)
          return ctx.log("publish 2 " .. str(ok))
        end)))
        run(Effect.sleep(100))
        run(ctx.log("a takes " .. str(run(TxQueue.take(a)))))
        run(Effect.sleep(100))
        run(ctx.log("b takes " .. str(run(TxQueue.take(b)))))
        run(f:join())
        local fromA = run(TxQueue.takeAll(a))
        run(ctx.log("a " .. show(fromA) .. " b " .. show(run(TxQueue.takeAll(b)))))
      end))
    end,
    {
      "t=0 full true",
      "t=100 a takes 1",
      "t=200 b takes 1",
      "t=200 publish 2 true",
      "t=200 a [2] b [2]",
      "t=200 end Success(nil)",
    },
  },
  {
    "TxPubSub: dropping and sliding",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local d = run(TxPubSub.dropping(1))
        local a = run(TxPubSub.subscribe(d))
        local b = run(TxPubSub.subscribe(d))
        run(TxPubSub.publish(d, 1))
        run(TxQueue.take(a))
        local ok = run(TxPubSub.publish(d, 2))
        local fromA = run(TxQueue.takeAll(a))
        local fromB = run(TxQueue.takeAll(b))
        run(ctx.log("dropping publish " .. str(ok) .. " a " .. show(fromA) .. " b " .. show(fromB)))
        local all = run(TxPubSub.publishAll(d, { 3, 4 }))
        run(ctx.log("dropping publishAll " .. str(all) .. " a " .. show(run(TxQueue.takeAll(a)))))
        local s = run(TxPubSub.sliding(2))
        local c = run(TxPubSub.subscribe(s))
        local slid = run(TxPubSub.publishAll(s, { 1, 2, 3 }))
        run(ctx.log("sliding publishAll " .. str(slid) .. " c " .. show(run(TxQueue.takeAll(c)))))
      end))
    end,
    {
      "t=0 dropping publish false a [2] b [1]",
      "t=0 dropping publishAll false a [3]",
      "t=0 sliding publishAll true c [2,3]",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxPubSub: a closed scope unsubscribes",
    function(ctx)
      return Effect.gen(function(run)
        local p = run(TxPubSub.unbounded())
        local scope = run(Scope.make())
        local a = run(Scope.provide(TxPubSub.subscribe(p), scope))
        run(TxPubSub.publish(p, 1))
        run(Scope.close(scope, Exit.void))
        local take = exitOf(run, TxQueue.take(a))
        run(
          ctx.log(
            "subscribers "
              .. str(p._subscribersRef.value.n)
              .. " a state "
              .. a.stateRef.value._tag
              .. " take "
              .. take
          )
        )
      end)
    end,
    {
      "t=0 subscribers 0 a state Done take Failure[Interrupt]",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxPubSub: shutdown",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local p = run(TxPubSub.unbounded())
        local a = run(TxPubSub.subscribe(p))
        local w = run(Effect.fork(Effect.flatMap(TxPubSub.awaitShutdown(p), function()
          return ctx.log("awaitShutdown done")
        end)))
        run(TxPubSub.publish(p, 1))
        run(Effect.sleep(50))
        run(TxPubSub.shutdown(p))
        local shut = run(TxPubSub.isShutdown(p))
        local one = run(TxPubSub.publish(p, 2))
        local all = run(TxPubSub.publishAll(p, { 3 }))
        local take = exitOf(run, TxQueue.take(a))
        run(
          ctx.log(
            "isShutdown "
              .. str(shut)
              .. " publish "
              .. str(one)
              .. " publishAll "
              .. str(all)
              .. " take "
              .. take
          )
        )
        run(w:join())
        local b = run(Effect.exit(TxPubSub.subscribe(p)))
        local state = b._tag == "Success" and b.value.stateRef.value._tag or ""
        run(ctx.log("subscribe after shutdown " .. b._tag .. " " .. state))
        run(TxPubSub.shutdown(p))
        run(ctx.log("shutdown twice ok"))
      end))
    end,
    {
      "t=50 isShutdown true publish false publishAll false take Failure[Interrupt]",
      "t=50 awaitShutdown done",
      "t=50 subscribe after shutdown Success Open",
      "t=50 shutdown twice ok",
      "t=50 end Success(nil)",
    },
  },
}

local function lines(build)
  local ctx = H.case()
  return (ctx.run(build(ctx)))
end

local NAMES = {
  "capacity",
  "size",
  "isEmpty",
  "isNonEmpty",
  "isFull",
  "isShutdown",
  "publish",
  "publishAll",
  "subscribe",
  "acquireSubscriber",
  "releaseSubscriber",
  "shutdown",
  "awaitShutdown",
}

describe("TxPubSub (§120.1)", function()
  for _, case in ipairs(cases) do
    local name, build, expected = case[1], case[2], case[3]
    it(name, function()
      assert.are.same(expected, lines(build))
    end)
  end

  describe("Lua's forms", function()
    it("has every function as a method, v4's public field, and private TxRefs", function()
      local p = Effect.runSync(TxPubSub.sliding(3))
      for _, name in ipairs(NAMES) do
        assert.are.equal(TxPubSub[name], p[name], name)
      end
      assert.are.equal("sliding", p.strategy)
      assert.are.equal(3, p:capacity())
      assert.are.equal(0, p._subscribersRef.value.n)
      assert.is_false(p._shutdownRef.value)
    end)

    it("subscribes inside a transaction with acquireSubscriber and releaseSubscriber", function()
      local p = Effect.runSync(TxPubSub.dropping(2))
      local q = Effect.runSync(Effect.tx(TxPubSub.acquireSubscriber(p)))
      assert.are.equal("dropping", q.strategy)
      assert.are.equal(2, q.capacity)
      Effect.runSync(p:publish("x"))
      assert.are.equal("x", Effect.runSync(TxQueue.take(q)))
      Effect.runSync(Effect.tx(TxPubSub.releaseSubscriber(p, q)))
      assert.are.equal(0, p._subscribersRef.value.n)
      assert.are.equal("Done", q.stateRef.value._tag)
    end)

    it("publishes nothing after a shutdown, even to a later subscriber", function()
      local p = Effect.runSync(TxPubSub.unbounded())
      Effect.runSync(p:shutdown())
      assert.is_false(Effect.runSync(p:publish(1)))
      assert.is_false(Effect.runSync(p:publishAll({ 1 })))
      local late = Effect.runSync(Effect.tx(p:acquireSubscriber()))
      assert.is_false(Effect.runSync(p:publish(2)))
      assert.are.equal("Open", late.stateRef.value._tag)
      assert.are.equal(0, Effect.runSync(TxQueue.size(late)))
    end)

    it("copies publishAll's list when it is called", function()
      local p = Effect.runSync(TxPubSub.unbounded())
      local list = { 1, 2 }
      local result = Effect.runSync(Effect.scoped(Effect.gen(function(run)
        local q = run(TxPubSub.subscribe(p))
        local publish = TxPubSub.publishAll(p, list)
        list[1] = 9
        run(publish)
        return run(TxQueue.takeAll(q))
      end)))
      assert.are.equal("[1,2]", show(result))
    end)

    it("raises at the caller on bad arguments", function()
      local function message(f)
        local ok, err = pcall(f)
        assert.is_false(ok)
        return tostring(err):match("txpubsub_spec%.lua:%d+: (.*)$")
      end
      for _, name in ipairs(NAMES) do
        local f = TxPubSub[name]
        assert.are.equal(
          "TxPubSub." .. name .. ": expected a TxPubSub, got 1",
          message(function()
            local _ = f(1, {})
          end),
          name
        )
      end
      for _, name in ipairs({ "bounded", "dropping", "sliding" }) do
        local f = TxPubSub[name]
        for _, bad in ipairs({ -1, 1.5, "x" }) do
          assert.are.equal(
            "TxPubSub."
              .. name
              .. ": the capacity must be a non-negative integer or math.huge, got "
              .. tostring(bad),
            message(function()
              local _ = f(bad)
            end),
            name
          )
        end
      end
      local p = Effect.runSync(TxPubSub.unbounded())
      assert.are.equal(
        "TxPubSub.publishAll: expected a list, got 1",
        message(function()
          ---@diagnostic disable-next-line: param-type-mismatch
          local _ = TxPubSub.publishAll(p, 1)
        end)
      )
      assert.are.equal(
        "TxPubSub.releaseSubscriber: expected a TxQueue, got 1",
        message(function()
          ---@diagnostic disable-next-line: param-type-mismatch
          local _ = TxPubSub.releaseSubscriber(p, 1)
        end)
      )
    end)
  end)
end)
