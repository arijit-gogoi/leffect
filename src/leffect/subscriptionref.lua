--- SubscriptionRef: a Ref whose changes are a stream
--- (specifications/107-more-streams.md §107.9, 4.1.5's `SubscriptionRef`
--- module).
---
--- ```lua
--- local ref = Effect.runSync(SubscriptionRef.make(0))
--- local firstThree = ref:changes():take(3):runCollect()
--- local bump = ref:update(function(n)
---   return n + 1
--- end)
--- ```
---
--- It is a value, a Semaphore with one permit, and an unbounded PubSub that
--- replays its last message. `make` publishes the first value. Each change
--- takes the permit, sets the value and publishes it. So `changes`, a
--- `Stream.fromPubSub` stream, emits the current value first, then each
--- later one.
---
--- The functions are SynchronizedRef's, with its semantics (§34.1, §69.3).
--- An update whose effect fails or is interrupted changes nothing, and
--- publishes nothing; so does a `*Some` form whose Option is `none`. A
--- change to the same value is published again. `get` doesn't wait for an
--- update that is running.

local Option = require("leffect.option")
local PubSub = require("leffect.pubsub")
local Semaphore = require("leffect.semaphore")
local Stream = require("leffect.stream")
local core = require("leffect.core")
local runtime = require("leffect.runtime")

local error, getmetatable, rawequal, select, setmetatable, type =
  error, getmetatable, rawequal, select, setmetatable, type

local describe = runtime.describe
local exitSucceed = core.exitSucceed
local isOption = Option.isOption
local publishUnsafe = PubSub.publishUnsafe

---A Ref whose changes are a stream. Each function is also a method.
---@class leffect.SubscriptionRef
---@field current any
---@field permit leffect.Semaphore
---@field pubsub leffect.PubSub
---@field changes fun(self: leffect.SubscriptionRef): leffect.Stream
---@field get fun(self: leffect.SubscriptionRef): leffect.Effect
---@field getUnsafe fun(self: leffect.SubscriptionRef): any
---@field set fun(self: leffect.SubscriptionRef, value: any): leffect.Effect
---@field getAndSet fun(self: leffect.SubscriptionRef, value: any): leffect.Effect
---@field setAndGet fun(self: leffect.SubscriptionRef, value: any): leffect.Effect
---@field update fun(self: leffect.SubscriptionRef, f: fun(value: any): any): leffect.Effect
---@field getAndUpdate fun(self: leffect.SubscriptionRef, f: fun(value: any): any): leffect.Effect
---@field updateAndGet fun(self: leffect.SubscriptionRef, f: fun(value: any): any): leffect.Effect
---@field modify fun(self: leffect.SubscriptionRef, f: fun(value: any): (any, any)): leffect.Effect
---@field updateEffect fun(self: leffect.SubscriptionRef, f: fun(value: any): leffect.Effect): leffect.Effect
---@field getAndUpdateEffect fun(self: leffect.SubscriptionRef, f: fun(value: any): leffect.Effect): leffect.Effect
---@field updateAndGetEffect fun(self: leffect.SubscriptionRef, f: fun(value: any): leffect.Effect): leffect.Effect
---@field modifyEffect fun(self: leffect.SubscriptionRef, f: fun(value: any): leffect.Effect): leffect.Effect
---@field updateSome fun(self: leffect.SubscriptionRef, f: fun(value: any): leffect.Option): leffect.Effect
---@field getAndUpdateSome fun(self: leffect.SubscriptionRef, f: fun(value: any): leffect.Option): leffect.Effect
---@field updateSomeAndGet fun(self: leffect.SubscriptionRef, f: fun(value: any): leffect.Option): leffect.Effect
---@field modifySome fun(self: leffect.SubscriptionRef, f: fun(value: any): (any, leffect.Option)): leffect.Effect
---@field updateSomeEffect fun(self: leffect.SubscriptionRef, f: fun(value: any): leffect.Effect): leffect.Effect
---@field getAndUpdateSomeEffect fun(self: leffect.SubscriptionRef, f: fun(value: any): leffect.Effect): leffect.Effect
---@field updateSomeAndGetEffect fun(self: leffect.SubscriptionRef, f: fun(value: any): leffect.Effect): leffect.Effect
---@field modifySomeEffect fun(self: leffect.SubscriptionRef, f: fun(value: any): leffect.Effect): leffect.Effect

local methods = {}

local SubscriptionRefMT = { __index = methods, __name = "leffect.SubscriptionRef" }

local SubscriptionRef = {}

---@param value any
---@param name string
local function checkRef(value, name)
  if getmetatable(value) ~= SubscriptionRefMT then
    error(name .. ": expected a SubscriptionRef, got " .. describe(value), 3)
  end
end

---@param f any
---@param name string
local function checkFunction(f, name)
  if type(f) ~= "function" then
    error(name .. ": expected a function, got " .. describe(f), 3)
  end
end

--- An effect that succeeds with a new SubscriptionRef holding `value`, and
--- publishes `value` as its first change. Each run makes a new one.
---@param value any
---@return leffect.Effect
function SubscriptionRef.make(value)
  return core.map(PubSub.unbounded({ replay = 1 }), function(pubsub)
    local ref = setmetatable(
      { current = value, permit = Semaphore.makeUnsafe(1), pubsub = pubsub },
      SubscriptionRefMT
    )
    publishUnsafe(pubsub, value)
    return ref
  end)
end

---@param value any
---@return boolean
function SubscriptionRef.isSubscriptionRef(value)
  return getmetatable(value) == SubscriptionRefMT
end

--- A stream of the value, then of each change after it. Each run subscribes
--- anew at its first pull, and starts from the value then.
---@param ref leffect.SubscriptionRef
---@return leffect.Stream
function SubscriptionRef.changes(ref)
  checkRef(ref, "SubscriptionRef.changes")
  return Stream.fromPubSub(ref.pubsub)
end

--- The value, outside an effect. Doesn't wait for a running update.
---@param ref leffect.SubscriptionRef
---@return any
function SubscriptionRef.getUnsafe(ref)
  checkRef(ref, "SubscriptionRef.getUnsafe")
  return ref.current
end

--- Succeeds with the value. Doesn't wait for a running update.
---@param ref leffect.SubscriptionRef
---@return leffect.Effect
function SubscriptionRef.get(ref)
  checkRef(ref, "SubscriptionRef.get")
  return core.sync(function()
    return ref.current
  end)
end

-- The new value a step gives to leave the value as it is, and publish
-- nothing: what a `none` means to the `*Some` forms.
local UNCHANGED = {}

--- Sets the value and publishes it (v4's `setUnsafe`).
---@param ref leffect.SubscriptionRef
---@param value any
local function setUnsafe(ref, value)
  ref.current = value
  publishUnsafe(ref.pubsub, value)
end

--- Runs `step(value)` while holding the permit. `step` returns an effect
--- that succeeds with the result and the new value, as a pair. The new
--- value is set and published once the effect succeeds, unless it is
--- UNCHANGED.
---@param ref leffect.SubscriptionRef
---@param step fun(value: any): leffect.Effect
---@return leffect.Effect
local function locked(ref, step)
  return Semaphore.withPermit(
    ref.permit,
    core.suspend(function()
      return core.map(step(ref.current), function(pair)
        local new = pair[2]
        if not rawequal(new, UNCHANGED) then
          setUnsafe(ref, new)
        end
        return pair[1]
      end)
    end)
  )
end

---@param ref leffect.SubscriptionRef
---@param f fun(value: any): (any, any) Returns the result, then the new value.
---@return leffect.Effect
local function lockedSync(ref, f)
  return locked(ref, function(value)
    local result, new = f(value)
    return exitSucceed({ result, new })
  end)
end

--- Sets the value and publishes it, once the permit is free.
---@param ref leffect.SubscriptionRef
---@param value any
---@return leffect.Effect
function SubscriptionRef.set(ref, value)
  checkRef(ref, "SubscriptionRef.set")
  return lockedSync(ref, function()
    return nil, value
  end)
end

---@param ref leffect.SubscriptionRef
---@param value any
---@return leffect.Effect
function SubscriptionRef.getAndSet(ref, value)
  checkRef(ref, "SubscriptionRef.getAndSet")
  return lockedSync(ref, function(old)
    return old, value
  end)
end

---@param ref leffect.SubscriptionRef
---@param value any
---@return leffect.Effect
function SubscriptionRef.setAndGet(ref, value)
  checkRef(ref, "SubscriptionRef.setAndGet")
  return lockedSync(ref, function()
    return value, value
  end)
end

---@param ref leffect.SubscriptionRef
---@param f fun(value: any): any
---@return leffect.Effect
function SubscriptionRef.update(ref, f)
  checkRef(ref, "SubscriptionRef.update")
  checkFunction(f, "SubscriptionRef.update")
  return lockedSync(ref, function(old)
    return nil, f(old)
  end)
end

---@param ref leffect.SubscriptionRef
---@param f fun(value: any): any
---@return leffect.Effect
function SubscriptionRef.getAndUpdate(ref, f)
  checkRef(ref, "SubscriptionRef.getAndUpdate")
  checkFunction(f, "SubscriptionRef.getAndUpdate")
  return lockedSync(ref, function(old)
    return old, f(old)
  end)
end

---@param ref leffect.SubscriptionRef
---@param f fun(value: any): any
---@return leffect.Effect
function SubscriptionRef.updateAndGet(ref, f)
  checkRef(ref, "SubscriptionRef.updateAndGet")
  checkFunction(f, "SubscriptionRef.updateAndGet")
  return lockedSync(ref, function(old)
    local new = f(old)
    return new, new
  end)
end

local MODIFY_ARITY = "SubscriptionRef.modify: f must return the result and the new value"

---@return integer count
---@return any result
---@return any new
local function counted(...)
  return select("#", ...), ...
end

--- `f(value)` returns a result and a new value, as for `Ref.modify`.
---@param ref leffect.SubscriptionRef
---@param f fun(value: any): (any, any)
---@return leffect.Effect
function SubscriptionRef.modify(ref, f)
  checkRef(ref, "SubscriptionRef.modify")
  checkFunction(f, "SubscriptionRef.modify")
  return lockedSync(ref, function(old)
    local count, result, new = counted(f(old))
    if count < 2 then
      error(MODIFY_ARITY, 0)
    end
    return result, new
  end)
end

---@param name string
---@param f any
---@param value any
---@return leffect.Effect
local function effectOf(name, f, value)
  local effect = f(value)
  if not core.isEffect(effect) then
    error(name .. ": f must return an effect, got " .. describe(effect), 0)
  end
  return effect
end

--- `f(value)` returns an effect. Runs it while holding the permit, and sets
--- and publishes the value it succeeds with.
---@param ref leffect.SubscriptionRef
---@param f fun(value: any): leffect.Effect
---@return leffect.Effect
function SubscriptionRef.updateEffect(ref, f)
  checkRef(ref, "SubscriptionRef.updateEffect")
  checkFunction(f, "SubscriptionRef.updateEffect")
  return locked(ref, function(old)
    return core.map(effectOf("SubscriptionRef.updateEffect", f, old), function(new)
      return { nil, new }
    end)
  end)
end

--- As `updateEffect`, and succeeds with the old value.
---@param ref leffect.SubscriptionRef
---@param f fun(value: any): leffect.Effect
---@return leffect.Effect
function SubscriptionRef.getAndUpdateEffect(ref, f)
  checkRef(ref, "SubscriptionRef.getAndUpdateEffect")
  checkFunction(f, "SubscriptionRef.getAndUpdateEffect")
  return locked(ref, function(old)
    return core.map(effectOf("SubscriptionRef.getAndUpdateEffect", f, old), function(new)
      return { old, new }
    end)
  end)
end

--- As `updateEffect`, and succeeds with the new value.
---@param ref leffect.SubscriptionRef
---@param f fun(value: any): leffect.Effect
---@return leffect.Effect
function SubscriptionRef.updateAndGetEffect(ref, f)
  checkRef(ref, "SubscriptionRef.updateAndGetEffect")
  checkFunction(f, "SubscriptionRef.updateAndGetEffect")
  return locked(ref, function(old)
    return core.map(effectOf("SubscriptionRef.updateAndGetEffect", f, old), function(new)
      return { new, new }
    end)
  end)
end

--- `f(value)` returns an effect that succeeds with a pair `{ result,
--- newValue }`. Sets and publishes `newValue`, and succeeds with `result`. A
--- success that isn't a table is a defect.
---@param ref leffect.SubscriptionRef
---@param f fun(value: any): leffect.Effect
---@return leffect.Effect
function SubscriptionRef.modifyEffect(ref, f)
  checkRef(ref, "SubscriptionRef.modifyEffect")
  checkFunction(f, "SubscriptionRef.modifyEffect")
  return locked(ref, function(old)
    return core.map(effectOf("SubscriptionRef.modifyEffect", f, old), function(pair)
      if type(pair) ~= "table" then
        error(
          "SubscriptionRef.modifyEffect: the effect must succeed with a pair { result, newValue }, got "
            .. describe(pair),
          0
        )
      end
      return pair
    end)
  end)
end

-- Option forms (specifications/69-runtime-options.md §69.3) ---------------
-- A `some(b)` sets and publishes `b`; a `none` leaves the value, and
-- publishes nothing.

local function optionOf(name, f, value)
  local opt = f(value)
  if not isOption(opt) then
    error(name .. ": f must return an Option", 0)
  end
  return opt
end

-- The new value an Option gives: its value, or UNCHANGED.
local function newOf(opt)
  if opt._tag == "Some" then
    return opt.value
  end
  return UNCHANGED
end

-- The value after a step whose new value is `new`.
local function after(new, old)
  if rawequal(new, UNCHANGED) then
    return old
  end
  return new
end

---@param ref leffect.SubscriptionRef
---@param f fun(value: any): leffect.Option
---@return leffect.Effect
function SubscriptionRef.updateSome(ref, f)
  checkRef(ref, "SubscriptionRef.updateSome")
  checkFunction(f, "SubscriptionRef.updateSome")
  return lockedSync(ref, function(old)
    return nil, newOf(optionOf("SubscriptionRef.updateSome", f, old))
  end)
end

---@param ref leffect.SubscriptionRef
---@param f fun(value: any): leffect.Option
---@return leffect.Effect
function SubscriptionRef.getAndUpdateSome(ref, f)
  checkRef(ref, "SubscriptionRef.getAndUpdateSome")
  checkFunction(f, "SubscriptionRef.getAndUpdateSome")
  return lockedSync(ref, function(old)
    return old, newOf(optionOf("SubscriptionRef.getAndUpdateSome", f, old))
  end)
end

--- Succeeds with the value after the update: the new value, or the old one
--- after a `none`.
---@param ref leffect.SubscriptionRef
---@param f fun(value: any): leffect.Option
---@return leffect.Effect
function SubscriptionRef.updateSomeAndGet(ref, f)
  checkRef(ref, "SubscriptionRef.updateSomeAndGet")
  checkFunction(f, "SubscriptionRef.updateSomeAndGet")
  return lockedSync(ref, function(old)
    local new = newOf(optionOf("SubscriptionRef.updateSomeAndGet", f, old))
    return after(new, old), new
  end)
end

local MODIFY_SOME_ARITY = "SubscriptionRef.modifySome: f must return the result and an Option"

--- `f(value)` returns a result and an Option, as for `Ref.modifySome`.
---@param ref leffect.SubscriptionRef
---@param f fun(value: any): (any, leffect.Option)
---@return leffect.Effect
function SubscriptionRef.modifySome(ref, f)
  checkRef(ref, "SubscriptionRef.modifySome")
  checkFunction(f, "SubscriptionRef.modifySome")
  return lockedSync(ref, function(old)
    local count, result, opt = counted(f(old))
    if count < 2 or not isOption(opt) then
      error(MODIFY_SOME_ARITY, 0)
    end
    return result, newOf(opt)
  end)
end

-- The effect `f(old)` returns, checked to succeed with an Option.
local function optionEffect(name, f, old, pick)
  return core.map(effectOf(name, f, old), function(opt)
    if not isOption(opt) then
      error(name .. ": the effect must succeed with an Option, got " .. describe(opt), 0)
    end
    return pick(newOf(opt))
  end)
end

--- `f(value)` returns an effect of an Option, run while holding the permit.
---@param ref leffect.SubscriptionRef
---@param f fun(value: any): leffect.Effect
---@return leffect.Effect
function SubscriptionRef.updateSomeEffect(ref, f)
  checkRef(ref, "SubscriptionRef.updateSomeEffect")
  checkFunction(f, "SubscriptionRef.updateSomeEffect")
  return locked(ref, function(old)
    return optionEffect("SubscriptionRef.updateSomeEffect", f, old, function(new)
      return { nil, new }
    end)
  end)
end

--- As `updateSomeEffect`, and succeeds with the old value.
---@param ref leffect.SubscriptionRef
---@param f fun(value: any): leffect.Effect
---@return leffect.Effect
function SubscriptionRef.getAndUpdateSomeEffect(ref, f)
  checkRef(ref, "SubscriptionRef.getAndUpdateSomeEffect")
  checkFunction(f, "SubscriptionRef.getAndUpdateSomeEffect")
  return locked(ref, function(old)
    return optionEffect("SubscriptionRef.getAndUpdateSomeEffect", f, old, function(new)
      return { old, new }
    end)
  end)
end

--- As `updateSomeEffect`, and succeeds with the value after it.
---@param ref leffect.SubscriptionRef
---@param f fun(value: any): leffect.Effect
---@return leffect.Effect
function SubscriptionRef.updateSomeAndGetEffect(ref, f)
  checkRef(ref, "SubscriptionRef.updateSomeAndGetEffect")
  checkFunction(f, "SubscriptionRef.updateSomeAndGetEffect")
  return locked(ref, function(old)
    return optionEffect("SubscriptionRef.updateSomeAndGetEffect", f, old, function(new)
      return { after(new, old), new }
    end)
  end)
end

--- `f(value)` returns an effect of a pair `{ result, option }`. Succeeds with
--- `result`; a `some(b)` sets and publishes `b`.
---@param ref leffect.SubscriptionRef
---@param f fun(value: any): leffect.Effect
---@return leffect.Effect
function SubscriptionRef.modifySomeEffect(ref, f)
  checkRef(ref, "SubscriptionRef.modifySomeEffect")
  checkFunction(f, "SubscriptionRef.modifySomeEffect")
  return locked(ref, function(old)
    return core.map(effectOf("SubscriptionRef.modifySomeEffect", f, old), function(pair)
      if type(pair) ~= "table" or not isOption(pair[2]) then
        error(
          "SubscriptionRef.modifySomeEffect: the effect must succeed with a pair { result, option }, got "
            .. describe(pair),
          0
        )
      end
      return { pair[1], newOf(pair[2]) }
    end)
  end)
end

for _, name in ipairs({
  "changes",
  "get",
  "getUnsafe",
  "set",
  "getAndSet",
  "setAndGet",
  "update",
  "getAndUpdate",
  "updateAndGet",
  "modify",
  "updateEffect",
  "getAndUpdateEffect",
  "updateAndGetEffect",
  "modifyEffect",
  "updateSome",
  "getAndUpdateSome",
  "updateSomeAndGet",
  "modifySome",
  "updateSomeEffect",
  "getAndUpdateSomeEffect",
  "updateSomeAndGetEffect",
  "modifySomeEffect",
}) do
  methods[name] = SubscriptionRef[name]
end

return SubscriptionRef
