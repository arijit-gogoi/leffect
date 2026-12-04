-- Transactions (specifications/112-stm.md §113): Effect.tx, Effect.txRetry
-- and Effect.Transaction. The expected lines are the ground truth's:
-- m13-tx.mjs and m13-quirks.mjs, with their .out, run under effect@4.1.5
-- (§122). v4 prints its `undefined` as "undefined"; here it is nil.

local leffect = require("leffect")
local Cause = leffect.Cause
local Effect = leffect.Effect
local TxRef = require("leffect.txref")
local H = require("spec.stream_helpers")

local show = H.show

-- A negative zero on both runtimes: a LuaJIT built with dual numbers folds
-- the literal -0.0 to 0.
local NEG_ZERO = tonumber("-0.0")
assert(1 / NEG_ZERO < 0)

--- A value for a log line: numbers as the ground truth prints them, the
--- rest through tostring.
local function str(value)
  if type(value) == "number" then
    return show(value)
  end
  return tostring(value)
end

--- Logs the Transaction state's attempt, retry reason and times.
local function meta(ctx, label)
  return Effect.flatMap(Effect.Transaction, function(tx)
    return ctx.log(
      label
        .. " attempt="
        .. str(tx.attempt)
        .. " reason="
        .. str(tx.retryReason)
        .. " elapsed="
        .. str(tx.elapsed)
        .. " since="
        .. str(tx.elapsedSincePrevious)
    )
  end)
end

--- A transaction that logs its meta, reads `ref`, and retries while the
--- value is below `least`.
local function waitFor(ctx, ref, least)
  return Effect.tx(Effect.gen(function(run)
    run(meta(ctx, "body"))
    local v = run(TxRef.get(ref))
    if v < least then
      return run(Effect.txRetry)
    end
    return v
  end))
end

local function andThen(first, second)
  return Effect.flatMap(first, function()
    return second
  end)
end

local cases = {
  {
    "doc: nested tx composes",
    function(ctx)
      return Effect.gen(function(run)
        local r1 = run(TxRef.make(0))
        local r2 = run(TxRef.make(0))
        run(Effect.tx(Effect.gen(function()
          run(TxRef.set(r1, 10))
          run(Effect.tx(TxRef.set(r2, 20)))
          local sum = run(TxRef.get(r1)) + run(TxRef.get(r2))
          run(
            ctx.log(
              "sum " .. str(sum) .. " committed r1=" .. str(r1.value) .. " r2=" .. str(r2.value)
            )
          )
        end)))
        local a = run(TxRef.get(r1))
        local b = run(TxRef.get(r2))
        run(
          ctx.log(
            "final r1="
              .. str(a)
              .. " r2="
              .. str(b)
              .. " versions "
              .. str(r1.version)
              .. " "
              .. str(r2.version)
          )
        )
      end)
    end,
    {
      "t=0 sum 30 committed r1=0 r2=0",
      "t=0 final r1=10 r2=20 versions 1 1",
      "t=0 end Success(nil)",
    },
  },
  {
    "meta on the first attempt",
    function(ctx)
      return Effect.gen(function(run)
        local v = run(Effect.tx(Effect.gen(function()
          local tx = run(Effect.Transaction)
          local size = 0
          for _ in pairs(tx.journal) do
            size = size + 1
          end
          return H.list(tx.attempt, tx.retryReason, tx.elapsed, tx.elapsedSincePrevious, size)
        end)))
        run(ctx.log("meta " .. show(v)))
      end)
    end,
    {
      "t=0 meta [1,nil,0,0,0]",
      "t=0 end Success(nil)",
    },
  },
  {
    "journal entries",
    function(ctx)
      return Effect.gen(function(run)
        local a = run(TxRef.make("a0"))
        local b = run(TxRef.make("b0"))
        run(TxRef.set(b, "b1"))
        run(Effect.tx(Effect.gen(function()
          run(TxRef.get(a))
          run(TxRef.set(b, "b2"))
          run(TxRef.get(b))
          local tx = run(Effect.Transaction)
          local rows = H.list()
          for _, pair in ipairs({ { "a", a }, { "b", b } }) do
            local e = tx.journal[pair[2]]
            rows.n = rows.n + 1
            rows[rows.n] = H.list(pair[1], e.version, e.value, e.written)
          end
          run(ctx.log("journal " .. show(rows)))
        end)))
      end)
    end,
    {
      't=0 journal [["a",0,"a0",false],["b",1,"b2",true]]',
      "t=0 end Success(nil)",
    },
  },
  {
    "a failure rolls back",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local e = run(Effect.exit(Effect.tx(andThen(TxRef.set(r, 1), Effect.fail("e")))))
        local v = run(TxRef.get(r))
        run(ctx.log("exit " .. H.exitStr(e) .. " r=" .. str(v) .. " version=" .. str(r.version)))
      end)
    end,
    {
      't=0 exit Failure[Fail("e")] r=0 version=0',
      "t=0 end Success(nil)",
    },
  },
  {
    "a defect rolls back",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local e = run(Effect.exit(Effect.tx(andThen(TxRef.set(r, 1), Effect.die("d")))))
        run(ctx.log("exit " .. H.exitStr(e) .. " r=" .. str(run(TxRef.get(r)))))
      end)
    end,
    {
      't=0 exit Failure[Die("d")] r=0',
      "t=0 end Success(nil)",
    },
  },
  {
    "retry waits for a change",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local f = run(Effect.fork(waitFor(ctx, r, 1)))
        run(Effect.sleep(100))
        run(TxRef.set(r, 1))
        run(ctx.log("set r=1"))
        run(ctx.log("joined " .. str(run(f:join()))))
      end)
    end,
    {
      "t=0 body attempt=1 reason=nil elapsed=0 since=0",
      "t=100 set r=1",
      "t=100 body attempt=2 reason=retry elapsed=100 since=100",
      "t=100 joined 1",
      "t=100 end Success(nil)",
    },
  },
  {
    "retry ignores an unrelated ref",
    function(ctx)
      return Effect.gen(function(run)
        local r1 = run(TxRef.make(0))
        local r2 = run(TxRef.make(0))
        local f = run(Effect.fork(waitFor(ctx, r1, 1)))
        run(Effect.sleep(100))
        run(TxRef.set(r2, 1))
        run(ctx.log("set r2 pending r1=" .. str(r1.pending.size) .. " r2=" .. str(r2.pending.size)))
        run(Effect.sleep(100))
        run(TxRef.set(r1, 5))
        run(ctx.log("set r1 pending r1=" .. str(r1.pending.size)))
        run(ctx.log("joined " .. str(run(f:join()))))
      end)
    end,
    {
      "t=0 body attempt=1 reason=nil elapsed=0 since=0",
      "t=100 set r2 pending r1=1 r2=0",
      "t=200 set r1 pending r1=0",
      "t=200 body attempt=2 reason=retry elapsed=200 since=200",
      "t=200 joined 5",
      "t=200 end Success(nil)",
    },
  },
  {
    "a same-value write wakes waiters, without a new version",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local f = run(Effect.fork(waitFor(ctx, r, 1)))
        run(Effect.sleep(100))
        run(TxRef.set(r, 0))
        run(ctx.log("set r=0 version=" .. str(r.version)))
        run(Effect.sleep(100))
        run(TxRef.set(r, 2))
        run(ctx.log("set r=2 version=" .. str(r.version)))
        run(ctx.log("joined " .. str(run(f:join()))))
      end)
    end,
    {
      "t=0 body attempt=1 reason=nil elapsed=0 since=0",
      "t=100 set r=0 version=0",
      "t=100 body attempt=2 reason=retry elapsed=100 since=100",
      "t=200 set r=2 version=1",
      "t=200 body attempt=3 reason=retry elapsed=200 since=100",
      "t=200 joined 2",
      "t=200 end Success(nil)",
    },
  },
  {
    "a conflict reruns the body",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local f = run(Effect.fork(Effect.tx(Effect.gen(function()
          run(meta(ctx, "body"))
          local v = run(TxRef.get(r))
          run(Effect.sleep(100))
          run(TxRef.set(r, v + 10))
          return v
        end))))
        run(Effect.sleep(50))
        run(TxRef.set(r, 1))
        run(ctx.log("set r=1"))
        local joined = run(f:join())
        run(ctx.log("joined " .. str(joined) .. " r=" .. str(run(TxRef.get(r)))))
      end)
    end,
    {
      "t=0 body attempt=1 reason=nil elapsed=0 since=0",
      "t=50 set r=1",
      "t=100 body attempt=2 reason=conflict elapsed=100 since=100",
      "t=200 joined 1 r=11",
      "t=200 end Success(nil)",
    },
  },
  {
    "a conflict reruns a failing body",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local f = run(Effect.fork(Effect.tx(Effect.gen(function()
          run(meta(ctx, "body"))
          run(TxRef.get(r))
          run(Effect.sleep(100))
          return run(Effect.fail("x"))
        end))))
        run(Effect.sleep(50))
        run(TxRef.set(r, 1))
        run(ctx.log("joined " .. H.exitStr(run(Effect.exit(f:join())))))
      end)
    end,
    {
      "t=0 body attempt=1 reason=nil elapsed=0 since=0",
      "t=100 body attempt=2 reason=conflict elapsed=100 since=100",
      't=200 joined Failure[Fail("x")]',
      "t=200 end Success(nil)",
    },
  },
  {
    "a write-only body conflicts too",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local f = run(Effect.fork(Effect.tx(Effect.gen(function()
          run(meta(ctx, "body"))
          run(TxRef.set(r, 7))
          run(Effect.sleep(100))
        end))))
        run(Effect.sleep(50))
        run(TxRef.set(r, 1))
        run(f:join())
        run(ctx.log("r=" .. str(run(TxRef.get(r)))))
      end)
    end,
    {
      "t=0 body attempt=1 reason=nil elapsed=0 since=0",
      "t=100 body attempt=2 reason=conflict elapsed=100 since=100",
      "t=200 r=7",
      "t=200 end Success(nil)",
    },
  },
  {
    "retry with an empty journal waits forever",
    function(ctx)
      return Effect.gen(function(run)
        local o = run(Effect.timeoutOption(Effect.tx(Effect.txRetry), 1000))
        run(ctx.log("timeout " .. show(o)))
      end)
    end,
    {
      "t=1000 timeout none",
      "t=1000 end Success(nil)",
    },
  },
  {
    "txRetry outside a transaction",
    function(ctx)
      return Effect.gen(function(run)
        run(ctx.log("exit " .. H.exitStr(run(Effect.exit(Effect.txRetry)))))
      end)
    end,
    {
      't=0 exit Failure[Die("Service not found: effect/Effect/Transaction")]',
      "t=0 end Success(nil)",
    },
  },
  {
    "a body that recovers the retry still waits",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local f = run(Effect.fork(Effect.tx(Effect.gen(function()
          run(meta(ctx, "body"))
          local v = run(TxRef.get(r))
          if v == 0 then
            return run(Effect.catchCause(Effect.txRetry, function(c)
              return Effect.as(
                ctx.log("caught " .. tostring(Cause.hasInterruptsOnly(c))),
                "recovered"
              )
            end))
          end
          return v
        end))))
        run(Effect.sleep(100))
        run(TxRef.set(r, 3))
        run(ctx.log("joined " .. str(run(f:join()))))
      end)
    end,
    {
      "t=0 body attempt=1 reason=nil elapsed=0 since=0",
      "t=0 caught true",
      "t=100 body attempt=2 reason=retry elapsed=100 since=100",
      "t=100 joined 3",
      "t=100 end Success(nil)",
    },
  },
  {
    "a retry turned into a failure rolls back without waiting",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local s = run(TxRef.make(0))
        local e = run(Effect.exit(Effect.tx(Effect.gen(function()
          run(meta(ctx, "body"))
          run(TxRef.set(s, 9))
          run(TxRef.get(r))
          return run(Effect.catchCause(Effect.txRetry, function()
            return Effect.fail("typed")
          end))
        end))))
        run(ctx.log("exit " .. H.exitStr(e) .. " s=" .. str(run(TxRef.get(s)))))
      end)
    end,
    {
      "t=0 body attempt=1 reason=nil elapsed=0 since=0",
      't=0 exit Failure[Fail("typed")] s=0',
      "t=0 end Success(nil)",
    },
  },
  {
    "a retry with a failing finalizer fails",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local s = run(TxRef.make(0))
        local body = Effect.gen(function()
          run(meta(ctx, "body"))
          run(TxRef.set(s, 5))
          run(TxRef.get(r))
          return run(Effect.txRetry)
        end)
        local e = run(Effect.exit(Effect.tx(Effect.ensuring(body, Effect.fail("fin")))))
        run(ctx.log("exit " .. H.exitStr(e) .. " s=" .. str(run(TxRef.get(s)))))
      end)
    end,
    {
      "t=0 body attempt=1 reason=nil elapsed=0 since=0",
      't=0 exit Failure[Interrupt, Fail("fin")] s=0',
      "t=0 end Success(nil)",
    },
  },
  {
    "an interrupt while waiting",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local runs = 0
        local f = run(Effect.fork(Effect.tx(Effect.gen(function()
          runs = runs + 1
          run(TxRef.get(r))
          return run(Effect.txRetry)
        end))))
        run(Effect.sleep(100))
        run(ctx.log("pending before " .. str(r.pending.size)))
        run(f:interrupt())
        local exit = run(f:await())
        run(
          ctx.log(
            "interrupted "
              .. H.exitStr(exit)
              .. " runs="
              .. str(runs)
              .. " pending="
              .. str(r.pending.size)
          )
        )
        run(TxRef.set(r, 1))
        run(Effect.sleep(100))
        run(ctx.log("after set runs=" .. str(runs)))
      end)
    end,
    {
      "t=100 pending before 1",
      "t=100 interrupted Failure[Interrupt] runs=1 pending=0",
      "t=200 after set runs=1",
      "t=200 end Success(nil)",
    },
  },
  {
    "an interrupt during an async body",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local f = run(Effect.fork(Effect.tx(Effect.gen(function()
          run(TxRef.set(r, 1))
          run(Effect.sleep(100))
          run(ctx.log("body done"))
        end))))
        run(Effect.sleep(50))
        run(f:interrupt())
        local exit = run(f:await())
        run(ctx.log("exit " .. H.exitStr(exit) .. " r=" .. str(run(TxRef.get(r)))))
      end)
    end,
    {
      "t=50 exit Failure[Interrupt] r=0",
      "t=50 end Success(nil)",
    },
  },
  {
    "writes are seen only after the commit",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local f = run(Effect.fork(Effect.tx(Effect.gen(function()
          run(TxRef.set(r, 1))
          run(ctx.log("inside r=" .. str(run(TxRef.get(r)))))
          run(Effect.sleep(100))
        end))))
        run(Effect.sleep(50))
        run(ctx.log("outside r=" .. str(run(TxRef.get(r)))))
        run(f:join())
        run(ctx.log("after r=" .. str(run(TxRef.get(r)))))
      end)
    end,
    {
      "t=0 inside r=1",
      "t=50 outside r=0",
      "t=100 after r=1",
      "t=100 end Success(nil)",
    },
  },
  {
    "a fork inside tx shares the journal",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local s = run(TxRef.make(0))
        local t = run(TxRef.make(0))
        run(Effect.tx(Effect.gen(function()
          run(TxRef.set(r, 1))
          local seen = run(run(Effect.fork(TxRef.get(r))):join())
          run(run(Effect.fork(TxRef.set(s, 5))):join())
          local inside = run(TxRef.get(s))
          run(
            ctx.log(
              "child saw r="
                .. str(seen)
                .. "; s inside="
                .. str(inside)
                .. " committed="
                .. str(s.value)
            )
          )
          run(Effect.fork(andThen(Effect.sleep(100), TxRef.set(t, 7))))
        end)))
        run(
          ctx.log("after tx r=" .. str(r.value) .. " s=" .. str(s.value) .. " t=" .. str(t.value))
        )
        run(Effect.sleep(150))
        run(ctx.log("later t=" .. str(t.value)))
      end)
    end,
    {
      "t=0 child saw r=1; s inside=5 committed=0",
      "t=0 after tx r=1 s=5 t=0",
      "t=150 later t=7",
      "t=150 end Success(nil)",
    },
  },
  {
    "a caught nested failure keeps its writes",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local inner = Effect.tx(andThen(TxRef.set(r, 1), Effect.fail("inner")))
        run(Effect.tx(Effect.catchAll(inner, function()
          return Effect.void
        end)))
        run(ctx.log("r=" .. str(run(TxRef.get(r)))))
      end)
    end,
    {
      "t=0 r=1",
      "t=0 end Success(nil)",
    },
  },
  {
    "attempts and elapsed times",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local f = run(Effect.fork(waitFor(ctx, r, 2)))
        run(Effect.sleep(100))
        run(TxRef.set(r, 1))
        run(Effect.sleep(150))
        run(TxRef.set(r, 2))
        run(ctx.log("joined " .. str(run(f:join()))))
      end)
    end,
    {
      "t=0 body attempt=1 reason=nil elapsed=0 since=0",
      "t=100 body attempt=2 reason=retry elapsed=100 since=100",
      "t=250 body attempt=3 reason=retry elapsed=250 since=150",
      "t=250 joined 2",
      "t=250 end Success(nil)",
    },
  },
  {
    "two waiters wake in order",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local function waiter(name)
          return Effect.tx(Effect.gen(function()
            local v = run(TxRef.get(r))
            run(ctx.log(name .. " sees " .. str(v)))
            if v == 0 then
              return run(Effect.txRetry)
            end
            return v
          end))
        end
        local a = run(Effect.fork(waiter("a")))
        local b = run(Effect.fork(waiter("b")))
        run(Effect.sleep(100))
        run(TxRef.set(r, 1))
        run(ctx.log("set"))
        run(a:join())
        run(b:join())
      end)
    end,
    {
      "t=0 a sees 0",
      "t=0 b sees 0",
      "t=100 set",
      "t=100 a sees 1",
      "t=100 b sees 1",
      "t=100 end Success(nil)",
    },
  },
  {
    "a waiter on two refs wakes once",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local s = run(TxRef.make(0))
        local f = run(Effect.fork(Effect.tx(Effect.gen(function()
          run(meta(ctx, "body"))
          local v = run(TxRef.get(r)) + run(TxRef.get(s))
          if v < 2 then
            return run(Effect.txRetry)
          end
          return v
        end))))
        run(Effect.sleep(100))
        run(Effect.tx(andThen(TxRef.set(r, 1), TxRef.set(s, 1))))
        run(ctx.log("joined " .. str(run(f:join()))))
      end)
    end,
    {
      "t=0 body attempt=1 reason=nil elapsed=0 since=0",
      "t=100 body attempt=2 reason=retry elapsed=100 since=100",
      "t=100 joined 2",
      "t=100 end Success(nil)",
    },
  },
  {
    "a body reruns from the start",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local starts = 0
        local f = run(Effect.fork(Effect.tx(Effect.suspend(function()
          starts = starts + 1
          return Effect.flatMap(TxRef.get(r), function(v)
            if v == 0 then
              return Effect.txRetry
            end
            return Effect.succeed(v)
          end)
        end))))
        run(Effect.sleep(100))
        run(TxRef.set(r, 4))
        local joined = run(f:join())
        run(ctx.log("joined " .. str(joined) .. " starts=" .. str(starts)))
      end)
    end,
    {
      "t=100 joined 4 starts=2",
      "t=100 end Success(nil)",
    },
  },
  {
    "versions count commits that change the value",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        run(Effect.tx(Effect.gen(function()
          run(TxRef.set(r, 1))
          run(TxRef.set(r, 2))
          run(TxRef.set(r, 3))
        end)))
        run(ctx.log("three writes version " .. str(r.version)))
        run(Effect.tx(andThen(TxRef.set(r, 9), TxRef.set(r, 3))))
        run(ctx.log("written back version " .. str(r.version)))
        local n = run(TxRef.make(0 / 0))
        run(TxRef.set(n, 0 / 0))
        run(ctx.log("NaN version " .. str(n.version)))
        local z = run(TxRef.make(0))
        run(TxRef.set(z, NEG_ZERO))
        run(ctx.log("-0 version " .. str(z.version)))
        local o = { k = 1 }
        local t = run(TxRef.make(o))
        run(TxRef.set(t, o))
        run(TxRef.set(t, { k = 1 }))
        run(ctx.log("object version " .. str(t.version)))
      end)
    end,
    {
      "t=0 three writes version 1",
      "t=0 written back version 1",
      "t=0 NaN version 0",
      "t=0 -0 version 1",
      "t=0 object version 1",
      "t=0 end Success(nil)",
    },
  },
  {
    "tx on a plain effect",
    function(ctx)
      return Effect.gen(function(run)
        run(ctx.log("value " .. str(run(Effect.tx(Effect.succeed(1))))))
      end)
    end,
    {
      "t=0 value 1",
      "t=0 end Success(nil)",
    },
  },
  {
    "a tx after a completed boundary in a child",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local fibers = {}
        run(Effect.tx(Effect.gen(function()
          fibers[1] = run(Effect.fork(andThen(
            Effect.sleep(50),
            Effect.tx(Effect.gen(function()
              run(meta(ctx, "child tx"))
              run(TxRef.set(r, 2))
            end))
          )))
        end)))
        run(fibers[1]:join())
        run(ctx.log("r=" .. str(run(TxRef.get(r)))))
      end)
    end,
    {
      "t=50 child tx attempt=1 reason=nil elapsed=0 since=0",
      "t=50 r=2",
      "t=50 end Success(nil)",
    },
  },
  {
    "retry inside uninterruptible",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local f = run(Effect.fork(Effect.uninterruptible(Effect.tx(Effect.gen(function()
          local v = run(TxRef.get(r))
          if v == 0 then
            return run(Effect.txRetry)
          end
          return v
        end)))))
        run(Effect.sleep(100))
        local intr = run(Effect.fork(f:interrupt()))
        run(Effect.sleep(100))
        run(ctx.log("interrupt done? " .. tostring(intr:poll() ~= nil)))
        run(TxRef.set(r, 1))
        run(ctx.log("exit " .. H.exitStr(run(f:await()))))
      end)
    end,
    {
      "t=200 interrupt done? false",
      "t=200 exit Failure[Interrupt]",
      "t=200 end Success(nil)",
    },
  },
  -- From m13-quirks.out.
  {
    "reads in an attempt see its snapshot",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local f = run(Effect.fork(Effect.tx(Effect.gen(function()
          run(meta(ctx, "body"))
          local a = run(TxRef.get(r))
          run(Effect.sleep(100))
          local b = run(TxRef.get(r))
          run(ctx.log("reads " .. str(a) .. " " .. str(b)))
        end))))
        run(Effect.sleep(50))
        run(TxRef.set(r, 1))
        run(f:join())
      end)
    end,
    {
      "t=0 body attempt=1 reason=nil elapsed=0 since=0",
      "t=100 reads 0 0",
      "t=100 body attempt=2 reason=conflict elapsed=100 since=100",
      "t=200 reads 1 1",
      "t=200 end Success(nil)",
    },
  },
  {
    "a retry after a change reruns at once",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local f = run(Effect.fork(Effect.tx(Effect.gen(function()
          run(meta(ctx, "body"))
          local v = run(TxRef.get(r))
          run(Effect.sleep(100))
          if v < 2 then
            return run(Effect.txRetry)
          end
          return v
        end))))
        run(Effect.sleep(50))
        run(TxRef.set(r, 1))
        run(Effect.sleep(300))
        run(TxRef.set(r, 2))
        run(ctx.log("joined " .. str(run(f:join()))))
      end)
    end,
    {
      "t=0 body attempt=1 reason=nil elapsed=0 since=0",
      "t=100 body attempt=2 reason=retry elapsed=100 since=100",
      "t=350 body attempt=3 reason=retry elapsed=350 since=250",
      "t=450 joined 2",
      "t=450 end Success(nil)",
    },
  },
  {
    "a dropped waiter left by an earlier attempt",
    function(ctx)
      return Effect.gen(function(run)
        local r = run(TxRef.make(0))
        local s = run(TxRef.make(0))
        local f = run(Effect.fork(Effect.tx(Effect.gen(function()
          local tx = run(Effect.Transaction)
          run(meta(ctx, "body"))
          if tx.attempt == 1 then
            run(TxRef.get(s))
            return run(Effect.txRetry)
          end
          local v = run(TxRef.get(r))
          if v == 0 then
            return run(Effect.txRetry)
          end
          return v
        end))))
        run(Effect.sleep(100))
        run(TxRef.set(s, 1))
        run(Effect.sleep(100))
        run(ctx.log("pending r=" .. str(r.pending.size) .. " s=" .. str(s.pending.size)))
        run(TxRef.set(s, 2))
        run(Effect.sleep(100))
        run(TxRef.set(r, 3))
        run(ctx.log("joined " .. str(run(f:join()))))
      end)
    end,
    {
      "t=0 body attempt=1 reason=nil elapsed=0 since=0",
      "t=100 body attempt=2 reason=retry elapsed=100 since=100",
      "t=200 pending r=1 s=0",
      "t=300 body attempt=3 reason=retry elapsed=300 since=200",
      "t=300 joined 3",
      "t=300 end Success(nil)",
    },
  },
  {
    "Effect.tx inside a running boundary returns its effect",
    function(ctx)
      return Effect.gen(function(run)
        local inner = Effect.succeed(1)
        local same = run(Effect.tx(Effect.sync(function()
          return rawequal(Effect.tx(inner), inner)
        end)))
        run(
          ctx.log(
            "same " .. tostring(same) .. " outside " .. tostring(rawequal(Effect.tx(inner), inner))
          )
        )
      end)
    end,
    {
      "t=0 same false outside false",
      "t=0 end Success(nil)",
    },
  },
}

local function lines(build)
  local ctx = H.case()
  return (ctx.run(build(ctx)))
end

describe("Transactions (§113)", function()
  for _, case in ipairs(cases) do
    local name, build, expected = case[1], case[2], case[3]
    it(name, function()
      assert.are.same(expected, lines(build))
    end)
  end

  describe("Lua's forms", function()
    it("has the method tx", function()
      local ctx = H.case()
      local result = ctx.run(Effect.gen(function(run)
        local r = run(TxRef.make(0))
        run(TxRef.set(r, 4):tx())
        run(ctx.log("r=" .. str(r.value) .. " version=" .. str(r.version)))
      end))
      assert.are.same({ "t=0 r=4 version=1", "t=0 end Success(nil)" }, result)
      assert.are.equal(Effect.tx, Effect.succeed(1).tx)
    end)

    it("raises at the caller when tx gets something other than an effect", function()
      local ok, err = pcall(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        local _ = Effect.tx(42)
      end)
      assert.is_false(ok)
      assert.are.equal(
        "Effect.tx: expected an effect, got 42",
        tostring(err):match("tx_spec%.lua:%d+: (.*)$")
      )
    end)

    it("dies outside a boundary when the Transaction state is read", function()
      local exit = Effect.runSyncExit(Effect.Transaction)
      assert.are.equal(
        'Failure[Die("Service not found: effect/Effect/Transaction")]',
        H.exitStr(exit)
      )
    end)

    it("runs a transaction under runSync", function()
      local r = TxRef.makeUnsafe(1)
      local value = Effect.runSync(Effect.tx(Effect.flatMap(
        TxRef.update(r, function(n)
          return n + 1
        end),
        function()
          return TxRef.get(r)
        end
      )))
      assert.are.equal(2, value)
      assert.are.equal(2, r.value)
      assert.are.equal(1, r.version)
    end)

    it("reruns a gen body on a new coroutine, and commits each run alone", function()
      local r = TxRef.makeUnsafe(0)
      local program = Effect.tx(TxRef.update(r, function(n)
        return n + 1
      end))
      Effect.runSync(program)
      Effect.runSync(program)
      assert.are.equal(2, r.value)
      assert.are.equal(2, r.version)
    end)
  end)
end)
