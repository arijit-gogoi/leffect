--- Tracer: spans, the tracer that makes them, and the keys tracing reads
--- (specifications/81-tracing.md §81, 4.1.5's `Tracer` module).
---
--- ```lua
--- local program = Effect.withSpan(work, "work", { attributes = { user = 7 } })
--- local traced = Effect.withTracer(program, myTracer)
--- ```
---
--- A tracer is a table with a function `span`, called with a dot:
--- `tracer.span(options)`. It returns a span, whose methods are called with a
--- colon. `end` is a Lua keyword, so a span ends with `span:end_(time, exit)`.

local Context = require("leffect.context")

local error, io, ipairs, setmetatable, tostring, type =
  error, io, ipairs, setmetatable, tostring, type
local floor = math.floor
local clock, time = os.clock, os.time
local sformat = string.format
local concat = table.concat

---@alias leffect.SpanKind "internal"|"server"|"client"|"producer"|"consumer"

---@class leffect.SpanLink
---@field span leffect.AnySpan
---@field attributes table<string, any>

---@class leffect.SpanStatus
---@field _tag "Started"|"Ended"
---@field startTime number Nanoseconds.
---@field endTime number? Nanoseconds; set once ended.
---@field exit leffect.Exit? Set once ended.

---@class leffect.Span
---@field _tag "Span"
---@field name string
---@field spanId string
---@field traceId string
---@field parent leffect.Option An Option of a span, native or external.
---@field annotations leffect.Context
---@field status leffect.SpanStatus
---@field attributes table<string, any>
---@field links leffect.SpanLink[]
---@field sampled boolean
---@field kind leffect.SpanKind
---@field events table[]? A native span's events: `{ name, startTime, attributes }`.
---@field end_ fun(self: leffect.Span, endTime: number, exit: leffect.Exit)
---@field attribute fun(self: leffect.Span, key: string, value: any)
---@field event fun(self: leffect.Span, name: string, startTime: number, attributes: table<string, any>?)
---@field addLinks fun(self: leffect.Span, links: leffect.SpanLink[])

---@class leffect.ExternalSpan
---@field _tag "ExternalSpan"
---@field spanId string
---@field traceId string
---@field sampled boolean
---@field annotations leffect.Context

---@alias leffect.AnySpan leffect.Span|leffect.ExternalSpan

--- A span, or a list of spans.
---@alias leffect.AnySpans leffect.AnySpan|leffect.AnySpan[]

--- What a tracer's `span` is called with (§81.2).
---@class leffect.Tracer.SpanOptions
---@field name string
---@field parent leffect.Option
---@field annotations leffect.Context
---@field links leffect.SpanLink[] A new list that the tracer can keep.
---@field startTime number Nanoseconds, or 0 when timing is off.
---@field kind leffect.SpanKind
---@field root boolean
---@field sampled boolean

---@class leffect.Tracer
---@field span fun(options: leffect.Tracer.SpanOptions): leffect.Span

---@class leffect.Tracer.ExternalSpanOptions
---@field spanId string
---@field traceId string
---@field sampled boolean?
---@field annotations leffect.Context?

local Tracer = {}

--- The current span: a span, native or external. It has no default.
Tracer.ParentSpan = Context.Service("effect/Tracer/ParentSpan")

--- True in a span's annotations: spans made under it skip it as a parent,
--- and the span itself is a noop span.
Tracer.DisablePropagation = Context.Reference("effect/Tracer/DisablePropagation", {
  defaultValue = function()
    return false
  end,
})

--- The level a span is sampled at, unless its options give one. Default
--- `"Info"`.
Tracer.CurrentTraceLevel = Context.Reference("effect/Tracer/CurrentTraceLevel", {
  defaultValue = function()
    return "Info"
  end,
})

--- Spans below this level are not sampled. Default `"All"`.
Tracer.MinimumTraceLevel = Context.Reference("effect/Tracer/MinimumTraceLevel", {
  defaultValue = function()
    return "All"
  end,
})

--- The tracer that makes spans. Default `Tracer.nativeTracer`.
Tracer.Tracer = Context.Reference("effect/Tracer", {
  defaultValue = function()
    return Tracer.nativeTracer
  end,
})

--- Returns `tracer`, which must have a function `span`.
---@param tracer leffect.Tracer
---@return leffect.Tracer
function Tracer.make(tracer)
  if type(tracer) ~= "table" or type(tracer.span) ~= "function" then
    error("Tracer.make: expected a table with a function span, got " .. type(tracer), 2)
  end
  return tracer
end

--- A span that another process or library started. It can only be a parent.
--- `sampled` defaults to true and `annotations` to an empty Context.
---@param options leffect.Tracer.ExternalSpanOptions
---@return leffect.ExternalSpan
function Tracer.externalSpan(options)
  if type(options) ~= "table" then
    error("Tracer.externalSpan: expected a table, got " .. type(options), 2)
  end
  if type(options.spanId) ~= "string" then
    error("Tracer.externalSpan: spanId must be a string, got " .. type(options.spanId), 2)
  end
  if type(options.traceId) ~= "string" then
    error("Tracer.externalSpan: traceId must be a string, got " .. type(options.traceId), 2)
  end
  local sampled = options.sampled
  if sampled == nil then
    sampled = true
  end
  return {
    _tag = "ExternalSpan",
    spanId = options.spanId,
    traceId = options.traceId,
    sampled = sampled,
    annotations = options.annotations or Context.empty(),
  }
end

-- Ids (§81.4) ---------------------------------------------------------------

-- A private ISAAC generator, made on first use. leffect.random requires
-- leffect.effect, which requires this module, so it is required then.
local generator

--- 16 bytes from /dev/urandom, or else the time and a table address.
---@return string
local function seed()
  local file = io.open("/dev/urandom", "rb")
  if file then
    local bytes = file:read(16)
    file:close()
    if type(bytes) == "string" and #bytes == 16 then
      return bytes
    end
  end
  return tostring(time()) .. tostring(clock()) .. tostring({})
end

--- `groups` groups of four lowercase hex digits.
---@param groups integer
---@return string
local function hex(groups)
  if generator == nil then
    generator = require("leffect.random")._isaac(seed())
  end
  local parts = {}
  for i = 1, groups do
    parts[i] = sformat("%04x", floor(generator:nextDoubleUnsafe() * 65536))
  end
  return concat(parts)
end

-- Native spans (§81.3) --------------------------------------------------------

local spanMethods = {}

local SpanMT = { __index = spanMethods, __name = "leffect.Span" }

--- Ends the span with `exit`, once. Later calls do nothing.
---@param endTime number
---@param exit leffect.Exit
function spanMethods:end_(endTime, exit)
  local status = self.status
  if status._tag == "Ended" then
    return
  end
  self.status = { _tag = "Ended", startTime = status.startTime, endTime = endTime, exit = exit }
end

--- Sets an attribute; a nil value removes it. Does nothing once ended.
---@param key string
---@param value any
function spanMethods:attribute(key, value)
  if self.status._tag == "Ended" then
    return
  end
  self.attributes[key] = value
end

--- Records the event `{ name, startTime, attributes }`. Does nothing once
--- ended.
---@param name string
---@param startTime number
---@param attributes table<string, any>?
function spanMethods:event(name, startTime, attributes)
  if self.status._tag == "Ended" then
    return
  end
  local events = self.events
  events[#events + 1] = { name, startTime, attributes or {} }
end

--- Appends links. Does nothing once ended.
---@param links leffect.SpanLink[]
function spanMethods:addLinks(links)
  if self.status._tag == "Ended" then
    return
  end
  local list = self.links
  for _, link in ipairs(links) do
    list[#list + 1] = link
  end
end

--- The native span: it keeps its attributes, events and links in memory.
--- Its trace id is its parent's, or new.
---@param options leffect.Tracer.SpanOptions
---@return leffect.Span
function Tracer.NativeSpan(options)
  local parent = options.parent
  local traceId
  if parent ~= nil and parent._tag == "Some" then
    traceId = parent.value.traceId
  end
  return setmetatable({
    _tag = "Span",
    name = options.name,
    spanId = hex(4),
    traceId = traceId or hex(8),
    parent = parent,
    annotations = options.annotations,
    links = options.links,
    kind = options.kind,
    sampled = options.sampled,
    status = { _tag = "Started", startTime = options.startTime },
    attributes = {},
    events = {},
  }, SpanMT)
end

--- The default tracer: its spans are `NativeSpan`s.
---@type leffect.Tracer
Tracer.nativeTracer = Tracer.make({ span = Tracer.NativeSpan })

return Tracer
