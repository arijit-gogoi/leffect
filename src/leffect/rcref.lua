--- Internal: RcRef, a resource shared by reference counting
--- (specifications/107-more-streams.md §107.6, 4.1.5's `RcRef` module and
--- `internal/rcRef.ts`). Not exported from `leffect`: RcRef stays private
--- (specifications/109-m12-plan.md, decision 177), and `Stream.share` uses it.
---
--- ```lua
--- local ref = run(RcRef.make({ acquire = openConnection, idleTimeToLive = 1000 }))
--- local conn = run(RcRef.get(ref)) -- in Effect.scoped: held until the scope closes
--- ```
---
--- `make` needs a Scope: closing it closes the ref, which releases the
--- resource, or interrupts an acquisition in progress; a later `get` is
--- interrupted. The first `get` acquires the resource, once, on a fiber that
--- every concurrent `get` shares. Each `get` needs a Scope too, and holds a
--- reference until that scope closes. When the last reference goes, the
--- resource is released at once; with `idleTimeToLive`, only after that
--- time, unless a `get` comes back first; with an infinite one, never.
---
--- The states are v4's (rcRef.ts 13): Empty; Acquiring, with the shared
--- acquisition fiber and the number of callers waiting for it; Acquired, with
--- the value, its scope, the reference count and the idle timer; and Closed.
--- v4 starts its forks at once, where Leffect's start on the next tick
--- (decision 163), so an idle time of 0 releases the resource a tick later.

local Context = require("leffect.context")
local Duration = require("leffect.duration")
local Effect = require("leffect.effect")
local Fiber = require("leffect.fiber")
local Scope = require("leffect.scope")
local core = require("leffect.core")
local runtime = require("leffect.runtime")

local error, getmetatable, setmetatable, type = error, getmetatable, setmetatable, type

local describe = runtime.describe
local exitSucceed, exitVoid = core.exitSucceed, core.exitVoid
local OP_SUCCESS = core.OP_SUCCESS
local ScopeKey = Scope.Scope

---The state while the resource is held, or idle.
---@class leffect.RcRef.Acquired
---@field _tag "Acquired"
---@field value any
---@field scope leffect.Scope The scope the acquisition ran in: closing it releases the resource.
---@field fiber leffect.Fiber? The idle timer, while one runs.
---@field refCount integer
---@field invalidated boolean

---The state while the acquisition runs.
---@class leffect.RcRef.Acquiring
---@field _tag "Acquiring"
---@field fiber leffect.Fiber The acquisition, shared by every caller.
---@field awaiters integer The callers waiting for it.
---@field acquired leffect.RcRef.Acquired? Set once references are allocated to the callers.

---@alias leffect.RcRef.State { _tag: "Empty" }|{ _tag: "Closed" }|leffect.RcRef.Acquiring|leffect.RcRef.Acquired

---A resource acquired on first use and shared by reference counting.
---@class leffect.RcRef
---@field state leffect.RcRef.State
---@field acquire leffect.Effect
---@field context leffect.Context The context `make` ran in.
---@field scope leffect.Scope The scope `make` ran in.
---@field idleTimeToLive leffect.Duration? Nil: release at once.

---@class leffect.RcRef.Options
---@field acquire leffect.Effect
---@field idleTimeToLive leffect.Duration.Input?

local RcRefMT = { __name = "leffect.RcRef" }

local RcRef = {}

-- The states without data are shared (rcRef.ts 44).
local EMPTY = { _tag = "Empty" }
local CLOSED = { _tag = "Closed" }

---@param value any
---@param name string
local function checkRef(value, name)
  if getmetatable(value) ~= RcRefMT then
    error(name .. ": expected an RcRef, got " .. describe(value), 3)
  end
end

---@param options any
local function checkOptions(options)
  if type(options) ~= "table" then
    error("RcRef.make: expected an options table, got " .. describe(options), 3)
  elseif not core.isEffect(options.acquire) then
    error("RcRef.make: expected an effect for acquire, got " .. describe(options.acquire), 3)
  end
end

--- v4's `Effect.runForkWith(context)(effect)`, then `Fiber.runIn(scope)`
--- (internal/effect.ts 5788, 5816): a daemon fork of `parent` that runs
--- `effect` with exactly `context`, and is interrupted when `scope` closes.
--- It starts on the next tick (decision 163).
---@param parent leffect.Fiber
---@param effect leffect.Effect
---@param context leffect.Context
---@param scope leffect.Scope
---@return leffect.Fiber
local function forkIn(parent, effect, context, scope)
  local fiber = Fiber.forkUnsafe(parent, effect, true, false)
  -- Not started yet, so this is the context it starts with.
  fiber.context = context
  if scope.state == "closed" then
    fiber:interruptUnsafe(fiber.id)
    return fiber
  end
  -- Keyed by the fiber, as Effect.forkIn's, so that the fiber skips its own
  -- finalizer if it closes the scope itself.
  Scope.addFinalizerUnsafe(scope, fiber, function()
    return core.withFiber(function(current)
      if current == fiber then
        return exitVoid
      end
      return fiber:interrupt()
    end)
  end)
  fiber:addObserver(function()
    Scope.removeFinalizerUnsafe(scope, fiber)
  end)
  return fiber
end

--- v4's `Effect.ignoreCause(effect, { log: "Unhandled", message })`
--- (internal/effect.ts 3598): a failure is logged with `message` at Error,
--- the default of v4's `References.UnhandledLogLevel`, and dropped.
---@param effect leffect.Effect
---@param message string
---@return leffect.Effect
local function ignoreLogged(effect, message)
  return core.catchCause(core.asVoid(effect), function(cause)
    return Effect.logError(message, cause)
  end)
end

--- Gives back one reference to `state` (rcRef.ts 210). The last one releases
--- the resource at once, or starts the idle timer on a fork tied to the
--- ref's scope, in the ref's context.
---@param self leffect.RcRef
---@param state leffect.RcRef.Acquired
---@return leffect.Effect
local function release(self, state)
  local refCount = state.refCount - 1
  state.refCount = refCount
  if refCount > 0 then
    return exitVoid
  end
  local idleTimeToLive = self.idleTimeToLive
  if idleTimeToLive == nil or state.invalidated then
    if self.state == state then
      self.state = EMPTY
    end
    return Scope.close(state.scope, exitVoid)
  elseif not Duration.isFinite(idleTimeToLive) then
    return exitVoid
  end
  local timer = runtime.uninterruptibleMask(function(restore)
    return core.flatMap(restore(Effect.sleep(idleTimeToLive)), function()
      if self.state == state and state.refCount == 0 then
        self.state = EMPTY
        return ignoreLogged(
          Scope.close(state.scope, exitVoid),
          "Unhandled error in RcRef finalizer"
        )
      end
      return exitVoid
    end)
  end)
  return core.withFiber(function(parent)
    local fiber = forkIn(parent, timer, self.context, self.scope)
    state.fiber = fiber
    -- v4 clears the field with `ensuring`. An observer also runs for a fork
    -- interrupted before its first tick, which never reaches its body.
    fiber:addObserver(function()
      if state.fiber == fiber then
        state.fiber = nil
      end
    end)
    return exitVoid
  end)
end

--- Waits for the shared acquisition (rcRef.ts 172), as interruptibly as the
--- caller of `get`. A caller that leaves after the acquisition counted it
--- gives its reference back; the last caller to leave before that abandons
--- the acquisition, unless it already failed.
---@param self leffect.RcRef
---@param acquiring leffect.RcRef.Acquiring
---@param restore fun(effect: leffect.Effect): leffect.Effect
---@return leffect.Effect
local function awaitAcquiring(self, acquiring, restore)
  return core.onExit(restore(acquiring.fiber:join()), function(exit)
    local acquired = acquiring.acquired
    if acquired ~= nil then
      if exit._op ~= OP_SUCCESS then
        return release(self, acquired)
      end
      return nil
    end
    local awaiters = acquiring.awaiters - 1
    acquiring.awaiters = awaiters
    if awaiters > 0 or self.state ~= acquiring then
      return nil
    end
    -- Detached first, so that a new caller starts a fresh acquisition
    -- instead of joining one that is being interrupted.
    self.state = EMPTY
    return acquiring.fiber:interrupt()
  end)
end

--- Takes a reference (rcRef.ts 106): to the acquired state, stopping its
--- idle timer; or to the acquisition in progress; or starts one. A closed
--- ref interrupts the caller.
---@param self leffect.RcRef
---@param restore fun(effect: leffect.Effect): leffect.Effect
---@param parent leffect.Fiber The caller's fiber.
---@return leffect.Effect
local function getState(self, restore, parent)
  local state = self.state
  local tag = state._tag
  if tag == "Closed" then
    return Effect.interrupt
  elseif tag == "Acquired" then
    ---@cast state leffect.RcRef.Acquired
    state.refCount = state.refCount + 1
    local timer = state.fiber
    if timer then
      return core.map(timer:interrupt(), function()
        return state
      end)
    end
    return exitSucceed(state)
  elseif tag == "Acquiring" then
    ---@cast state leffect.RcRef.Acquiring
    state.awaiters = state.awaiters + 1
    return awaitAcquiring(self, state, restore)
  end
  -- Empty. The caller that starts the acquisition is its first awaiter.
  ---@type leffect.RcRef.Acquiring
  ---@diagnostic disable-next-line: missing-fields
  local acquiring = { _tag = "Acquiring", awaiters = 1 }
  self.state = acquiring
  local scope = Scope.makeUnsafe()
  local provided = Effect.provideContext(self.acquire, Context.add(self.context, ScopeKey, scope))
  local acquire = core.onExit(
    core.flatMap(provided, function(value)
      -- The ref was closed, or the acquisition abandoned.
      if self.state ~= acquiring then
        return Effect.interrupt
      end
      ---@type leffect.RcRef.Acquired
      local acquired = {
        _tag = "Acquired",
        value = value,
        scope = scope,
        fiber = nil,
        -- Every caller still waiting holds a reference.
        refCount = acquiring.awaiters,
        invalidated = false,
      }
      self.state = acquired
      acquiring.acquired = acquired
      return exitSucceed(acquired)
    end),
    function(exit)
      if exit._op == OP_SUCCESS then
        return nil
      end
      if self.state == acquiring then
        self.state = EMPTY
      end
      return Scope.close(scope, exit)
    end
  )
  -- A daemon, as v4's root fiber: shared by every caller, and interrupted
  -- only once all of them have left. It runs in the caller's context, with
  -- the ref's context and the new scope over it.
  acquiring.fiber = Fiber.forkUnsafe(parent, acquire, true, false)
  return awaitAcquiring(self, acquiring, restore)
end

--- An effect that makes an RcRef of `options.acquire` (rcRef.ts 79). It
--- needs a Scope: closing it closes the ref. `idleTimeToLive` is any
--- duration input, decoded when the effect runs: an invalid one dies.
---@param options leffect.RcRef.Options
---@return leffect.Effect
function RcRef.make(options)
  checkOptions(options)
  local acquire, idleTimeToLive = options.acquire, options.idleTimeToLive
  return core.flatMap(Effect.scope, function(scope)
    return core.withFiber(function(fiber)
      local ref = setmetatable({
        state = EMPTY,
        acquire = acquire,
        context = fiber.context,
        scope = scope,
        idleTimeToLive = idleTimeToLive ~= nil and Duration.fromInputUnsafe(idleTimeToLive) or nil,
      }, RcRefMT)
      ---@cast ref leffect.RcRef
      local closed = Scope.addFinalizerExit(scope, function()
        local state = ref.state
        ref.state = CLOSED
        if state._tag == "Acquired" then
          ---@cast state leffect.RcRef.Acquired
          return Scope.close(state.scope, exitVoid)
        elseif state._tag == "Acquiring" then
          ---@cast state leffect.RcRef.Acquiring
          return state.fiber:interrupt()
        end
        return nil
      end)
      return core.map(closed, function()
        return ref
      end)
    end)
  end)
end

--- An effect that succeeds with the resource, acquiring it first if no one
--- holds it (rcRef.ts 198). It needs a Scope: the reference is given back
--- when that scope closes. Concurrent callers share one acquisition, and its
--- failure; the next call after a failure tries again. Waiting for the
--- acquisition is as interruptible as the caller.
---@param self leffect.RcRef
---@return leffect.Effect
function RcRef.get(self)
  checkRef(self, "RcRef.get")
  return runtime.uninterruptibleMask(function(restore)
    return core.flatMap(Effect.scope, function(scope)
      return core.withFiber(function(parent)
        return core.flatMap(getState(self, restore, parent), function(state)
          local added = Scope.addFinalizerExit(scope, function()
            return release(self, state)
          end)
          return core.map(added, function()
            return state.value
          end)
        end)
      end)
    end)
  end)
end

--- An effect that detaches the acquired resource (rcRef.ts 246): the next
--- `get` acquires a fresh one. The resource is released at once if no one
--- holds it, or else when its last reference goes. Does nothing unless the
--- resource is acquired.
---@param self leffect.RcRef
---@return leffect.Effect
function RcRef.invalidate(self)
  checkRef(self, "RcRef.invalidate")
  return runtime.uninterruptible(core.suspend(function()
    local state = self.state
    if state._tag ~= "Acquired" then
      return exitVoid
    end
    ---@cast state leffect.RcRef.Acquired
    self.state = EMPTY
    state.invalidated = true
    if state.refCount > 0 then
      return exitVoid
    end
    local timer = state.fiber
    if timer then
      timer:interruptUnsafe(nil)
    end
    return Scope.close(state.scope, exitVoid)
  end))
end

--- Whether `value` is an RcRef.
---@param value any
---@return boolean
function RcRef.isRcRef(value)
  return getmetatable(value) == RcRefMT
end

return RcRef
