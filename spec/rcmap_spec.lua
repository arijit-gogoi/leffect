-- RcMap (specifications/107-more-streams.md §107.6), private to Leffect
-- (specifications/109-m12-plan.md, decision 177). Ground truth: m12-rc.mjs
-- under effect@4.1.5; its log is the `expected` table at the end, in the
-- format of its ctl-harness.mjs: `t=<ms> <message>`.
--
-- The spec requires the modules it uses, not `leffect`, and keeps its own
-- small harness, as spec/rcref_spec.lua does.

local Context = require("leffect.context")
local Duration = require("leffect.duration")
local Effect = require("leffect.effect")
local Exit = require("leffect.exit")
local Logger = require("leffect.logger")
local RcMap = require("leffect.rcmap")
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

--- An exit, with a tagged error as `Fail(<tag>: <message>)`.
---@param exit leffect.Exit
---@return string
local function errStr(exit)
  if exit._tag == "Success" then
    return exitStr(exit)
  end
  local parts = {}
  for i, reason in ipairs(exit.cause.reasons) do
    local err = reason.error
    if reason._tag == "Fail" and type(err) == "table" and err._tag then
      parts[i] = "Fail(" .. err._tag .. ": " .. err.message .. ")"
    else
      parts[i] = exitStr(exit)
    end
  end
  return table.concat(parts, ",")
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

--- A lookup that logs, works for `ms`, and gives `<key or key.id><n>`, a
--- resource that logs its release.
local function lookupOf(ctx, ms)
  local res = { n = 0 }
  function res.lookup(key)
    return Effect.acquireRelease(
      Effect.gen(function(run)
        run(ctx.log("lookup " .. show(key)))
        if ms > 0 then
          run(Effect.sleep(ms))
        end
        res.n = res.n + 1
        local id = type(key) == "table" and key.id or key
        return tostring(id) .. res.n
      end),
      function(v)
        return ctx.log("release " .. v)
      end
    )
  end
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

--- A lookup that fails with `boom <key>` the first time, and gives `<key><n>`
--- after, which it logs.
local function flaky(ctx)
  local res = { n = 0 }
  function res.lookup(key)
    return Effect.suspend(function()
      res.n = res.n + 1
      if res.n == 1 then
        return Effect.fail("boom " .. key)
      end
      return Effect.succeed(key .. res.n)
    end):flatMap(function(v)
      return ctx.log("lookup " .. v):as(v)
    end)
  end
  return res
end

--- A lookup whose resource logs its release, then fails with `bad <key>`.
local function badRelease(ctx)
  return function(key)
    return Effect.acquireRelease(Effect.succeed(key), function()
      return ctx.log("release " .. key):flatMap(function()
        return Effect.fail("bad " .. key)
      end)
    end)
  end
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

--- The keys, as text; `run` is the running gen's.
local function keysOf(run, map)
  return show(run(RcMap.keys(map)))
end

-- { name, function(ctx) returning the effect, horizon }
local cases = {
  {
    "RcMap: one lookup per key, shared",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = lookupOf(ctx, 100)
        local map = run(RcMap.make({ lookup = res.lookup }))
        local f1 = run(Effect.fork(user(ctx, "g1", RcMap.get(map, "a"), 200)))
        local f2 = run(Effect.fork(user(ctx, "g2", RcMap.get(map, "a"), 300)))
        run(Effect.sleep(50))
        local f3 = run(Effect.fork(user(ctx, "g3", RcMap.get(map, "b"), 25)))
        run(f1:join())
        run(f2:join())
        run(f3:join())
        run(ctx.log("lookups " .. res.n))
        return "ok"
      end))
    end,
  },
  {
    "RcMap: structurally equal table keys share an entry",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = lookupOf(ctx, 0)
        local map = run(RcMap.make({ lookup = res.lookup }))
        local k1, k2, k3 = { id = 1 }, { id = 1 }, { id = 2 }
        run(Effect.scoped(Effect.gen(function(inner)
          local v1 = inner(RcMap.get(map, k1))
          local v2 = inner(RcMap.get(map, k2))
          local v3 = inner(RcMap.get(map, k3))
          inner(ctx.log("values " .. show({ n = 3, v1, v2, v3 })))
          local keys = inner(RcMap.keys(map))
          inner(ctx.log("keys " .. show(keys) .. " first is k1 " .. tostring(keys[1] == k1)))
        end)))
        run(ctx.log("lookups " .. res.n))
        return "ok"
      end))
    end,
  },
  {
    "RcMap: keys",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = lookupOf(ctx, 0)
        local map = run(RcMap.make({ lookup = res.lookup }))
        local sa = run(Scope.make())
        local sb = run(Scope.make())
        run(Scope.provide(RcMap.get(map, "a"), sa))
        run(Scope.provide(RcMap.get(map, "b"), sb))
        run(Scope.provide(RcMap.get(map, "c"), sa))
        run(ctx.log("keys " .. keysOf(run, map)))
        run(Scope.close(sb, Exit.void))
        run(ctx.log("keys " .. keysOf(run, map)))
        run(Scope.provide(RcMap.get(map, "b"), sa))
        run(ctx.log("keys " .. keysOf(run, map)))
        run(Scope.close(sa, Exit.void))
        run(ctx.log("keys " .. keysOf(run, map)))
        return "ok"
      end))
    end,
  },
  {
    "RcMap: idleTimeToLive keeps an entry, a get within reuses it",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = lookupOf(ctx, 0)
        local map = run(RcMap.make({ lookup = res.lookup, idleTimeToLive = 1000 }))
        run(user(ctx, "g1", RcMap.get(map, "a"), 100))
        run(Effect.sleep(500))
        run(user(ctx, "g2", RcMap.get(map, "a"), 100))
        run(ctx.log("keys " .. keysOf(run, map)))
        run(Effect.sleep(1500))
        run(ctx.log("keys " .. keysOf(run, map)))
        run(user(ctx, "g3", RcMap.get(map, "a"), 0))
        run(ctx.log("lookups " .. res.n))
        return "ok"
      end))
    end,
  },
  {
    "RcMap: a get at the expiry keeps the entry",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = lookupOf(ctx, 0)
        local map = run(RcMap.make({ lookup = res.lookup, idleTimeToLive = 1000 }))
        run(user(ctx, "g1", RcMap.get(map, "a"), 100))
        run(Effect.sleep(950))
        run(user(ctx, "g2", RcMap.get(map, "a"), 200))
        run(Effect.sleep(900))
        run(ctx.log("still idle"))
        run(Effect.sleep(200))
        run(ctx.log("lookups " .. res.n))
        return "ok"
      end))
    end,
  },
  {
    "RcMap: idleTimeToLive per key",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = lookupOf(ctx, 0)
        local map = run(RcMap.make({
          lookup = res.lookup,
          idleTimeToLive = function(key)
            return key == "slow" and 1000 or 0
          end,
        }))
        run(user(ctx, "g1", RcMap.get(map, "slow"), 0))
        run(user(ctx, "g2", RcMap.get(map, "fast"), 0))
        run(ctx.log("keys " .. keysOf(run, map)))
        run(Effect.sleep(1500))
        run(ctx.log("keys " .. keysOf(run, map)))
        return "ok"
      end))
    end,
  },
  {
    "RcMap: idleTimeToLive infinity",
    function(ctx)
      return Effect.gen(function(run)
        local outer = run(Scope.make())
        local res = lookupOf(ctx, 0)
        local make = RcMap.make({ lookup = res.lookup, idleTimeToLive = Duration.infinity })
        local map = run(Scope.provide(make, outer))
        run(user(ctx, "g1", RcMap.get(map, "a"), 0))
        run(Effect.sleep(3000))
        run(ctx.log("keys " .. keysOf(run, map)))
        run(Scope.close(outer, Exit.void))
        run(ctx.log("map scope closed"))
        return "ok"
      end)
    end,
  },
  {
    "RcMap: invalidate while held",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = lookupOf(ctx, 0)
        local map = run(RcMap.make({ lookup = res.lookup }))
        local f1 = run(Effect.fork(user(ctx, "g1", RcMap.get(map, "a"), 300)))
        run(Effect.sleep(100))
        run(RcMap.invalidate(map, "a"))
        run(ctx.log("invalidated; keys " .. keysOf(run, map)))
        run(Effect.sleep(50))
        run(user(ctx, "g2", RcMap.get(map, "a"), 0))
        run(f1:join())
        run(RcMap.invalidate(map, "zzz"))
        run(ctx.log("lookups " .. res.n))
        return "ok"
      end))
    end,
  },
  {
    "RcMap: invalidate while idle",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = lookupOf(ctx, 0)
        local map = run(RcMap.make({ lookup = res.lookup, idleTimeToLive = 1000 }))
        run(user(ctx, "g1", RcMap.get(map, "a"), 0))
        run(Effect.sleep(100))
        run(RcMap.invalidate(map, "a"))
        run(ctx.log("invalidated; keys " .. keysOf(run, map)))
        run(Effect.sleep(2000))
        run(ctx.log("after the old expiry"))
        return "ok"
      end))
    end,
  },
  {
    "RcMap: capacity",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = lookupOf(ctx, 0)
        local map = run(RcMap.make({ lookup = res.lookup, capacity = 2 }))
        local sa = run(Scope.make())
        run(Scope.provide(RcMap.get(map, "a"), sa))
        run(Scope.provide(RcMap.get(map, "b"), sa))
        run(Scope.provide(RcMap.get(map, "a"), sa))
        local over = run(Effect.exit(Effect.scoped(RcMap.get(map, "c"))))
        run(ctx.log("c " .. errStr(over)))
        run(ctx.log("keys " .. keysOf(run, map)))
        run(Scope.close(sa, Exit.void))
        local ok = run(Effect.exit(Effect.scoped(RcMap.get(map, "c"))))
        run(ctx.log("c " .. errStr(ok)))
        return "ok"
      end))
    end,
  },
  {
    "RcMap: idle entries count toward capacity",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = lookupOf(ctx, 0)
        local map = run(RcMap.make({ lookup = res.lookup, capacity = 1, idleTimeToLive = 1000 }))
        run(user(ctx, "g1", RcMap.get(map, "a"), 0))
        local over = run(Effect.exit(Effect.scoped(RcMap.get(map, "b"))))
        run(ctx.log("b " .. errStr(over)))
        run(Effect.sleep(1500))
        local ok = run(Effect.exit(Effect.scoped(RcMap.get(map, "b"))))
        run(ctx.log("b " .. errStr(ok)))
        return "ok"
      end))
    end,
  },
  {
    "RcMap: capacity 0 and negative",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = lookupOf(ctx, 0)
        local zero = run(RcMap.make({ lookup = res.lookup, capacity = 0 }))
        local neg = run(RcMap.make({ lookup = res.lookup, capacity = -3 }))
        local a = run(Effect.exit(Effect.scoped(RcMap.get(zero, "a"))))
        run(ctx.log("zero " .. errStr(a)))
        local b = run(Effect.exit(Effect.scoped(RcMap.get(neg, "a"))))
        run(ctx.log("neg " .. errStr(b)))
        return "ok"
      end))
    end,
  },
  {
    "RcMap: a failed lookup with no idleTimeToLive",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = flaky(ctx)
        local map = run(RcMap.make({ lookup = res.lookup }))
        local first = run(Effect.exit(user(ctx, "g1", RcMap.get(map, "a"), 0)))
        run(ctx.log("first " .. exitStr(first) .. "; keys " .. keysOf(run, map)))
        local second = run(Effect.exit(user(ctx, "g2", RcMap.get(map, "a"), 0)))
        run(ctx.log("second " .. exitStr(second)))
        return "ok"
      end))
    end,
  },
  {
    "RcMap: a failed lookup stays for idleTimeToLive",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = flaky(ctx)
        local map = run(RcMap.make({ lookup = res.lookup, idleTimeToLive = 1000 }))
        local first = run(Effect.exit(user(ctx, "g1", RcMap.get(map, "a"), 0)))
        run(ctx.log("first " .. exitStr(first) .. "; keys " .. keysOf(run, map)))
        run(Effect.sleep(500))
        local second = run(Effect.exit(user(ctx, "g2", RcMap.get(map, "a"), 0)))
        run(ctx.log("second " .. exitStr(second)))
        run(Effect.sleep(1500))
        local third = run(Effect.exit(user(ctx, "g3", RcMap.get(map, "a"), 0)))
        run(ctx.log("third " .. exitStr(third) .. "; lookups " .. res.n))
        return "ok"
      end))
    end,
  },
  {
    "RcMap: a lookup that interrupts itself",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local n = 0
        local map = run(RcMap.make({
          lookup = function(key)
            return Effect.suspend(function()
              n = n + 1
              if n == 1 then
                return Effect.interrupt
              end
              return Effect.succeed(key .. n)
            end)
          end,
          idleTimeToLive = 1000,
        }))
        local first = run(Effect.exit(user(ctx, "g1", RcMap.get(map, "a"), 0)))
        run(ctx.log("first " .. exitStr(first) .. "; keys " .. keysOf(run, map)))
        local second = run(Effect.exit(user(ctx, "g2", RcMap.get(map, "a"), 0)))
        run(ctx.log("second " .. exitStr(second)))
        return "ok"
      end))
    end,
  },
  {
    "RcMap: closing the map's scope",
    function(ctx)
      return Effect.gen(function(run)
        local outer = run(Scope.make())
        local res = lookupOf(ctx, 0)
        local make = RcMap.make({ lookup = res.lookup, idleTimeToLive = 1000 })
        local map = run(Scope.provide(make, outer))
        local f1 = run(Effect.fork(user(ctx, "g1", RcMap.get(map, "a"), 500)))
        run(Effect.sleep(50))
        run(user(ctx, "g2", RcMap.get(map, "b"), 0))
        run(Effect.sleep(50))
        run(Scope.close(outer, Exit.void))
        run(ctx.log("map scope closed"))
        run(f1:join())
        local after = run(Effect.exit(Effect.scoped(RcMap.get(map, "a"))))
        run(ctx.log("get after close " .. exitStr(after)))
        local keys = run(Effect.exit(RcMap.keys(map)))
        run(ctx.log("keys after close " .. exitStr(keys)))
        run(RcMap.invalidate(map, "a"))
        run(ctx.log("invalidate after close"))
        return "ok"
      end)
    end,
  },
  {
    "RcMap: a getter interrupted during the lookup",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = interruptible(ctx, "m", 1000)
        local map = run(RcMap.make({
          lookup = function()
            return res.acquire
          end,
        }))
        local f1 = run(Effect.fork(user(ctx, "g1", RcMap.get(map, "a"), 0)))
        run(Effect.sleep(100))
        run(f1:interrupt())
        run(ctx.log("g1 interrupted; keys " .. keysOf(run, map)))
        run(user(ctx, "g2", RcMap.get(map, "a"), 0))
        return "ok"
      end))
    end,
    3000,
  },
  {
    "RcMap: a getter interrupted during the lookup, with idleTimeToLive",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local res = interruptible(ctx, "m", 1000)
        local map = run(RcMap.make({
          lookup = function()
            return res.acquire
          end,
          idleTimeToLive = 500,
        }))
        local f1 = run(Effect.fork(user(ctx, "g1", RcMap.get(map, "a"), 0)))
        run(Effect.sleep(100))
        run(f1:interrupt())
        run(ctx.log("g1 interrupted; keys " .. keysOf(run, map)))
        run(Effect.sleep(1000))
        run(ctx.log("keys " .. keysOf(run, map)))
        run(user(ctx, "g2", RcMap.get(map, "a"), 0))
        return "ok"
      end))
    end,
    3000,
  },
  {
    "RcMap: a lookup interrupts itself after its getter left",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local map = run(RcMap.make({
          lookup = function(key)
            local resource = Effect.acquireRelease(ctx.log("lookup " .. key):as(key), function(v)
              return ctx.log("release " .. v)
            end)
            return resource
              :flatMap(function()
                return Effect.sleep(200)
              end)
              :flatMap(function()
                return Effect.interrupt
              end)
          end,
          idleTimeToLive = 1000,
        }))
        local f1 = run(Effect.fork(user(ctx, "g1", RcMap.get(map, "a"), 0)))
        run(Effect.sleep(100))
        run(f1:interrupt())
        run(ctx.log("g1 interrupted; keys " .. keysOf(run, map)))
        run(Effect.sleep(200))
        run(ctx.log("keys " .. keysOf(run, map)))
        return "ok"
      end))
    end,
  },
  {
    "RcMap: the services the lookup sees",
    function(ctx)
      local S = Context.Service("rcmap/S")
      local T = Context.Service("rcmap/T")
      local U = Context.Service("rcmap/U")
      local readAll = Effect.contextWith(function(context)
        local function get(key)
          return Context.getOrElse(context, key, function()
            return "-"
          end)
        end
        return Effect.succeed("S=" .. get(S) .. " T=" .. get(T) .. " U=" .. get(U))
      end)
      return Effect.scoped(Effect.gen(function(run)
        local make = RcMap.make({
          lookup = function()
            return readAll
          end,
        })
        local map = run(make:provideService(S, "make"):provideService(T, "make"))
        local get = Effect.scoped(RcMap.get(map, "a"))
        local v = run(get:provideService(S, "get"):provideService(U, "get"))
        run(ctx.log("lookup saw " .. v))
        return "ok"
      end))
    end,
  },
  {
    "RcMap: a release that fails at the idle expiry is logged",
    function(ctx)
      return Effect.scoped(Effect.gen(function(run)
        local logged = {}
        local logger = Logger.make(function(o)
          logged[#logged + 1] = o.logLevel .. " " .. show(o.message) .. " " .. causeStr(o.cause)
        end)
        local make = RcMap.make({ lookup = badRelease(ctx), idleTimeToLive = 100 })
        -- The timer runs in the map's context: only its loggers see the log.
        local map = run(make:provideService(Logger.CurrentLoggers, { logger }))
        local exit = run(Effect.exit(Effect.scoped(RcMap.get(map, "a"))))
        run(ctx.log("get " .. exitStr(exit)))
        run(Effect.sleep(200))
        logged.n = #logged
        run(ctx.log("logged " .. show(logged)))
        return "ok"
      end))
    end,
  },
  {
    "RcMap: releases that fail at once, and when the map closes",
    function(ctx)
      return Effect.gen(function(run)
        local outer = run(Scope.make())
        local make = RcMap.make({
          lookup = badRelease(ctx),
          idleTimeToLive = function(key)
            return key == "now" and 0 or 1000
          end,
        })
        local map = run(Scope.provide(make, outer))
        local now = run(Effect.exit(Effect.scoped(RcMap.get(map, "now"))))
        run(ctx.log("get now " .. exitStr(now)))
        run(Effect.scoped(RcMap.get(map, "a")))
        run(Effect.scoped(RcMap.get(map, "b")))
        local exit = run(Effect.exit(Scope.close(outer, Exit.void)))
        run(ctx.log("close " .. exitStr(exit)))
        return "ok"
      end)
    end,
  },
}

describe("RcMap", function()
  describe("against the ground truth", function()
    for _, c in ipairs(cases) do
      it(c[1], function()
        local ctx = newCase()
        assert.are.same(expected[c[1]], ctx.run(c[2](ctx), c[3]))
      end)
    end
  end)

  ---@param options leffect.RcMap.Options
  ---@param body fun(run: (fun(effect: leffect.Effect): any), map: leffect.RcMap): any
  ---@return leffect.Exit?
  local function withMap(options, body)
    local exit = TestScheduler.new():run(Effect.scoped(Effect.gen(function(run)
      return body(run, run(RcMap.make(options)))
    end)))
    return exit
  end

  local function identity(key)
    return Effect.succeed(key)
  end

  it("isRcMap tells an RcMap from other values", function()
    local exit = withMap({ lookup = identity }, function(_, map)
      return map
    end)
    ---@cast exit -nil
    assert.is_true(RcMap.isRcMap(exit.value))
    assert.is_false(RcMap.isRcMap({}))
    assert.is_false(RcMap.isRcMap(nil))
    assert.is_false(RcMap.isRcMap(Effect.succeed(1)))
  end)

  it("checks its arguments when called", function()
    assert.has_error(function()
      ---@diagnostic disable-next-line: param-type-mismatch
      RcMap.make(nil)
    end, "RcMap.make: expected an options table, got nil")
    assert.has_error(function()
      ---@diagnostic disable-next-line: missing-fields
      RcMap.make({})
    end, "RcMap.make: expected a function for lookup, got nil")
    assert.has_error(function()
      ---@diagnostic disable-next-line: assign-type-mismatch
      RcMap.make({ lookup = identity, capacity = "2" })
    end, "RcMap.make: expected a number for capacity, got 2")
    for _, name in ipairs({ "get", "keys", "invalidate" }) do
      local ok, err = pcall(RcMap[name], "x", "a")
      assert.is_false(ok)
      assert.matches("RcMap%." .. name .. ": expected an RcMap, got x$", err)
    end
  end)

  it("dies without a Scope, or with an invalid idleTimeToLive", function()
    local scheduler = TestScheduler.new()
    local noScope = scheduler:run(RcMap.make({ lookup = identity }))
    ---@cast noScope -nil
    assert.are.equal("Die", noScope.cause.reasons[1]._tag)
    assert.matches("no Scope", tostring(noScope.cause.reasons[1].defect))
    local bad =
      scheduler:run(Effect.scoped(RcMap.make({ lookup = identity, idleTimeToLive = "soon" })))
    ---@cast bad -nil
    assert.matches("Invalid Input: soon", tostring(bad.cause.reasons[1].defect))
    local perKey = withMap({
      lookup = identity,
      idleTimeToLive = function()
        return "later"
      end,
    }, function(run, map)
      local exit = run(Effect.exit(Effect.scoped(RcMap.get(map, "a"))))
      return { exit = exit, keys = run(RcMap.keys(map)) }
    end)
    ---@cast perKey -nil
    assert.matches("Invalid Input: later", tostring(perKey.value.exit.cause.reasons[1].defect))
    assert.are.equal(0, perKey.value.keys.n)
    local unscoped = scheduler:run(Effect.gen(function(run)
      local scope = run(Scope.make())
      local map = run(Scope.provide(RcMap.make({ lookup = identity }), scope))
      local exit = run(Effect.exit(RcMap.get(map, "a")))
      return { exit = exit, keys = run(RcMap.keys(map)) }
    end))
    ---@cast unscoped -nil
    assert.matches("no Scope", tostring(unscoped.value.exit.cause.reasons[1].defect))
    -- Found before the map is touched: no entry is left behind.
    assert.are.equal(0, unscoped.value.keys.n)
  end)

  it("fails a new key with an ExceededCapacityError while full", function()
    local exit = withMap({ lookup = identity, capacity = 1 }, function(run, map)
      run(RcMap.get(map, "a"))
      return run(Effect.exit(RcMap.get(map, "b")))
    end)
    ---@cast exit -nil
    local err = exit.value.cause.reasons[1].error
    assert.are.equal("ExceededCapacityError", err._tag)
    assert.are.equal("RcMap attempted to exceed capacity of 1", err.message)
    assert.are.equal(
      "ExceededCapacityError: RcMap attempted to exceed capacity of 1",
      tostring(err)
    )
  end)

  it("keeps many keys in insertion order as entries come and go", function()
    local exit = withMap({ lookup = identity }, function(run, map)
      for i = 1, 100 do
        run(RcMap.get(map, { i = i }))
      end
      for i = 1, 100, 2 do
        run(RcMap.invalidate(map, { i = i }))
      end
      run(RcMap.get(map, { i = 1 }))
      return run(RcMap.keys(map))
    end)
    ---@cast exit -nil
    local keys = exit.value
    assert.are.equal(51, keys.n)
    for j = 1, 50 do
      assert.are.equal(2 * j, keys[j].i)
    end
    assert.are.equal(1, keys[51].i)
  end)

  it("takes nil, numbers and nested tables as keys", function()
    local lookups = 0
    local exit = withMap({
      lookup = function()
        lookups = lookups + 1
        return Effect.succeed(lookups)
      end,
    }, function(run, map)
      local values = {
        run(RcMap.get(map, nil)),
        run(RcMap.get(map, nil)),
        run(RcMap.get(map, 1)),
        run(RcMap.get(map, 1.0)),
        run(RcMap.get(map, { a = { 1, 2 } })),
        run(RcMap.get(map, { a = { 1, 2 } })),
        run(RcMap.get(map, { a = { 1, 3 } })),
      }
      return { values = values, keys = run(RcMap.keys(map)) }
    end)
    ---@cast exit -nil
    assert.are.same({ 1, 1, 2, 2, 3, 3, 4 }, exit.value.values)
    assert.are.equal(4, exit.value.keys.n)
    assert.is_nil(exit.value.keys[1])
    assert.are.equal(1, exit.value.keys[2])
  end)
end)

-- Generated from m12-rc.out.
expected = {
  ["RcMap: one lookup per key, shared"] = {
    't=0 lookup "a"',
    't=50 lookup "b"',
    't=100 g1 got "a1"',
    't=100 g2 got "a1"',
    't=150 g3 got "b2"',
    "t=175 g3 done",
    "t=175 release b2",
    "t=300 g1 done",
    "t=400 g2 done",
    "t=400 release a1",
    "t=400 lookups 2",
    't=400 end Success("ok")',
  },
  ["RcMap: structurally equal table keys share an entry"] = {
    't=0 lookup {"id":1}',
    't=0 lookup {"id":2}',
    't=0 values ["11","11","22"]',
    't=0 keys [{"id":1},{"id":2}] first is k1 true',
    "t=0 release 22",
    "t=0 release 11",
    "t=0 lookups 2",
    't=0 end Success("ok")',
  },
  ["RcMap: keys"] = {
    't=0 lookup "a"',
    't=0 lookup "b"',
    't=0 lookup "c"',
    't=0 keys ["a","b","c"]',
    "t=0 release b2",
    't=0 keys ["a","c"]',
    't=0 lookup "b"',
    't=0 keys ["a","c","b"]',
    "t=0 release b4",
    "t=0 release c3",
    "t=0 release a1",
    "t=0 keys []",
    't=0 end Success("ok")',
  },
  ["RcMap: idleTimeToLive keeps an entry, a get within reuses it"] = {
    't=0 lookup "a"',
    't=0 g1 got "a1"',
    "t=100 g1 done",
    't=600 g2 got "a1"',
    "t=700 g2 done",
    't=700 keys ["a"]',
    "t=1700 release a1",
    "t=2200 keys []",
    't=2200 lookup "a"',
    't=2200 g3 got "a2"',
    "t=2200 g3 done",
    "t=2200 lookups 2",
    "t=2200 release a2",
    't=2200 end Success("ok")',
  },
  ["RcMap: a get at the expiry keeps the entry"] = {
    't=0 lookup "a"',
    't=0 g1 got "a1"',
    "t=100 g1 done",
    't=1050 g2 got "a1"',
    "t=1250 g2 done",
    "t=2150 still idle",
    "t=2250 release a1",
    "t=2350 lookups 1",
    't=2350 end Success("ok")',
  },
  ["RcMap: idleTimeToLive per key"] = {
    't=0 lookup "slow"',
    't=0 g1 got "slow1"',
    "t=0 g1 done",
    't=0 lookup "fast"',
    't=0 g2 got "fast2"',
    "t=0 g2 done",
    "t=0 release fast2",
    't=0 keys ["slow"]',
    "t=1000 release slow1",
    "t=1500 keys []",
    't=1500 end Success("ok")',
  },
  ["RcMap: idleTimeToLive infinity"] = {
    't=0 lookup "a"',
    't=0 g1 got "a1"',
    "t=0 g1 done",
    't=3000 keys ["a"]',
    "t=3000 release a1",
    "t=3000 map scope closed",
    't=3000 end Success("ok")',
  },
  ["RcMap: invalidate while held"] = {
    't=0 lookup "a"',
    't=0 g1 got "a1"',
    "t=100 invalidated; keys []",
    't=150 lookup "a"',
    't=150 g2 got "a2"',
    "t=150 g2 done",
    "t=150 release a2",
    "t=300 g1 done",
    "t=300 release a1",
    "t=300 lookups 2",
    't=300 end Success("ok")',
  },
  ["RcMap: invalidate while idle"] = {
    't=0 lookup "a"',
    't=0 g1 got "a1"',
    "t=0 g1 done",
    "t=100 release a1",
    "t=100 invalidated; keys []",
    "t=2100 after the old expiry",
    't=2100 end Success("ok")',
  },
  ["RcMap: capacity"] = {
    't=0 lookup "a"',
    't=0 lookup "b"',
    "t=0 c Fail(ExceededCapacityError: RcMap attempted to exceed capacity of 2)",
    't=0 keys ["a","b"]',
    "t=0 release b2",
    "t=0 release a1",
    't=0 lookup "c"',
    "t=0 release c3",
    't=0 c Success("c3")',
    't=0 end Success("ok")',
  },
  ["RcMap: idle entries count toward capacity"] = {
    't=0 lookup "a"',
    't=0 g1 got "a1"',
    "t=0 g1 done",
    "t=0 b Fail(ExceededCapacityError: RcMap attempted to exceed capacity of 1)",
    "t=1000 release a1",
    't=1500 lookup "b"',
    't=1500 b Success("b2")',
    "t=1500 release b2",
    't=1500 end Success("ok")',
  },
  ["RcMap: capacity 0 and negative"] = {
    "t=0 zero Fail(ExceededCapacityError: RcMap attempted to exceed capacity of 0)",
    "t=0 neg Fail(ExceededCapacityError: RcMap attempted to exceed capacity of 0)",
    't=0 end Success("ok")',
  },
  ["RcMap: a failed lookup with no idleTimeToLive"] = {
    't=0 first Failure[Fail("boom a")]; keys []',
    "t=0 lookup a2",
    't=0 g2 got "a2"',
    "t=0 g2 done",
    't=0 second Success("a2")',
    't=0 end Success("ok")',
  },
  ["RcMap: a failed lookup stays for idleTimeToLive"] = {
    't=0 first Failure[Fail("boom a")]; keys ["a"]',
    't=500 second Failure[Fail("boom a")]',
    "t=2000 lookup a2",
    't=2000 g3 got "a2"',
    "t=2000 g3 done",
    't=2000 third Success("a2"); lookups 2',
    't=2000 end Success("ok")',
  },
  ["RcMap: a lookup that interrupts itself"] = {
    "t=0 first Failure[Interrupt]; keys []",
    't=0 g2 got "a2"',
    "t=0 g2 done",
    't=0 second Success("a2")',
    't=0 end Success("ok")',
  },
  ["RcMap: closing the map's scope"] = {
    't=0 lookup "a"',
    't=0 g1 got "a1"',
    't=50 lookup "b"',
    't=50 g2 got "b2"',
    "t=50 g2 done",
    "t=100 release a1",
    "t=100 release b2",
    "t=100 map scope closed",
    "t=500 g1 done",
    "t=500 get after close Failure[Interrupt]",
    "t=500 keys after close Failure[Interrupt]",
    "t=500 invalidate after close",
    't=500 end Success("ok")',
  },
  ["RcMap: a getter interrupted during the lookup"] = {
    "t=0 m acquire start",
    "t=100 m acquire interrupted",
    "t=100 g1 interrupted; keys []",
    "t=100 m acquire start",
    "t=1100 m acquire 1",
    "t=1100 g2 got 1",
    "t=1100 g2 done",
    't=1100 end Success("ok")',
  },
  ["RcMap: a getter interrupted during the lookup, with idleTimeToLive"] = {
    "t=0 m acquire start",
    't=100 g1 interrupted; keys ["a"]',
    "t=600 m acquire interrupted",
    "t=1100 keys []",
    "t=1100 m acquire start",
    "t=2100 m acquire 1",
    "t=2100 g2 got 1",
    "t=2100 g2 done",
    't=2100 end Success("ok")',
  },
  ["RcMap: a lookup interrupts itself after its getter left"] = {
    "t=0 lookup a",
    't=100 g1 interrupted; keys ["a"]',
    "t=200 release a",
    "t=300 keys []",
    't=300 end Success("ok")',
  },
  ["RcMap: the services the lookup sees"] = {
    "t=0 lookup saw S=get T=make U=get",
    't=0 end Success("ok")',
  },
  ["RcMap: a release that fails at the idle expiry is logged"] = {
    't=0 get Success("a")',
    "t=100 release a",
    [=[t=200 logged ["Error [\"Unhandled error in RcMap finalizer\"] [Fail(\"bad a\")]"]]=],
    't=200 end Success("ok")',
  },
  ["RcMap: releases that fail at once, and when the map closes"] = {
    "t=0 release now",
    't=0 get now Failure[Fail("bad now")]',
    "t=0 release a",
    "t=0 release b",
    't=0 close Failure[Fail("bad a"), Fail("bad b")]',
    't=0 end Success("ok")',
  },
}
