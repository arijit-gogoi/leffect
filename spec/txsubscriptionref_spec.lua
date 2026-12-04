-- TxSubscriptionRef (specifications/120-more-tx.md §120.2). The expected
-- lines are the ground truth's: the TxSubscriptionRef cases of
-- m13-more.mjs, with its .out, run under effect@4.1.5 (§122). `modify`'s f
-- returns two values (§112.6).

local leffect = require("leffect")
local Effect = leffect.Effect
local Stream = leffect.Stream
local TxPubSub = require("leffect.txpubsub")
local TxQueue = require("leffect.txqueue")
local TxRef = require("leffect.txref")
local TxSubscriptionRef = require("leffect.txsubscriptionref")
local H = require("spec.stream_helpers")

local show = H.show

local function str(value)
  if type(value) == "number" then
    return show(value)
  end
  return tostring(value)
end

local cases = {
  {
    "TxSubscriptionRef: updates",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxSubscriptionRef.make(1))
        run(TxSubscriptionRef.set(r, 2))
        run(TxSubscriptionRef.update(r, function(n)
          return n + 1
        end))
        local a = run(TxSubscriptionRef.getAndSet(r, 10))
        local b = run(TxSubscriptionRef.getAndUpdate(r, function(n)
          return n + 1
        end))
        local c = run(TxSubscriptionRef.updateAndGet(r, function(n)
          return n * 2
        end))
        local m = run(TxSubscriptionRef.modify(r, function(n)
          return "was " .. str(n), n - 1
        end))
        local now = run(TxSubscriptionRef.get(r))
        local is = TxSubscriptionRef.isTxSubscriptionRef(r)
        run(
          ctx.log(
            str(a)
              .. " "
              .. str(b)
              .. " "
              .. str(c)
              .. " "
              .. m
              .. " now "
              .. str(now)
              .. " is "
              .. str(is)
          )
        )
      end)
    end,
    {
      "t=0 3 10 22 was 22 now 21 is true",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxSubscriptionRef: changes",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local r = run(TxSubscriptionRef.make(0))
        run(TxSubscriptionRef.set(r, 1))
        local q = run(TxSubscriptionRef.changes(r))
        run(TxSubscriptionRef.set(r, 2))
        run(TxSubscriptionRef.set(r, 2))
        run(ctx.log("changes " .. show(run(TxQueue.takeAll(q)))))
      end))
    end,
    {
      "t=0 changes [1,2,2]",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxSubscriptionRef: changesStream",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxSubscriptionRef.make("a"))
        local f =
          run(Effect.fork(Stream.runCollect(Stream.take(TxSubscriptionRef.changesStream(r), 3))))
        run(Effect.sleep(100))
        run(TxSubscriptionRef.set(r, "b"))
        run(Effect.sleep(100))
        run(TxSubscriptionRef.set(r, "c"))
        local got = run(f:join())
        run(
          ctx.log(
            "stream " .. show(got) .. " subscribers " .. str(r._pubsub._subscribersRef.value.n)
          )
        )
      end)
    end,
    {
      't=200 stream ["a","b","c"] subscribers 0',
      "t=200 end Success(nil)",
    },
  },
}

local function lines(build)
  local ctx = H.case()
  return (ctx.run(build(ctx)))
end

local NAMES = {
  "get",
  "set",
  "update",
  "modify",
  "getAndSet",
  "getAndUpdate",
  "updateAndGet",
  "changes",
  "changesStream",
}

describe("TxSubscriptionRef (§120.2)", function()
  for _, case in ipairs(cases) do
    local name, build, expected = case[1], case[2], case[3]
    it(name, function()
      assert.are.same(expected, lines(build))
    end)
  end

  describe("Lua's forms", function()
    it("has every function as a method, and private fields", function()
      local r = Effect.runSync(TxSubscriptionRef.make(5))
      for _, name in ipairs(NAMES) do
        assert.are.equal(TxSubscriptionRef[name], r[name], name)
      end
      assert.is_true(TxRef.isTxRef(r._ref))
      assert.is_true(TxPubSub.isTxPubSub(r._pubsub))
      assert.are.equal("unbounded", r._pubsub.strategy)
      assert.are.equal(5, Effect.runSync(r:get()))
      Effect.runSync(r:set(nil))
      assert.is_nil(Effect.runSync(r:get()))
    end)

    it("changes the value and publishes it in one transaction", function()
      local r = Effect.runSync(TxSubscriptionRef.make(1))
      local exit = Effect.runSyncExit(Effect.tx(Effect.flatMap(r:set(2), function()
        return Effect.fail("x")
      end)))
      assert.are.equal('Failure[Fail("x")]', H.exitStr(exit))
      assert.are.equal(1, r._ref.value)
      assert.are.equal(0, r._ref.version)
    end)

    it("dies when modify's f returns one value", function()
      local r = Effect.runSync(TxSubscriptionRef.make(1))
      local exit = Effect.runSyncExit(r:modify(function()
        return 1
      end))
      assert.are.equal(
        'Failure[Die("TxSubscriptionRef.modify: f must return the result and the new value")]',
        H.exitStr(exit)
      )
      assert.are.equal(1, r._ref.value)
    end)

    it("raises at the caller on bad arguments", function()
      local function message(f)
        local ok, err = pcall(f)
        assert.is_false(ok)
        return tostring(err):match("txsubscriptionref_spec%.lua:%d+: (.*)$")
      end
      for _, name in ipairs(NAMES) do
        local f = TxSubscriptionRef[name]
        assert.are.equal(
          "TxSubscriptionRef." .. name .. ": expected a TxSubscriptionRef, got 1",
          message(function()
            local _ = f(1, function() end)
          end),
          name
        )
      end
      local r = Effect.runSync(TxSubscriptionRef.make(1))
      for _, name in ipairs({ "update", "modify", "getAndUpdate", "updateAndGet" }) do
        local f = TxSubscriptionRef[name]
        assert.are.equal(
          "TxSubscriptionRef." .. name .. ": expected a function, got 1",
          message(function()
            local _ = f(r, 1)
          end),
          name
        )
      end
    end)
  end)
end)
