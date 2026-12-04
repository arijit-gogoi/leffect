--- TxSemaphore: permits taken and given back in transactions
--- (specifications/114-txref.md §115.2, 4.1.5's `TxSemaphore` module).
---
--- ```lua
--- local s = Effect.runSync(TxSemaphore.make(2))
--- local guarded = TxSemaphore.withPermit(s, work) -- waits for a permit
--- ```
---
--- A TxSemaphore holds its permits in a TxRef, the public field
--- `permitsRef`, and keeps its capacity, the number of permits it was made
--- with, which `capacity` gives. A waiting acquire retries until permits come
--- back. The range checks are v4's, so they are defects with v4's messages:
--- "Permits must be non-negative" and "Number of permits must be positive".
--- Other numbers aren't checked, as in v4: `make(1.5)` makes 1.5 permits.

local Effect = require("leffect.effect")
local TxRef = require("leffect.txref")
local core = require("leffect.core")
local runtime = require("leffect.runtime")

local error, getmetatable, setmetatable, type = error, getmetatable, setmetatable, type

local describe = runtime.describe

---Permits taken and given back in transactions.
---@class leffect.TxSemaphore
---@field permitsRef leffect.TxRef The permits left.
---@field _capacity number Private: the permits it was made with.
---@field available fun(self: leffect.TxSemaphore): leffect.Effect
---@field capacity fun(self: leffect.TxSemaphore): leffect.Effect
---@field acquire fun(self: leffect.TxSemaphore): leffect.Effect
---@field acquireN fun(self: leffect.TxSemaphore, n: number): leffect.Effect
---@field tryAcquire fun(self: leffect.TxSemaphore): leffect.Effect
---@field tryAcquireN fun(self: leffect.TxSemaphore, n: number): leffect.Effect
---@field release fun(self: leffect.TxSemaphore): leffect.Effect
---@field releaseN fun(self: leffect.TxSemaphore, n: number): leffect.Effect
---@field withPermit fun(self: leffect.TxSemaphore, effect: leffect.Effect): leffect.Effect
---@field withPermits fun(self: leffect.TxSemaphore, n: number, effect: leffect.Effect): leffect.Effect
---@field withPermitScoped fun(self: leffect.TxSemaphore): leffect.Effect

local methods = {}

local TxSemaphoreMT = { __index = methods, __name = "leffect.TxSemaphore" }

local TxSemaphore = {}

local NON_NEGATIVE = "Permits must be non-negative"
local POSITIVE = "Number of permits must be positive"

---@param value any
---@param name string
local function checkTxSemaphore(value, name)
  if getmetatable(value) ~= TxSemaphoreMT then
    error(name .. ": expected a TxSemaphore, got " .. describe(value), 3)
  end
end

---@param value any
---@param name string
local function checkNumber(value, name)
  if type(value) ~= "number" then
    error(name .. ": expected a number, got " .. describe(value), 3)
  end
end

---@param value any
---@param name string
local function checkEffect(value, name)
  if not core.isEffect(value) then
    error(name .. ": expected an effect, got " .. describe(value), 3)
  end
end

--- A new TxSemaphore with `permits` permits. A negative number dies.
---@param permits number
---@return leffect.Effect
function TxSemaphore.make(permits)
  checkNumber(permits, "TxSemaphore.make")
  return Effect.tx(core.suspend(function()
    if permits < 0 then
      return Effect.die(NON_NEGATIVE)
    end
    return core.map(TxRef.make(permits), function(ref)
      -- `_capacity` is private: a field named `capacity` would hide the
      -- function (decision 201).
      return setmetatable({ permitsRef = ref, _capacity = permits }, TxSemaphoreMT)
    end)
  end))
end

--- Whether `value` is a TxSemaphore.
---@param value any
---@return boolean
function TxSemaphore.isTxSemaphore(value)
  return getmetatable(value) == TxSemaphoreMT
end

--- Succeeds with the permits left.
---@param s leffect.TxSemaphore
---@return leffect.Effect
function TxSemaphore.available(s)
  checkTxSemaphore(s, "TxSemaphore.available")
  return TxRef.get(s.permitsRef)
end

--- Succeeds with the capacity: the permits the semaphore was made with.
---@param s leffect.TxSemaphore
---@return leffect.Effect
function TxSemaphore.capacity(s)
  checkTxSemaphore(s, "TxSemaphore.capacity")
  return core.exitSucceed(s._capacity)
end

---@param s leffect.TxSemaphore
---@param n number
---@return leffect.Effect
local function acquireN(s, n)
  if n <= 0 then
    return Effect.die(POSITIVE)
  end
  local ref = s.permitsRef
  return Effect.tx(core.flatMap(TxRef.get(ref), function(permits)
    if permits < n then
      return Effect.txRetry
    end
    return TxRef.set(ref, permits - n)
  end))
end

---@param s leffect.TxSemaphore
---@param n number
---@return leffect.Effect
local function releaseN(s, n)
  if n <= 0 then
    return Effect.die(POSITIVE)
  end
  local capacity = s._capacity
  return TxRef.update(s.permitsRef, function(permits)
    local new = permits + n
    if new > capacity then
      return capacity
    end
    return new
  end)
end

--- Takes one permit. Retries while none is left.
---@param s leffect.TxSemaphore
---@return leffect.Effect
function TxSemaphore.acquire(s)
  checkTxSemaphore(s, "TxSemaphore.acquire")
  local ref = s.permitsRef
  return Effect.tx(core.flatMap(TxRef.get(ref), function(permits)
    if permits <= 0 then
      return Effect.txRetry
    end
    return TxRef.set(ref, permits - 1)
  end))
end

--- Takes `n` permits at once. Retries while fewer are left.
---@param s leffect.TxSemaphore
---@param n number
---@return leffect.Effect
function TxSemaphore.acquireN(s, n)
  checkTxSemaphore(s, "TxSemaphore.acquireN")
  checkNumber(n, "TxSemaphore.acquireN")
  return acquireN(s, n)
end

--- Takes one permit if there is one, and succeeds with true. Otherwise
--- takes nothing, and succeeds with false.
---@param s leffect.TxSemaphore
---@return leffect.Effect
function TxSemaphore.tryAcquire(s)
  checkTxSemaphore(s, "TxSemaphore.tryAcquire")
  return TxRef.modify(s.permitsRef, function(permits)
    if permits > 0 then
      return true, permits - 1
    end
    return false, permits
  end)
end

--- Takes `n` permits if they are there, and succeeds with true. Otherwise
--- takes nothing, and succeeds with false.
---@param s leffect.TxSemaphore
---@param n number
---@return leffect.Effect
function TxSemaphore.tryAcquireN(s, n)
  checkTxSemaphore(s, "TxSemaphore.tryAcquireN")
  checkNumber(n, "TxSemaphore.tryAcquireN")
  if n <= 0 then
    return Effect.die(POSITIVE)
  end
  return TxRef.modify(s.permitsRef, function(permits)
    if permits >= n then
      return true, permits - n
    end
    return false, permits
  end)
end

--- Gives one permit back. A permit past the capacity is lost.
---@param s leffect.TxSemaphore
---@return leffect.Effect
function TxSemaphore.release(s)
  checkTxSemaphore(s, "TxSemaphore.release")
  local capacity = s._capacity
  return TxRef.update(s.permitsRef, function(permits)
    if permits >= capacity then
      return permits
    end
    return permits + 1
  end)
end

--- Gives `n` permits back, up to the capacity.
---@param s leffect.TxSemaphore
---@param n number
---@return leffect.Effect
function TxSemaphore.releaseN(s, n)
  checkTxSemaphore(s, "TxSemaphore.releaseN")
  checkNumber(n, "TxSemaphore.releaseN")
  return releaseN(s, n)
end

--- Acquires, interruptibly, then runs `effect`, and releases however it ends
--- (v4's `withAcquired`).
---@param acquire leffect.Effect
---@param effect leffect.Effect
---@param release leffect.Effect
---@return leffect.Effect
local function withAcquired(acquire, effect, release)
  return runtime.uninterruptibleMask(function(restore)
    return core.flatMap(restore(acquire), function()
      return Effect.ensuring(restore(effect), release)
    end)
  end)
end

--- Runs `effect` with one permit, and gives it back however `effect` ends.
---@param s leffect.TxSemaphore
---@param effect leffect.Effect
---@return leffect.Effect
function TxSemaphore.withPermit(s, effect)
  checkTxSemaphore(s, "TxSemaphore.withPermit")
  checkEffect(effect, "TxSemaphore.withPermit")
  return withAcquired(TxSemaphore.acquire(s), effect, TxSemaphore.release(s))
end

--- Runs `effect` with `n` permits, and gives them back however `effect`
--- ends.
---@param s leffect.TxSemaphore
---@param n number
---@param effect leffect.Effect
---@return leffect.Effect
function TxSemaphore.withPermits(s, n, effect)
  checkTxSemaphore(s, "TxSemaphore.withPermits")
  checkNumber(n, "TxSemaphore.withPermits")
  checkEffect(effect, "TxSemaphore.withPermits")
  return withAcquired(acquireN(s, n), effect, releaseN(s, n))
end

--- Acquires one permit, interruptibly, and gives it back when the scope
--- closes. Needs a Scope.
---@param s leffect.TxSemaphore
---@return leffect.Effect
function TxSemaphore.withPermitScoped(s)
  checkTxSemaphore(s, "TxSemaphore.withPermitScoped")
  return Effect.acquireRelease(TxSemaphore.acquire(s), function()
    return TxSemaphore.release(s)
  end, { interruptible = true })
end

methods.available = TxSemaphore.available
methods.capacity = TxSemaphore.capacity
methods.acquire = TxSemaphore.acquire
methods.acquireN = TxSemaphore.acquireN
methods.tryAcquire = TxSemaphore.tryAcquire
methods.tryAcquireN = TxSemaphore.tryAcquireN
methods.release = TxSemaphore.release
methods.releaseN = TxSemaphore.releaseN
methods.withPermit = TxSemaphore.withPermit
methods.withPermits = TxSemaphore.withPermits
methods.withPermitScoped = TxSemaphore.withPermitScoped

return TxSemaphore
