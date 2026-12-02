-- RcRef (specifications/107-more-streams.md §107.6), private to Leffect
-- (specifications/109-m12-plan.md, decision 177). Ground truth: m12-rc.mjs
-- under effect@4.1.5; its log is the `expected` table at the end, in the
-- format of its ctl-harness.mjs: `t=<ms> <message>`. A case whose log
-- differs says why.
--
-- The spec requires the modules it uses, not `leffect`, and keeps its own
-- small harness, as spec/rcmap_spec.lua does.

local Cause = require("leffect.cause")
local Context = require("leffect.context")
local Duration = require("leffect.duration")
local Effect = require("leffect.effect")
local Exit = require("leffect.exit")
local Logger = require("leffect.logger")
local RcRef = require("leffect.rcref")
local Scope = require("leffect.scope")
local TestScheduler = require("leffect.scheduler.test")

local expected

local show

--- A value as the ground truth's JSON shows it: strings quoted, whole
--- numbers without a point, lists with `n` as `[a,b]`, records as `{"k":v}`.
show = function(value)
  local kind = type(value)
  if value == nil then
    return "nil"
  elseif kind == "string" then
    return string.format("%q", value)
  elseif kind == "number" then
    if value % 1 == 0 then
      return string.format("%d", value)
    end
    return tostring(value)
  elseif kind ~= "table" then
    return tostring(value)
  elseif type(value.n) == "number" then
    local parts = {}
    for i = 1, value.n do
      parts[i] = show(value[i])
    end
    return "[" .. table.concat(parts, ",") .. "]"
  end
  local keys = {}
  for k in pairs(value) do
    keys[#keys + 1] = k
  end
  table.sort(keys)
  local parts = {}
  for i, k in ipairs(keys) do
    parts[i] = string.format("%q", k) .. ":" .. show(value[k])
  end
  return "{" .. table.concat(parts, ",") .. "}"
end

---@param cause leffect.Cause
---@return string
local function causeStr(cause)
  local parts = {}
  for i, reason in ipairs(cause.reasons) do
    if reason._tag == "Fail" then
      parts[i] = "Fail(" .. show(reason.error) .. ")"
    elseif reason._tag == "Die" then
      parts[i] = "Die(" .. show(reason.defect) .. ")"
    else
      parts[i] = "Interrupt"
    end
  end
  return "[" .. table.concat(parts, ", ") .. "]"
end

---@param exit leffect.Exit
---@return string
local function exitStr(exit)
  if exit._tag == "Success" then
    return "Success(" .. show(exit.value) .. ")"
  end
  return "Failure" .. causeStr(exit.cause)
end

--- A case: a test scheduler, and a log of `t=<ms> <message>` lines.
local function newCase()
  local scheduler = TestScheduler.new()
  local ctx = { lines = {} }

  --- An effect that appends a line to the log.
  function ctx.log(message)
    return Effect.sync(function()
      ctx.lines[#ctx.lines + 1] = string.format("t=%d %s", scheduler:now(), message)
    end)
  end

  --- Runs `effect`, logs `end <exit>`, and moves the clock 10 ms at a time,
  --- as the ground truth's harness does, until the effect ends.
  function ctx.run(effect, horizon)
    local fiber = scheduler:fork(Effect.onExit(effect, function(exit)
      return ctx.log("end " .. exitStr(exit))
    end))
    scheduler:flush()
    local elapsed = 0
    while fiber.exit == nil and elapsed < (horizon or 5000) do
      scheduler:advance(10)
      elapsed = elapsed + 10
    end
    assert(fiber.exit ~= nil, "the case didn't finish")
    return ctx.lines
  end

  return ctx
end

--- A resource that logs its acquisition and its release.
local function counted(ctx, name)
  local res = { n = 0 }
  res.acquire = Effect.acquireRelease(
    Effect.gen(function(run)
      res.n = res.n + 1
      local v = res.n
      run(ctx.log(name .. " acquire " .. v))
      return v
    end),
    function(v)
      return ctx.log(name .. " release " .. v)
    end
  )
  return res
end

--- The same, after `ms` of uninterruptible work.
local function slow(ctx, name, ms)
  local res = { n = 0 }
  res.acquire = Effect.acquireRelease(
    Effect.gen(function(run)
      run(ctx.log(name .. " acquire start"))
      run(Effect.sleep(ms))
      res.n = res.n + 1
      local v = res.n
      run(ctx.log(name .. " acquire " .. v))
      return v
    end),
    function(v)
      return ctx.log(name .. " release " .. v)
    end
  )
  return res
end

--- An interruptible acquisition of `ms`, with nothing to release.
local function interruptible(ctx, name, ms)
  local res = { n = 0 }
  local started = Effect.onInterrupt(
    ctx.log(name .. " acquire start"):flatMap(function()
      return Effect.sleep(ms)
    end),
    function()
      return ctx.log(name .. " acquire interrupted")
    end
  )
  res.acquire = started:flatMap(function()
    res.n = res.n + 1
    local v = res.n
    return ctx.log(name .. " acquire " .. v):as(v)
  end)
  return res
end

--- Gets the value in a scope of its own, holds it for `hold` ms, and logs.
local function user(ctx, name, get, hold)
  return Effect.scoped(Effect.gen(function(run)
    local v = run(get)
    run(ctx.log(name .. " got " .. show(v)))
    if hold > 0 then
      run(Effect.sleep(hold))
    end
    run(ctx.log(name .. " done"))
    return v
  end))
end

-- { name, function(ctx) returning the effect, horizon }
local cases = {
  {
    "RcRef: two gets share one acquisition",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = slow(ctx, "r", 100)
        local ref = run(RcRef.make({ acquire = res.acquire }))
        local f1 = run(Effect.fork(user(ctx, "g1", RcRef.get(ref), 200)))
        local f2 = run(Effect.fork(user(ctx, "g2", RcRef.get(ref), 300)))
        run(f1:join())
        run(f2:join())
        run(ctx.log("acquisitions " .. res.n))
        return "ok"
      end))
    end,
  },
  {
    "RcRef: released when the last scope closes",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = counted(ctx, "r")
        local ref = run(RcRef.make({ acquire = res.acquire }))
        run(user(ctx, "g1", RcRef.get(ref), 100))
        run(ctx.log("scope 1 closed"))
        run(Effect.sleep(50))
        run(user(ctx, "g2", RcRef.get(ref), 0))
        run(ctx.log("scope 2 closed"))
        return "ok"
      end))
    end,
  },
  {
    "RcRef: idleTimeToLive keeps it, a get within reuses it",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = counted(ctx, "r")
        local ref = run(RcRef.make({ acquire = res.acquire, idleTimeToLive = 1000 }))
        run(user(ctx, "g1", RcRef.get(ref), 100))
        run(Effect.sleep(500))
        run(user(ctx, "g2", RcRef.get(ref), 100))
        run(Effect.sleep(1500))
        run(ctx.log("acquisitions " .. res.n))
        return "ok"
      end))
    end,
  },
  {
    "RcRef: expiry after idleTimeToLive, then a new acquisition",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = counted(ctx, "r")
        local ref = run(RcRef.make({ acquire = res.acquire, idleTimeToLive = "1 second" }))
        run(user(ctx, "g1", RcRef.get(ref), 0))
        run(Effect.sleep(1500))
        run(user(ctx, "g2", RcRef.get(ref), 0))
        run(ctx.log("before the outer scope closes"))
        return "ok"
      end))
    end,
  },
  {
    "RcRef: idleTimeToLive 0",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = counted(ctx, "r")
        local ref = run(RcRef.make({ acquire = res.acquire, idleTimeToLive = 0 }))
        run(user(ctx, "g1", RcRef.get(ref), 0))
        run(ctx.log("scope 1 closed"))
        run(Effect.sleep(10))
        run(ctx.log("after 10"))
        return "ok"
      end))
    end,
  },
  {
    "RcRef: idleTimeToLive infinity",
    function(ctx)
      return Effect.gen(function(run)
        local outer = run(Scope.make())
        local res = counted(ctx, "r")
        local make = RcRef.make({ acquire = res.acquire, idleTimeToLive = Duration.infinity })
        local ref = run(Scope.provide(make, outer))
        run(user(ctx, "g1", RcRef.get(ref), 0))
        run(Effect.sleep(3000))
        run(user(ctx, "g2", RcRef.get(ref), 0))
        run(ctx.log("closing the ref's scope"))
        run(Scope.close(outer, Exit.void))
        run(ctx.log("acquisitions " .. res.n))
        return "ok"
      end)
    end,
  },
  {
    "RcRef: invalidate while held",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = counted(ctx, "r")
        local ref = run(RcRef.make({ acquire = res.acquire }))
        local f1 = run(Effect.fork(user(ctx, "g1", RcRef.get(ref), 500)))
        run(Effect.sleep(100))
        run(RcRef.invalidate(ref))
        run(ctx.log("invalidated"))
        run(user(ctx, "g2", RcRef.get(ref), 0))
        run(f1:join())
        run(ctx.log("acquisitions " .. res.n))
        return "ok"
      end))
    end,
  },
  {
    "RcRef: invalidate while idle",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = counted(ctx, "r")
        local ref = run(RcRef.make({ acquire = res.acquire, idleTimeToLive = 1000 }))
        run(user(ctx, "g1", RcRef.get(ref), 0))
        run(Effect.sleep(100))
        run(RcRef.invalidate(ref))
        run(ctx.log("invalidated"))
        run(Effect.sleep(2000))
        run(user(ctx, "g2", RcRef.get(ref), 0))
        run(ctx.log("before the outer scope closes"))
        return "ok"
      end))
    end,
  },
  {
    "RcRef: invalidate when empty or twice",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = counted(ctx, "r")
        local ref = run(RcRef.make({ acquire = res.acquire }))
        run(RcRef.invalidate(ref))
        run(ctx.log("invalidated an empty ref"))
        local f1 = run(Effect.fork(user(ctx, "g1", RcRef.get(ref), 200)))
        run(Effect.sleep(100))
        run(RcRef.invalidate(ref))
        run(RcRef.invalidate(ref))
        run(ctx.log("invalidated twice"))
        run(f1:join())
        return "ok"
      end))
    end,
  },
  {
    "RcRef: closing the ref's scope while acquired",
    function(ctx)
      return Effect.gen(function(run)
        local outer = run(Scope.make())
        local res = counted(ctx, "r")
        local ref = run(Scope.provide(RcRef.make({ acquire = res.acquire }), outer))
        local f1 = run(Effect.fork(user(ctx, "g1", RcRef.get(ref), 500)))
        run(Effect.sleep(100))
        run(Scope.close(outer, Exit.void))
        run(ctx.log("ref scope closed"))
        run(f1:join())
        local after = run(Effect.exit(Effect.scoped(RcRef.get(ref))))
        run(ctx.log("get after close " .. exitStr(after)))
        run(RcRef.invalidate(ref))
        run(ctx.log("invalidate after close"))
        return "ok"
      end)
    end,
  },
  {
    "RcRef: closing the ref's scope while acquiring",
    function(ctx)
      return Effect.gen(function(run)
        local outer = run(Scope.make())
        local res = interruptible(ctx, "r", 1000)
        local ref = run(Scope.provide(RcRef.make({ acquire = res.acquire }), outer))
        local f1 = run(Effect.fork(user(ctx, "g1", RcRef.get(ref), 0)))
        run(Effect.sleep(100))
        run(Scope.close(outer, Exit.void))
        run(ctx.log("ref scope closed"))
        local exit = run(f1:await())
        run(ctx.log("g1 exit " .. exitStr(exit)))
        return "ok"
      end)
    end,
  },
  {
    "RcRef: closing the ref's scope while idle",
    function(ctx)
      return Effect.gen(function(run)
        local outer = run(Scope.make())
        local res = counted(ctx, "r")
        local make = RcRef.make({ acquire = res.acquire, idleTimeToLive = 1000 })
        local ref = run(Scope.provide(make, outer))
        run(user(ctx, "g1", RcRef.get(ref), 0))
        run(Effect.sleep(100))
        run(Scope.close(outer, Exit.void))
        run(ctx.log("ref scope closed"))
        run(Effect.sleep(2000))
        return "ok"
      end)
    end,
  },
  {
    "RcRef: a failed acquisition, then a retry",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local n = 0
        local acquire = Effect.suspend(function()
          n = n + 1
          if n == 1 then
            return Effect.fail("boom")
          end
          return Effect.succeed(n)
        end):flatMap(function(v)
          return ctx.log("acquire " .. v):as(v)
        end)
        local ref = run(RcRef.make({ acquire = acquire }))
        local first = run(Effect.exit(user(ctx, "g1", RcRef.get(ref), 0)))
        run(ctx.log("first " .. exitStr(first)))
        local second = run(Effect.exit(user(ctx, "g2", RcRef.get(ref), 0)))
        run(ctx.log("second " .. exitStr(second)))
        return "ok"
      end))
    end,
  },
  {
    "RcRef: a failure after the resource closes it with the failure",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local n = 0
        local resource = Effect.acquireRelease(
          Effect.sync(function()
            n = n + 1
            return n
          end),
          function(v, exit)
            return ctx.log("release " .. v .. " " .. exitStr(exit))
          end
        )
        local acquire = resource:flatMap(function(v)
          if v == 1 then
            return Effect.fail("late")
          end
          return Effect.succeed(v)
        end)
        local ref = run(RcRef.make({ acquire = acquire }))
        local first = run(Effect.exit(user(ctx, "g1", RcRef.get(ref), 0)))
        run(ctx.log("first " .. exitStr(first)))
        local second = run(Effect.exit(user(ctx, "g2", RcRef.get(ref), 0)))
        run(ctx.log("second " .. exitStr(second)))
        return "ok"
      end))
    end,
  },
  {
    "RcRef: the only getter interrupted while acquiring",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = interruptible(ctx, "r", 1000)
        local ref = run(RcRef.make({ acquire = res.acquire }))
        local f1 = run(Effect.fork(user(ctx, "g1", RcRef.get(ref), 0)))
        run(Effect.sleep(100))
        run(f1:interrupt())
        run(ctx.log("g1 interrupted"))
        run(user(ctx, "g2", RcRef.get(ref), 0))
        run(ctx.log("acquisitions " .. res.n))
        return "ok"
      end))
    end,
    3000,
  },
  {
    "RcRef: one of two getters interrupted while acquiring",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = interruptible(ctx, "r", 1000)
        local ref = run(RcRef.make({ acquire = res.acquire }))
        local f1 = run(Effect.fork(user(ctx, "g1", RcRef.get(ref), 0)))
        local f2 = run(Effect.fork(user(ctx, "g2", RcRef.get(ref), 100)))
        run(Effect.sleep(100))
        run(f1:interrupt())
        run(ctx.log("g1 interrupted"))
        run(f2:join())
        run(ctx.log("acquisitions " .. res.n))
        return "ok"
      end))
    end,
  },
  {
    "RcRef: a get while idle interrupts the idle timer",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = counted(ctx, "r")
        local ref = run(RcRef.make({ acquire = res.acquire, idleTimeToLive = 1000 }))
        run(user(ctx, "g1", RcRef.get(ref), 0))
        run(Effect.sleep(900))
        run(user(ctx, "g2", RcRef.get(ref), 500))
        run(Effect.sleep(900))
        run(ctx.log("still held by the idle timer"))
        run(Effect.sleep(200))
        run(ctx.log("acquisitions " .. res.n))
        return "ok"
      end))
    end,
  },
  {
    "RcRef: the services the acquisition sees",
    function(ctx)
      local S = Context.Service("rcref/S")
      local T = Context.Service("rcref/T")
      local U = Context.Service("rcref/U")
      local readAll = Effect.contextWith(function(context)
        local function get(key)
          return Context.getOrElse(context, key, function()
            return "-"
          end)
        end
        return Effect.succeed("S=" .. get(S) .. " T=" .. get(T) .. " U=" .. get(U))
      end)
      return Effect.scoped(Effect.gen(function(run)
        local make = RcRef.make({ acquire = readAll })
        local ref = run(make:provideService(S, "make"):provideService(T, "make"))
        local get = Effect.scoped(RcRef.get(ref))
        local v = run(get:provideService(S, "get"):provideService(U, "get"))
        run(ctx.log("acquire saw " .. v))
        return "ok"
      end))
    end,
  },
  {
    "RcRef: a getter interrupted as the acquisition ends gives its reference back",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local g1
        local n = 0
        local work = ctx.log("acquire start"):flatMap(function()
          return Effect.sleep(100)
        end)
        local acquire = Effect.acquireRelease(
          work:flatMap(function()
            return Effect.sync(function()
              g1:interruptUnsafe(nil)
              n = n + 1
              return n
            end)
          end),
          function(v)
            return ctx.log("release " .. v)
          end
        )
        local ref = run(RcRef.make({ acquire = acquire }))
        g1 = run(Effect.fork(user(ctx, "g1", RcRef.get(ref), 0)))
        local exit = run(g1:await())
        run(ctx.log("g1 exit " .. exitStr(exit)))
        run(Effect.sleep(100))
        run(user(ctx, "g2", RcRef.get(ref), 0))
        return "ok"
      end))
    end,
  },
  {
    "RcRef: a release that fails at once fails the scope",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local acquire = Effect.acquireRelease(Effect.succeed(1), function()
          return Effect.fail("bad release")
        end)
        local ref = run(RcRef.make({ acquire = acquire }))
        local exit = run(Effect.exit(Effect.scoped(RcRef.get(ref))))
        run(ctx.log("get " .. exitStr(exit)))
        return "ok"
      end))
    end,
  },
  {
    "RcRef: a release that fails at the idle expiry is logged",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local logged = {}
        local logger = Logger.make(function(o)
          logged[#logged + 1] = o.logLevel .. " " .. show(o.message) .. " " .. causeStr(o.cause)
        end)
        local acquire = Effect.acquireRelease(Effect.succeed(1), function()
          return ctx.log("release"):flatMap(function()
            return Effect.fail("bad release")
          end)
        end)
        local make = RcRef.make({ acquire = acquire, idleTimeToLive = 100 })
        -- The timer runs in the ref's context: only its loggers see the log.
        local ref = run(make:provideService(Logger.CurrentLoggers, { logger }))
        local exit = run(Effect.exit(Effect.scoped(RcRef.get(ref))))
        run(ctx.log("get " .. exitStr(exit)))
        run(Effect.sleep(200))
        logged.n = #logged
        run(ctx.log("logged " .. show(logged)))
        return "ok"
      end))
    end,
  },
  {
    "RcRef: a release that fails when the ref closes fails the close",
    function(ctx)
      return Effect.gen(function(run)
        local outer = run(Scope.make())
        local acquire = Effect.acquireRelease(Effect.succeed(1), function()
          return Effect.fail("bad release")
        end)
        local make = RcRef.make({ acquire = acquire, idleTimeToLive = 1000 })
        local ref = run(Scope.provide(make, outer))
        run(Effect.scoped(RcRef.get(ref)))
        local exit = run(Effect.exit(Scope.close(outer, Exit.void)))
        run(ctx.log("close " .. exitStr(exit)))
        return "ok"
      end)
    end,
  },
}

describe("RcRef", function()
  --- Runs `effect` on `scheduler` to the end, and returns its exit.
  ---@param scheduler leffect.TestScheduler
  ---@param effect leffect.Effect
  ---@return leffect.Exit
  local function exitOf(scheduler, effect)
    local exit = scheduler:run(effect)
    assert(exit ~= nil, "the effect didn't finish")
    return exit
  end

  describe("against the ground truth", function()
    for _, c in ipairs(cases) do
      it(c[1], function()
        local ctx = newCase()
        assert.are.same(expected[c[1]], ctx.run(c[2](ctx), c[3]))
      end)
    end
  end)

  it("isRcRef tells an RcRef from other values", function()
    local exit =
      exitOf(TestScheduler.new(), Effect.scoped(RcRef.make({ acquire = Effect.succeed(1) })))
    assert.is_true(RcRef.isRcRef(exit.value))
    assert.is_false(RcRef.isRcRef({}))
    assert.is_false(RcRef.isRcRef(nil))
    assert.is_false(RcRef.isRcRef(Effect.succeed(1)))
  end)

  it("checks its arguments when called", function()
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      RcRef.make(nil)
    end, "RcRef.make: expected an options table, got nil")
    assert.has_error(function()
      ---@diagnostic disable-next-line: missing-fields
      RcRef.make({})
    end, "RcRef.make: expected an effect for acquire, got nil")
    assert.has_error(function()
      ---@diagnostic disable-next-line: assign-type-mismatch
      RcRef.make({ acquire = 1 })
    end, "RcRef.make: expected an effect for acquire, got 1")
    for _, name in ipairs({ "get", "invalidate" }) do
      local ok, err = pcall(RcRef[name], "x")
      assert.is_false(ok)
      assert.matches("RcRef%." .. name .. ": expected an RcRef, got x$", err)
    end
  end)

  it("dies without a Scope, or with an invalid idleTimeToLive", function()
    local scheduler = TestScheduler.new()
    local noScope = exitOf(scheduler, RcRef.make({ acquire = Effect.succeed(1) }))
    assert.are.equal("Die", noScope.cause.reasons[1]._tag)
    assert.matches("no Scope", tostring(noScope.cause.reasons[1].defect))
    local invalid = RcRef.make({ acquire = Effect.succeed(1), idleTimeToLive = "soon" })
    local bad = exitOf(scheduler, Effect.scoped(invalid))
    assert.are.equal("Die", bad.cause.reasons[1]._tag)
    assert.matches("Invalid Input: soon", tostring(bad.cause.reasons[1].defect))
    local closedRef = Effect.scoped(RcRef.make({ acquire = Effect.succeed(1) }))
    local get = exitOf(scheduler, closedRef:flatMap(RcRef.get))
    assert.are.equal("Die", get.cause.reasons[1]._tag)
    assert.matches("no Scope", tostring(get.cause.reasons[1].defect))
  end)

  it("gives a failed acquisition to every caller waiting for it", function()
    local scheduler = TestScheduler.new()
    local acquisitions = 0
    local acquire = Effect.sleep(100):flatMap(function()
      acquisitions = acquisitions + 1
      return Effect.die("broken")
    end)
    local exit = exitOf(
      scheduler,
      Effect.scoped(Effect.gen(function(run)
        local ref = run(RcRef.make({ acquire = acquire }))
        local f1 = run(Effect.fork(Effect.scoped(RcRef.get(ref))))
        local f2 = run(Effect.fork(Effect.scoped(RcRef.get(ref))))
        return { run(f1:await()), run(f2:await()) }
      end))
    )
    assert.are.equal(1, acquisitions)
    for _, e in ipairs(exit.value) do
      assert.is_true(Cause.isCause(e.cause))
      assert.are.equal("Die", e.cause.reasons[1]._tag)
      assert.are.equal("broken", e.cause.reasons[1].defect)
    end
  end)
end)

-- RcRef with an idle time of 0: v4 releases before "scope 1 closed". Its idle
-- fork starts at once, and TestClock's sleep(0) doesn't wait. Leffect's fork
-- starts on the next tick (decision 163), and its sleep(0) yields, as v4's
-- live clock does; the release comes at the same time, one tick later.
local leffectOrder = {
  ["RcRef: idleTimeToLive 0"] = {
    "t=0 r acquire 1",
    "t=0 g1 got 1",
    "t=0 g1 done",
    "t=0 scope 1 closed",
    "t=0 r release 1",
    "t=10 after 10",
    't=10 end Success("ok")',
  },
}

-- Generated from m12-rc.out.
expected = {
  ["RcRef: two gets share one acquisition"] = {
    "t=0 r acquire start",
    "t=100 r acquire 1",
    "t=100 g1 got 1",
    "t=100 g2 got 1",
    "t=300 g1 done",
    "t=400 g2 done",
    "t=400 r release 1",
    "t=400 acquisitions 1",
    't=400 end Success("ok")',
  },
  ["RcRef: released when the last scope closes"] = {
    "t=0 r acquire 1",
    "t=0 g1 got 1",
    "t=100 g1 done",
    "t=100 r release 1",
    "t=100 scope 1 closed",
    "t=150 r acquire 2",
    "t=150 g2 got 2",
    "t=150 g2 done",
    "t=150 r release 2",
    "t=150 scope 2 closed",
    't=150 end Success("ok")',
  },
  ["RcRef: idleTimeToLive keeps it, a get within reuses it"] = {
    "t=0 r acquire 1",
    "t=0 g1 got 1",
    "t=100 g1 done",
    "t=600 g2 got 1",
    "t=700 g2 done",
    "t=1700 r release 1",
    "t=2200 acquisitions 1",
    't=2200 end Success("ok")',
  },
  ["RcRef: expiry after idleTimeToLive, then a new acquisition"] = {
    "t=0 r acquire 1",
    "t=0 g1 got 1",
    "t=0 g1 done",
    "t=1000 r release 1",
    "t=1500 r acquire 2",
    "t=1500 g2 got 2",
    "t=1500 g2 done",
    "t=1500 before the outer scope closes",
    "t=1500 r release 2",
    't=1500 end Success("ok")',
  },
  ["RcRef: idleTimeToLive 0"] = {
    "t=0 r acquire 1",
    "t=0 g1 got 1",
    "t=0 g1 done",
    "t=0 r release 1",
    "t=0 scope 1 closed",
    "t=10 after 10",
    't=10 end Success("ok")',
  },
  ["RcRef: idleTimeToLive infinity"] = {
    "t=0 r acquire 1",
    "t=0 g1 got 1",
    "t=0 g1 done",
    "t=3000 g2 got 1",
    "t=3000 g2 done",
    "t=3000 closing the ref's scope",
    "t=3000 r release 1",
    "t=3000 acquisitions 1",
    't=3000 end Success("ok")',
  },
  ["RcRef: invalidate while held"] = {
    "t=0 r acquire 1",
    "t=0 g1 got 1",
    "t=100 invalidated",
    "t=100 r acquire 2",
    "t=100 g2 got 2",
    "t=100 g2 done",
    "t=100 r release 2",
    "t=500 g1 done",
    "t=500 r release 1",
    "t=500 acquisitions 2",
    't=500 end Success("ok")',
  },
  ["RcRef: invalidate while idle"] = {
    "t=0 r acquire 1",
    "t=0 g1 got 1",
    "t=0 g1 done",
    "t=100 r release 1",
    "t=100 invalidated",
    "t=2100 r acquire 2",
    "t=2100 g2 got 2",
    "t=2100 g2 done",
    "t=2100 before the outer scope closes",
    "t=2100 r release 2",
    't=2100 end Success("ok")',
  },
  ["RcRef: invalidate when empty or twice"] = {
    "t=0 invalidated an empty ref",
    "t=0 r acquire 1",
    "t=0 g1 got 1",
    "t=100 invalidated twice",
    "t=200 g1 done",
    "t=200 r release 1",
    't=200 end Success("ok")',
  },
  ["RcRef: closing the ref's scope while acquired"] = {
    "t=0 r acquire 1",
    "t=0 g1 got 1",
    "t=100 r release 1",
    "t=100 ref scope closed",
    "t=500 g1 done",
    "t=500 get after close Failure[Interrupt]",
    "t=500 invalidate after close",
    't=500 end Success("ok")',
  },
  ["RcRef: closing the ref's scope while acquiring"] = {
    "t=0 r acquire start",
    "t=100 r acquire interrupted",
    "t=100 ref scope closed",
    "t=100 g1 exit Failure[Interrupt]",
    't=100 end Success("ok")',
  },
  ["RcRef: closing the ref's scope while idle"] = {
    "t=0 r acquire 1",
    "t=0 g1 got 1",
    "t=0 g1 done",
    "t=100 r release 1",
    "t=100 ref scope closed",
    't=2100 end Success("ok")',
  },
  ["RcRef: a failed acquisition, then a retry"] = {
    't=0 first Failure[Fail("boom")]',
    "t=0 acquire 2",
    "t=0 g2 got 2",
    "t=0 g2 done",
    "t=0 second Success(2)",
    't=0 end Success("ok")',
  },
  ["RcRef: a failure after the resource closes it with the failure"] = {
    't=0 release 1 Failure[Fail("late")]',
    't=0 first Failure[Fail("late")]',
    "t=0 g2 got 2",
    "t=0 g2 done",
    "t=0 release 2 Success(nil)",
    "t=0 second Success(2)",
    't=0 end Success("ok")',
  },
  ["RcRef: the only getter interrupted while acquiring"] = {
    "t=0 r acquire start",
    "t=100 r acquire interrupted",
    "t=100 g1 interrupted",
    "t=100 r acquire start",
    "t=1100 r acquire 1",
    "t=1100 g2 got 1",
    "t=1100 g2 done",
    "t=1100 acquisitions 1",
    't=1100 end Success("ok")',
  },
  ["RcRef: one of two getters interrupted while acquiring"] = {
    "t=0 r acquire start",
    "t=100 g1 interrupted",
    "t=1000 r acquire 1",
    "t=1000 g2 got 1",
    "t=1100 g2 done",
    "t=1100 acquisitions 1",
    't=1100 end Success("ok")',
  },
  ["RcRef: a get while idle interrupts the idle timer"] = {
    "t=0 r acquire 1",
    "t=0 g1 got 1",
    "t=0 g1 done",
    "t=900 g2 got 1",
    "t=1400 g2 done",
    "t=2300 still held by the idle timer",
    "t=2400 r release 1",
    "t=2500 acquisitions 1",
    't=2500 end Success("ok")',
  },
  ["RcRef: the services the acquisition sees"] = {
    "t=0 acquire saw S=make T=make U=get",
    't=0 end Success("ok")',
  },
  ["RcRef: a getter interrupted as the acquisition ends gives its reference back"] = {
    "t=0 acquire start",
    "t=100 release 1",
    "t=100 g1 exit Failure[Interrupt]",
    "t=200 acquire start",
    "t=300 g2 got 2",
    "t=300 g2 done",
    "t=300 release 2",
    't=300 end Success("ok")',
  },
  ["RcRef: a release that fails at once fails the scope"] = {
    't=0 get Failure[Fail("bad release")]',
    't=0 end Success("ok")',
  },
  ["RcRef: a release that fails at the idle expiry is logged"] = {
    "t=0 get Success(1)",
    "t=100 release",
    [=[t=200 logged ["Error [\"Unhandled error in RcRef finalizer\"] [Fail(\"bad release\")]"]]=],
    't=200 end Success("ok")',
  },
  ["RcRef: a release that fails when the ref closes fails the close"] = {
    't=0 close Failure[Fail("bad release")]',
    't=0 end Success("ok")',
  },
}

for name, lines in pairs(leffectOrder) do
  expected[name] = lines
end
