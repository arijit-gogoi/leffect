--- References: the fiber-context values that logging reads
--- (specifications/74-logging.md §74.1), under v4's names and keys. Each is
--- changed for a region with `Effect.provideService`.

local Context = require("leffect.context")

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

return References
