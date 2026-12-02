--- Console: where loggers write (specifications/76-loggers.md §77.2). The
--- Reference holds a table of six functions, called with a dot: `log`,
--- `error`, `warn`, `info`, `debug` and `trace`. A host provides its own:
---
--- ```lua
--- Effect.provideService(program, Console.Console, myConsole)
--- ```

local Context = require("leffect.context")
local Format = require("leffect.format")
local core = require("leffect.core")

local select, type = select, type
local concat = table.concat
local unpack = table.unpack or unpack -- luacheck: ignore 113 143

---@class leffect.Console
---@field log fun(...)
---@field error fun(...)
---@field warn fun(...)
---@field info fun(...)
---@field debug fun(...)
---@field trace fun(...)

local Console = {}

--- The arguments joined with spaces: strings as they are, other values
--- through the formatter. Nil arguments count.
local function line(...)
  local parts = {}
  for i = 1, select("#", ...) do
    local value = select(i, ...)
    parts[i] = type(value) == "string" and value or Format.format(value)
  end
  return concat(parts, " ") .. "\n"
end

-- io.stdout and io.stderr are read at each call, so a replacement is followed.
local function toStdout(...)
  io.stdout:write(line(...))
end

local function toStderr(...)
  io.stderr:write(line(...))
end

--- The default console: `log`, `info` and `debug` to stdout; `error`,
--- `warn` and `trace` to stderr, as Node's.
---@type leffect.Console
Console.defaultConsole = {
  log = toStdout,
  info = toStdout,
  debug = toStdout,
  error = toStderr,
  warn = toStderr,
  trace = toStderr,
}

--- The Console service.
Console.Console = Context.Reference("effect/Console", {
  defaultValue = function()
    return Console.defaultConsole
  end,
})

local ConsoleKey = Console.Console

--- Runs `f(console)` with the fiber's Console. `f` returns an effect.
---@param f fun(console: leffect.Console): leffect.Effect
---@return leffect.Effect
function Console.consoleWith(f)
  return core.withFiber(function(fiber)
    return f(Context.get(fiber.context, ConsoleKey))
  end)
end

local function caller(name)
  return function(...)
    local args = { n = select("#", ...), ... }
    return core.withFiber(function(fiber)
      Context.get(fiber.context, ConsoleKey)[name](unpack(args, 1, args.n))
      return core.exitVoid
    end)
  end
end

--- Effects that call the current console's function and succeed with nil.
Console.log = caller("log")
Console.error = caller("error")
Console.warn = caller("warn")
Console.info = caller("info")
Console.debug = caller("debug")
Console.trace = caller("trace")

return Console
