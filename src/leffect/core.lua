--- Internal: the representation shared by every effect.
---
--- An effect is a plain table: `_op` names the instruction and the other fields
--- are its operands. All effects share one metatable, so `eff:map(f)` works
--- and `isEffect` is a metatable check. As in Effect TS, an Exit is an effect
--- too: the `Success` and `Failure` instructions are exits.
---
--- This module holds the primitive constructors. `leffect.effect` builds the
--- public API on them and adds the methods to `methods`.

---@alias leffect.Op
---| "Success"
---| "Failure"
---| "Sync"
---| "Suspend"
---| "Map"
---| "OnSuccess"
---| "OnFailure"
---| "OnExit"
---| "WithFiber"
---| "Async"
---| "Yield"
---| "Gen"

---A canceler: a function or an effect, run when an async operation is
---interrupted.
---@alias leffect.Canceler fun()|leffect.Effect

---A lazy description of a computation that succeeds with a value or fails with
---a Cause. Nothing runs until a runtime runs it.
---@class leffect.Effect
---@field _op leffect.Op
---@field map fun(self: leffect.Effect, f: fun(value: any): any): leffect.Effect
---@field flatMap fun(self: leffect.Effect, f: fun(value: any): leffect.Effect): leffect.Effect
---@field catchAll fun(self: leffect.Effect, f: fun(err: any): leffect.Effect): leffect.Effect
---@field catchCause fun(self: leffect.Effect, f: fun(cause: leffect.Cause): leffect.Effect): leffect.Effect
---@field catchIf fun(self: leffect.Effect, predicate: function, f: function, orElse: function?): leffect.Effect
---@field catchTag fun(self: leffect.Effect, tag: string|string[], f: function, orElse: function?): leffect.Effect
---@field catchTags fun(self: leffect.Effect, cases: table<string, function>, orElse: function?): leffect.Effect
---@field exit fun(self: leffect.Effect): leffect.Effect
---@field onExit fun(self: leffect.Effect, f: fun(exit: leffect.Exit): leffect.Effect?): leffect.Effect
---@field ensuring fun(self: leffect.Effect, finalizer: leffect.Effect): leffect.Effect
---@field onInterrupt fun(self: leffect.Effect, f: fun(interruptors: integer[]): leffect.Effect?): leffect.Effect
---@field provideService fun(self: leffect.Effect, key: leffect.Context.Key, service: any): leffect.Effect
---@field provideServiceEffect fun(self: leffect.Effect, key: leffect.Context.Key, eff: leffect.Effect): leffect.Effect
---@field updateService fun(self: leffect.Effect, key: leffect.Context.Key, f: fun(current: any): any): leffect.Effect
---@field provideContext fun(self: leffect.Effect, context: leffect.Context): leffect.Effect
---@field updateContext fun(self: leffect.Effect, f: fun(context: leffect.Context): leffect.Context): leffect.Effect
---@field provide fun(self: leffect.Effect, source: leffect.Layer|leffect.Context|table, opts: table?): leffect.Effect
---@field uninterruptible fun(self: leffect.Effect): leffect.Effect
---@field interruptible fun(self: leffect.Effect): leffect.Effect
---@field fork fun(self: leffect.Effect): leffect.Effect
---@field forkDaemon fun(self: leffect.Effect): leffect.Effect
---@field forkIn fun(self: leffect.Effect, scope: leffect.Scope): leffect.Effect
---@field forkScoped fun(self: leffect.Effect): leffect.Effect
---@field scoped fun(self: leffect.Effect): leffect.Effect
---@field race fun(self: leffect.Effect, that: leffect.Effect): leffect.Effect
---@field raceFirst fun(self: leffect.Effect, that: leffect.Effect): leffect.Effect
---@field timeout fun(self: leffect.Effect, duration: leffect.Duration.Input): leffect.Effect
---@field timeoutOrElse fun(self: leffect.Effect, duration: leffect.Duration.Input, orElse: function): leffect.Effect
---@field delay fun(self: leffect.Effect, duration: leffect.Duration.Input): leffect.Effect
---@field timed fun(self: leffect.Effect): leffect.Effect
---@field repeat_ fun(self: leffect.Effect, policy: leffect.Schedule|leffect.Schedule.Options): leffect.Effect
---@field repeatOrElse fun(self: leffect.Effect, policy: leffect.Schedule, orElse: function): leffect.Effect
---@field option fun(self: leffect.Effect): leffect.Effect
---@field result fun(self: leffect.Effect): leffect.Effect
---@field asSome fun(self: leffect.Effect): leffect.Effect
---@field when fun(self: leffect.Effect, condition: leffect.Effect): leffect.Effect
---@field catchNoSuchElement fun(self: leffect.Effect): leffect.Effect
---@field timeoutOption fun(self: leffect.Effect, duration: leffect.Duration.Input): leffect.Effect
---@field annotateLogs fun(self: leffect.Effect, key: string|table<string, any>, value: any?): leffect.Effect
---@field withLogSpan fun(self: leffect.Effect, label: string): leffect.Effect
---@field withLogger fun(self: leffect.Effect, logger: leffect.Logger): leffect.Effect
---@field withTracer fun(self: leffect.Effect, tracer: leffect.Tracer): leffect.Effect
---@field withTracerEnabled fun(self: leffect.Effect, enabled: boolean): leffect.Effect
---@field withTracerTiming fun(self: leffect.Effect, enabled: boolean): leffect.Effect
---@field withSpan fun(self: leffect.Effect, name: string, options: leffect.SpanOptions?): leffect.Effect
---@field withSpanScoped fun(self: leffect.Effect, name: string, options: leffect.SpanOptions?): leffect.Effect
---@field withParentSpan fun(self: leffect.Effect, span: leffect.AnySpan): leffect.Effect
---@field annotateSpans fun(self: leffect.Effect, key: string|table<string, any>, value: any?): leffect.Effect
---@field linkSpans fun(self: leffect.Effect, span: leffect.AnySpans, attributes: table<string, any>?): leffect.Effect
---@field retry fun(self: leffect.Effect, policy: leffect.Schedule|leffect.Schedule.Options): leffect.Effect
---@field retryOrElse fun(self: leffect.Effect, policy: leffect.Schedule, orElse: function): leffect.Effect
---@field schedule fun(self: leffect.Effect, policy: leffect.Schedule): leffect.Effect
---@field scheduleFrom fun(self: leffect.Effect, initial: any, policy: leffect.Schedule): leffect.Effect
---@field as fun(self: leffect.Effect, value: any): leffect.Effect
---@field asVoid fun(self: leffect.Effect): leffect.Effect
---@field tx fun(self: leffect.Effect): leffect.Effect

---@class leffect.Exit.Success : leffect.Effect
---@field _tag "Success"
---@field value any

---@class leffect.Exit.Failure : leffect.Effect
---@field _tag "Failure"
---@field cause leffect.Cause

---The outcome of running an effect.
---@alias leffect.Exit leffect.Exit.Success|leffect.Exit.Failure

---Internal: an effect seen by the run loop, with every operand an `_op` uses.
---@class leffect.Instruction : leffect.Effect
---@field value any
---@field cause leffect.Cause
---@field thunk fun(): any
---@field first leffect.Instruction
---@field f fun(arg: any, ...): any
---@field register fun(resume: fun(effect: leffect.Effect)): leffect.Canceler?
---@field body fun(run: fun(effect: leffect.Effect): any): any

local getmetatable, setmetatable = getmetatable, setmetatable

local core = {}

core.OP_SUCCESS = "Success" -- { value }: an Exit
core.OP_FAILURE = "Failure" -- { cause }: an Exit
core.OP_SYNC = "Sync" -- { thunk }
core.OP_MAP = "Map" -- { first, f }: f(value) becomes the new value
core.OP_ON_SUCCESS = "OnSuccess" -- { first, f }: flatMap, f(value) is the next effect
core.OP_ON_FAILURE = "OnFailure" -- { first, f }: catchCause, f(cause) is the next effect
core.OP_SUSPEND = "Suspend" -- { thunk }: thunk() is the next effect
core.OP_ON_EXIT = "OnExit" -- { first, f }: finalizer, f(exit) returns an effect or nil
core.OP_WITH_FIBER = "WithFiber" -- { f }: f(fiber) is the next effect
core.OP_ASYNC = "Async" -- { register }: register(resume) returns a canceler or nil
core.OP_YIELD = "Yield" -- {}: lets other fibers run, then succeeds with nil
core.OP_GEN = "Gen" -- { body }: runs body(run) on a fresh coroutine

core.methods = {}

core.EffectMT = { __index = core.methods, __name = "leffect.Effect" }

local EffectMT = core.EffectMT
local OP_SUCCESS, OP_FAILURE = core.OP_SUCCESS, core.OP_FAILURE

---@param value any
---@return boolean
function core.isEffect(value)
  return getmetatable(value) == EffectMT
end

---@param value any
---@return boolean
function core.isExit(value)
  if getmetatable(value) ~= EffectMT then
    return false
  end
  local op = value._op
  return op == OP_SUCCESS or op == OP_FAILURE
end

---@param value any
---@return leffect.Exit.Success
function core.exitSucceed(value)
  return setmetatable({ _op = OP_SUCCESS, _tag = "Success", value = value }, EffectMT)
end

---@param cause leffect.Cause
---@return leffect.Exit.Failure
function core.exitFailCause(cause)
  return setmetatable({ _op = OP_FAILURE, _tag = "Failure", cause = cause }, EffectMT)
end

--- A Success holding nil.
core.exitVoid = core.exitSucceed(nil)

-- Equality (specifications/47-runtime-values.md §47.2). Exits compare by tag
-- and value or cause, as v4's exit prototype does. Other effects compare by
-- their fields, as v4's effect primitives do: they have no Equal of their own.

local Equal = require("leffect.equal")
local Hash = require("leffect.hash")

---@param effect table
---@return boolean
local function exitOp(effect)
  local op = effect._op
  return op == OP_SUCCESS or op == OP_FAILURE
end

---@param a table
---@param b any
---@return boolean
EffectMT.__equals = function(a, b)
  if getmetatable(b) ~= EffectMT then
    return false
  end
  local aExit, bExit = exitOp(a), exitOp(b)
  if aExit ~= bExit then
    return false
  elseif not aExit then
    return Equal._fields(a, b)
  elseif a._op ~= b._op then
    return false
  elseif a._op == OP_SUCCESS then
    return Equal.equals(a.value, b.value)
  end
  return Equal.equals(a.cause, b.cause)
end

---@param effect table
---@return integer
EffectMT.__hash = function(effect)
  local op = effect._op
  if op == OP_SUCCESS then
    return Hash.combine(Hash.string(op), Hash.hash(effect.value))
  elseif op == OP_FAILURE then
    return Hash.combine(Hash.string(op), Hash.hash(effect.cause))
  end
  return Hash._fields(effect)
end

---@param thunk fun(): any
---@return leffect.Effect
function core.sync(thunk)
  return setmetatable({ _op = core.OP_SYNC, thunk = thunk }, EffectMT)
end

---@param self leffect.Effect
---@param f fun(value: any): any
---@return leffect.Effect
function core.map(self, f)
  return setmetatable({ _op = core.OP_MAP, first = self, f = f }, EffectMT)
end

---@param self leffect.Effect
---@param f fun(value: any): leffect.Effect
---@return leffect.Effect
function core.flatMap(self, f)
  return setmetatable({ _op = core.OP_ON_SUCCESS, first = self, f = f }, EffectMT)
end

---@param self leffect.Effect
---@param f fun(cause: leffect.Cause): leffect.Effect
---@return leffect.Effect
function core.catchCause(self, f)
  return setmetatable({ _op = core.OP_ON_FAILURE, first = self, f = f }, EffectMT)
end

---@param thunk fun(): leffect.Effect
---@return leffect.Effect
function core.suspend(thunk)
  return setmetatable({ _op = core.OP_SUSPEND, thunk = thunk }, EffectMT)
end

---@param self leffect.Effect
---@param f fun(exit: leffect.Exit): leffect.Effect?
---@return leffect.Effect
function core.onExit(self, f)
  return setmetatable({ _op = core.OP_ON_EXIT, first = self, f = f }, EffectMT)
end

---@param f fun(fiber: leffect.Fiber): leffect.Effect
---@return leffect.Effect
function core.withFiber(f)
  return setmetatable({ _op = core.OP_WITH_FIBER, f = f }, EffectMT)
end

---@param register fun(resume: fun(effect: leffect.Effect)): leffect.Canceler?
---@return leffect.Effect
function core.async(register)
  return setmetatable({ _op = core.OP_ASYNC, register = register }, EffectMT)
end

--- Lets the other fibers run, then succeeds with nil.
core.yieldNow = setmetatable({ _op = core.OP_YIELD }, EffectMT)

---@param body fun(run: fun(effect: leffect.Effect): any): any
---@return leffect.Effect
function core.gen(body)
  return setmetatable({ _op = core.OP_GEN, body = body }, EffectMT)
end

local function noop() end

---@param self leffect.Effect
---@return leffect.Effect
function core.asVoid(self)
  return core.map(self, noop)
end

---@param cause leffect.Cause
---@return leffect.Exit.Success
local function succeedWithFailure(cause)
  return core.exitSucceed(core.exitFailCause(cause))
end

--- Succeeds with the exit of `self`: never fails (4.1.5's `Effect.exit`). An
--- Exit given as `self` becomes the success value at once. Otherwise this is a
--- recovery handler, so it doesn't run while its fiber is interrupted and
--- interruptible.
---@param self leffect.Effect
---@return leffect.Effect
function core.exit(self)
  if core.isExit(self) then
    return core.exitSucceed(self)
  end
  return core.catchCause(core.map(self, core.exitSucceed), succeedWithFailure)
end

return core
