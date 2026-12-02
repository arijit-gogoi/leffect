--- Internal: Effect combinators that Channel, Stream and Sink share, and that
--- Effect doesn't export (specifications/99-stream.md §99.1). They follow
--- 4.1.5's `internal/effect.ts`. Their functions aren't a stable API: §15
--- asks whether to make them public.

local Cause = require("leffect.cause")
local core = require("leffect.core")

local exitSucceed, exitFailCause, exitVoid = core.exitSucceed, core.exitFailCause, core.exitVoid
local OP_SUCCESS, OP_FAILURE = core.OP_SUCCESS, core.OP_FAILURE
local flatMap, map, catchCause = core.flatMap, core.map, core.catchCause

local EffectExtra = {}

--- Runs `body()` while `cond()` is true, and calls `step(value)` with each
--- value (v4's `whileLoop`). A flatMap chain, so neither stack grows. It
--- never yields on its own; the fiber's op budget still applies.
---@param cond fun(): boolean
---@param body fun(): leffect.Effect
---@param step fun(value: any)
---@return leffect.Effect
function EffectExtra.whileLoop(cond, body, step)
  return core.suspend(function()
    local function onValue(value)
      step(value)
      if cond() then
        return flatMap(body(), onValue)
      end
      return exitVoid
    end
    if cond() then
      return flatMap(body(), onValue)
    end
    return exitVoid
  end)
end

--- Runs `self` again and again until it fails (v4's `forever`). Without
--- `disableYield`, it yields after each run, as v4 does.
---@param self leffect.Effect
---@param disableYield boolean?
---@return leffect.Effect
function EffectExtra.forever(self, disableYield)
  local loop
  if disableYield then
    loop = flatMap(self, function()
      return loop
    end)
  else
    local again = flatMap(core.yieldNow, function()
      return loop
    end)
    loop = flatMap(self, function()
      return again
    end)
  end
  return loop
end

--- Runs `f(value)`, an effect, and succeeds with `value`.
---@param self leffect.Effect
---@param f fun(value: any): leffect.Effect
---@return leffect.Effect
function EffectExtra.tap(self, f)
  return flatMap(self, function(value)
    return map(f(value), function()
      return value
    end)
  end)
end

--- On a failure with an error (the first Fail, v4's `findError`), runs
--- `f(error)`, then fails with the same cause. `f`'s failure wins.
---@param self leffect.Effect
---@param f fun(err: any): leffect.Effect
---@return leffect.Effect
function EffectExtra.tapError(self, f)
  return catchCause(self, function(cause)
    local found, err = Cause.findError(cause)
    if not found then
      return exitFailCause(cause)
    end
    return flatMap(f(err), function()
      return exitFailCause(cause)
    end)
  end)
end

--- Runs `f(cause)` when `self` fails, interrupts included, uninterruptibly,
--- as a finalizer: its failure is added to the cause.
---@param self leffect.Effect
---@param f fun(cause: leffect.Cause): leffect.Effect?
---@return leffect.Effect
function EffectExtra.onError(self, f)
  return core.onExit(self, function(exit)
    if exit._op == OP_FAILURE then
      return f(exit.cause)
    end
    return nil
  end)
end

--- Continues with `onSuccess(value)` or `onFailure(cause)`. A failure of
--- `onSuccess` doesn't reach `onFailure`. `onFailure` is a recovery handler.
---@param self leffect.Effect
---@param onSuccess fun(value: any): leffect.Effect
---@param onFailure fun(cause: leffect.Cause): leffect.Effect
---@return leffect.Effect
function EffectExtra.matchCauseEffect(self, onSuccess, onFailure)
  return flatMap(core.exit(self), function(exit)
    if exit._op == OP_SUCCESS then
      return onSuccess(exit.value)
    end
    return onFailure(exit.cause)
  end)
end

--- A cause with each Fail's error replaced by `f(error)`.
---@param cause leffect.Cause
---@param f fun(err: any): any
---@return leffect.Cause
local function mapFails(cause, f)
  local reasons, out = cause.reasons, {}
  for i = 1, #reasons do
    local reason = reasons[i]
    if reason._tag == "Fail" then
      out[i] = Cause.fail(f(reason.error)).reasons[1]
    else
      out[i] = reason
    end
  end
  return Cause.fromReasons(out)
end

EffectExtra.mapFails = mapFails

--- Maps every error of the cause with `f` (v4's `mapError`, on `causeMap`).
---@param self leffect.Effect
---@param f fun(err: any): any
---@return leffect.Effect
function EffectExtra.mapError(self, f)
  return catchCause(self, function(cause)
    return exitFailCause(mapFails(cause, f))
  end)
end

--- Runs `self`, then `that`, and succeeds with `that`'s value.
---@param self leffect.Effect
---@param that leffect.Effect
---@return leffect.Effect
function EffectExtra.andThen(self, that)
  return flatMap(self, function()
    return that
  end)
end

--- Runs `self`, then `that`, and succeeds with the pair `{ a, b }`.
---@param self leffect.Effect
---@param that leffect.Effect
---@return leffect.Effect
function EffectExtra.zip(self, that)
  return flatMap(self, function(a)
    return map(that, function(b)
      return { a, b }
    end)
  end)
end

local function void()
  return exitVoid
end

--- Succeeds with nil however `self` ends, unless the fiber is interrupted.
---@param self leffect.Effect
---@return leffect.Effect
function EffectExtra.ignoreCause(self)
  return EffectExtra.matchCauseEffect(self, void, void)
end

--- Fails with `f()`, called each time it runs.
---@param f fun(): any
---@return leffect.Effect
function EffectExtra.failSync(f)
  return core.suspend(function()
    return exitFailCause(Cause.fail(f()))
  end)
end

--- Fails with the cause `f()`, called each time it runs.
---@param f fun(): leffect.Cause
---@return leffect.Effect
function EffectExtra.failCauseSync(f)
  return core.suspend(function()
    return exitFailCause(f())
  end)
end

local function identity(value)
  return value
end

--- Runs `self`, then the effect it succeeds with.
---@param self leffect.Effect
---@return leffect.Effect
function EffectExtra.flatten(self)
  return flatMap(self, identity)
end

--- An effect that succeeds with `exit`'s success as an effect (for the
--- builds that catch a failure into a failing pull).
---@param cause leffect.Cause
---@return leffect.Exit
function EffectExtra.succeedFailCause(cause)
  return exitSucceed(exitFailCause(cause))
end

return EffectExtra
