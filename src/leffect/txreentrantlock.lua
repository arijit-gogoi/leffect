--- TxReentrantLock: a read-write lock that a fiber can take again while it
--- holds it, in transactions (specifications/120-more-tx.md §120.3, 4.1.5's
--- `TxReentrantLock` module).
---
--- ```lua
--- local lock = Effect.runSync(TxReentrantLock.make())
--- local read = TxReentrantLock.withReadLock(lock, Effect.sync(function() return cache.value end))
--- local write = TxReentrantLock.withWriteLock(lock, refresh)
--- ```
---
--- Its state is in a TxRef, a private field, as v4 marks it internal
--- (§112.6). The state holds a HashMap from each reading fiber's id to its
--- count of read locks, and the writer, `Option.some({ id, count })` or
--- `Option.none()`, as v4's does (decision 193). Each change makes a new
--- state. Waiting is a retry: a fiber waits until a commit changes the state.

local Effect = require("leffect.effect")
local HashMap = require("leffect.hashmap")
local Option = require("leffect.option")
local TxRef = require("leffect.txref")
local core = require("leffect.core")
local runtime = require("leffect.runtime")

local error, getmetatable, setmetatable = error, getmetatable, setmetatable

local describe = runtime.describe
local exitSucceed = core.exitSucceed
local flatMap, map, withFiber = core.flatMap, core.map, core.withFiber
local tx = Effect.tx

---The state of a TxReentrantLock. Each change makes a new one.
---@class leffect.TxReentrantLock.State
---@field readers leffect.HashMap Each reading fiber's id, to its count of read locks.
---@field writer leffect.Option `some({ id, count })` for the writing fiber, or none.

---A read-write lock that a fiber can take again while it holds it.
---@class leffect.TxReentrantLock
---@field _stateRef leffect.TxRef Private: the state, a leffect.TxReentrantLock.State.

local methods = {}

local TxReentrantLockMT = { __index = methods, __name = "leffect.TxReentrantLock" }

local TxReentrantLock = {}

--- The state of a free lock, which every new lock shares, as in v4.
---@type leffect.TxReentrantLock.State
local EMPTY = { readers = HashMap.empty(), writer = Option.none() }

---@param value any
---@param name string
local function check(value, name)
  if getmetatable(value) ~= TxReentrantLockMT then
    error(name .. ": expected a TxReentrantLock, got " .. describe(value), 3)
  end
end

---@param value any
---@param name string
local function checkEffect(value, name)
  if not core.isEffect(value) then
    error(name .. ": expected an effect, got " .. describe(value), 3)
  end
end

local function zero()
  return 0
end

--- The count of read locks that the fiber `id` holds, 0 if none.
---@param state leffect.TxReentrantLock.State
---@param id integer
---@return integer
local function readsOf(state, id)
  return Option.getOrElse(HashMap.get(state.readers, id), zero)
end

--- Whether a fiber other than `id` holds the write lock.
---@param state leffect.TxReentrantLock.State
---@param id integer
---@return boolean
local function otherWriter(state, id)
  local writer = state.writer
  return writer._tag == "Some" and writer.value[1] ~= id
end

--- Writes `state`, and succeeds with `count`.
---@param l leffect.TxReentrantLock
---@param state leffect.TxReentrantLock.State
---@param count integer
---@return leffect.Effect
local function write(l, state, count)
  return map(TxRef.set(l._stateRef, state), function()
    return count
  end)
end

-- Making -------------------------------------------------------------------------

--- A new lock, free (TxReentrantLock.ts 115).
---@return leffect.Effect
function TxReentrantLock.make()
  return tx(map(TxRef.make(EMPTY), function(stateRef)
    return setmetatable({ _stateRef = stateRef }, TxReentrantLockMT)
  end))
end

--- Whether `value` is a TxReentrantLock (TxReentrantLock.ts 875).
---@param value any
---@return boolean
function TxReentrantLock.isTxReentrantLock(value)
  return getmetatable(value) == TxReentrantLockMT
end

-- Acquiring and releasing ------------------------------------------------------

---@param l leffect.TxReentrantLock
---@return leffect.Effect
local function acquireRead(l)
  return withFiber(function(fiber)
    local id = fiber.id
    return tx(flatMap(TxRef.get(l._stateRef), function(state)
      if otherWriter(state, id) then
        return Effect.txRetry
      end
      local count = readsOf(state, id) + 1
      return write(
        l,
        { readers = HashMap.set(state.readers, id, count), writer = state.writer },
        count
      )
    end))
  end)
end

---@param l leffect.TxReentrantLock
---@return leffect.Effect
local function acquireWrite(l)
  return withFiber(function(fiber)
    local id = fiber.id
    return tx(flatMap(TxRef.get(l._stateRef), function(state)
      if otherWriter(state, id) then
        return Effect.txRetry
      end
      local otherReader = HashMap.some(state.readers, function(count, reader)
        return reader ~= id and count > 0
      end)
      if otherReader then
        return Effect.txRetry
      end
      local writer, count = state.writer, 1
      if writer._tag == "Some" then
        count = writer.value[2] + 1
      end
      return write(l, { readers = state.readers, writer = Option.some({ id, count }) }, count)
    end))
  end)
end

--- Removes one of the read locks of the fiber `id`, and succeeds with the
--- count left. 0 if it held none, which writes nothing.
---@param l leffect.TxReentrantLock
---@param id integer
---@return leffect.Effect
local function releaseReadFor(l, id)
  return tx(flatMap(TxRef.get(l._stateRef), function(state)
    local current = readsOf(state, id)
    if current <= 0 then
      return exitSucceed(0)
    end
    local count = current - 1
    local readers
    if count == 0 then
      readers = HashMap.remove(state.readers, id)
    else
      readers = HashMap.set(state.readers, id, count)
    end
    return write(l, { readers = readers, writer = state.writer }, count)
  end))
end

--- Removes one of the write locks of the fiber `id`, and succeeds with the
--- count left. 0 if it held none, which writes nothing.
---@param l leffect.TxReentrantLock
---@param id integer
---@return leffect.Effect
local function releaseWriteFor(l, id)
  return tx(flatMap(TxRef.get(l._stateRef), function(state)
    local writer = state.writer
    if writer._tag == "None" or writer.value[1] ~= id then
      return exitSucceed(0)
    end
    local count = writer.value[2] - 1
    local next = Option.none()
    if count > 0 then
      next = Option.some({ id, count })
    end
    return write(l, { readers = state.readers, writer = next }, count)
  end))
end

---@param l leffect.TxReentrantLock
---@return leffect.Effect
local function releaseRead(l)
  return withFiber(function(fiber)
    return releaseReadFor(l, fiber.id)
  end)
end

---@param l leffect.TxReentrantLock
---@return leffect.Effect
local function releaseWrite(l)
  return withFiber(function(fiber)
    return releaseWriteFor(l, fiber.id)
  end)
end

--- Adds a read lock for the fiber, and succeeds with its count of read
--- locks. Retries while another fiber holds the write lock
--- (TxReentrantLock.ts 152).
---@param l leffect.TxReentrantLock
---@return leffect.Effect
function TxReentrantLock.acquireRead(l)
  check(l, "TxReentrantLock.acquireRead")
  return acquireRead(l)
end

--- Adds a write lock for the fiber, and succeeds with its count of write
--- locks. Retries while another fiber holds the write lock or a read lock.
--- A fiber that holds only read locks can take it (TxReentrantLock.ts 209).
---@param l leffect.TxReentrantLock
---@return leffect.Effect
function TxReentrantLock.acquireWrite(l)
  check(l, "TxReentrantLock.acquireWrite")
  return acquireWrite(l)
end

--- Removes one of the fiber's read locks, and succeeds with the count left;
--- 0 if it held none (TxReentrantLock.ts 306).
---@param l leffect.TxReentrantLock
---@return leffect.Effect
function TxReentrantLock.releaseRead(l)
  check(l, "TxReentrantLock.releaseRead")
  return releaseRead(l)
end

--- Removes one of the fiber's write locks, and succeeds with the count
--- left; 0 if it held none (TxReentrantLock.ts 367).
---@param l leffect.TxReentrantLock
---@return leffect.Effect
function TxReentrantLock.releaseWrite(l)
  check(l, "TxReentrantLock.releaseWrite")
  return releaseWrite(l)
end

-- Scoped and around an effect --------------------------------------------------

--- Acquires a read lock, interruptibly, and releases it when the scope
--- closes, for the fiber that acquired it. Needs a Scope
--- (TxReentrantLock.ts 400).
---@param l leffect.TxReentrantLock
---@return leffect.Effect
function TxReentrantLock.readLock(l)
  check(l, "TxReentrantLock.readLock")
  return withFiber(function(fiber)
    local id = fiber.id
    return Effect.acquireRelease(acquireRead(l), function()
      return releaseReadFor(l, id)
    end, { interruptible = true })
  end)
end

--- Acquires a write lock, interruptibly, and releases it when the scope
--- closes, for the fiber that acquired it. Needs a Scope
--- (TxReentrantLock.ts 439).
---@param l leffect.TxReentrantLock
---@return leffect.Effect
function TxReentrantLock.writeLock(l)
  check(l, "TxReentrantLock.writeLock")
  return withFiber(function(fiber)
    local id = fiber.id
    return Effect.acquireRelease(acquireWrite(l), function()
      return releaseWriteFor(l, id)
    end, { interruptible = true })
  end)
end

--- Acquires, interruptibly, then runs `effect`, and releases however it
--- ends (v4's `withAcquired`).
---@param acquire leffect.Effect
---@param effect leffect.Effect
---@param release leffect.Effect
---@return leffect.Effect
local function withAcquired(acquire, effect, release)
  return runtime.uninterruptibleMask(function(restore)
    return flatMap(restore(acquire), function()
      return Effect.ensuring(restore(effect), release)
    end)
  end)
end

--- Runs `effect` with a read lock, and releases it however `effect` ends
--- (TxReentrantLock.ts 486).
---@param l leffect.TxReentrantLock
---@param effect leffect.Effect
---@return leffect.Effect
function TxReentrantLock.withReadLock(l, effect)
  check(l, "TxReentrantLock.withReadLock")
  checkEffect(effect, "TxReentrantLock.withReadLock")
  return withAcquired(acquireRead(l), effect, releaseRead(l))
end

--- Runs `effect` with a write lock, and releases it however `effect` ends
--- (TxReentrantLock.ts 567).
---@param l leffect.TxReentrantLock
---@param effect leffect.Effect
---@return leffect.Effect
function TxReentrantLock.withWriteLock(l, effect)
  check(l, "TxReentrantLock.withWriteLock")
  checkEffect(effect, "TxReentrantLock.withWriteLock")
  return withAcquired(acquireWrite(l), effect, releaseWrite(l))
end

--- `withWriteLock` (TxReentrantLock.ts 652).
---@param l leffect.TxReentrantLock
---@param effect leffect.Effect
---@return leffect.Effect
function TxReentrantLock.withLock(l, effect)
  check(l, "TxReentrantLock.withLock")
  checkEffect(effect, "TxReentrantLock.withLock")
  return withAcquired(acquireWrite(l), effect, releaseWrite(l))
end

-- Reading ------------------------------------------------------------------------

---@param total integer
---@param count integer
---@return integer
local function add(total, count)
  return total + count
end

--- The read locks of every fiber, added up (TxReentrantLock.ts 740).
---@param l leffect.TxReentrantLock
---@return leffect.Effect
function TxReentrantLock.readLocks(l)
  check(l, "TxReentrantLock.readLocks")
  return map(TxRef.get(l._stateRef), function(state)
    return HashMap.reduce(state.readers, 0, add)
  end)
end

--- The writer's count of write locks, or 0 (TxReentrantLock.ts 770).
---@param l leffect.TxReentrantLock
---@return leffect.Effect
function TxReentrantLock.writeLocks(l)
  check(l, "TxReentrantLock.writeLocks")
  return map(TxRef.get(l._stateRef), function(state)
    local writer = state.writer
    if writer._tag == "Some" then
      return writer.value[2]
    end
    return 0
  end)
end

--- Whether any lock is held (TxReentrantLock.ts 796).
---@param l leffect.TxReentrantLock
---@return leffect.Effect
function TxReentrantLock.locked(l)
  check(l, "TxReentrantLock.locked")
  return map(TxRef.get(l._stateRef), function(state)
    return HashMap.size(state.readers) > 0 or state.writer._tag == "Some"
  end)
end

--- Whether any read lock is held (TxReentrantLock.ts 822).
---@param l leffect.TxReentrantLock
---@return leffect.Effect
function TxReentrantLock.readLocked(l)
  check(l, "TxReentrantLock.readLocked")
  return map(TxRef.get(l._stateRef), function(state)
    return HashMap.size(state.readers) > 0
  end)
end

--- Whether the write lock is held (TxReentrantLock.ts 848).
---@param l leffect.TxReentrantLock
---@return leffect.Effect
function TxReentrantLock.writeLocked(l)
  check(l, "TxReentrantLock.writeLocked")
  return map(TxRef.get(l._stateRef), function(state)
    return state.writer._tag == "Some"
  end)
end

for _, name in ipairs({
  "acquireRead",
  "acquireWrite",
  "releaseRead",
  "releaseWrite",
  "readLock",
  "writeLock",
  "withReadLock",
  "withWriteLock",
  "withLock",
  "readLocks",
  "writeLocks",
  "locked",
  "readLocked",
  "writeLocked",
}) do
  methods[name] = TxReentrantLock[name]
end

return TxReentrantLock
