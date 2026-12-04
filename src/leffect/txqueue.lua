--- TxQueue: queues whose offers and takes are transactions
--- (specifications/116-txqueue.md §117, 4.1.5's `TxQueue` module).
---
--- ```lua
--- local q = Effect.runSync(TxQueue.bounded(16))
--- local producer = TxQueue.offer(q, "job") -- retries while the queue is full
--- local consumer = TxQueue.take(q)         -- retries while it is empty
--- ```
---
--- A TxQueue holds its messages in a TxChunk and its state in a TxRef. Its
--- fields `strategy`, `capacity`, `items` (the TxChunk) and `stateRef` are
--- public, as in v4. The state is `{ _tag = "Open" }`, or `Closing` or
--- `Done` with a `cause`; each change makes a new state table. Waiting is a
--- retry: a take on an empty queue, or an offer on a full bounded one, waits
--- until a commit changes the queue. `size`, `isEmpty` and `isNonEmpty`
--- write the TxChunk, as v4's do, so they wake waiting takers (§116).
--- `TxQueue.finish` is v4's `end`, a Lua keyword.

local Cause = require("leffect.cause")
local Effect = require("leffect.effect")
local Option = require("leffect.option")
local Pull = require("leffect.pull")
local TxChunk = require("leffect.txchunk")
local TxRef = require("leffect.txref")
local core = require("leffect.core")
local runtime = require("leffect.runtime")

local error, floor, getmetatable, huge, min, setmetatable, type =
  error, math.floor, getmetatable, math.huge, math.min, setmetatable, type

local describe = runtime.describe
local exitSucceed, exitFailCause, exitVoid = core.exitSucceed, core.exitFailCause, core.exitVoid
local flatMap, map = core.flatMap, core.map
local tx = Effect.tx

---Queues whose offers and takes are transactions.
---@class leffect.TxQueue
---@field strategy "bounded"|"dropping"|"sliding"|"unbounded"
---@field capacity number math.huge when unbounded.
---@field items leffect.TxChunk The messages, oldest first.
---@field stateRef leffect.TxRef The state: Open, Closing or Done.

local methods = {}

local TxQueueMT = { __index = methods, __name = "leffect.TxQueue" }

local TxQueue = {}

---@param value any
---@param name string
local function checkTxQueue(value, name)
  if getmetatable(value) ~= TxQueueMT then
    error(name .. ": expected a TxQueue, got " .. describe(value), 3)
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
local function checkList(value, name)
  if type(value) ~= "table" then
    error(name .. ": expected a list, got " .. describe(value), 3)
  end
end

--- v4's `Count.normalize`: a fraction rounds down, and NaN or a count that
--- isn't positive means 0.
---@param n number
---@return number
local function normalize(n)
  if n ~= n or n <= 0 then
    return 0
  end
  return floor(n)
end

local EMPTY_RESULT = { n = 0 }

--- A new empty list, for a result.
---@return table
local function none()
  return { n = 0 }
end

---@param capacity any
---@param strategy string
---@param name string
---@return leffect.Effect
local function make(capacity, strategy, name)
  if
    type(capacity) ~= "number"
    or capacity < 0
    or (capacity ~= huge and floor(capacity) ~= capacity)
  then
    error(
      name
        .. ": the capacity must be a non-negative integer or math.huge, got "
        .. describe(capacity),
      3
    )
  end
  return tx(flatMap(TxChunk.empty(), function(items)
    return map(TxRef.make({ _tag = "Open" }), function(stateRef)
      return setmetatable({
        strategy = strategy,
        capacity = capacity,
        items = items,
        stateRef = stateRef,
      }, TxQueueMT)
    end)
  end))
end

--- A queue whose offers retry while it is full.
---@param capacity number
---@return leffect.Effect
function TxQueue.bounded(capacity)
  -- Not a tail call: a bad capacity raises at the caller of this function.
  local queue = make(capacity, "bounded", "TxQueue.bounded")
  return queue
end

--- A queue that is never full: its capacity is math.huge.
---@return leffect.Effect
function TxQueue.unbounded()
  return make(huge, "unbounded", "TxQueue.unbounded")
end

--- A queue that refuses offers while it is full.
---@param capacity number
---@return leffect.Effect
function TxQueue.dropping(capacity)
  -- Not a tail call: a bad capacity raises at the caller of this function.
  local queue = make(capacity, "dropping", "TxQueue.dropping")
  return queue
end

--- A queue that drops its oldest message to take an offer while it is full.
---@param capacity number
---@return leffect.Effect
function TxQueue.sliding(capacity)
  -- Not a tail call: a bad capacity raises at the caller of this function.
  local queue = make(capacity, "sliding", "TxQueue.sliding")
  return queue
end

--- Whether `value` is a TxQueue.
---@param value any
---@return boolean
function TxQueue.isTxQueue(value)
  return getmetatable(value) == TxQueueMT
end

---@param q leffect.TxQueue
---@param a any
---@return leffect.Effect
local function offer(q, a)
  return tx(flatMap(TxRef.get(q.stateRef), function(state)
    if state._tag ~= "Open" then
      return exitSucceed(false)
    end
    return flatMap(TxChunk.size(q.items), function(size)
      local strategy = q.strategy
      if strategy == "unbounded" or size < q.capacity then
        return map(TxChunk.append(q.items, a), function()
          return true
        end)
      elseif strategy == "dropping" then
        return exitSucceed(false)
      elseif strategy == "sliding" then
        return flatMap(TxChunk.drop(q.items, 1), function()
          return map(TxChunk.append(q.items, a), function()
            return true
          end)
        end)
      end
      return Effect.txRetry
    end)
  end))
end

--- true if `a` went in; false if the queue isn't Open, or is a full
--- dropping queue. On a full bounded queue, it retries.
---@param q leffect.TxQueue
---@param a any
---@return leffect.Effect
function TxQueue.offer(q, a)
  checkTxQueue(q, "TxQueue.offer")
  return offer(q, a)
end

--- Offers each element in order, in one transaction, and succeeds with the
--- list of the refused ones. On a bounded queue, the whole call retries
--- until every element fits.
---@param q leffect.TxQueue
---@param list table
---@return leffect.Effect
function TxQueue.offerAll(q, list)
  checkTxQueue(q, "TxQueue.offerAll")
  checkList(list, "TxQueue.offerAll")
  local n = list.n or #list
  local values = {}
  for i = 1, n do
    values[i] = list[i]
  end
  return tx(core.suspend(function()
    local rejected, k = {}, 0
    local i = 0
    local function step()
      i = i + 1
      if i > n then
        rejected.n = k
        return exitSucceed(rejected)
      end
      local a = values[i]
      return flatMap(offer(q, a), function(accepted)
        if not accepted then
          k = k + 1
          rejected[k] = a
        end
        return step()
      end)
    end
    return step()
  end))
end

--- Makes a Closing queue Done, after a take that may have emptied it.
---@param q leffect.TxQueue
---@param state table
---@param value any The take's result.
---@return leffect.Effect
local function closeIfEmpty(q, state, value)
  if state._tag ~= "Closing" then
    return exitSucceed(value)
  end
  return flatMap(TxChunk.isEmpty(q.items), function(empty)
    if not empty then
      return exitSucceed(value)
    end
    return map(TxRef.set(q.stateRef, { _tag = "Done", cause = state.cause }), function()
      return value
    end)
  end)
end

--- Takes the oldest message. Retries while the queue is empty; fails with
--- the cause once it is Done.
---@param q leffect.TxQueue
---@return leffect.Effect
function TxQueue.take(q)
  checkTxQueue(q, "TxQueue.take")
  return tx(flatMap(TxRef.get(q.stateRef), function(state)
    if state._tag == "Done" then
      return exitFailCause(state.cause)
    end
    return flatMap(TxChunk.isEmpty(q.items), function(empty)
      if empty then
        return Effect.txRetry
      end
      return flatMap(TxRef.get(q.items.ref), function(list)
        local head = list[1]
        return flatMap(TxChunk.drop(q.items, 1), function()
          return closeIfEmpty(q, state, head)
        end)
      end)
    end)
  end))
end

--- some of the oldest message, taken; none if the queue is empty or Done.
--- Never waits.
---@param q leffect.TxQueue
---@return leffect.Effect
function TxQueue.poll(q)
  checkTxQueue(q, "TxQueue.poll")
  return tx(flatMap(TxRef.get(q.stateRef), function(state)
    if state._tag == "Done" then
      return exitSucceed(Option.none())
    end
    return flatMap(TxRef.get(q.items.ref), function(list)
      if list.n == 0 then
        return exitSucceed(Option.none())
      end
      local head = list[1]
      return flatMap(TxChunk.drop(q.items, 1), function()
        return closeIfEmpty(q, state, Option.some(head))
      end)
    end)
  end))
end

--- Takes every message, at least one. Retries while the queue is empty.
---@param q leffect.TxQueue
---@return leffect.Effect
function TxQueue.takeAll(q)
  checkTxQueue(q, "TxQueue.takeAll")
  return tx(flatMap(TxRef.get(q.stateRef), function(state)
    if state._tag == "Done" then
      return exitFailCause(state.cause)
    end
    return flatMap(TxChunk.isEmpty(q.items), function(empty)
      if empty then
        return Effect.txRetry
      end
      return flatMap(TxChunk.get(q.items), function(list)
        return flatMap(TxChunk.set(q.items, EMPTY_RESULT), function()
          if state._tag == "Closing" then
            return map(TxRef.set(q.stateRef, { _tag = "Done", cause = state.cause }), function()
              return list
            end)
          end
          return exitSucceed(list)
        end)
      end)
    end)
  end))
end

--- On a Closing queue without enough messages: takes what is left, and makes
--- the queue Done.
---@param q leffect.TxQueue
---@param state table
---@return leffect.Effect
local function drainClosing(q, state)
  local function finish(list)
    return map(TxRef.set(q.stateRef, { _tag = "Done", cause = state.cause }), function()
      return list
    end)
  end
  return flatMap(TxChunk.isEmpty(q.items), function(empty)
    if empty then
      return finish(none())
    end
    return flatMap(TxChunk.get(q.items), function(list)
      return flatMap(TxChunk.set(q.items, EMPTY_RESULT), function()
        return finish(list)
      end)
    end)
  end)
end

--- Takes `k` messages, then makes a Closing queue Done if that emptied it.
---@param q leffect.TxQueue
---@param state table
---@param k number
---@return leffect.Effect
local function takeCount(q, state, k)
  return flatMap(TxRef.get(q.items.ref), function(list)
    local taken = { n = k }
    for i = 1, k do
      taken[i] = list[i]
    end
    return flatMap(TxChunk.drop(q.items, k), function()
      return closeIfEmpty(q, state, taken)
    end)
  end)
end

--- Retries until `n` messages are there, then takes them. If `n` is more
--- than the capacity, takes as many as the capacity. `n` rounds down, and
--- NaN or a count that isn't positive means 0.
---@param q leffect.TxQueue
---@param n number
---@return leffect.Effect
function TxQueue.takeN(q, n)
  checkTxQueue(q, "TxQueue.takeN")
  checkNumber(n, "TxQueue.takeN")
  local wanted = min(normalize(n), q.capacity)
  return tx(flatMap(TxRef.get(q.stateRef), function(state)
    if state._tag == "Done" then
      return exitFailCause(state.cause)
    end
    return flatMap(TxChunk.size(q.items), function(size)
      if size < wanted then
        if state._tag == "Closing" then
          return drainClosing(q, state)
        end
        return Effect.txRetry
      end
      return takeCount(q, state, wanted)
    end)
  end))
end

--- Retries until `minimum` messages are there, then takes up to `maximum`.
--- If either is 0 or less, or `minimum` is more than `maximum`, succeeds at
--- once with an empty list.
---@param q leffect.TxQueue
---@param minimum number
---@param maximum number
---@return leffect.Effect
function TxQueue.takeBetween(q, minimum, maximum)
  checkTxQueue(q, "TxQueue.takeBetween")
  checkNumber(minimum, "TxQueue.takeBetween")
  checkNumber(maximum, "TxQueue.takeBetween")
  local low, high = normalize(minimum), normalize(maximum)
  return tx(flatMap(TxRef.get(q.stateRef), function(state)
    if state._tag == "Done" then
      return exitFailCause(state.cause)
    elseif low <= 0 or high <= 0 or low > high then
      return exitSucceed(none())
    end
    return flatMap(TxChunk.size(q.items), function(size)
      if size < low then
        if state._tag == "Closing" then
          return drainClosing(q, state)
        end
        return Effect.txRetry
      end
      return takeCount(q, state, min(size, high))
    end)
  end))
end

--- The oldest message, left in the queue. Retries while the queue is empty.
---@param q leffect.TxQueue
---@return leffect.Effect
function TxQueue.peek(q)
  checkTxQueue(q, "TxQueue.peek")
  return tx(flatMap(TxRef.get(q.stateRef), function(state)
    if state._tag == "Done" then
      return exitFailCause(state.cause)
    end
    return flatMap(TxRef.get(q.items.ref), function(list)
      if list.n == 0 then
        return Effect.txRetry
      end
      return exitSucceed(list[1])
    end)
  end))
end

--- Succeeds with the number of messages. Writes the TxChunk, as v4 does.
---@param q leffect.TxQueue
---@return leffect.Effect
function TxQueue.size(q)
  checkTxQueue(q, "TxQueue.size")
  return TxChunk.size(q.items)
end

--- Succeeds with whether the queue is empty. Writes the TxChunk.
---@param q leffect.TxQueue
---@return leffect.Effect
function TxQueue.isEmpty(q)
  checkTxQueue(q, "TxQueue.isEmpty")
  return TxChunk.isEmpty(q.items)
end

--- Succeeds with whether the queue has a message. Writes the TxChunk.
---@param q leffect.TxQueue
---@return leffect.Effect
function TxQueue.isNonEmpty(q)
  checkTxQueue(q, "TxQueue.isNonEmpty")
  return TxChunk.isNonEmpty(q.items)
end

--- Succeeds with whether the size has reached the capacity; false when the
--- capacity is math.huge.
---@param q leffect.TxQueue
---@return leffect.Effect
function TxQueue.isFull(q)
  checkTxQueue(q, "TxQueue.isFull")
  local capacity = q.capacity
  if capacity == huge then
    return exitSucceed(false)
  end
  return map(TxChunk.size(q.items), function(size)
    return size >= capacity
  end)
end

---@param q leffect.TxQueue
---@param cause leffect.Cause
---@return leffect.Effect
local function failCause(q, cause)
  return tx(flatMap(TxRef.get(q.stateRef), function(state)
    if state._tag ~= "Open" then
      return exitSucceed(false)
    end
    return flatMap(TxChunk.isEmpty(q.items), function(empty)
      local tag = empty and "Done" or "Closing"
      return map(TxRef.set(q.stateRef, { _tag = tag, cause = cause }), function()
        return true
      end)
    end)
  end))
end

--- From Open only: makes the queue Done with `cause` if it is empty, and
--- Closing with `cause` otherwise, so takers drain it. true, or false if it
--- wasn't Open.
---@param q leffect.TxQueue
---@param cause leffect.Cause
---@return leffect.Effect
function TxQueue.failCause(q, cause)
  checkTxQueue(q, "TxQueue.failCause")
  if not Cause.isCause(cause) then
    error("TxQueue.failCause: expected a Cause, got " .. describe(cause), 2)
  end
  return failCause(q, cause)
end

--- From Open only: drops every message, and makes the queue Done with
--- `Cause.fail(err)`. true, or false if it wasn't Open.
---@param q leffect.TxQueue
---@param err any
---@return leffect.Effect
function TxQueue.fail(q, err)
  checkTxQueue(q, "TxQueue.fail")
  return tx(flatMap(TxRef.get(q.stateRef), function(state)
    if state._tag ~= "Open" then
      return exitSucceed(false)
    end
    return flatMap(TxChunk.set(q.items, EMPTY_RESULT), function()
      return map(TxRef.set(q.stateRef, { _tag = "Done", cause = Cause.fail(err) }), function()
        return true
      end)
    end)
  end))
end

--- v4's `end`: `failCause(q, Cause.fail(Cause.Done()))`. Takers then fail
--- with a Done, a pull's end.
---@param q leffect.TxQueue
---@return leffect.Effect
function TxQueue.finish(q)
  checkTxQueue(q, "TxQueue.finish")
  return failCause(q, Cause.fail(Cause.Done()))
end

---@param q leffect.TxQueue
---@return leffect.Effect
local function interrupt(q)
  return core.withFiber(function(fiber)
    return failCause(q, Cause.interrupt(fiber.id))
  end)
end

--- `failCause` with an interrupt by the current fiber.
---@param q leffect.TxQueue
---@return leffect.Effect
function TxQueue.interrupt(q)
  checkTxQueue(q, "TxQueue.interrupt")
  return interrupt(q)
end

---@param q leffect.TxQueue
---@return leffect.Effect
local function clear(q)
  return tx(flatMap(TxRef.get(q.stateRef), function(state)
    if state._tag == "Done" then
      if Pull.isDoneCause(state.cause) then
        return exitSucceed(none())
      end
      return exitFailCause(state.cause)
    end
    return flatMap(TxChunk.get(q.items), function(list)
      return flatMap(TxChunk.set(q.items, EMPTY_RESULT), function()
        if state._tag == "Closing" then
          return map(TxRef.set(q.stateRef, { _tag = "Done", cause = state.cause }), function()
            return list
          end)
        end
        return exitSucceed(list)
      end)
    end)
  end))
end

--- Removes every message, and succeeds with them; makes a Closing queue
--- Done. On a Done queue, succeeds with an empty list if the cause is a
--- Done, and fails with the cause otherwise.
---@param q leffect.TxQueue
---@return leffect.Effect
function TxQueue.clear(q)
  checkTxQueue(q, "TxQueue.clear")
  return clear(q)
end

--- In one transaction: `clear`, ignoring a failure, then `interrupt`. true
--- if the queue was Open.
---@param q leffect.TxQueue
---@return leffect.Effect
function TxQueue.shutdown(q)
  checkTxQueue(q, "TxQueue.shutdown")
  return tx(flatMap(
    core.catchCause(clear(q), function()
      return exitVoid
    end),
    function()
      return interrupt(q)
    end
  ))
end

---@param q leffect.TxQueue
---@param tag string
---@return leffect.Effect
local function stateIs(q, tag)
  return map(TxRef.get(q.stateRef), function(state)
    return state._tag == tag
  end)
end

--- Whether the queue is Open.
---@param q leffect.TxQueue
---@return leffect.Effect
function TxQueue.isOpen(q)
  checkTxQueue(q, "TxQueue.isOpen")
  return stateIs(q, "Open")
end

--- Whether the queue is Closing.
---@param q leffect.TxQueue
---@return leffect.Effect
function TxQueue.isClosing(q)
  checkTxQueue(q, "TxQueue.isClosing")
  return stateIs(q, "Closing")
end

--- Whether the queue is Done.
---@param q leffect.TxQueue
---@return leffect.Effect
function TxQueue.isDone(q)
  checkTxQueue(q, "TxQueue.isDone")
  return stateIs(q, "Done")
end

--- `isDone(q)`.
---@param q leffect.TxQueue
---@return leffect.Effect
function TxQueue.isShutdown(q)
  checkTxQueue(q, "TxQueue.isShutdown")
  return stateIs(q, "Done")
end

--- Retries until the queue is Done, then succeeds, whatever the cause.
---@param q leffect.TxQueue
---@return leffect.Effect
function TxQueue.awaitCompletion(q)
  checkTxQueue(q, "TxQueue.awaitCompletion")
  return tx(flatMap(TxRef.get(q.stateRef), function(state)
    if state._tag == "Done" then
      return exitVoid
    end
    return Effect.txRetry
  end))
end

methods.offer = TxQueue.offer
methods.offerAll = TxQueue.offerAll
methods.take = TxQueue.take
methods.poll = TxQueue.poll
methods.takeAll = TxQueue.takeAll
methods.takeN = TxQueue.takeN
methods.takeBetween = TxQueue.takeBetween
methods.peek = TxQueue.peek
methods.size = TxQueue.size
methods.isEmpty = TxQueue.isEmpty
methods.isNonEmpty = TxQueue.isNonEmpty
methods.isFull = TxQueue.isFull
methods.fail = TxQueue.fail
methods.failCause = TxQueue.failCause
methods.finish = TxQueue.finish
methods.interrupt = TxQueue.interrupt
methods.clear = TxQueue.clear
methods.shutdown = TxQueue.shutdown
methods.isOpen = TxQueue.isOpen
methods.isClosing = TxQueue.isClosing
methods.isDone = TxQueue.isDone
methods.isShutdown = TxQueue.isShutdown
methods.awaitCompletion = TxQueue.awaitCompletion

return TxQueue
