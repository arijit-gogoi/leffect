-- TxReentrantLock (specifications/120-more-tx.md §120.3). The expected
-- lines are the ground truth's: the TxReentrantLock cases of
-- m13-more.mjs, with its .out, run under effect@4.1.5 (§122). v4's
-- internal `stateRef` is a private field here (§112.6).

local leffect = require("leffect")
local Effect = leffect.Effect
local Exit = leffect.Exit
local HashMap = leffect.HashMap
local Scope = leffect.Scope
local TxReentrantLock = require("leffect.txreentrantlock")
local H = require("spec.stream_helpers")

local function str(value)
  return tostring(value)
end

--- An effect that runs `a`, then `b`.
local function andThen(a, b)
  return Effect.flatMap(a, function()
    return b
  end)
end

local fiberId = Effect.withFiber(function(fiber)
  return Effect.succeed(fiber.id)
end)

local cases = {
  {
    "TxReentrantLock: reads",
    function(ctx)
      return Effect.gen(function(run)
        local l = run(TxReentrantLock.make())
        local r1 = run(TxReentrantLock.acquireRead(l))
        local r2 = run(TxReentrantLock.acquireRead(l))
        local readLocks = run(TxReentrantLock.readLocks(l))
        local locked = run(TxReentrantLock.locked(l))
        local readLocked = run(TxReentrantLock.readLocked(l))
        local writeLocked = run(TxReentrantLock.writeLocked(l))
        run(
          ctx.log(
            "read "
              .. str(r1)
              .. " "
              .. str(r2)
              .. " readLocks "
              .. str(readLocks)
              .. " locked "
              .. str(locked)
              .. " readLocked "
              .. str(readLocked)
              .. " writeLocked "
              .. str(writeLocked)
          )
        )
        local w = run(Effect.fork(Effect.flatMap(TxReentrantLock.acquireWrite(l), function(n)
          return ctx.log("other writer " .. str(n))
        end)))
        run(Effect.sleep(100))
        run(ctx.log("release " .. str(run(TxReentrantLock.releaseRead(l)))))
        run(Effect.sleep(100))
        local last = run(TxReentrantLock.releaseRead(l))
        local again = run(TxReentrantLock.releaseRead(l))
        run(ctx.log("release " .. str(last) .. " again " .. str(again)))
        run(w:join())
        local writeLocks = run(TxReentrantLock.writeLocks(l))
        local writing = run(TxReentrantLock.writeLocked(l))
        local is = TxReentrantLock.isTxReentrantLock(l)
        run(
          ctx.log(
            "writeLocks " .. str(writeLocks) .. " writeLocked " .. str(writing) .. " is " .. str(is)
          )
        )
      end)
    end,
    {
      "t=0 read 1 2 readLocks 2 locked true readLocked true writeLocked false",
      "t=100 release 1",
      "t=200 release 0 again 0",
      "t=200 other writer 1",
      "t=200 writeLocks 1 writeLocked true is true",
      "t=200 end Success(nil)",
    },
  },
  {
    "TxReentrantLock: writes",
    function(ctx)
      return Effect.gen(function(run)
        local l = run(TxReentrantLock.make())
        local w1 = run(TxReentrantLock.acquireWrite(l))
        local w2 = run(TxReentrantLock.acquireWrite(l))
        local r = run(TxReentrantLock.acquireRead(l))
        local writeLocks = run(TxReentrantLock.writeLocks(l))
        local readLocks = run(TxReentrantLock.readLocks(l))
        run(
          ctx.log(
            "write "
              .. str(w1)
              .. " "
              .. str(w2)
              .. " read while writing "
              .. str(r)
              .. " writeLocks "
              .. str(writeLocks)
              .. " readLocks "
              .. str(readLocks)
          )
        )
        local reader = run(Effect.fork(Effect.flatMap(TxReentrantLock.acquireRead(l), function(n)
          return ctx.log("other reader " .. str(n))
        end)))
        run(Effect.sleep(100))
        run(ctx.log("releaseWrite " .. str(run(TxReentrantLock.releaseWrite(l)))))
        run(Effect.sleep(100))
        local last = run(TxReentrantLock.releaseWrite(l))
        local again = run(TxReentrantLock.releaseWrite(l))
        run(ctx.log("releaseWrite " .. str(last) .. " again " .. str(again)))
        run(reader:join())
        run(ctx.log("readLocks " .. str(run(TxReentrantLock.readLocks(l)))))
      end)
    end,
    {
      "t=0 write 1 2 read while writing 1 writeLocks 2 readLocks 1",
      "t=100 releaseWrite 1",
      "t=200 releaseWrite 0 again 0",
      "t=200 other reader 1",
      "t=200 readLocks 2",
      "t=200 end Success(nil)",
    },
  },
  {
    "TxReentrantLock: upgrade",
    function(ctx)
      return Effect.gen(function(run)
        local l = run(TxReentrantLock.make())
        run(TxReentrantLock.acquireRead(l))
        local upgrade = run(TxReentrantLock.acquireWrite(l))
        local readLocks = run(TxReentrantLock.readLocks(l))
        local writeLocks = run(TxReentrantLock.writeLocks(l))
        run(
          ctx.log(
            "upgrade "
              .. str(upgrade)
              .. " readLocks "
              .. str(readLocks)
              .. " writeLocks "
              .. str(writeLocks)
          )
        )
      end)
    end,
    {
      "t=0 upgrade 1 readLocks 1 writeLocks 1",
      "t=0 end Success(nil)",
    },
  },
  {
    "TxReentrantLock: with and scoped",
    function(ctx)
      return Effect.gen(function(run)
        local l = run(TxReentrantLock.make())
        local a = run(
          Effect.fork(
            TxReentrantLock.withReadLock(l, andThen(ctx.log("a reads"), Effect.sleep(100)))
          )
        )
        local b = run(
          Effect.fork(
            TxReentrantLock.withReadLock(l, andThen(ctx.log("b reads"), Effect.sleep(100)))
          )
        )
        local c = run(Effect.fork(TxReentrantLock.withWriteLock(l, ctx.log("c writes"))))
        local d = run(Effect.fork(TxReentrantLock.withLock(l, ctx.log("d writes"))))
        run(a:join())
        run(b:join())
        run(c:join())
        run(d:join())
        run(Effect.scoped(Effect.gen(function(run2)
          local count = run2(TxReentrantLock.readLock(l))
          local readLocked = run2(TxReentrantLock.readLocked(l))
          run2(ctx.log("readLock " .. str(count) .. " writeLock? read locked " .. str(readLocked)))
        end)))
        run(ctx.log("after scope locked " .. str(run(TxReentrantLock.locked(l)))))
        run(Effect.scoped(Effect.gen(function(run2)
          run2(ctx.log("writeLock " .. str(run2(TxReentrantLock.writeLock(l)))))
        end)))
        run(ctx.log("after scope locked " .. str(run(TxReentrantLock.locked(l)))))
        local e = run(Effect.exit(TxReentrantLock.withWriteLock(l, Effect.fail("x"))))
        run(
          ctx.log("failure " .. H.exitStr(e) .. " locked " .. str(run(TxReentrantLock.locked(l))))
        )
      end)
    end,
    {
      "t=0 a reads",
      "t=0 b reads",
      "t=100 c writes",
      "t=100 d writes",
      "t=100 readLock 1 writeLock? read locked true",
      "t=100 after scope locked false",
      "t=100 writeLock 1",
      "t=100 after scope locked false",
      't=100 failure Failure[Fail("x")] locked false',
      "t=100 end Success(nil)",
    },
  },
}

local function lines(build)
  local ctx = H.case()
  return (ctx.run(build(ctx)))
end

local NAMES = {
  "acquireRead",
  "acquireWrite",
  "releaseRead",
  "releaseWrite",
  "readLock",
  "writeLock",
  "withReadLock",
  "withWriteLock",
  "withLock",
  "readLocks",
  "writeLocks",
  "locked",
  "readLocked",
  "writeLocked",
}

describe("TxReentrantLock (§120.3)", function()
  for _, case in ipairs(cases) do
    local name, build, expected = case[1], case[2], case[3]
    it(name, function()
      assert.are.same(expected, lines(build))
    end)
  end

  describe("Lua's forms", function()
    it("has every function as a method, and a private state", function()
      local l = Effect.runSync(TxReentrantLock.make())
      for _, name in ipairs(NAMES) do
        assert.are.equal(TxReentrantLock[name], l[name], name)
      end
      assert.is_nil(rawget(l, "stateRef"))
      local state = l._stateRef.value
      assert.is_true(HashMap.isHashMap(state.readers))
      assert.are.equal(0, HashMap.size(state.readers))
      assert.are.equal("None", state.writer._tag)
    end)

    it(
      "counts each fiber's reads in a HashMap by fiber id, with a new state for each change",
      function()
        local l = Effect.runSync(TxReentrantLock.make())
        local before = l._stateRef.value
        local id = Effect.runSync(Effect.gen(function(run)
          run(l:acquireRead())
          run(l:acquireRead())
          run(l:acquireWrite())
          return run(fiberId)
        end))
        local state = l._stateRef.value
        assert.are.equal(0, HashMap.size(before.readers))
        assert.are.equal("None", before.writer._tag)
        assert.are.equal(1, HashMap.size(state.readers))
        assert.are.equal(2, HashMap.getUnsafe(state.readers, id))
        assert.are.equal("Some", state.writer._tag)
        assert.are.same({ id, 1 }, state.writer.value)
        assert.are.equal(3, l._stateRef.version)
      end
    )

    it("writes nothing when a fiber releases a lock it doesn't hold", function()
      local l = Effect.runSync(TxReentrantLock.make())
      Effect.runSync(Effect.gen(function(run)
        local other = run(Effect.fork(Effect.flatMap(l:acquireWrite(), function()
          return l:acquireRead()
        end)))
        run(other:join())
      end))
      local version = l._stateRef.version
      local state = l._stateRef.value
      assert.are.equal(2, version)
      assert.are.equal(0, Effect.runSync(l:releaseRead()))
      assert.are.equal(0, Effect.runSync(l:releaseWrite()))
      assert.are.equal(version, l._stateRef.version)
      assert.are.equal(state, l._stateRef.value)
    end)

    it("makes a writer wait for another fiber's write lock", function()
      local ctx = H.case()
      local got = ctx.run(Effect.gen(function(run)
        local l = run(TxReentrantLock.make())
        local first = run(Effect.fork(TxReentrantLock.withWriteLock(l, Effect.sleep(100))))
        run(Effect.yieldNow)
        local second = run(Effect.fork(Effect.flatMap(l:acquireWrite(), function(n)
          return ctx.log("second writer " .. str(n))
        end)))
        run(first:join())
        run(second:join())
      end))
      assert.are.same({ "t=100 second writer 1", "t=100 end Success(nil)" }, got)
    end)

    it("releases a scoped lock for the fiber that acquired it", function()
      for _, kind in ipairs({ "readLock", "writeLock" }) do
        local l = Effect.runSync(TxReentrantLock.make())
        local scope = Effect.runSync(Scope.make())
        local got = Effect.runSync(Effect.gen(function(run)
          local f = run(Effect.fork(Scope.provide(TxReentrantLock[kind](l), scope)))
          return run(f:join())
        end))
        assert.are.equal(1, got, kind)
        assert.are.equal(true, Effect.runSync(l:locked()), kind)
        Effect.runSync(Scope.close(scope, Exit.void))
        assert.are.equal(false, Effect.runSync(l:locked()), kind)
      end
    end)

    it("waits interruptibly, and holds nothing after an interrupt", function()
      local result = Effect.runSync(Effect.gen(function(run)
        local l = run(TxReentrantLock.make())
        run(l:acquireRead())
        local writer = run(Effect.fork(l:withWriteLock(Effect.never)))
        local scoped = run(Effect.fork(Effect.scoped(l:writeLock())))
        run(Effect.yieldNow)
        run(writer:interrupt())
        run(scoped:interrupt())
        run(l:releaseRead())
        return { run(l:locked()), run(l:writeLocks()) }
      end))
      assert.are.same({ false, 0 }, result)
    end)

    it("releases the lock when the effect fails, dies or is interrupted", function()
      local result = Effect.runSync(Effect.gen(function(run)
        local l = run(TxReentrantLock.make())
        local out = {}
        run(Effect.exit(l:withReadLock(Effect.die("boom"))))
        out[#out + 1] = run(l:locked())
        local f = run(Effect.fork(l:withWriteLock(Effect.never)))
        run(Effect.yieldNow)
        out[#out + 1] = run(l:writeLocked())
        run(f:interrupt())
        out[#out + 1] = run(l:locked())
        return out
      end))
      assert.are.same({ false, true, false }, result)
    end)

    it("raises at the caller on bad arguments", function()
      local function message(f)
        local ok, err = pcall(f)
        assert.is_false(ok)
        return tostring(err):match("txreentrantlock_spec%.lua:%d+: (.*)$")
      end
      for _, name in ipairs(NAMES) do
        local f = TxReentrantLock[name]
        assert.are.equal(
          "TxReentrantLock." .. name .. ": expected a TxReentrantLock, got 1",
          message(function()
            local _ = f(1, Effect.void)
          end),
          name
        )
      end
      local l = Effect.runSync(TxReentrantLock.make())
      for _, name in ipairs({ "withReadLock", "withWriteLock", "withLock" }) do
        local f = TxReentrantLock[name]
        assert.are.equal(
          "TxReentrantLock." .. name .. ": expected an effect, got 1",
          message(function()
            local _ = f(l, 1)
          end),
          name
        )
      end
    end)
  end)
end)
