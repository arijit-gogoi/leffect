-- TxSemaphore (specifications/114-txref.md §115.2). The expected lines are
-- the ground truth's: m13-prims.mjs and its .out, run under effect@4.1.5
-- (§122). v4's public field `capacity` is private here (decision 201), so
-- "TxSemaphore: counts" doesn't log it.

local leffect = require("leffect")
local Effect = leffect.Effect
local Semaphore = leffect.Semaphore
local TxRef = require("leffect.txref")
local TxSemaphore = require("leffect.txsemaphore")
local H = require("spec.stream_helpers")

local show = H.show

local function str(value)
  if type(value) == "number" then
    return show(value)
  end
  return tostring(value)
end

local function andThen(first, second)
  return Effect.flatMap(first, function()
    return second
  end)
end

local cases = {
  {
    "TxSemaphore: counts",
    function(ctx)
      return Effect.gen(function(run)
        local s = run(TxSemaphore.make(2))
        local available = run(TxSemaphore.available(s))
        run(
          ctx.log(
            "available " .. str(available) .. " capacity " .. str(run(TxSemaphore.capacity(s)))
          )
        )
        run(TxSemaphore.acquire(s))
        run(ctx.log("after acquire " .. str(run(TxSemaphore.available(s)))))
        run(TxSemaphore.release(s))
        run(TxSemaphore.release(s))
        run(ctx.log("release past capacity " .. str(run(TxSemaphore.available(s)))))
        run(TxSemaphore.acquireN(s, 2))
        run(TxSemaphore.releaseN(s, 5))
        run(ctx.log("releaseN past capacity " .. str(run(TxSemaphore.available(s)))))
        local a = run(TxSemaphore.tryAcquire(s))
        local b = run(TxSemaphore.tryAcquire(s))
        local c = run(TxSemaphore.tryAcquire(s))
        run(ctx.log("try " .. str(a) .. " " .. str(b) .. " " .. str(c)))
        run(TxSemaphore.releaseN(s, 2))
        local x = run(TxSemaphore.tryAcquireN(s, 3))
        local y = run(TxSemaphore.tryAcquireN(s, 2))
        run(
          ctx.log(
            "tryN " .. str(x) .. " " .. str(y) .. " left " .. str(run(TxSemaphore.available(s)))
          )
        )
        run(ctx.log("is " .. str(TxSemaphore.isTxSemaphore(s))))
      end)
    end,
    {
      "t=0 available 2 capacity 2",
      "t=0 after acquire 1",
      "t=0 release past capacity 2",
      "t=0 releaseN past capacity 2",
      "t=0 try true true false",
      "t=0 tryN false true left 0",
      "t=0 is true",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxSemaphore: argument checks",
    function(ctx)
      return Effect.gen(function(run)
        run(ctx.log("make(-1) " .. H.exitStr(run(Effect.exit(TxSemaphore.make(-1))))))
        local z = run(TxSemaphore.make(0))
        run(ctx.log("make(0) available " .. str(run(TxSemaphore.available(z)))))
        local s = run(TxSemaphore.make(2))
        run(ctx.log("acquireN(0) " .. H.exitStr(run(Effect.exit(TxSemaphore.acquireN(s, 0))))))
        run(
          ctx.log("tryAcquireN(-1) " .. H.exitStr(run(Effect.exit(TxSemaphore.tryAcquireN(s, -1)))))
        )
        run(ctx.log("releaseN(0) " .. H.exitStr(run(Effect.exit(TxSemaphore.releaseN(s, 0))))))
        local f = run(TxSemaphore.make(1.5))
        run(TxSemaphore.acquire(f))
        local left = run(TxSemaphore.available(f))
        run(
          ctx.log(
            "1.5 after acquire " .. str(left) .. " try " .. str(run(TxSemaphore.tryAcquire(f)))
          )
        )
      end)
    end,
    {
      't=0 make(-1) Failure[Die("Permits must be non-negative")]',
      "t=0 make(0) available 0",
      't=0 acquireN(0) Failure[Die("Number of permits must be positive")]',
      't=0 tryAcquireN(-1) Failure[Die("Number of permits must be positive")]',
      't=0 releaseN(0) Failure[Die("Number of permits must be positive")]',
      "t=0 1.5 after acquire 0.5 try true",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxSemaphore: acquire waits",
    function(ctx)
      return Effect.gen(function(run)
        local s = run(TxSemaphore.make(1))
        run(TxSemaphore.acquire(s))
        local a = run(Effect.fork(andThen(TxSemaphore.acquire(s), ctx.log("a acquired"))))
        local b = run(Effect.fork(andThen(TxSemaphore.acquire(s), ctx.log("b acquired"))))
        run(Effect.sleep(100))
        run(TxSemaphore.release(s))
        run(ctx.log("released"))
        run(Effect.sleep(100))
        run(TxSemaphore.release(s))
        run(a:join())
        run(b:join())
      end)
    end,
    {
      "t=100 released",
      "t=100 a acquired",
      "t=200 b acquired",
      "t=200 end Success(nil)",
    },
  },
  {
    "TxSemaphore: acquireN waits for all",
    function(ctx)
      return Effect.gen(function(run)
        local s = run(TxSemaphore.make(3))
        run(TxSemaphore.acquireN(s, 3))
        local f = run(Effect.fork(andThen(TxSemaphore.acquireN(s, 2), ctx.log("got 2"))))
        run(Effect.sleep(100))
        run(TxSemaphore.release(s))
        run(ctx.log("released 1"))
        run(Effect.sleep(100))
        run(TxSemaphore.release(s))
        run(ctx.log("released 2"))
        run(f:join())
        run(ctx.log("available " .. str(run(TxSemaphore.available(s)))))
      end)
    end,
    {
      "t=100 released 1",
      "t=200 released 2",
      "t=200 got 2",
      "t=200 available 0",
      "t=200 end Success(nil)",
    },
  },
  {
    "TxSemaphore: withPermit",
    function(ctx)
      return Effect.gen(function(run)
        local s = run(TxSemaphore.make(1))
        local slow = andThen(ctx.log("a in"), andThen(Effect.sleep(100), ctx.log("a out")))
        local a = run(Effect.fork(TxSemaphore.withPermit(s, slow)))
        local b = run(Effect.fork(TxSemaphore.withPermit(s, ctx.log("b in"))))
        run(a:join())
        run(b:join())
        local e = run(Effect.exit(TxSemaphore.withPermits(s, 1, Effect.fail("x"))))
        run(
          ctx.log("failure " .. H.exitStr(e) .. " available " .. str(run(TxSemaphore.available(s))))
        )
      end)
    end,
    {
      "t=0 a in",
      "t=100 a out",
      "t=100 b in",
      't=100 failure Failure[Fail("x")] available 1',
      "t=100 end Success(nil)",
    },
  },
  {
    "TxSemaphore: withPermit interrupted",
    function(ctx)
      return Effect.gen(function(run)
        local s = run(TxSemaphore.make(1))
        local a = run(Effect.fork(TxSemaphore.withPermit(s, Effect.never)))
        run(Effect.sleep(50))
        run(ctx.log("held " .. str(run(TxSemaphore.available(s)))))
        run(a:interrupt())
        run(ctx.log("released " .. str(run(TxSemaphore.available(s)))))
        local b = run(Effect.fork(TxSemaphore.withPermits(s, 2, ctx.log("never"))))
        run(Effect.sleep(50))
        run(b:interrupt())
        local exit = run(b:await())
        local available = run(TxSemaphore.available(s))
        run(
          ctx.log(
            "waiting interrupted "
              .. H.exitStr(exit)
              .. " available "
              .. str(available)
              .. " pending "
              .. str(s.permitsRef.pending.size)
          )
        )
      end)
    end,
    {
      "t=50 held 0",
      "t=50 released 1",
      "t=100 waiting interrupted Failure[Interrupt] available 1 pending 0",
      "t=100 end Success(nil)",
    },
  },
  {
    "TxSemaphore: withPermitScoped",
    function(ctx)
      return Effect.gen(function(run)
        local s = run(TxSemaphore.make(2))
        run(Effect.scoped(Effect.gen(function()
          run(TxSemaphore.withPermitScoped(s))
          run(ctx.log("in scope " .. str(run(TxSemaphore.available(s)))))
        end)))
        run(ctx.log("after scope " .. str(run(TxSemaphore.available(s)))))
      end)
    end,
    {
      "t=0 in scope 1",
      "t=0 after scope 2",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxSemaphore: permits in a failing transaction",
    function(ctx)
      return Effect.gen(function(run)
        local s = run(TxSemaphore.make(2))
        local e = run(Effect.exit(Effect.tx(andThen(TxSemaphore.acquireN(s, 2), Effect.fail("x")))))
        run(ctx.log("exit " .. H.exitStr(e) .. " available " .. str(run(TxSemaphore.available(s)))))
      end)
    end,
    {
      't=0 exit Failure[Fail("x")] available 2',
      "t=0 end Success(nil)",
    },
  },
}

local function lines(build)
  local ctx = H.case()
  return (ctx.run(build(ctx)))
end

local NAMES = {
  "available",
  "capacity",
  "acquire",
  "acquireN",
  "tryAcquire",
  "tryAcquireN",
  "release",
  "releaseN",
  "withPermit",
  "withPermits",
  "withPermitScoped",
}

describe("TxSemaphore (§115.2)", function()
  for _, case in ipairs(cases) do
    local name, build, expected = case[1], case[2], case[3]
    it(name, function()
      assert.are.same(expected, lines(build))
    end)
  end

  describe("Lua's forms", function()
    it("has every function as a method, and a public permitsRef", function()
      local s = Effect.runSync(TxSemaphore.make(3))
      for _, name in ipairs(NAMES) do
        assert.are.equal(TxSemaphore[name], s[name], name)
      end
      assert.is_true(TxRef.isTxRef(s.permitsRef))
      assert.are.equal(3, s.permitsRef.value)
      assert.are.equal(3, Effect.runSync(s:capacity()))
      assert.are.equal(1, Effect.runSync(s:withPermits(2, s:available())))
      assert.are.equal(3, Effect.runSync(s:available()))
    end)

    it("dies at once on a bad count, before waiting", function()
      local s = Effect.runSync(TxSemaphore.make(0))
      local exit = Effect.runSyncExit(TxSemaphore.withPermits(s, 0, Effect.void))
      assert.are.equal('Failure[Die("Number of permits must be positive")]', H.exitStr(exit))
    end)

    it("tells a TxSemaphore from other values", function()
      assert.is_true(TxSemaphore.isTxSemaphore(Effect.runSync(TxSemaphore.make(1))))
      assert.is_false(TxSemaphore.isTxSemaphore(Semaphore.makeUnsafe(1)))
      assert.is_false(TxSemaphore.isTxSemaphore({ permitsRef = TxRef.makeUnsafe(1) }))
      assert.is_false(TxSemaphore.isTxSemaphore(nil))
    end)

    it("raises at the caller on a non-TxSemaphore, a non-number or a non-effect", function()
      -- No tail calls below: the raise names the caller's line.
      local function message(f)
        local ok, err = pcall(f)
        assert.is_false(ok)
        return tostring(err):match("txsemaphore_spec%.lua:%d+: (.*)$")
      end
      for _, name in ipairs(NAMES) do
        local f = TxSemaphore[name]
        assert.are.equal(
          "TxSemaphore." .. name .. ": expected a TxSemaphore, got 1",
          message(function()
            local _ = f(1, 1, Effect.void)
          end),
          name
        )
      end
      local s = Effect.runSync(TxSemaphore.make(1))
      assert.are.equal(
        "TxSemaphore.make: expected a number, got x",
        message(function()
          ---@diagnostic disable-next-line: param-type-mismatch
          local _ = TxSemaphore.make("x")
        end)
      )
      for _, name in ipairs({ "acquireN", "tryAcquireN", "releaseN", "withPermits" }) do
        local f = TxSemaphore[name]
        assert.are.equal(
          "TxSemaphore." .. name .. ": expected a number, got x",
          message(function()
            local _ = f(s, "x", Effect.void)
          end),
          name
        )
      end
      assert.are.equal(
        "TxSemaphore.withPermit: expected an effect, got 5",
        message(function()
          ---@diagnostic disable-next-line: param-type-mismatch
          local _ = TxSemaphore.withPermit(s, 5)
        end)
      )
      assert.are.equal(
        "TxSemaphore.withPermits: expected an effect, got 5",
        message(function()
          ---@diagnostic disable-next-line: param-type-mismatch
          local _ = TxSemaphore.withPermits(s, 1, 5)
        end)
      )
    end)
  end)
end)
