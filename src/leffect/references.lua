--- References: the fiber-context values that logging and tracing read
--- (specifications/74-logging.md §74.1, 81-tracing.md §81.1), under v4's
--- names and keys. Each is changed for a region with `Effect.provideService`.

local Context = require("leffect.context")
local Tracer = require("leffect.tracer")

local References = {}

--- The level below which messages are dropped. Default `"Info"`.
References.MinimumLogLevel = Context.Reference("effect/References/MinimumLogLevel", {
  defaultValue = function()
    return "Info"
  end,
})

--- The level `Effect.log` logs at. Default `"Info"`.
References.CurrentLogLevel = Context.Reference("effect/References/CurrentLogLevel", {
  defaultValue = function()
    return "Info"
  end,
})

--- A record from string keys to the values every log call carries.
References.CurrentLogAnnotations = Context.Reference("effect/References/CurrentLogAnnotations", {
  defaultValue = function()
    return {}
  end,
})

--- A list of pairs `{ label, startMillis }`, the newest first.
References.CurrentLogSpans = Context.Reference("effect/References/CurrentLogSpans", {
  defaultValue = function()
    return {}
  end,
})

--- When false, every span is a noop span. Default true.
References.TracerEnabled = Context.Reference("effect/References/TracerEnabled", {
  defaultValue = function()
    return true
  end,
})

--- When false, span times are 0 and the clock is not read. Default true.
References.TracerTimingEnabled = Context.Reference("effect/References/TracerTimingEnabled", {
  defaultValue = function()
    return true
  end,
})

--- A record from string keys to the attributes every new span gets.
References.TracerSpanAnnotations = Context.Reference("effect/References/TracerSpanAnnotations", {
  defaultValue = function()
    return {}
  end,
})

--- A list of links every new span gets.
References.TracerSpanLinks = Context.Reference("effect/References/TracerSpanLinks", {
  defaultValue = function()
    return {}
  end,
})

-- The tracer References, the same keys as in Tracer, as v4's References.
References.CurrentTraceLevel = Tracer.CurrentTraceLevel
References.MinimumTraceLevel = Tracer.MinimumTraceLevel
References.Tracer = Tracer.Tracer

return References
