--- Effect: constructors, combinators and runners.
---
--- Constructors and combinators only build instruction tables; nothing runs
--- until a runner runs them on a fiber. Combinators are available both as
--- module functions (`Effect.map(eff, f)`) and as methods (`eff:map(f)`).

local Cause = require("leffect.cause")
local Clock = require("leffect.clock")
local Context = require("leffect.context")
local Duration = require("leffect.duration")
local EffectExtra = require("leffect.effectextra")
local Equal = require("leffect.equal")
local Fiber = require("leffect.fiber")
local LogLevel = require("leffect.loglevel")
local Logger = require("leffect.logger")
local Option = require("leffect.option")
local References = require("leffect.references")
local Result = require("leffect.result")
local Scope = require("leffect.scope")
local Tracer = require("leffect.tracer")
local Waitlist = require("leffect.waitlist")
local core = require("leffect.core")
local runtime = require("leffect.runtime")

local error, getmetatable, ipairs, pairs, select, setmetatable, time, type, xpcall =
  error, getmetatable, ipairs, pairs, select, setmetatable, os.time, type, xpcall

local exitSucceed, exitFailCause = core.exitSucceed, core.exitFailCause
local describe = runtime.describe

local function noop() end

local Effect = {}

-- succeed, fail, die and failCause return Exits (which are effects), but are
-- typed as plain effects, as in Effect TS.

--- An effect that succeeds with `value`.
---@param value any
---@return leffect.Effect
function Effect.succeed(value)
  return exitSucceed(value)
end

--- An effect that fails with the expected error `err`.
---@param err any
---@return leffect.Effect
function Effect.fail(err)
  return exitFailCause(Cause.fail(err))
end

--- An effect that dies with the defect `defect`.
---@param defect any
---@return leffect.Effect
function Effect.die(defect)
  return exitFailCause(Cause.die(defect))
end

--- An effect that fails with `cause`.
---@param cause leffect.Cause
---@return leffect.Effect
function Effect.failCause(cause)
  return exitFailCause(cause)
end

--- An effect that calls `thunk` each time it runs and succeeds with its first
--- return value. A throw inside `thunk` is a defect.
Effect.sync = core.sync

--- Transforms the success value with `f`. A throw inside `f` is a defect.
Effect.map = core.map

--- Continues with the effect returned by `f(value)`. A throw inside `f`, or a
--- return value that is not an effect, is a defect.
Effect.flatMap = core.flatMap

--- Recovers from an expected failure with the effect returned by `f(err)`,
--- where `err` is the first `Fail` of the cause. Interruptions are not caught.
--- A cause with a defect is not recoverable: it keeps failing, with its
--- failures elected to defects (`Cause.findRecoverableError`).
---@generic E
---@param self leffect.Effect
---@param f fun(err: E): leffect.Effect
---@return leffect.Effect
function Effect.catchAll(self, f)
  return core.catchCause(self, function(cause)
    local found, value = Cause.findRecoverableError(cause)
    if found then
      return f(value)
    end
    return exitFailCause(value)
  end)
end

--- Recovers from the expected errors for which `predicate(err)` is true, with
--- the effect returned by `f(err)`. Other errors go to `orElse(err)` if it is
--- given, and otherwise keep failing. Like `catchAll`, it never recovers an
--- interruption or a cause that holds a defect.
---@generic E
---@param self leffect.Effect
---@param predicate fun(err: E): boolean
---@param f fun(err: E): leffect.Effect
---@param orElse (fun(err: E): leffect.Effect)?
---@return leffect.Effect
function Effect.catchIf(self, predicate, f, orElse)
  return core.catchCause(self, function(cause)
    local found, value = Cause.findRecoverableError(cause)
    if not found then
      return exitFailCause(value)
    end
    if predicate(value) then
      return f(value)
    end
    if orElse then
      return orElse(value)
    end
    return exitFailCause(cause)
  end)
end

--- Recovers from the expected errors whose `_tag` is `tag`, or is one of the
--- tags when `tag` is a list, with the effect returned by `f(err)`. Errors
--- that are not tables never match. Other errors go to `orElse(err)` if it is
--- given, and otherwise keep failing.
---@param self leffect.Effect
---@param tag string|string[]
---@param f fun(err: table): leffect.Effect
---@param orElse (fun(err: any): leffect.Effect)?
---@return leffect.Effect
function Effect.catchTag(self, tag, f, orElse)
  local predicate
  if type(tag) == "table" then
    local tags = tag
    predicate = function(err)
      if type(err) ~= "table" then
        return false
      end
      local errTag = err._tag
      if errTag == nil then
        return false
      end
      for i = 1, #tags do
        if tags[i] == errTag then
          return true
        end
      end
      return false
    end
  else
    predicate = function(err)
      if type(err) ~= "table" then
        return false
      end
      local errTag = err._tag
      return errTag ~= nil and errTag == tag
    end
  end
  return Effect.catchIf(self, predicate, f, orElse)
end

--- Recovers from the expected errors whose `_tag` has a handler in `cases`, as
--- in `{ NotFound = function(err) ... end }`. Other errors go to `orElse(err)`
--- if it is given, and otherwise keep failing.
---@param self leffect.Effect
---@param cases table<string, fun(err: table): leffect.Effect>
---@param orElse (fun(err: any): leffect.Effect)?
---@return leffect.Effect
function Effect.catchTags(self, cases, orElse)
  return Effect.catchIf(self, function(err)
    if type(err) ~= "table" then
      return false
    end
    local errTag = err._tag
    return type(errTag) == "string" and cases[errTag] ~= nil
  end, function(err)
    return cases[err._tag](err)
  end, orElse)
end

--- Succeeds with the exit of `self`, so it never fails. While its fiber is
--- interrupted and interruptible, it doesn't run, like any recovery handler.
Effect.exit = core.exit

--- True if `value` is an effect (Exits included).
Effect.isEffect = core.isEffect

--- An effect that succeeds with nil.
---@type leffect.Effect
Effect.void = core.exitVoid

--- Recovers from any failure (errors, defects, interruptions) with the effect
--- returned by `f(cause)`. While the fiber is being interrupted, the handler
--- is skipped.
Effect.catchCause = core.catchCause

--- An effect built by `thunk()` each time it runs. A throw is a defect.
Effect.suspend = core.suspend

--- An effect built by `f(fiber)` from the fiber running it.
Effect.withFiber = core.withFiber

--- An effect that runs `body(run)` on a coroutine (specifications/09-gen.md
--- §9). Inside the body, `run(eff)` runs an effect and returns its value;
--- helper functions can call `require("leffect").run`, which is the same
--- function. The body's first return value is the result. If a `run(eff)`
--- fails or the fiber is interrupted, `run` never returns and the coroutine is
--- abandoned, so clean up with effects (`ensuring`, `acquireRelease`), not
--- `pcall`.
Effect.gen = core.gen

--- Replaces the success value with `value`.
---@param self leffect.Effect
---@param value any
---@return leffect.Effect
function Effect.as(self, value)
  return core.map(self, function()
    return value
  end)
end

--- Replaces the success value with nil.
Effect.asVoid = core.asVoid

-- Async ---------------------------------------------------------------------

--- An effect that suspends the fiber until `register` calls `resume(effect)`;
--- it then continues with `effect`. Only the first resume counts. `register`
--- may return a canceler, a function or an effect, which runs if the fiber is
--- interrupted before the operation completes.
Effect.async = core.async

--- An effect that never completes.
Effect.never = core.async(function() end)

--- An effect that lets the other fibers run, then succeeds with nil.
Effect.yieldNow = core.yieldNow

local fromInputUnsafe = Duration.fromInputUnsafe

--- An effect that succeeds with nil after `duration` on the fiber's Clock
--- (specifications/58-duration.md §59). `duration` is any duration input; a
--- number means milliseconds. The default Clock uses the fiber's scheduler.
--- 0 or less only yields; an infinite duration never ends; an invalid input
--- dies with `Invalid Input: <input>`.
---@param duration leffect.Duration.Input
---@return leffect.Effect
function Effect.sleep(duration)
  return Clock.clockWith(function(clock)
    return clock:sleep(fromInputUnsafe(duration))
  end)
end

--- Calls `f` with the fiber's Clock. `f` returns an effect.
Effect.clockWith = Clock.clockWith

--- Sleeps for `duration`, then runs `self` (§52.2, §59).
---@param self leffect.Effect
---@param duration leffect.Duration.Input
---@return leffect.Effect
function Effect.delay(self, duration)
  return core.flatMap(Effect.sleep(duration), function()
    return self
  end)
end

--- Runs `self`, and succeeds with a pair `{ duration, value }`: the elapsed
--- time on the Clock's monotonic clock, as a Duration, and `self`'s value
--- (§52.3, §59). A failure passes through unchanged.
---@param self leffect.Effect
---@return leffect.Effect
function Effect.timed(self)
  return Clock.clockWith(function(clock)
    local start = clock:monotonicTimeNanosUnsafe()
    return core.map(self, function(a)
      return { Duration.nanos(clock:monotonicTimeNanosUnsafe() - start), a }
    end)
  end)
end

-- Interruption --------------------------------------------------------------

--- An effect that interrupts the fiber running it. Finalizers run, and the
--- exit's cause is an interruption by this fiber. As in v4, `catchCause` can
--- catch it, but `catchAll` can't.
Effect.interrupt = core.withFiber(function(fiber)
  return exitFailCause(Cause.interrupt(fiber.id))
end)

Effect.uninterruptible = runtime.uninterruptible
Effect.interruptible = runtime.interruptible
Effect.uninterruptibleMask = runtime.uninterruptibleMask

-- Finalizers ----------------------------------------------------------------

--- Runs `f(exit)` after `self` finishes, however it finishes, and
--- uninterruptibly. `f` returns an effect or nil. The result is `self`'s exit;
--- a failure of the finalizer is added to it.
Effect.onExit = core.onExit

--- Runs `finalizer` after `self` finishes, however it finishes.
---@param self leffect.Effect
---@param finalizer leffect.Effect
---@return leffect.Effect
function Effect.ensuring(self, finalizer)
  return core.onExit(self, function()
    return finalizer
  end)
end

--- Runs `f(interruptors)` if `self` is interrupted: when its cause has an
--- Interrupt reason. `interruptors` lists the interrupting fiber IDs.
---@param self leffect.Effect
---@param f fun(interruptors: integer[]): leffect.Effect?
---@return leffect.Effect
function Effect.onInterrupt(self, f)
  return core.onExit(self, function(exit)
    if exit._op == core.OP_FAILURE and Cause.hasInterrupts(exit.cause) then
      return f(Cause.interruptors(exit.cause))
    end
    return nil
  end)
end

-- Services (specifications/26-services.md §26) ------------------------------

-- Context.add's message, for the effects that die instead of raising.
local NIL_SERVICE = "Context.add: a service can't be nil"

local NO_SCOPE = "Effect.scope: no Scope in context; wrap the effect in Effect.scoped"

---@param key any
---@param name string The public function, for the message.
local function checkKey(key, name)
  if not Context.isKey(key) then
    error(name .. ": expected a key, got " .. describe(key), 3)
  end
end

--- The key itself: running a key succeeds with its service, or dies if the
--- context has none (4.1.5's `Effect.service`).
---@param key leffect.Context.Key
---@return leffect.Effect
function Effect.service(key)
  checkKey(key, "Effect.service")
  return key
end

--- Runs `self` with the context `f(context)`. When `self` ends, however it
--- ends, the fiber's context is what it was before. `f` must return a
--- Context, or the effect dies.
---@param self leffect.Effect
---@param f fun(context: leffect.Context): leffect.Context
---@return leffect.Effect
function Effect.updateContext(self, f)
  return runtime.updateContext(self, function(context)
    local updated = f(context)
    if not Context.isContext(updated) then
      error("Effect.updateContext: f must return a Context, got " .. describe(updated), 0)
    end
    return updated
  end)
end

--- Runs `self` with `service` under `key`, for `self` only. A fork started
--- inside keeps the service. If `service` is nil, the effect dies.
---@param self leffect.Effect
---@param key leffect.Context.Key
---@param service any
---@return leffect.Effect
function Effect.provideService(self, key, service)
  checkKey(key, "Effect.provideService")
  if service == nil then
    return exitFailCause(Cause.die(NIL_SERVICE))
  end
  return runtime.updateContext(self, function(context)
    return Context.add(context, key, service)
  end)
end

--- Runs `acquire`, then runs `self` with its value under `key`. If `acquire`
--- fails, so does the effect, and `self` never runs.
---@param self leffect.Effect
---@param key leffect.Context.Key
---@param acquire leffect.Effect
---@return leffect.Effect
function Effect.provideServiceEffect(self, key, acquire)
  checkKey(key, "Effect.provideServiceEffect")
  return core.flatMap(acquire, function(service)
    return Effect.provideService(self, key, service)
  end)
end

--- Runs `self` with `f(current)` under `key`. For a missing Reference, `f`
--- gets the default; for a missing Service, the effect dies.
---@param self leffect.Effect
---@param key leffect.Context.Key
---@param f fun(current: any): any
---@return leffect.Effect
function Effect.updateService(self, key, f)
  checkKey(key, "Effect.updateService")
  return core.flatMap(key, function(current)
    local updated = f(current)
    if updated == current then
      return self
    end
    return Effect.provideService(self, key, updated)
  end)
end

local MISSING = setmetatable({}, { __name = "leffect.MISSING" })

local function missing()
  return MISSING
end

---@class leffect.UpdateServiceScopedOptions
---@field reset (fun(original: any, updated: any, current: any): any)? The value to put back when the scope closes.

--- Sets `f(current)` under `key` for the rest of the current scope, on the
--- fiber's own context. When the scope closes, the finalizer puts the
--- original back, unless the fiber's value has changed since;
--- `options.reset(original, updated, current)` replaces that rule. Dies for a
--- missing Service, and outside a scope. The one context change that no
--- frame undoes (invariant 15).
---@param key leffect.Context.Key
---@param f fun(current: any): any
---@param options leffect.UpdateServiceScopedOptions?
---@return leffect.Effect
function Effect.updateServiceScoped(key, f, options)
  checkKey(key, "Effect.updateServiceScoped")
  local reset = options and options.reset
  return runtime.uninterruptible(core.withFiber(function(fiber)
    local original = Context.getOrElse(fiber.context, key, missing)
    if original == MISSING then
      return exitFailCause(Cause.die("Service not found: " .. key.key))
    end
    local scope = Context.getOrElse(fiber.context, Scope.Scope, noop)
    if scope == nil then
      return exitFailCause(Cause.die(NO_SCOPE))
    end
    local updated = f(original)
    if updated == nil then
      return exitFailCause(Cause.die(NIL_SERVICE))
    end
    fiber.context = Context.add(fiber.context, key, updated)
    return Scope.addFinalizerExit(scope, function()
      local current = Context.getOrElse(fiber.context, key, missing)
      if current == MISSING then
        return nil
      end
      local value
      if reset then
        value = reset(original, updated, current)
      elseif current == updated then
        value = original
      else
        return nil
      end
      fiber.context = Context.add(fiber.context, key, value)
      return nil
    end)
  end))
end

local getContext = core.withFiber(function(fiber)
  return exitSucceed(fiber.context)
end)

--- An effect that succeeds with the fiber's context.
---@return leffect.Effect
function Effect.context()
  return getContext
end

--- Continues with the effect `f(context)`, given the fiber's context.
---@param f fun(context: leffect.Context): leffect.Effect
---@return leffect.Effect
function Effect.contextWith(f)
  return core.withFiber(function(fiber)
    return f(fiber.context)
  end)
end

--- Runs `self` with the services of `context` added to the fiber's, winning
--- where both have a key. An Exit is returned as it is.
---@param self leffect.Effect
---@param context leffect.Context
---@return leffect.Effect
function Effect.provideContext(self, context)
  if not Context.isContext(context) then
    error("Effect.provideContext: expected a Context, got " .. describe(context), 2)
  end
  if core.isExit(self) then
    return self
  end
  return runtime.updateContext(self, function(current)
    return Context.merge(current, context)
  end)
end

-- leffect.layer requires this module, so it is required on first use.
local Layer

-- Feature-detected: LuaJIT has the global, Lua 5.4 the table field.
local unpack = table.unpack or unpack -- luacheck: ignore 113 143

local PROVIDE_EXPECTED = "Effect.provide: expected a Layer, a list of layers or a Context"

--- The number of layers in `source` if it is a list of layers: a table with
--- no metatable whose keys are 1 to n. Nil otherwise.
---@param source any
---@return integer?
local function layerCount(source)
  if type(source) ~= "table" or getmetatable(source) ~= nil then
    return nil
  end
  local count = 0
  for _ in pairs(source) do
    count = count + 1
  end
  for i = 1, count do
    if not Layer.isLayer(source[i]) then
      return nil
    end
  end
  return count
end

--- Runs `self` with the services of `source`: a Layer, a list of layers
--- (merged), or a Context (specifications/27-layers.md §27.5). A layer is
--- built into a new scope, which closes with `self`'s exit after `self`
--- ends; if the build fails, `self` never runs. The build shares the layers
--- of an outer `provide`, unless `options.fresh` is set. Anything else makes
--- the effect die.
---@param self leffect.Effect
---@param source leffect.Layer|leffect.Layer[]|leffect.Context
---@param options { fresh: boolean? }?
---@return leffect.Effect
function Effect.provide(self, source, options)
  if Context.isContext(source) then
    ---@cast source leffect.Context
    return Effect.provideContext(self, source)
  end
  Layer = Layer or require("leffect.layer")
  local layer = source
  if not Layer.isLayer(source) then
    local count = layerCount(source)
    if count == nil then
      return exitFailCause(Cause.die(PROVIDE_EXPECTED))
    end
    layer = Layer.mergeAll(unpack(source, 1, count))
  end
  ---@cast layer leffect.Layer
  return Effect.scopedWith(function(scope)
    local built
    if options and options.fresh then
      built = Layer.buildWithMemoMap(layer, Layer.makeMemoMapUnsafe(), scope)
    else
      built = Layer.buildWithScope(layer, scope)
    end
    return core.flatMap(built, function(context)
      return Effect.provideContext(self, context)
    end)
  end)
end

-- Scope (specifications/19-scope.md §19) ------------------------------------

local push = runtime.push

--- An effect that succeeds with the current scope, the one `Effect.scoped` or
--- `Scope.provide` set. Without one, it dies.
Effect.scope = core.withFiber(function(fiber)
  local scope = Context.getOrElse(fiber.context, Scope.Scope, noop)
  if scope == nil then
    return exitFailCause(Cause.die(NO_SCOPE))
  end
  return exitSucceed(scope)
end)

--- Runs `self` with a fresh current scope, then closes the scope with
--- `self`'s exit. The finalizers run in the outer context, uninterruptibly,
--- and their failures are added to the exit.
---@param self leffect.Effect
---@return leffect.Effect
function Effect.scoped(self)
  return core.withFiber(function(fiber)
    local previous = fiber.context
    local scope = Scope.makeUnsafe()
    -- Both frames are pushed in the step that changes the context, so no
    -- interrupt can land in between. Unwinding pops SetContext first, so the
    -- scope closes in the outer context.
    push(fiber, {
      _op = core.OP_ON_EXIT,
      f = function(exit)
        return Scope.closeUnsafe(scope, exit)
      end,
    })
    push(fiber, { _op = "SetContext", context = previous })
    fiber.context = Context.add(previous, Scope.Scope, scope)
    return self
  end)
end

--- Runs `f(scope)` with a fresh scope passed as an argument, then closes the
--- scope with the exit of the effect `f` returned. The scope doesn't become
--- the current scope: the context stays as it is.
---@param f fun(scope: leffect.Scope): leffect.Effect
---@return leffect.Effect
function Effect.scopedWith(f)
  return core.suspend(function()
    local scope = Scope.makeUnsafe()
    return core.onExit(f(scope), function(exit)
      return Scope.closeUnsafe(scope, exit)
    end)
  end)
end

--- Adds `f(exit)` to the current scope as a finalizer. `f` returns an effect
--- or nil. The finalizer runs in the context where it was added (v4's release
--- context, specifications/26-services.md §26.5): those services win over the
--- closing fiber's, and `Effect.scope` inside it is the scope it belongs to.
---@param f leffect.Scope.Finalizer
---@return leffect.Effect
function Effect.addFinalizer(f)
  return core.flatMap(Effect.scope, function(scope)
    return core.withFiber(function(fiber)
      local captured = fiber.context
      return Scope.addFinalizerExit(scope, function(exit)
        return Effect.provideContext(f(exit) or core.exitVoid, captured)
      end)
    end)
  end)
end

-- Resources (specifications/20-resources.md §20) ----------------------------

--- Acquires a resource with `acquire`, uninterruptibly, and adds
--- `release(resource, exit)` to the current scope, before any interrupt can
--- be delivered. The release runs when the scope closes, with the close exit,
--- in the context `acquireRelease` started in (§26.5). If acquire fails,
--- nothing is released. With `options.interruptible`, acquire may be
--- interrupted, and then there is nothing to release. Without a current
--- scope, it dies before acquiring anything.
---@param acquire leffect.Effect
---@param release fun(resource: any, exit: leffect.Exit): leffect.Effect?
---@param options { interruptible: boolean? }?
---@return leffect.Effect
function Effect.acquireRelease(acquire, release, options)
  return core.withFiber(function(fiber)
    local captured = fiber.context
    return runtime.uninterruptibleMask(function(restore)
      return core.flatMap(Effect.scope, function(scope)
        local run = acquire
        if options and options.interruptible then
          run = restore(acquire)
        end
        return core.flatMap(run, function(resource)
          local added = Scope.addFinalizerExit(scope, function(exit)
            return Effect.provideContext(release(resource, exit) or core.exitVoid, captured)
          end)
          return core.map(added, function()
            return resource
          end)
        end)
      end)
    end)
  end)
end

--- Acquires a resource with `acquire`, uninterruptibly, runs `use(resource)`
--- as interruptibly as the caller, then runs `release(resource, exit)` however
--- `use` ends. The release's failure is added to the exit. Needs no scope.
---@param acquire leffect.Effect
---@param use fun(resource: any): leffect.Effect
---@param release fun(resource: any, exit: leffect.Exit): leffect.Effect?
---@return leffect.Effect
function Effect.acquireUseRelease(acquire, use, release)
  return runtime.uninterruptibleMask(function(restore)
    return core.flatMap(acquire, function(resource)
      local used = core.suspend(function()
        return restore(use(resource))
      end)
      return core.onExit(used, function(exit)
        return release(resource, exit)
      end)
    end)
  end)
end

-- Fibers --------------------------------------------------------------------

--- Starts `self` on a child fiber, on the next tick, and succeeds with the
--- fiber. The parent interrupts its children before it exits.
---@param self leffect.Effect
---@return leffect.Effect
function Effect.fork(self)
  return core.withFiber(function(parent)
    return exitSucceed(Fiber.forkUnsafe(parent, self, false, false))
  end)
end

--- Like `fork`, but the fiber isn't attached to the parent and can outlive it.
---@param self leffect.Effect
---@return leffect.Effect
function Effect.forkDaemon(self)
  return core.withFiber(function(parent)
    return exitSucceed(Fiber.forkUnsafe(parent, self, true, false))
  end)
end

--- Starts `self` on a daemon fiber tied to `scope`, on the next tick, and
--- succeeds with the fiber. Closing the scope interrupts the fiber and waits
--- for it; a fiber that ends first removes itself from the scope. On a closed
--- scope, the fiber is interrupted before it starts, so it runs none of
--- `self`.
---@param self leffect.Effect
---@param scope leffect.Scope
---@return leffect.Effect
function Effect.forkIn(self, scope)
  return core.withFiber(function(parent)
    local fiber = Fiber.forkUnsafe(parent, self, true, false)
    if scope.state == "closed" then
      fiber:interruptUnsafe(parent.id)
    else
      -- Keyed by the fiber, so that a fiber closing its own scope skips it
      -- instead of waiting for itself.
      Scope.addFinalizerUnsafe(scope, fiber, function()
        return core.withFiber(function(current)
          if current == fiber then
            return core.exitVoid
          end
          return fiber:interrupt()
        end)
      end)
      fiber:addObserver(function()
        Scope.removeFinalizerUnsafe(scope, fiber)
      end)
    end
    return exitSucceed(fiber)
  end)
end

--- `forkIn` with the current scope. Dies without one.
---@param self leffect.Effect
---@return leffect.Effect
function Effect.forkScoped(self)
  return core.flatMap(Effect.scope, function(scope)
    return Effect.forkIn(self, scope)
  end)
end

--- Races `effects` on child fibers (specifications/08-structured-concurrency.md
--- §8.1). A winner is the first success, or the first exit if
--- `firstExitWins`. The losers are interrupted and awaited before the race
--- returns. Without a winner, the race fails with every racer's reasons.
---@param effects leffect.Effect[]
---@param firstExitWins boolean
---@return leffect.Effect
local function race(effects, firstExitWins)
  local count = #effects
  if count == 0 then
    return Effect.die("Effect.raceAll: there are no effects to race")
  end
  return core.withFiber(function(parent)
    return core.async(function(resume)
      local racers, running = {}, {}
      for i = 1, count do
        local racer = Fiber.forkUnsafe(parent, effects[i], true, false)
        racers[i] = racer
        running[racer] = true
      end
      local function stillRunning()
        local list = {}
        for i = 1, count do
          local racer = racers[i]
          if running[racer] then
            list[#list + 1] = racer
          end
        end
        return list
      end
      local reasons, failed = {}, 0
      for i = 1, count do
        local racer = racers[i]
        racer:addObserver(function(exit)
          running[racer] = nil
          if firstExitWins or exit._op == core.OP_SUCCESS then
            local losers = stillRunning()
            if #losers == 0 then
              resume(exit)
            else
              local stopLosers = runtime.uninterruptible(Fiber.interruptAllAs(losers, parent.id))
              resume(core.flatMap(stopLosers, function()
                return exit
              end))
            end
          else
            failed = failed + 1
            local lost = exit.cause.reasons
            for j = 1, #lost do
              reasons[#reasons + 1] = lost[j]
            end
            if failed == count then
              resume(exitFailCause(Cause.electDefects(Cause.fromReasons(reasons))))
            end
          end
        end)
      end
      -- If the racing fiber is interrupted, stop every racer and wait for them.
      return core.suspend(function()
        return Fiber.interruptAllAs(stillRunning(), parent.id)
      end)
    end)
  end)
end

--- Succeeds with the first of `effects` to succeed, and fails only if all of
--- them fail. The losers are interrupted and awaited before it returns.
---@param effects leffect.Effect[]
---@return leffect.Effect
function Effect.raceAll(effects)
  return race(effects, false)
end

--- `raceAll({ self, that })`.
---@param self leffect.Effect
---@param that leffect.Effect
---@return leffect.Effect
function Effect.race(self, that)
  return race({ self, that }, false)
end

--- Finishes like the first of `self` and `that` to finish, success or
--- failure. The loser is interrupted and awaited before it returns.
---@param self leffect.Effect
---@param that leffect.Effect
---@return leffect.Effect
function Effect.raceFirst(self, that)
  return race({ self, that }, true)
end

--- Runs `self`, but if it takes longer than `duration`, interrupts it and
--- continues with `orElse()` instead. `duration` is any duration input.
---@param self leffect.Effect
---@param duration leffect.Duration.Input
---@param orElse fun(): leffect.Effect
---@return leffect.Effect
function Effect.timeoutOrElse(self, duration, orElse)
  return Effect.raceFirst(self, core.flatMap(Effect.sleep(duration), orElse))
end

--- Runs `self`, but if it takes longer than `duration`, interrupts it and
--- fails with `Cause.TimeoutError()`. `duration` is any duration input.
---@param self leffect.Effect
---@param duration leffect.Duration.Input
---@return leffect.Effect
function Effect.timeout(self, duration)
  return Effect.timeoutOrElse(self, duration, function()
    return Effect.fail(Cause.TimeoutError())
  end)
end

-- Option and Result (specifications/69-runtime-options.md §69.1) -------------

local some, none = Option.some, Option.none()
local succeedNone = exitSucceed(none)

--- Succeeds with `some(a)`, or with `none()` on a recoverable error. Defects
--- and interrupts pass through.
---@param self leffect.Effect
---@return leffect.Effect
function Effect.option(self)
  return Effect.catchAll(core.map(self, some), function()
    return succeedNone
  end)
end

--- Succeeds with `Result.succeed(a)`, or `Result.fail(e)` on a recoverable
--- error. Defects and interrupts pass through.
---@param self leffect.Effect
---@return leffect.Effect
function Effect.result(self)
  return Effect.catchAll(core.map(self, Result.succeed), function(err)
    return exitSucceed(Result.fail(err))
  end)
end

--- `some(a)` succeeds with `a`. `none()` fails with `onNone()`, or without
--- `onNone` with a `NoSuchElementError`.
---@param option leffect.Option
---@param onNone (fun(): any)?
---@return leffect.Effect
function Effect.fromOption(option, onNone)
  if not Option.isOption(option) then
    error("Effect.fromOption: expected an Option, got " .. describe(option), 2)
  end
  if option._tag == "Some" then
    return exitSucceed(option.value)
  elseif onNone then
    return core.suspend(function()
      return Effect.fail(onNone())
    end)
  end
  return Effect.fail(Cause.NoSuchElementError("Effect.fromOption: Option.none"))
end

--- Succeeds with the success, or fails with the failure.
---@param result leffect.Result
---@return leffect.Effect
function Effect.fromResult(result)
  if not Result.isResult(result) then
    error("Effect.fromResult: expected a Result, got " .. describe(result), 2)
  end
  if result._tag == "Success" then
    return exitSucceed(result.success)
  end
  return Effect.fail(result.failure)
end

--- `self`'s value in `some`.
---@param self leffect.Effect
---@return leffect.Effect
function Effect.asSome(self)
  return core.map(self, some)
end

--- Succeeds with `some(a)`.
---@param a any
---@return leffect.Effect
function Effect.succeedSome(a)
  return exitSucceed(some(a))
end

--- Succeeds with `none()`.
Effect.succeedNone = succeedNone

--- Runs `condition`, an effect of a boolean. On true, runs `self` and
--- succeeds with `some(a)`; on false, succeeds with `none()`.
---@param self leffect.Effect
---@param condition leffect.Effect
---@return leffect.Effect
function Effect.when(self, condition)
  return core.flatMap(condition, function(pass)
    if pass then
      return core.map(self, some)
    end
    return succeedNone
  end)
end

--- `none()` succeeds with `none()`; `some(eff)` runs `eff` and gives `some`.
---@param option leffect.Option
---@return leffect.Effect
function Effect.transposeOption(option)
  if not Option.isOption(option) then
    error("Effect.transposeOption: expected an Option, got " .. describe(option), 2)
  end
  if option._tag == "None" then
    return succeedNone
  end
  return core.map(option.value, some)
end

local function isNoSuchElement(err)
  return type(err) == "table" and err._tag == "NoSuchElementError"
end

--- `some(a)`, or `none()` when `self` fails with a `NoSuchElementError`.
---@param self leffect.Effect
---@return leffect.Effect
function Effect.catchNoSuchElement(self)
  return Effect.catchIf(core.map(self, some), isNoSuchElement, function()
    return succeedNone
  end)
end

--- Runs `predicate(a, i)`, an effect of a boolean, on each item in order, and
--- stops at the first true: `some(a)`, or `none()`. `i` counts from 1.
---@param list table
---@param predicate fun(a: any, i: integer): leffect.Effect
---@return leffect.Effect
function Effect.findFirst(list, predicate)
  return core.suspend(function()
    local n = list.n or #list
    local function loop(i)
      if i > n then
        return succeedNone
      end
      return core.flatMap(predicate(list[i], i), function(found)
        if found then
          return exitSucceed(some(list[i]))
        end
        return loop(i + 1)
      end)
    end
    return loop(1)
  end)
end

--- `some(a)` if `self` ends within `duration`, else `none()`, interrupting
--- `self` as `timeout` does.
---@param self leffect.Effect
---@param duration leffect.Duration.Input
---@return leffect.Effect
function Effect.timeoutOption(self, duration)
  return Effect.timeoutOrElse(core.map(self, some), duration, function()
    return succeedNone
  end)
end

--- `some(service)` from the fiber's context, or `none()`. For a Reference,
--- `some` of its current value.
---@param key leffect.Context.Key
---@return leffect.Effect
function Effect.serviceOption(key)
  checkKey(key, "Effect.serviceOption")
  return core.withFiber(function(fiber)
    return exitSucceed(Context.getOption(fiber.context, key))
  end)
end

-- Repeating and retrying (specifications/62-repetition.md §62) --------------

-- leffect.schedule requires this module, so it is required on first use
-- (decision 95).
local Schedule

local function schedule()
  Schedule = Schedule or require("leffect.schedule")
  return Schedule
end

--- Runs `self`, then feeds each success value to the schedule, until the
--- schedule is done (§62.3). With a schedule, succeeds with its last output;
--- with an options table (`schedule`, `while_`, `until_`, `times`), with
--- `self`'s last value. A recoverable error stops the loop and fails with it.
---@param self leffect.Effect
---@param scheduleOrOptions leffect.Schedule|leffect.Schedule.Options
---@return leffect.Effect
function Effect.repeat_(self, scheduleOrOptions)
  return schedule()._repeat(self, scheduleOrOptions)
end

--- `repeat_`, but a recoverable error gives `orElse(err, option)`, where
--- `option` is `some` of the last step's metadata, or `none()` when the first
--- run failed (decision 105).
---@param self leffect.Effect
---@param policy leffect.Schedule
---@param orElse fun(err: any, option: leffect.Option): leffect.Effect
---@return leffect.Effect
function Effect.repeatOrElse(self, policy, orElse)
  return schedule()._repeatOrElse(self, policy, orElse)
end

--- Runs `self`; on a recoverable error, feeds the error to the schedule and
--- runs `self` again, until it succeeds or the schedule is done (§62.4). Then
--- it fails with the last error. Defects and interrupts are never retried.
--- Takes a schedule or an options table, as `repeat_` does.
---@param self leffect.Effect
---@param scheduleOrOptions leffect.Schedule|leffect.Schedule.Options
---@return leffect.Effect
function Effect.retry(self, scheduleOrOptions)
  return schedule()._retry(self, scheduleOrOptions)
end

--- `retry`, but when the schedule is done gives `orElse(lastError, output)`.
---@param self leffect.Effect
---@param policy leffect.Schedule
---@param orElse fun(err: any, output: any): leffect.Effect
---@return leffect.Effect
function Effect.retryOrElse(self, policy, orElse)
  return schedule()._retryOrElse(self, policy, orElse)
end

--- Steps the schedule with `initial` first, and runs `self` after each delay,
--- feeding it each success value (§62.5). Succeeds with the last output.
---@param self leffect.Effect
---@param initial any
---@param policy leffect.Schedule
---@return leffect.Effect
function Effect.scheduleFrom(self, initial, policy)
  return schedule()._scheduleFrom(self, initial, policy)
end

--- `scheduleFrom` with the input nil: `self` runs only after the first delay.
---@param self leffect.Effect
---@param policy leffect.Schedule
---@return leffect.Effect
function Effect.schedule(self, policy)
  return schedule()._scheduleFrom(self, nil, policy)
end

-- forEach and all (specifications/22-foreach.md §22) ------------------------

local floor, huge = math.floor, math.huge
local sort = table.sort
local OP_FAILURE = core.OP_FAILURE

--- The most items that may run at once, or nil if `concurrency` is invalid.
---@param concurrency any
---@return number?
local function concurrencyLimit(concurrency)
  if concurrency == nil then
    return 1
  elseif concurrency == "unbounded" then
    return huge
  end
  if type(concurrency) ~= "number" or concurrency ~= concurrency then
    return nil
  end
  if concurrency < 1 then
    return 1
  end
  return floor(concurrency)
end

--- Runs `f(items[i], i)` for i = 1..count, one after the other, storing each
--- value in `out` if there is one. A flatMap chain: each step returns the next
--- from a continuation, so neither stack grows, and `f` is called only when
--- the item's turn comes.
---@param items table
---@param count integer
---@param f fun(item: any, index: integer): leffect.Effect
---@param out table?
---@return leffect.Effect
local function forEachInTurn(items, count, f, out)
  local function step(i)
    if i > count then
      return exitSucceed(out)
    end
    return core.flatMap(f(items[i], i), function(value)
      if out then
        out[i] = value
      end
      return step(i + 1)
    end)
  end
  return step(1)
end

--- Runs `f(items[i], i)` on daemon workers, at most `limit` at once, as
--- 4.1.5's `forEachConcurrent` does. The parent waits in one async:
--- - each worker's exit stores its value and launches the next item;
--- - the first failure, or a throw from `f`, stops the launches and
---   interrupts the running workers in fork order; the run then fails once
---   they have all exited, with the later workers' non-interrupt reasons
---   added and the defects elected;
--- - the canceler handles an interrupt of the parent: it stops the launches,
---   then interrupts the workers and waits for them.
---@param items table
---@param count integer
---@param f fun(item: any, index: integer): leffect.Effect
---@param out table?
---@param limit number
---@return leffect.Effect
local function forEachConcurrently(items, count, f, out, limit)
  return core.withFiber(function(parent)
    return core.async(function(resume)
      local workers, launched, running = {}, 0, 0
      local stopped = false -- no more launches
      local failure -- the cause the run fails with
      local resumed = false

      local function addFailure(cause)
        if failure then
          failure = Cause.electDefects(Cause.combine(failure, cause))
        else
          failure = cause
        end
      end

      -- Stops the launches, and interrupts the running workers in fork order.
      local function stop()
        stopped = true
        for i = 1, launched do
          local worker = workers[i]
          if not worker.exit then
            worker:interruptUnsafe(parent.id)
          end
        end
      end

      local function finish()
        if resumed or running > 0 or not (stopped or launched == count) then
          return
        end
        resumed = true
        if failure then
          resume(exitFailCause(failure))
        else
          resume(exitSucceed(out))
        end
      end

      local launch

      local function onWorkerExit(index, exit)
        running = running - 1
        if exit._op == OP_FAILURE then
          if stopped then
            local reasons, kept, n = exit.cause.reasons, {}, 0
            for i = 1, #reasons do
              if reasons[i]._tag ~= "Interrupt" then
                n = n + 1
                kept[n] = reasons[i]
              end
            end
            if n > 0 then
              addFailure(Cause.fromReasons(kept))
            end
          else
            failure = exit.cause
            stop()
          end
        elseif out then
          out[index] = exit.value
        end
        if not stopped then
          launch()
        end
        finish()
      end

      local function launchUnprotected()
        while not stopped and running < limit and launched < count do
          local index = launched + 1
          local effect = f(items[index], index)
          local worker = Fiber.forkUnsafe(parent, effect, true, "inherit")
          launched = index
          workers[index] = worker
          running = running + 1
          worker:addObserver(function(exit)
            onWorkerExit(index, exit)
          end)
        end
      end

      -- The one launch path, for the first batch and for the refills. A
      -- refill runs in a worker's observer, outside any loop, so a throw
      -- from `f` must not escape: it fails the run like a worker failure.
      launch = function()
        local ok, caught = xpcall(launchUnprotected, runtime.captureDefect)
        if not ok then
          addFailure(runtime.defectCause(caught))
          stop()
        end
      end

      launch()
      finish()
      return core.suspend(function()
        stopped = true -- before the interrupts, so no worker exit refills
        local stillRunning = {}
        for i = 1, launched do
          local worker = workers[i]
          if not worker.exit then
            stillRunning[#stillRunning + 1] = worker
          end
        end
        return core.flatMap(Fiber.interruptAllAs(stillRunning, parent.id), function()
          if failure then
            return exitFailCause(failure)
          end
          return core.exitVoid
        end)
      end)
    end)
  end)
end

---@class leffect.ForEachOptions
---@field concurrency (number|"unbounded")? How many items may run at once; default 1.
---@field discard boolean? Succeed with nil instead of the results.
---@field mode ("default"|"result")? For `all`: "result" gives each outcome as a Result.

--- Runs `f(item, index)` for each item of `items`, with indexes from 1, and
--- succeeds with the values in input order: a list with a field `n`, so nil
--- values count. The length is `items.n` if it is a number, else `#items`.
--- `f` is called only when the item's turn comes. By default the items run
--- one at a time, and the first failure stops the run. With a
--- `concurrency` above 1, or `"unbounded"`, they run on worker fibers; a
--- failure interrupts the running workers and waits for them. With `discard`,
--- succeeds with nil.
---@param items table
---@param f fun(item: any, index: integer): leffect.Effect
---@param options leffect.ForEachOptions?
---@return leffect.Effect
function Effect.forEach(items, f, options)
  return core.suspend(function()
    local concurrency = options and options.concurrency
    local limit = concurrencyLimit(concurrency)
    if limit == nil then
      return exitFailCause(
        Cause.die(
          'Effect.forEach: concurrency must be a number or "unbounded", got '
            .. runtime.describe(concurrency)
        )
      )
    end
    local count = items.n
    if type(count) ~= "number" then
      count = #items
    end
    local out
    if not (options and options.discard) then
      out = { n = count }
    end
    if limit == 1 then
      return forEachInTurn(items, count, f, out)
    elseif count == 0 then
      return exitSucceed(out)
    end
    return forEachConcurrently(items, count, f, out, limit)
  end)
end

local function identity(value)
  return value
end

-- Numbers first, then strings; a number is never compared with a string.
local function keyOrder(a, b)
  local ta, tb = type(a), type(b)
  if ta ~= tb then
    return ta == "number"
  end
  return a < b
end

--- Runs a table of effects, like `forEach` with the identity. With
--- `mode = "result"`, each effect's outcome becomes a Result, and a failure
--- never stops the others (specifications/69-runtime-options.md §69.1). The
--- keys decide what the table is (specifications/22-foreach.md §22.3):
--- - with a number `n`, a list of `n` effects;
--- - with keys 1 to the number of keys, a list; `{}` gives `{ n = 0 }`;
--- - otherwise a record: it runs in sorted key order, numbers then strings,
---   and succeeds with a table with the same keys.
---@param effects table
---@param options leffect.ForEachOptions?
---@return leffect.Effect
function Effect.all(effects, options)
  return core.suspend(function()
    if type(effects) ~= "table" then
      return exitFailCause(
        Cause.die("Effect.all: expected a table of effects, got " .. runtime.describe(effects))
      )
    end
    local each = identity
    local mode = options and options.mode
    if mode == "result" then
      each = Effect.result
    elseif mode ~= nil and mode ~= "default" then
      return exitFailCause(
        Cause.die('Effect.all: mode must be "default" or "result", got ' .. describe(mode))
      )
    end
    if type(effects.n) == "number" then
      return Effect.forEach(effects, each, options)
    end
    local keys, count = {}, 0
    for key in pairs(effects) do
      count = count + 1
      keys[count] = key
    end
    local isList = true
    for i = 1, count do
      if effects[i] == nil then
        isList = false
        break
      end
    end
    if isList then
      return Effect.forEach(effects, each, options)
    end
    for i = 1, count do
      local kind = type(keys[i])
      if kind ~= "number" and kind ~= "string" then
        return exitFailCause(
          Cause.die(
            "Effect.all: a record's keys must be numbers or strings, got "
              .. runtime.describe(keys[i])
          )
        )
      end
    end
    sort(keys, keyOrder)
    local values = Effect.forEach(keys, function(key)
      return each(effects[key])
    end, options)
    if options and options.discard then
      return values
    end
    return core.map(values, function(list)
      local record = {}
      for i = 1, count do
        record[keys[i]] = list[i]
      end
      return record
    end)
  end)
end

-- Runners -------------------------------------------------------------------

-- The private scheduler of runSync: tasks run when the runner flushes, and
-- timers never fire, so any timer makes the effect asynchronous.
---@class leffect.SyncScheduler : leffect.Scheduler
---@field queue fun()[]
---@field head integer
---@field tail integer
local SyncScheduler = {}
SyncScheduler.__index = SyncScheduler

---@return leffect.SyncScheduler
local function newSyncScheduler()
  return setmetatable({ queue = {}, head = 1, tail = 0 }, SyncScheduler)
end

---@param task fun()
function SyncScheduler:schedule(task)
  local tail = self.tail + 1
  self.tail = tail
  self.queue[tail] = task
end

---@return fun() cancel
function SyncScheduler.after(_)
  return noop
end

---@return number
function SyncScheduler.now(_)
  return time() * 1000
end

-- Runs queued tasks until none are left, including tasks queued meanwhile.
function SyncScheduler:flush()
  local queue = self.queue
  while self.head <= self.tail do
    local head = self.head
    local task = queue[head]
    queue[head] = nil
    self.head = head + 1
    task()
  end
end

--- A root fiber running `effect` on `scheduler`, started on the next tick,
--- with `context`.
---@param effect any
---@param scheduler leffect.Scheduler
---@param context leffect.Context
---@param interruptible boolean
---@return leffect.Fiber
local function startRoot(effect, scheduler, context, interruptible)
  local fiber = Fiber.new(scheduler, interruptible)
  fiber.context = context
  scheduler:schedule(function()
    fiber:evaluate(effect)
  end)
  return fiber
end

---The options of `runFork` and `runCallback` (specifications/28-running.md
---§28.1).
---@class leffect.RunOptions
---@field scheduler leffect.Scheduler Required.
---@field uninterruptible boolean? Start the root fiber uninterruptible.
---@field onFiberStart (fun(fiber: leffect.Fiber))? Called with the fiber before the runner returns.

---@class leffect.RunCallbackOptions : leffect.RunOptions
---@field onExit (fun(exit: leffect.Exit))? Called once with the fiber's exit.

--- `runFork` with root context `context`; `name` is the runner, for the
--- error.
---@param effect leffect.Effect
---@param options leffect.RunOptions
---@param context leffect.Context
---@param name string
---@param level integer Where the missing-scheduler error points.
---@return leffect.Fiber
local function fork(effect, options, context, name, level)
  local scheduler = options and options.scheduler
  if not scheduler then
    error(name .. ": options.scheduler is required", level)
  end
  local fiber = startRoot(effect, scheduler, context, not options.uninterruptible)
  local onFiberStart = options.onFiberStart
  if onFiberStart then
    onFiberStart(fiber)
  end
  return fiber
end

--- Starts `effect` on a new root fiber on `options.scheduler`, on the next
--- tick, and returns the fiber.
---@param effect leffect.Effect
---@param options leffect.RunOptions
---@return leffect.Fiber
function Effect.runFork(effect, options)
  return fork(effect, options, Context.empty(), "Effect.runFork", 3)
end

--- `runCallback` with root context `context`.
---@param effect leffect.Effect
---@param options leffect.RunCallbackOptions
---@param context leffect.Context
---@param name string
---@param level integer Where the missing-scheduler error points.
---@return fun(fiberId: integer?) interrupt
local function runCallback(effect, options, context, name, level)
  local fiber = fork(effect, options, context, name, level + 1)
  local onExit = options.onExit
  if onExit then
    fiber:addObserver(onExit)
  end
  return function(fiberId)
    fiber:interruptUnsafe(fiberId)
  end
end

--- `runFork`, then `options.onExit(exit)` once the fiber ends (v4's
--- `runCallback`). Returns a function that interrupts the fiber, on behalf of
--- the fiber ID it is given, if any, without waiting. Called before the fiber
--- starts, it stops the fiber before any of `effect` runs; called after the
--- fiber ended, it does nothing. `onExit` must not throw: its error would
--- reach the host.
---@param effect leffect.Effect
---@param options leffect.RunCallbackOptions
---@return fun(fiberId: integer?) interrupt
function Effect.runCallback(effect, options)
  return runCallback(effect, options, Context.empty(), "Effect.runCallback", 3)
end

--- `runSyncExit` with root context `context`.
---@param effect leffect.Effect
---@param context leffect.Context
---@return leffect.Exit
local function runSyncExit(effect, context)
  if core.isExit(effect) then
    return effect --[[@as leffect.Exit]]
  end
  local scheduler = newSyncScheduler()
  local fiber = startRoot(effect, scheduler, context, true)
  scheduler:flush()
  local exit = fiber.exit
  if exit then
    return exit
  end
  -- Nothing will ever run this private scheduler again: interrupt the fiber
  -- now, so that its finalizers run.
  fiber:interruptUnsafe(nil)
  scheduler:flush()
  return exitFailCause(Cause.die(Cause.AsyncFiberError(fiber)))
end

--- Runs `effect` synchronously on a fiber of its own and returns its Exit.
--- An Exit is returned as is. Never throws. An effect that doesn't finish
--- synchronously (it waits for a timer, say) is interrupted, so that its
--- finalizers run, and the result is `Die(Cause.AsyncFiberError(fiber))`.
---@param effect leffect.Effect
---@return leffect.Exit
function Effect.runSyncExit(effect)
  return runSyncExit(effect, Context.empty())
end

--- The success value of `exit`; for a failure, throws `Cause.squash` of the
--- cause.
---@param exit leffect.Exit
---@return any
local function valueOrThrow(exit)
  if exit._op == core.OP_FAILURE then
    error(Cause.squash(exit.cause), 0)
  end
  return exit.value
end

--- Runs `effect` synchronously and returns its success value. On failure it
--- throws `Cause.squash` of the cause: the first error, else the first defect.
---@param effect leffect.Effect
---@return any
function Effect.runSync(effect)
  return valueOrThrow(runSyncExit(effect, Context.empty()))
end

-- Runners with a context (specifications/28-running.md §28.3) ----------------

---@param context any
---@param name string The public function, for the message.
local function checkRunContext(context, name)
  if not Context.isContext(context) then
    error(name .. ": expected a Context, got " .. describe(context), 3)
  end
end

--- A `runFork` whose root fibers start with `context`, such as services
--- built once with `Layer.buildWithScope`.
---@param context leffect.Context
---@return fun(effect: leffect.Effect, options: leffect.RunOptions): leffect.Fiber
function Effect.runForkWith(context)
  checkRunContext(context, "Effect.runForkWith")
  return function(effect, options)
    return fork(effect, options, context, "Effect.runForkWith", 3)
  end
end

--- A `runCallback` whose root fibers start with `context`.
---@param context leffect.Context
---@return fun(effect: leffect.Effect, options: leffect.RunCallbackOptions): fun(fiberId: integer?)
function Effect.runCallbackWith(context)
  checkRunContext(context, "Effect.runCallbackWith")
  return function(effect, options)
    return runCallback(effect, options, context, "Effect.runCallbackWith", 3)
  end
end

--- A `runSyncExit` whose root fibers start with `context`.
---@param context leffect.Context
---@return fun(effect: leffect.Effect): leffect.Exit
function Effect.runSyncExitWith(context)
  checkRunContext(context, "Effect.runSyncExitWith")
  return function(effect)
    return runSyncExit(effect, context)
  end
end

--- A `runSync` whose root fibers start with `context`.
---@param context leffect.Context
---@return fun(effect: leffect.Effect): any
function Effect.runSyncWith(context)
  checkRunContext(context, "Effect.runSyncWith")
  return function(effect)
    return valueOrThrow(runSyncExit(effect, context))
  end
end

-- Logging (specifications/74-logging.md §74.3, §75) ----------------------------

local ordinalOf = LogLevel.ordinalOf
local ClockKey, LoggersKey = Clock.Clock, Logger.CurrentLoggers
local MinimumKey, CurrentLevelKey = References.MinimumLogLevel, References.CurrentLogLevel
local AnnotationsKey, SpansKey = References.CurrentLogAnnotations, References.CurrentLogSpans

--- The log effect for `level` (nil: the current level) and the messages.
--- Causes among the messages are taken out and combined.
local function logAt(level, ...)
  local message, count, cause = {}, 0, Cause.empty
  for i = 1, select("#", ...) do
    local value = select(i, ...)
    if Cause.isCause(value) then
      cause = Cause.combine(cause, value)
    else
      count = count + 1
      message[count] = value
    end
  end
  message.n = count
  return core.withFiber(function(fiber)
    local context = fiber.context
    local logLevel = level or Context.get(context, CurrentLevelKey)
    if ordinalOf(Context.get(context, MinimumKey), 0) > ordinalOf(logLevel, 0) then
      return core.exitVoid
    end
    local loggers = Context.get(context, LoggersKey)
    if #loggers > 0 then
      local date = Context.get(context, ClockKey):currentTimeMillisUnsafe()
      for _, logger in ipairs(loggers) do
        logger.log({
          message = message,
          logLevel = logLevel,
          cause = cause,
          fiber = fiber,
          date = date,
        })
      end
    end
    return core.exitVoid
  end)
end

--- Logs the messages at `References.CurrentLogLevel`. Cause arguments become
--- the call's cause. Succeeds with nil.
---@param ... any
---@return leffect.Effect
function Effect.log(...)
  return logAt(nil, ...)
end

---@param ... any
---@return leffect.Effect
function Effect.logTrace(...)
  return logAt("Trace", ...)
end

---@param ... any
---@return leffect.Effect
function Effect.logDebug(...)
  return logAt("Debug", ...)
end

---@param ... any
---@return leffect.Effect
function Effect.logInfo(...)
  return logAt("Info", ...)
end

---@param ... any
---@return leffect.Effect
function Effect.logWarning(...)
  return logAt("Warn", ...)
end

---@param ... any
---@return leffect.Effect
function Effect.logError(...)
  return logAt("Error", ...)
end

---@param ... any
---@return leffect.Effect
function Effect.logFatal(...)
  return logAt("Fatal", ...)
end

--- A function of the messages that logs them at `level`, or at the current
--- level when `level` is nil.
---@param level leffect.LogLevel.Severity?
---@return fun(...): leffect.Effect
function Effect.logWithLevel(level)
  if level ~= nil then
    ordinalOf(level, 3)
  end
  return function(...)
    return logAt(level, ...)
  end
end

local function copy(record)
  local out = {}
  for k, v in pairs(record) do
    out[k] = v
  end
  return out
end

--- The pairs to set: `{ key, value }` for the key form, each pair of the
--- record for the other. Raises at level 3 on anything else.
local function annotationEntries(key, value, name)
  if type(key) == "string" then
    return { { key, value } }
  elseif type(key) == "table" and not core.isEffect(key) then
    local entries = {}
    for k, v in pairs(key) do
      if type(k) ~= "string" then
        error(name .. ": annotation keys must be strings, got " .. describe(k), 3)
      end
      entries[#entries + 1] = { k, v }
    end
    return entries
  end
  error(name .. ": expected a key or a record, got " .. describe(key), 3)
end

--- Runs `self` with log annotations added: `key` set to `value`, or each
--- pair of a record. A nil value removes the key.
---@param self leffect.Effect
---@param key string|table<string, any>
---@param value any
---@return leffect.Effect
function Effect.annotateLogs(self, key, value)
  local entries = annotationEntries(key, value, "Effect.annotateLogs")
  return Effect.updateService(self, AnnotationsKey, function(current)
    local updated = copy(current)
    for _, entry in ipairs(entries) do
      updated[entry[1]] = entry[2]
    end
    return updated
  end)
end

--- Sets log annotations for the rest of the current scope. When the scope
--- closes, each key still holding the value set goes back to its earlier
--- value. Dies outside a scope.
---@param key string|table<string, any>
---@param value any
---@return leffect.Effect
function Effect.annotateLogsScoped(key, value)
  local entries = annotationEntries(key, value, "Effect.annotateLogsScoped")
  return Effect.updateServiceScoped(AnnotationsKey, function(current)
    local updated = copy(current)
    for _, entry in ipairs(entries) do
      updated[entry[1]] = entry[2]
    end
    return updated
  end, {
    reset = function(original, _, current)
      local restored = copy(current)
      for _, entry in ipairs(entries) do
        local k, v = entry[1], entry[2]
        local now = current[k]
        if now == v or (now ~= now and v ~= v) then
          restored[k] = original[k]
        end
      end
      return restored
    end,
  })
end

--- Runs `self` inside a log span named `label`, which loggers print as
--- `label=<elapsed>ms`.
---@param self leffect.Effect
---@param label string
---@return leffect.Effect
function Effect.withLogSpan(self, label)
  if type(label) ~= "string" then
    error("Effect.withLogSpan: the label must be a string, got " .. describe(label), 2)
  end
  return core.flatMap(Clock.currentTimeMillis, function(now)
    return Effect.updateService(self, SpansKey, function(spans)
      local updated = { { label, now } }
      for i, span in ipairs(spans) do
        updated[i + 1] = span
      end
      return updated
    end)
  end)
end

--- Runs `self` with `logger` added after the current loggers, unless it is
--- already one of them.
---@param self leffect.Effect
---@param logger leffect.Logger
---@return leffect.Effect
function Effect.withLogger(self, logger)
  if not Logger.isLogger(logger) then
    error("Effect.withLogger: expected a logger, got " .. describe(logger), 2)
  end
  return Effect.updateService(self, LoggersKey, function(loggers)
    for _, existing in ipairs(loggers) do
      if existing == logger then
        return loggers
      end
    end
    local updated = copy(loggers)
    updated[#updated + 1] = logger
    return updated
  end)
end

-- Tracing (specifications/81-tracing.md §82, 83-spans.md §83) -----------------

local ParentSpanKey, TracerKey = Tracer.ParentSpan, Tracer.Tracer
local DisablePropagationKey = Tracer.DisablePropagation
local CurrentTraceLevelKey, MinimumTraceLevelKey =
  Tracer.CurrentTraceLevel, Tracer.MinimumTraceLevel
local TracerEnabledKey, TimingKey = References.TracerEnabled, References.TracerTimingEnabled
local SpanAnnotationsKey, SpanLinksKey =
  References.TracerSpanAnnotations, References.TracerSpanLinks

---@class leffect.SpanOptions
---@field attributes table<string, any>? Set on the span after the annotations.
---@field links leffect.SpanLink[]? Added after the links of the context.
---@field parent leffect.AnySpan? The parent, whatever the context holds.
---@field root boolean? No parent, unless `parent` is given.
---@field annotations leffect.Context? Given to the tracer.
---@field kind leffect.SpanKind? Default `"internal"`.
---@field sampled boolean? Wins over the sampling rules.
---@field level leffect.LogLevel.Severity? For sampling; default `CurrentTraceLevel`.

--- The current span, native or external, or nil.
---@param context leffect.Context
---@return leffect.AnySpan?
local function currentParent(context)
  return Context.getOrElse(context, ParentSpanKey, noop)
end

--- The parent a new span gets from `span`: the first span up the chain whose
--- annotations don't disable propagation (v4's `filterDisablePropagation`).
---@param span leffect.AnySpan?
---@return leffect.Option
local function propagated(span)
  while span ~= nil do
    if not Context.get(span.annotations, DisablePropagationKey) then
      return Option.some(span)
    end
    if span._tag ~= "Span" then
      return Option.none()
    end
    local parent = span.parent
    if parent._tag == "Some" then
      span = parent.value
    else
      span = nil
    end
  end
  return Option.none()
end

local noopMethods = {}
function noopMethods.end_() end
function noopMethods.attribute() end
function noopMethods.event() end
function noopMethods.addLinks() end

local NoopSpanMT = { __index = noopMethods, __name = "leffect.NoopSpan" }

--- The span made while propagation is disabled (§82.4): ended at time 0,
--- never sampled; its methods do nothing.
---@return leffect.Span
local function noopSpan(name, parent, annotations)
  return setmetatable({
    _tag = "Span",
    name = name,
    parent = parent,
    annotations = annotations,
    spanId = "noop",
    traceId = "noop",
    sampled = false,
    kind = "internal",
    attributes = {},
    links = {},
    status = { _tag = "Ended", startTime = 0, endTime = 0, exit = core.exitVoid },
  }, NoopSpanMT)
end

--- Makes a span on `fiber` (v4's `makeSpanUnsafe`, §82.2).
---@param fiber leffect.FiberState
---@param name string
---@param options leffect.SpanOptions?
---@return leffect.Span
local function makeSpanUnsafe(fiber, name, options)
  local context = fiber.context
  local annotations = options and options.annotations
  local disabled = not Context.get(context, TracerEnabledKey)
    or (annotations ~= nil and Context.get(annotations, DisablePropagationKey))
  local parent
  if options ~= nil and options.parent ~= nil then
    parent = Option.some(options.parent)
  elseif options ~= nil and options.root then
    parent = Option.none()
  else
    parent = propagated(currentParent(context))
  end
  if disabled then
    return noopSpan(
      name,
      parent,
      Context.add(annotations or Context.empty(), DisablePropagationKey, true)
    )
  end
  local links = {}
  for i, link in ipairs(Context.get(context, SpanLinksKey)) do
    links[i] = link
  end
  if options ~= nil and options.links ~= nil then
    for _, link in ipairs(options.links) do
      links[#links + 1] = link
    end
  end
  local startTime = 0
  if Context.get(context, TimingKey) then
    startTime = Context.get(context, ClockKey):currentTimeNanosUnsafe()
  end
  local sampled
  if options ~= nil and options.sampled ~= nil then
    sampled = options.sampled
  elseif parent._tag == "Some" and parent.value.sampled == false then
    sampled = false
  else
    local level = options and options.level or Context.get(context, CurrentTraceLevelKey)
    sampled = ordinalOf(Context.get(context, MinimumTraceLevelKey), 0) <= ordinalOf(level, 0)
  end
  local span = Context.get(context, TracerKey).span({
    name = name,
    parent = parent,
    annotations = annotations or Context.empty(),
    links = links,
    startTime = startTime,
    kind = options and options.kind or "internal",
    root = options ~= nil and options.root or false,
    sampled = sampled,
  })
  for key, value in pairs(Context.get(context, SpanAnnotationsKey)) do
    span:attribute(key, value)
  end
  if options ~= nil and options.attributes ~= nil then
    for key, value in pairs(options.attributes) do
      span:attribute(key, value)
    end
  end
  return span
end

--- An effect that ends `span` with `exit`, unless it has ended (v4's
--- `endSpan`, §82.5). `clock` and `timing` were read when it was made.
local function endSpan(span, exit, clock, timing)
  return core.sync(function()
    if span.status._tag == "Ended" then
      return
    end
    span:end_(timing and clock:currentTimeNanosUnsafe() or 0, exit)
  end)
end

---@param name any
---@param fname string The public function, for the message.
local function checkName(name, fname)
  if type(name) ~= "string" then
    error(fname .. ": the name must be a string, got " .. type(name), 3)
  end
end

---@param options any
---@param fname string The public function, for the message.
local function checkSpanOptions(options, fname)
  if options == nil then
    return
  end
  if type(options) ~= "table" then
    error(fname .. ": the options must be a table, got " .. type(options), 3)
  end
  if options.level ~= nil then
    ordinalOf(options.level, 4)
  end
end

---@param span any
---@param fname string The public function, for the message.
local function checkSpan(span, fname)
  if type(span) ~= "table" then
    error(fname .. ": expected a span, got " .. type(span), 3)
  end
end

---@param tracer any
---@param fname string The public function, for the message.
local function checkTracer(tracer, fname)
  if type(tracer) ~= "table" or type(tracer.span) ~= "function" then
    error(fname .. ": expected a table with a function span, got " .. type(tracer), 3)
  end
end

---@param value any
---@param fname string The public function, for the message.
local function checkBoolean(value, fname)
  if type(value) ~= "boolean" then
    error(fname .. ": expected a boolean, got " .. type(value), 3)
  end
end

local function provideParent(self, span)
  return Effect.provideService(self, ParentSpanKey, span)
end

local function useSpanUnchecked(name, options, f)
  return core.withFiber(function(fiber)
    local span = makeSpanUnsafe(fiber, name, options)
    local context = fiber.context
    local clock, timing = Context.get(context, ClockKey), Context.get(context, TimingKey)
    runtime.onExitUnsafe(fiber, function(exit)
      return endSpan(span, exit, clock, timing)
    end)
    return f(span)
  end)
end

local function makeSpanScopedUnchecked(name, options)
  return Effect.uninterruptible(core.flatMap(Effect.scope, function(scope)
    return core.withFiber(function(fiber)
      local span = makeSpanUnsafe(fiber, name, options)
      local context = fiber.context
      local clock, timing = Context.get(context, ClockKey), Context.get(context, TimingKey)
      return core.map(
        Scope.addFinalizerExit(scope, function(exit)
          return endSpan(span, exit, clock, timing)
        end),
        function()
          return span
        end
      )
    end)
  end))
end

--- An effect that succeeds with the fiber's Tracer.
Effect.tracer = core.withFiber(function(fiber)
  return exitSucceed(Context.get(fiber.context, TracerKey))
end)

--- Runs `self` with `tracer` making its spans.
---@param self leffect.Effect
---@param tracer leffect.Tracer
---@return leffect.Effect
function Effect.withTracer(self, tracer)
  checkTracer(tracer, "Effect.withTracer")
  return Effect.provideService(self, TracerKey, tracer)
end

--- Runs `self` with tracing on or off. Off, every span is a noop span.
---@param self leffect.Effect
---@param enabled boolean
---@return leffect.Effect
function Effect.withTracerEnabled(self, enabled)
  checkBoolean(enabled, "Effect.withTracerEnabled")
  return Effect.provideService(self, TracerEnabledKey, enabled)
end

--- Runs `self` with span timing on or off. Off, span times are 0.
---@param self leffect.Effect
---@param enabled boolean
---@return leffect.Effect
function Effect.withTracerTiming(self, enabled)
  checkBoolean(enabled, "Effect.withTracerTiming")
  return Effect.provideService(self, TimingKey, enabled)
end

--- Succeeds with a new span, which it never ends.
---@param name string
---@param options leffect.SpanOptions?
---@return leffect.Effect
function Effect.makeSpan(name, options)
  checkName(name, "Effect.makeSpan")
  checkSpanOptions(options, "Effect.makeSpan")
  return core.withFiber(function(fiber)
    return exitSucceed(makeSpanUnsafe(fiber, name, options))
  end)
end

--- Succeeds with a new span that ends when the current scope closes, with
--- the scope's exit. Dies outside a scope.
---@param name string
---@param options leffect.SpanOptions?
---@return leffect.Effect
function Effect.makeSpanScoped(name, options)
  checkName(name, "Effect.makeSpanScoped")
  checkSpanOptions(options, "Effect.makeSpanScoped")
  return makeSpanScopedUnchecked(name, options)
end

--- Makes a span, runs `f(span)`, and ends the span with the exit of `f`'s
--- effect. The span doesn't become the current span. Also
--- `useSpan(name, f)`.
---@param name string
---@param options leffect.SpanOptions|fun(span: leffect.Span): leffect.Effect
---@param f (fun(span: leffect.Span): leffect.Effect)?
---@return leffect.Effect
function Effect.useSpan(name, options, f)
  local spanOptions = options --[[@as leffect.SpanOptions?]]
  local body = f
  if type(options) == "function" then
    spanOptions, body = nil, options
  end
  checkName(name, "Effect.useSpan")
  checkSpanOptions(spanOptions, "Effect.useSpan")
  if type(body) ~= "function" then
    error("Effect.useSpan: expected a function, got " .. type(body), 2)
  end
  return useSpanUnchecked(name, spanOptions, body)
end

--- Runs `self` inside a new span, its current span, which ends with `self`'s
--- exit.
---@param self leffect.Effect
---@param name string
---@param options leffect.SpanOptions?
---@return leffect.Effect
function Effect.withSpan(self, name, options)
  checkName(name, "Effect.withSpan")
  checkSpanOptions(options, "Effect.withSpan")
  return useSpanUnchecked(name, options, function(span)
    return provideParent(self, span)
  end)
end

--- Runs `self` inside a new span that ends when the current scope closes.
---@param self leffect.Effect
---@param name string
---@param options leffect.SpanOptions?
---@return leffect.Effect
function Effect.withSpanScoped(self, name, options)
  checkName(name, "Effect.withSpanScoped")
  checkSpanOptions(options, "Effect.withSpanScoped")
  return core.flatMap(makeSpanScopedUnchecked(name, options), function(span)
    return provideParent(self, span)
  end)
end

--- Runs `self` with `span`, native or external, as its current span.
---@param self leffect.Effect
---@param span leffect.AnySpan
---@return leffect.Effect
function Effect.withParentSpan(self, span)
  checkSpan(span, "Effect.withParentSpan")
  return provideParent(self, span)
end

--- Runs `self` with span annotations added: `key` set to `value`, or each
--- pair of a record. Spans made inside get them as attributes. A nil value
--- removes the key.
---@param self leffect.Effect
---@param key string|table<string, any>
---@param value any
---@return leffect.Effect
function Effect.annotateSpans(self, key, value)
  local entries = annotationEntries(key, value, "Effect.annotateSpans")
  return Effect.updateService(self, SpanAnnotationsKey, function(current)
    local updated = copy(current)
    for _, entry in ipairs(entries) do
      updated[entry[1]] = entry[2]
    end
    return updated
  end)
end

--- Sets attributes on the current span, now: `key` to `value`, or each pair
--- of a record. Does nothing without a current native span, or when it has
--- ended. Succeeds with nil.
---@param key string|table<string, any>
---@param value any
---@return leffect.Effect
function Effect.annotateCurrentSpan(key, value)
  local entries = annotationEntries(key, value, "Effect.annotateCurrentSpan")
  return core.withFiber(function(fiber)
    local span = currentParent(fiber.context)
    if span ~= nil and span._tag == "Span" and span.status._tag ~= "Ended" then
      ---@cast span leffect.Span
      for _, entry in ipairs(entries) do
        span:attribute(entry[1], entry[2])
      end
    end
    return core.exitVoid
  end)
end

--- Succeeds with the current native span, ended or not. Else fails with a
--- `NoSuchElementError`.
Effect.currentSpan = core.withFiber(function(fiber)
  local span = currentParent(fiber.context)
  if span ~= nil and span._tag == "Span" then
    return exitSucceed(span)
  end
  return exitFailCause(Cause.fail(Cause.NoSuchElementError()))
end)

--- Succeeds with the current span, native or external. Else fails with a
--- `NoSuchElementError`.
Effect.currentParentSpan = core.withFiber(function(fiber)
  local span = currentParent(fiber.context)
  if span ~= nil then
    return exitSucceed(span)
  end
  return exitFailCause(Cause.fail(Cause.NoSuchElementError("Effect.fromOption: Option.none")))
end)

--- Succeeds with the record of span annotations.
Effect.spanAnnotations = core.withFiber(function(fiber)
  return exitSucceed(Context.get(fiber.context, SpanAnnotationsKey))
end)

--- Succeeds with the list of span links.
Effect.spanLinks = core.withFiber(function(fiber)
  return exitSucceed(Context.get(fiber.context, SpanLinksKey))
end)

--- Runs `self` with links to `span`, or to each span of a list, added after
--- the current links. Spans made inside get them. Each link has
--- `attributes`, or `{}`.
---@param self leffect.Effect
---@param span leffect.AnySpans
---@param attributes table<string, any>?
---@return leffect.Effect
function Effect.linkSpans(self, span, attributes)
  if type(span) ~= "table" then
    error("Effect.linkSpans: expected a span or a list of spans, got " .. type(span), 2)
  end
  local spans = span
  if span._tag ~= nil then
    spans = { span }
  end
  local shared = attributes or {}
  local links = {}
  for i, item in ipairs(spans) do
    links[i] = { span = item, attributes = shared }
  end
  return Effect.updateService(self, SpanLinksKey, function(current)
    local updated = {}
    for i, link in ipairs(current) do
      updated[i] = link
    end
    local count = #updated
    for i, link in ipairs(links) do
      updated[count + i] = link
    end
    return updated
  end)
end

-- Effect.fn (specifications/83-spans.md §84.3) ----------------------------------

--- The function `fn` returns. A bad body or pipeable raises at level 3, the
--- caller of the public function.
local function makeFn(fname, name, options, body, ...)
  if type(body) ~= "function" then
    error(fname .. ": the body must be a function, got " .. type(body), 3)
  end
  local pipeables = { n = select("#", ...), ... }
  for i = 1, pipeables.n do
    if type(pipeables[i]) ~= "function" then
      error(fname .. ": each pipeable must be a function, got " .. type(pipeables[i]), 3)
    end
  end
  return function(...)
    local args = { n = select("#", ...), ... }
    local result = core.gen(function(run)
      return body(run, unpack(args, 1, args.n))
    end)
    for i = 1, pipeables.n do
      result = pipeables[i](result, unpack(args, 1, args.n))
    end
    if name == nil or not core.isEffect(result) then
      return result
    end
    return useSpanUnchecked(name, options, function(span)
      return provideParent(result, span)
    end)
  end
end

--- A function that returns an effect, from a gen body `body(run, ...)`.
--- `Effect.fn(name, options)` returns `function(body, ...)`, whose result
--- runs each call inside a span named `name`. `Effect.fn(body, ...)` makes
--- the same function without a span. The functions after `body` are
--- pipeables, called as `p(effect, ...)` with the call's arguments.
---@param first string|function
---@param ... any
---@return function
function Effect.fn(first, ...)
  if type(first) == "string" then
    local options = ...
    checkSpanOptions(options, "Effect.fn")
    return function(body, ...)
      local traced = makeFn("Effect.fn", first, options, body, ...)
      return traced
    end
  elseif type(first) == "function" then
    local untraced = makeFn("Effect.fn", nil, nil, first, ...)
    return untraced
  end
  error("Effect.fn: expected a name or a function, got " .. type(first), 2)
end

--- `Effect.fn(body, ...)`: a function from a gen body, with no span.
---@param body function
---@param ... function
---@return function
function Effect.fnUntraced(body, ...)
  local untraced = makeFn("Effect.fnUntraced", nil, nil, body, ...)
  return untraced
end

-- Transactions (specifications/112-stm.md §113, 4.1.5's Effect.ts 27121) ----

--- The Transaction service. Inside a boundary, it holds the boundary's state:
--- `journal`, `attempt`, `retryReason`, `start`, `now`, `elapsed` and
--- `elapsedSincePrevious` (§113.1). Outside one, running it dies.
Effect.Transaction = Context.Service("effect/Effect/Transaction")

local Transaction = Effect.Transaction
local same = Equal._same
local exitVoid = core.exitVoid

-- The states of completed boundaries. A fiber forked inside a boundary keeps
-- its state, and a `tx` there after the boundary completed must make a new
-- one (§113.2, decision 185). Weak keys, as v4's WeakSet.
local completed = setmetatable({}, { __mode = "k" })

local function nothing()
  return nil
end

--- Whether every journal entry still has its TxRef's version.
---@param state table
---@return boolean
local function consistent(state)
  local journal, order = state.journal, state.order
  for i = 1, #order do
    local ref = order[i]
    if ref.version ~= journal[ref].version then
      return false
    end
  end
  return true
end

--- Empties the journal, in place, and clears `retry`.
---@param state table
local function clearState(state)
  state.retry = false
  local journal, order = state.journal, state.order
  for i = #order, 1, -1 do
    journal[order[i]] = nil
    order[i] = nil
  end
end

--- Reads the clock's time into the state, for a later attempt.
---@param state table
---@param now number
local function stamp(state, now)
  state.elapsedSincePrevious = now - state.now
  state.now = now
  state.elapsed = now - state.start
end

--- Writes each written entry, in the journal's order, and wakes every
--- waiter of its TxRef, in one step (§113.3). A value that is the same, by
--- v4's `Object.is`, keeps the version.
---@param state table
local function commit(state)
  local journal, order = state.journal, state.order
  for i = 1, #order do
    local ref = order[i]
    local entry = journal[ref]
    if entry.written then
      local value = entry.value
      if not same(value, ref.value) then
        ref.version = ref.version + 1
        ref.value = value
      end
      -- Taken off the line first: each wake removes its waiter from every
      -- other line too.
      local waiters = Waitlist.clear(ref.pending)
      for j = 1, #waiters do
        waiters[j].wake()
      end
    end
  end
end

--- Waits until a commit changes a TxRef of the journal (§113.4). The check
--- and the registration are one step: a journal that is already stale
--- resumes at once. One waiter goes in the line of each TxRef, as one node
--- per line; the first wake, or the canceler, takes it out of every line.
---@param state table
---@return leffect.Effect
local function awaitChange(state)
  return core.async(function(resume)
    if not consistent(state) then
      resume(exitVoid)
      return nil
    end
    local order = state.order
    local count = #order
    local refs, nodes = {}, {}
    local function clearPending()
      for i = 1, count do
        Waitlist.remove(refs[i].pending, nodes[i])
      end
    end
    local function wake()
      clearPending()
      resume(exitVoid)
    end
    for i = 1, count do
      local ref = order[i]
      local node = { wake = wake }
      refs[i], nodes[i] = ref, node
      Waitlist.push(ref.pending, node)
    end
    return clearPending
  end)
end

--- Runs `effect` as a transaction (§113.2). Inside a running boundary, it is
--- `effect`, so nested calls compose into the outermost one. Otherwise it
--- runs `effect` in a new boundary: each attempt reads and writes a journal;
--- a valid attempt that succeeds commits it; a stale one reruns; a retry
--- waits for a change, then reruns.
---@param effect leffect.Effect
---@return leffect.Effect
function Effect.tx(effect)
  if not core.isEffect(effect) then
    error("Effect.tx: expected an effect, got " .. describe(effect), 2)
  end
  return core.withFiber(function(fiber)
    local context = fiber.context
    local current = Context.getOrElse(context, Transaction, nothing)
    if current ~= nil and not completed[current] then
      return effect
    end
    local clock = Context.get(context, Clock.Clock)
    local now = clock:currentTimeMillisUnsafe()
    local state = {
      journal = {},
      attempt = 1,
      retryReason = nil,
      start = now,
      now = now,
      elapsed = 0,
      elapsedSincePrevious = 0,
      -- Private: set by txRetry; and the journal's TxRefs, in the order
      -- they were first touched (decision 182).
      retry = false,
      order = {},
    }
    local result
    return runtime.uninterruptibleMask(function(restore)
      local attempt = Effect.provideService(restore(effect), Transaction, state)
      -- txRetry's interrupt waits. Any other reason in the cause is a real
      -- failure: roll back, so the step fails instead of waiting.
      attempt = core.catchCause(attempt, function(cause)
        if not state.retry then
          return exitFailCause(cause)
        elseif not Cause.hasInterruptsOnly(cause) then
          clearState(state)
          return exitFailCause(cause)
        end
        return core.flatMap(restore(awaitChange(state)), function()
          return exitFailCause(cause)
        end)
      end)
      -- A body that caught the retry and succeeded waits all the same.
      attempt = core.exit(EffectExtra.tap(attempt, function()
        if state.retry then
          return restore(awaitChange(state))
        end
        return exitVoid
      end))
      local loop = EffectExtra.whileLoop(function()
        return result == nil
      end, function()
        if state.attempt > 1 then
          stamp(state, clock:currentTimeMillisUnsafe())
        end
        return attempt
      end, function(exit)
        if state.retry or not consistent(state) then
          state.attempt = state.attempt + 1
          state.retryReason = state.retry and "retry" or "conflict"
          clearState(state)
          return
        end
        if exit._op == core.OP_SUCCESS then
          commit(state)
        end
        clearState(state)
        completed[state] = true
        result = exit
      end)
      return core.flatMap(loop, function()
        return result
      end)
    end)
  end)
end

--- Ends the attempt and waits until a commit changes a TxRef it used, then
--- runs the transaction again (§113.5). It fails as `Effect.interrupt` does,
--- so finalizers run and `catchCause` can catch it. Outside a boundary, it
--- dies.
Effect.txRetry = core.flatMap(Transaction, function(state)
  state.retry = true
  return Effect.interrupt
end)

local methods = core.methods
methods.map = Effect.map
methods.flatMap = Effect.flatMap
methods.catchAll = Effect.catchAll
methods.catchCause = Effect.catchCause
methods.catchIf = Effect.catchIf
methods.catchTag = Effect.catchTag
methods.catchTags = Effect.catchTags
methods.exit = Effect.exit
methods.as = Effect.as
methods.asVoid = Effect.asVoid
methods.uninterruptible = Effect.uninterruptible
methods.interruptible = Effect.interruptible
methods.onExit = Effect.onExit
methods.ensuring = Effect.ensuring
methods.onInterrupt = Effect.onInterrupt
methods.provideService = Effect.provideService
methods.provideServiceEffect = Effect.provideServiceEffect
methods.updateService = Effect.updateService
methods.provideContext = Effect.provideContext
methods.updateContext = Effect.updateContext
methods.provide = Effect.provide
methods.scoped = Effect.scoped
methods.fork = Effect.fork
methods.forkDaemon = Effect.forkDaemon
methods.forkIn = Effect.forkIn
methods.forkScoped = Effect.forkScoped
methods.race = Effect.race
methods.raceFirst = Effect.raceFirst
methods.timeout = Effect.timeout
methods.timeoutOrElse = Effect.timeoutOrElse
methods.delay = Effect.delay
methods.timed = Effect.timed
methods.repeat_ = Effect.repeat_
methods.repeatOrElse = Effect.repeatOrElse
methods.retry = Effect.retry
methods.retryOrElse = Effect.retryOrElse
methods.schedule = Effect.schedule
methods.scheduleFrom = Effect.scheduleFrom
methods.option = Effect.option
methods.result = Effect.result
methods.asSome = Effect.asSome
methods.when = Effect.when
methods.catchNoSuchElement = Effect.catchNoSuchElement
methods.timeoutOption = Effect.timeoutOption
methods.annotateLogs = Effect.annotateLogs
methods.withLogSpan = Effect.withLogSpan
methods.withLogger = Effect.withLogger
methods.withTracer = Effect.withTracer
methods.withTracerEnabled = Effect.withTracerEnabled
methods.withTracerTiming = Effect.withTracerTiming
methods.withSpan = Effect.withSpan
methods.withSpanScoped = Effect.withSpanScoped
methods.withParentSpan = Effect.withParentSpan
methods.annotateSpans = Effect.annotateSpans
methods.linkSpans = Effect.linkSpans
methods.tx = Effect.tx

return Effect
