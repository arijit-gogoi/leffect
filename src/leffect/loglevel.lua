--- LogLevel: v4's levels, their order, and whether a level is enabled
--- (specifications/74-logging.md §74.2, §75.5).
---
--- ```lua
--- LogLevel.isGreaterThan("Info", "Debug") --> true
--- ```

local Context = require("leffect.context")
local References = require("leffect.references")
local core = require("leffect.core")

local error, tostring = error, tostring

---@alias leffect.LogLevel "All"|"Fatal"|"Error"|"Warn"|"Info"|"Debug"|"Trace"|"None"
---@alias leffect.LogLevel.Severity "Fatal"|"Error"|"Warn"|"Info"|"Debug"|"Trace"

local ORDINALS = {
  All = -9007199254740991,
  Fatal = 50000,
  Error = 40000,
  Warn = 30000,
  Info = 20000,
  Debug = 10000,
  Trace = 0,
  None = 9007199254740991,
}

local LogLevel = {}

--- The eight levels, in v4's order.
LogLevel.values = { "All", "Fatal", "Error", "Warn", "Info", "Debug", "Trace", "None" }

--- The ordinal of `level`; raises at `level` (default 2) for an unknown one.
---@param level any
---@param depth integer?
---@return number
local function ordinal(level, depth)
  local n = ORDINALS[level]
  if n == nil then
    error("LogLevel: unknown level " .. tostring(level), depth or 2)
  end
  return n
end

-- Internal: the run loop of a log call checks levels with it.
LogLevel.ordinalOf = ordinal

--- v4's ordinal of `level`: `"Trace"` is 0, `"Fatal"` 50000.
---@param level leffect.LogLevel
---@return number
function LogLevel.getOrdinal(level)
  return ordinal(level, 3)
end

---@param self leffect.LogLevel
---@param that leffect.LogLevel
---@return boolean
function LogLevel.isGreaterThan(self, that)
  return ordinal(self, 3) > ordinal(that, 3)
end

---@param self leffect.LogLevel
---@param that leffect.LogLevel
---@return boolean
function LogLevel.isGreaterThanOrEqualTo(self, that)
  return ordinal(self, 3) >= ordinal(that, 3)
end

---@param self leffect.LogLevel
---@param that leffect.LogLevel
---@return boolean
function LogLevel.isLessThan(self, that)
  return ordinal(self, 3) < ordinal(that, 3)
end

---@param self leffect.LogLevel
---@param that leffect.LogLevel
---@return boolean
function LogLevel.isLessThanOrEqualTo(self, that)
  return ordinal(self, 3) <= ordinal(that, 3)
end

--- Succeeds with whether a message at `level` would be logged under the
--- current `References.MinimumLogLevel`.
---@param level leffect.LogLevel
---@return leffect.Effect
function LogLevel.isEnabled(level)
  ordinal(level, 3)
  return core.withFiber(function(fiber)
    local minimum = Context.get(fiber.context, References.MinimumLogLevel)
    return core.exitSucceed(ordinal(minimum, 0) <= ORDINALS[level])
  end)
end

return LogLevel
