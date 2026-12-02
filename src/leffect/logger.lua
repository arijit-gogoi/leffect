--- Logger: what a log call reaches (specifications/76-loggers.md §76).
---
--- ```lua
--- local program = Effect.log("hello"):annotateLogs("user", 7)
--- Effect.provide(program, Logger.layer({ Logger.consoleLogFmt }))
--- ```
---
--- A logger is called as `logger.log(options)`, with v4's five fields:
--- `message` (a list with `n`), `logLevel`, `cause`, `fiber` and `date`
--- (milliseconds since the Unix epoch).

local Cause = require("leffect.cause")
local Clock = require("leffect.clock")
local Console = require("leffect.console")
local Context = require("leffect.context")
local Format = require("leffect.format")
local References = require("leffect.references")
local Tracer = require("leffect.tracer")
local core = require("leffect.core")

local error, getmetatable, ipairs, next, pairs, setmetatable, tostring, type =
  error, getmetatable, ipairs, next, pairs, setmetatable, tostring, type
local floor = math.floor
local date, sformat = os.date, string.format
local concat, sort = table.concat, table.sort
local unpack = table.unpack or unpack -- luacheck: ignore 113 143

---@class leffect.Logger.Options
---@field message table The messages, a list with a field `n`.
---@field logLevel leffect.LogLevel.Severity
---@field cause leffect.Cause
---@field fiber leffect.Fiber
---@field date number Milliseconds since the Unix epoch, from the Clock.

---@class leffect.Logger
---@field log fun(options: leffect.Logger.Options): any

local LoggerMT = { __name = "leffect.Logger" }

local Logger = {}

--- A logger that calls `log(options)`.
---@param log fun(options: leffect.Logger.Options): any
---@return leffect.Logger
function Logger.make(log)
  if type(log) ~= "function" then
    error("Logger.make: expected a function, got " .. type(log), 2)
  end
  return setmetatable({ log = log }, LoggerMT)
end

local make = Logger.make

---@param value any
---@return boolean
function Logger.isLogger(value)
  return getmetatable(value) == LoggerMT
end

--- A logger whose output is `f` of `self`'s.
---@param self leffect.Logger
---@param f fun(output: any): any
---@return leffect.Logger
function Logger.map(self, f)
  return make(function(options)
    return f(self.log(options))
  end)
end

-- Shared pieces of the formats ----------------------------------------------

local function get(options, key)
  return Context.get(options.fiber.context, key)
end

local function messageList(options)
  local message = options.message
  return message, message.n or #message
end

--- `date` split into whole seconds and milliseconds.
local function split(ms)
  local seconds = floor(ms / 1000)
  return seconds, floor(ms - seconds * 1000)
end

--- `HH:MM:SS.mmm` in local time, as v4's `defaultDateFormat`.
local function localTime(ms)
  local seconds, millis = split(ms)
  return date("%H:%M:%S", seconds) .. sformat(".%03d", millis)
end

--- `YYYY-MM-DDTHH:MM:SS.mmmZ`, as JavaScript's `toISOString`.
local function isoTime(ms)
  local seconds, millis = split(ms)
  return date("!%Y-%m-%dT%H:%M:%S", seconds) .. sformat(".%03dZ", millis)
end

--- v4's `formatLabel`: whitespace, `=` and `"` become `_`.
local function formatLabel(label)
  return (label:gsub('[%s="]', "_"))
end

--- Each span as ` label=Nms`, the newest first.
local function spansText(options)
  local out = {}
  for i, span in ipairs(get(options, References.CurrentLogSpans)) do
    out[i] = " " .. formatLabel(span[1]) .. "=" .. Format.number(options.date - span[2]) .. "ms"
  end
  return concat(out)
end

--- The keys of a record, sorted.
local function sortedKeys(record)
  local keys = {}
  for k in pairs(record) do
    keys[#keys + 1] = k
  end
  sort(keys, function(a, b)
    return tostring(a) < tostring(b)
  end)
  return keys
end

local function upper(level)
  return level:upper()
end

-- The loggers' References (§74.1) ---------------------------------------------

--- `defaultLogger`'s line: the header, the messages, the cause text, then the
--- annotations, through `console.log` (`console.error` under `LogToStderr`).
Logger.defaultLogger = make(function(options)
  local args = {
    "[" .. localTime(options.date) .. "] " .. upper(options.logLevel) .. " (#" .. tostring(
      options.fiber.id
    ) .. ")" .. spansText(options) .. ":",
  }
  local count = 1
  local message, n = messageList(options)
  for i = 1, n do
    count = count + 1
    args[count] = message[i]
  end
  if not Cause.isEmpty(options.cause) then
    count = count + 1
    args[count] = Cause.pretty(options.cause)
  end
  local annotations = get(options, References.CurrentLogAnnotations)
  if next(annotations) ~= nil then
    count = count + 1
    args[count] = annotations
  end
  local console = get(options, Console.Console)
  local write = get(options, Logger.LogToStderr) and console.error or console.log
  write(unpack(args, 1, count))
end)

local function noSpan()
  return nil
end

--- v4's `toStringUnknown`: a string as it is, a table as JSON with a
--- two-space indent, any other value through the formatter.
local function toStringUnknown(value)
  local kind = type(value)
  if kind == "string" then
    return value
  elseif kind == "table" then
    return Format.json(value, 2)
  end
  return Format.format(value)
end

--- Turns each log call into an event on the current span
--- (specifications/83-spans.md §84.1): the message text, the clock's
--- nanoseconds, and the log annotations with `effect.fiberId`,
--- `effect.logLevel` and `effect.cause`. Does nothing without a current
--- native span, or when it has ended.
Logger.tracerLogger = make(function(options)
  local fiber = options.fiber
  local context = fiber.context
  local span = Context.getOrElse(context, Tracer.ParentSpan, noSpan)
  if span == nil or span._tag ~= "Span" or span.status._tag == "Ended" then
    return
  end
  local attributes = {}
  for key, value in pairs(Context.get(context, References.CurrentLogAnnotations)) do
    attributes[key] = value
  end
  attributes["effect.fiberId"] = fiber.id
  attributes["effect.logLevel"] = upper(options.logLevel)
  if not Cause.isEmpty(options.cause) then
    attributes["effect.cause"] = Cause.pretty(options.cause)
  end
  local message, count = messageList(options)
  local text
  if count == 1 then
    text = toStringUnknown(message[1])
  else
    text = toStringUnknown(message)
  end
  span:event(text, Context.get(context, Clock.Clock):currentTimeNanosUnsafe(), attributes)
end)

--- The loggers every log call reaches: a list with no duplicates. Default
--- `{ defaultLogger, tracerLogger }`, as in v4.
Logger.CurrentLoggers = Context.Reference("effect/Logger/CurrentLoggers", {
  defaultValue = function()
    return { Logger.defaultLogger, Logger.tracerLogger }
  end,
})

--- When true, `defaultLogger` writes with `console.error`.
Logger.LogToStderr = Context.Reference("effect/Logger/LogToStderr", {
  defaultValue = function()
    return false
  end,
})

-- The text formats (§76.3) ------------------------------------------------------

--- v4's `escapeDoubleQuotes`: wrap in quotes; `"` becomes `\"`; a backslash
--- and the character after it stay as they are.
local function quoteSimple(text)
  return '"'
    .. text:gsub("\\?.", function(m)
      if m == '"' then
        return '\\"'
      end
    end)
    .. '"'
end

local function formatUnknown(value)
  if type(value) == "string" then
    return value
  end
  return Format.format(value)
end

local function textFormat(quote)
  return make(function(options)
    local out = {}
    local function append(label, value)
      local text = formatUnknown(value)
      if text:find('[%s"=]') then
        text = quote(text)
      end
      out[#out + 1] = formatLabel(label) .. "=" .. text
    end
    append("timestamp", isoTime(options.date))
    append("level", upper(options.logLevel))
    append("fiber", "#" .. tostring(options.fiber.id))
    local message, n = messageList(options)
    for i = 1, n do
      append("message", message[i])
    end
    if not Cause.isEmpty(options.cause) then
      append("cause", Cause.pretty(options.cause))
    end
    local line = concat(out, " ") .. spansText(options)
    out = {}
    local annotations = get(options, References.CurrentLogAnnotations)
    for _, key in ipairs(sortedKeys(annotations)) do
      append(key, annotations[key])
    end
    if #out > 0 then
      line = line .. " " .. concat(out, " ")
    end
    return line
  end)
end

--- `key=value` fields, quoted with `"` and `\"` (v4's `formatSimple`).
Logger.formatSimple = textFormat(quoteSimple)

--- `key=value` fields, quoted as JSON strings (v4's `formatLogFmt`).
Logger.formatLogFmt = textFormat(Format.string)

-- Structured and JSON (§76.4) -------------------------------------------------

local OPAQUE = { ["function"] = true, thread = true, userdata = true }

local function structured(value)
  if OPAQUE[type(value)] then
    return Format.format(value)
  end
  return value
end

--- A table with v4's seven fields: `message`, `level`, `timestamp`, `cause`
--- (nil without a reason), `annotations`, `spans` and `fiberId`.
Logger.formatStructured = make(function(options)
  local message, n = messageList(options)
  local messages
  if n == 1 then
    messages = structured(message[1])
  else
    messages = { n = n }
    for i = 1, n do
      messages[i] = structured(message[i])
    end
  end
  local annotations = {}
  for key, value in pairs(get(options, References.CurrentLogAnnotations)) do
    annotations[key] = structured(value)
  end
  local spans = {}
  for _, span in ipairs(get(options, References.CurrentLogSpans)) do
    spans[span[1]] = options.date - span[2]
  end
  local cause
  if not Cause.isEmpty(options.cause) then
    cause = Cause.pretty(options.cause)
  end
  return {
    message = messages,
    level = upper(options.logLevel),
    timestamp = isoTime(options.date),
    cause = cause,
    annotations = annotations,
    spans = spans,
    fiberId = "#" .. tostring(options.fiber.id),
  }
end)

local json = Format.json

--- A record as a JSON object, `{}` when empty.
local function jsonObject(record)
  local parts = {}
  for _, key in ipairs(sortedKeys(record)) do
    parts[#parts + 1] = Format.string(tostring(key)) .. ":" .. json(record[key])
  end
  return "{" .. concat(parts, ",") .. "}"
end

--- `formatStructured` as one line of JSON, with v4's top-level key order.
Logger.formatJson = make(function(options)
  local s = Logger.formatStructured.log(options)
  local parts = {
    '"message":' .. json(s.message),
    '"level":' .. json(s.level),
    '"timestamp":' .. json(s.timestamp),
  }
  if s.cause ~= nil then
    parts[#parts + 1] = '"cause":' .. json(s.cause)
  end
  parts[#parts + 1] = '"annotations":' .. jsonObject(s.annotations)
  parts[#parts + 1] = '"spans":' .. jsonObject(s.spans)
  parts[#parts + 1] = '"fiberId":' .. json(s.fiberId)
  return "{" .. concat(parts, ",") .. "}"
end)

-- Console loggers (§76.5) -------------------------------------------------------

--- A logger that calls the Console's `log` with `self`'s output.
---@param self leffect.Logger
---@return leffect.Logger
function Logger.withConsoleLog(self)
  return make(function(options)
    get(options, Console.Console).log(self.log(options))
  end)
end

--- A logger that calls the Console's `error` with `self`'s output.
---@param self leffect.Logger
---@return leffect.Logger
function Logger.withConsoleError(self)
  return make(function(options)
    get(options, Console.Console).error(self.log(options))
  end)
end

local LEVELED = {
  Debug = "debug",
  Info = "info",
  Trace = "trace",
  Warn = "warn",
  Error = "error",
  Fatal = "error",
}

--- A logger that calls the Console function for the message's level.
---@param self leffect.Logger
---@return leffect.Logger
function Logger.withLeveledConsole(self)
  return make(function(options)
    local output = self.log(options)
    get(options, Console.Console)[LEVELED[options.logLevel] or "log"](output)
  end)
end

Logger.consoleLogFmt = Logger.withConsoleLog(Logger.formatLogFmt)
Logger.consoleStructured = Logger.withConsoleLog(Logger.formatStructured)
Logger.consoleJson = Logger.withConsoleLog(Logger.formatJson)

-- Layers and batching (§76.5) ---------------------------------------------------

local function addLogger(list, logger)
  for _, existing in ipairs(list) do
    if existing == logger then
      return
    end
  end
  list[#list + 1] = logger
end

---@class leffect.Logger.LayerOptions
---@field mergeWithExisting boolean? Keep the current loggers, and add after them.

--- A layer that sets `CurrentLoggers` to `loggers`: loggers, or effects that
--- give one, run in order while the layer builds.
---@param loggers (leffect.Logger|leffect.Effect)[]
---@param options leffect.Logger.LayerOptions?
---@return leffect.Layer
function Logger.layer(loggers, options)
  if type(loggers) ~= "table" then
    error("Logger.layer: expected a list of loggers, got " .. type(loggers), 2)
  end
  for i, item in ipairs(loggers) do
    if not (Logger.isLogger(item) or core.isEffect(item)) then
      error("Logger.layer: item " .. i .. " is neither a logger nor an effect", 2)
    end
  end
  local Effect = require("leffect.effect")
  local Layer = require("leffect.layer")
  local merge = options ~= nil and options.mergeWithExisting == true
  return Layer.effect(
    Logger.CurrentLoggers,
    core.withFiber(function(fiber)
      local list = {}
      if merge then
        for _, logger in ipairs(Context.get(fiber.context, Logger.CurrentLoggers)) do
          addLogger(list, logger)
        end
      end
      return Effect.map(
        Effect.forEach(loggers, function(item)
          if core.isEffect(item) then
            return item
          end
          return core.exitSucceed(item)
        end),
        function(made)
          for i = 1, made.n or #made do
            addLogger(list, made[i])
          end
          return list
        end
      )
    end)
  )
end

---@class leffect.Logger.BatchedOptions
---@field window leffect.Duration.Input How long to collect outputs between flushes.
---@field flush fun(outputs: table): leffect.Effect Gets a list of outputs, with `n`.

--- An effect, needing a Scope, that gives a logger collecting `self`'s
--- outputs. A daemon fiber flushes them once per `window`; the scope's close
--- stops it and flushes the rest.
---@param self leffect.Logger
---@param options leffect.Logger.BatchedOptions
---@return leffect.Effect
function Logger.batched(self, options)
  if type(options) ~= "table" or type(options.flush) ~= "function" then
    error("Logger.batched: options.flush must be a function", 2)
  end
  local Effect = require("leffect.effect")
  local Schedule = require("leffect.schedule")
  local window = options.window
  return core.suspend(function()
    local buffer, count = {}, 0
    local flush = Effect.uninterruptible(core.suspend(function()
      if count == 0 then
        return core.exitVoid
      end
      local outputs = buffer
      outputs.n = count
      buffer, count = {}, 0
      return options.flush(outputs)
    end))
    return Effect.uninterruptibleMask(function(restore)
      local loop = Effect.repeat_(
        core.flatMap(Effect.sleep(window), function()
          return flush
        end),
        Schedule.forever
      )
      return core.flatMap(Effect.forkDaemon(restore(loop)), function(fiber)
        return Effect.as(
          Effect.addFinalizer(function()
            return core.flatMap(fiber:interrupt(), function()
              return flush
            end)
          end),
          make(function(logOptions)
            count = count + 1
            buffer[count] = self.log(logOptions)
          end)
        )
      end)
    end)
  end)
end

return Logger
