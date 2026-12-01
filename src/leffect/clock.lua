--- Clock: the service that tells the time and sleeps
--- (specifications/51-clock.md §51, 4.1.5's `Clock` module).
---
--- ```lua
--- local now = Clock.currentTimeMillis -- an effect
--- local fake = Effect.provideService(program, Clock.Clock, myClock)
--- ```
---
--- The default clock reads the scheduler of the fiber that calls it: under the
--- test scheduler, every time it gives is virtual. A custom clock is a table
--- with the fields of `leffect.Clock`.

local Context = require("leffect.context")
local Duration = require("leffect.duration")
local Fiber = require("leffect.fiber")
local core = require("leffect.core")

local floor, osTime = math.floor, os.time
local huge = math.huge
local toMillis = Duration.toMillis

---@class leffect.Clock
---@field currentTimeMillisUnsafe fun(self: leffect.Clock): number Wall clock, whole milliseconds.
---@field currentTimeMillis leffect.Effect
---@field currentTimeNanosUnsafe fun(self: leffect.Clock): number Wall clock, nanoseconds.
---@field currentTimeNanos leffect.Effect
---@field monotonicTimeNanosUnsafe fun(self: leffect.Clock): number From an arbitrary start.
---@field monotonicTimeNanos leffect.Effect
---@field sleep fun(self: leffect.Clock, duration: leffect.Duration): leffect.Effect

local Clock = {}

local getCurrent = Fiber.getCurrent

-- Outside a fiber: whole seconds from os.time, and a monotonic clock kept
-- from going down, as v4's fallback without hrtime (§51.4).
local lastMonotonic = 0

---@return number
local function wallNanos()
  local fiber = getCurrent()
  if fiber == nil then
    return osTime() * 1e9
  end
  local scheduler = fiber.scheduler
  if scheduler.currentTimeNanos then
    return scheduler:currentTimeNanos()
  end
  return scheduler:now() * 1e6
end

---@return number
local function monotonicNanos()
  local fiber = getCurrent()
  if fiber == nil then
    local t = osTime() * 1e9
    if t > lastMonotonic then
      lastMonotonic = t
    end
    return lastMonotonic
  end
  local scheduler = fiber.scheduler
  if scheduler.monotonicTimeNanos then
    return scheduler:monotonicTimeNanos()
  end
  return scheduler:now() * 1e6
end

---@type leffect.Clock
---@diagnostic disable-next-line: missing-fields
local defaultClock = {}

function defaultClock:currentTimeNanosUnsafe() -- luacheck: ignore 212
  return wallNanos()
end

function defaultClock:currentTimeMillisUnsafe() -- luacheck: ignore 212
  return floor(wallNanos() / 1e6)
end

function defaultClock:monotonicTimeNanosUnsafe() -- luacheck: ignore 212
  return monotonicNanos()
end

defaultClock.currentTimeMillis = core.sync(function()
  return defaultClock:currentTimeMillisUnsafe()
end)
defaultClock.currentTimeNanos = core.sync(wallNanos)
defaultClock.monotonicTimeNanos = core.sync(monotonicNanos)

local never = core.async(function() end)

--- v4's `sleepMillis` on the duration's milliseconds (§59): no wait for 0
--- or less; forever for an infinite duration; otherwise a timer on the
--- fiber's scheduler. It takes any duration input, though a Clock is only
--- promised a Duration.
---@param duration leffect.Duration
---@return leffect.Effect
function defaultClock:sleep(duration) -- luacheck: ignore 212
  local ms = toMillis(duration)
  if ms <= 0 then
    return core.yieldNow
  elseif ms == huge then
    return never
  end
  return core.withFiber(function(fiber)
    local scheduler = fiber.scheduler
    return core.async(function(resume)
      return scheduler:after(ms, function()
        resume(core.exitVoid)
      end)
    end)
  end)
end

--- The Clock service. Its default reads the fiber's scheduler.
Clock.Clock = Context.Reference("effect/Clock", {
  defaultValue = function()
    return defaultClock
  end,
})

local ClockKey = Clock.Clock

--- Calls `f` with the fiber's Clock. `f` returns an effect.
---@param f fun(clock: leffect.Clock): leffect.Effect
---@return leffect.Effect
function Clock.clockWith(f)
  return core.withFiber(function(fiber)
    return f(Context.get(fiber.context, ClockKey))
  end)
end

local clockWith = Clock.clockWith

--- Succeeds with the wall clock, in whole milliseconds.
Clock.currentTimeMillis = clockWith(function(clock)
  return clock.currentTimeMillis
end)

--- Succeeds with the wall clock, in nanoseconds, as a float.
Clock.currentTimeNanos = clockWith(function(clock)
  return clock.currentTimeNanos
end)

--- Succeeds with a monotonic time in nanoseconds, from an arbitrary start.
Clock.monotonicTimeNanos = clockWith(function(clock)
  return clock.monotonicTimeNanos
end)

return Clock
