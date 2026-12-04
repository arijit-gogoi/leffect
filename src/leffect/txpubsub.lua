--- TxPubSub: a hub that publishes each message to one TxQueue per subscriber,
--- in transactions (specifications/120-more-tx.md §120.1, 4.1.5's `TxPubSub`
--- module).
---
--- ```lua
--- local hub = Effect.runSync(TxPubSub.bounded(16))
--- local program = Effect.scoped(Effect.gen(function(run)
---   local inbox = run(TxPubSub.subscribe(hub))
---   run(TxPubSub.publish(hub, "hello"))
---   return run(TxQueue.take(inbox)) --> "hello"
--- end))
--- ```
---
--- Its field `strategy` is public, as in v4. Its two TxRefs are private, as
--- v4 marks them internal, and so is its capacity, which the function
--- `capacity` reads (§112.6, decision 201). Each subscriber gets a TxQueue of
--- the hub's strategy and capacity.

local Effect = require("leffect.effect")
local TxQueue = require("leffect.txqueue")
local TxRef = require("leffect.txref")
local core = require("leffect.core")
local runtime = require("leffect.runtime")

local error, floor, getmetatable, huge, setmetatable, type =
  error, math.floor, getmetatable, math.huge, setmetatable, type

local describe = runtime.describe
local exitSucceed, exitVoid = core.exitSucceed, core.exitVoid
local flatMap, map = core.flatMap, core.map
local tx = Effect.tx

---A hub that publishes each message to one TxQueue per subscriber.
---@class leffect.TxPubSub
---@field strategy "bounded"|"dropping"|"sliding"|"unbounded"
---@field _subscribersRef leffect.TxRef Private: the list of subscriber queues, with n.
---@field _shutdownRef leffect.TxRef Private: whether the hub was shut down.
---@field _capacity number Private: the subscriber queues' capacity, math.huge when unbounded.

local methods = {}

local TxPubSubMT = { __index = methods, __name = "leffect.TxPubSub" }

local TxPubSub = {}

---@param value any
---@param name string
local function checkTxPubSub(value, name)
  if getmetatable(value) ~= TxPubSubMT then
    error(name .. ": expected a TxPubSub, got " .. describe(value), 3)
  end
end

---@param value any
---@param name string
local function checkList(value, name)
  if type(value) ~= "table" then
    error(name .. ": expected a list, got " .. describe(value), 3)
  end
end

---@param value any
---@param name string
local function checkTxQueue(value, name)
  if not TxQueue.isTxQueue(value) then
    error(name .. ": expected a TxQueue, got " .. describe(value), 3)
  end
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
  return tx(flatMap(TxRef.make({ n = 0 }), function(subscribersRef)
    return map(TxRef.make(false), function(shutdownRef)
      return setmetatable({
        _subscribersRef = subscribersRef,
        _shutdownRef = shutdownRef,
        strategy = strategy,
        _capacity = capacity,
      }, TxPubSubMT)
    end)
  end))
end

--- Runs `f(list[i])` for each element, in order, one after the other, then
--- succeeds with `done()`.
---@param list table
---@param f fun(a: any): leffect.Effect
---@param done fun(): any
---@return leffect.Effect
local function each(list, f, done)
  local function step(i)
    if i > list.n then
      return exitSucceed(done())
    end
    return flatMap(f(list[i]), function()
      return step(i + 1)
    end)
  end
  return step(1)
end

-- Constructors -----------------------------------------------------------------

--- A hub whose subscriber queues retry offers while full (TxPubSub.ts 131).
---@param capacity number
---@return leffect.Effect
function TxPubSub.bounded(capacity)
  local pubsub = make(capacity, "bounded", "TxPubSub.bounded")
  return pubsub
end

--- A hub whose subscriber queues refuse offers while full (TxPubSub.ts 166).
---@param capacity number
---@return leffect.Effect
function TxPubSub.dropping(capacity)
  local pubsub = make(capacity, "dropping", "TxPubSub.dropping")
  return pubsub
end

--- A hub whose subscriber queues drop their oldest message to take an offer
--- while full (TxPubSub.ts 201).
---@param capacity number
---@return leffect.Effect
function TxPubSub.sliding(capacity)
  local pubsub = make(capacity, "sliding", "TxPubSub.sliding")
  return pubsub
end

--- A hub whose subscriber queues are never full (TxPubSub.ts 236).
---@return leffect.Effect
function TxPubSub.unbounded()
  return make(huge, "unbounded", "TxPubSub.unbounded")
end

--- Whether `value` is a TxPubSub (TxPubSub.ts 950).
---@param value any
---@return boolean
function TxPubSub.isTxPubSub(value)
  return getmetatable(value) == TxPubSubMT
end

-- Reading ------------------------------------------------------------------------

--- The subscriber queues' capacity: a number, not an effect (TxPubSub.ts 272).
---@param p leffect.TxPubSub
---@return number
function TxPubSub.capacity(p)
  checkTxPubSub(p, "TxPubSub.capacity")
  return p._capacity
end

---@param p leffect.TxPubSub
---@return leffect.Effect
local function sizeOf(p)
  return tx(flatMap(TxRef.get(p._subscribersRef), function(list)
    local largest = 0
    return each(list, function(queue)
      return map(TxQueue.size(queue), function(size)
        if size > largest then
          largest = size
        end
      end)
    end, function()
      return largest
    end)
  end))
end

--- The size of the fullest subscriber queue, 0 with no subscriber
--- (TxPubSub.ts 302). It counts with `TxQueue.size`, which writes (§116).
---@param p leffect.TxPubSub
---@return leffect.Effect
function TxPubSub.size(p)
  checkTxPubSub(p, "TxPubSub.size")
  return sizeOf(p)
end

--- Whether `size` is 0 (TxPubSub.ts 333).
---@param p leffect.TxPubSub
---@return leffect.Effect
function TxPubSub.isEmpty(p)
  checkTxPubSub(p, "TxPubSub.isEmpty")
  return map(sizeOf(p), function(size)
    return size == 0
  end)
end

--- Whether `size` is more than 0 (TxPubSub.ts 363).
---@param p leffect.TxPubSub
---@return leffect.Effect
function TxPubSub.isNonEmpty(p)
  checkTxPubSub(p, "TxPubSub.isNonEmpty")
  return map(sizeOf(p), function(size)
    return size > 0
  end)
end

--- Whether a subscriber queue is full; false when the capacity is math.huge
--- (TxPubSub.ts 385).
---@param p leffect.TxPubSub
---@return leffect.Effect
function TxPubSub.isFull(p)
  checkTxPubSub(p, "TxPubSub.isFull")
  if p._capacity == huge then
    return tx(exitSucceed(false))
  end
  return tx(flatMap(TxRef.get(p._subscribersRef), function(list)
    local function step(i)
      if i > list.n then
        return exitSucceed(false)
      end
      return flatMap(TxQueue.isFull(list[i]), function(full)
        if full then
          return exitSucceed(true)
        end
        return step(i + 1)
      end)
    end
    return step(1)
  end))
end

--- Whether the hub was shut down (TxPubSub.ts 417).
---@param p leffect.TxPubSub
---@return leffect.Effect
function TxPubSub.isShutdown(p)
  checkTxPubSub(p, "TxPubSub.isShutdown")
  return TxRef.get(p._shutdownRef)
end

-- Publishing ---------------------------------------------------------------------

---@param p leffect.TxPubSub
---@param value any
---@return leffect.Effect
local function publishOne(p, value)
  return tx(flatMap(TxRef.get(p._shutdownRef), function(shut)
    if shut then
      return exitSucceed(false)
    end
    return flatMap(TxRef.get(p._subscribersRef), function(list)
      local all = true
      return each(list, function(queue)
        return map(TxQueue.offer(queue, value), function(accepted)
          if not accepted then
            all = false
          end
        end)
      end, function()
        return all
      end)
    end)
  end))
end

--- Offers `value` to every subscriber queue, in one transaction
--- (TxPubSub.ts 458). true if every queue took it, and false after a
--- shutdown. A full bounded queue makes the whole publish retry.
---@param p leffect.TxPubSub
---@param value any
---@return leffect.Effect
function TxPubSub.publish(p, value)
  checkTxPubSub(p, "TxPubSub.publish")
  return publishOne(p, value)
end

--- Publishes each element of `list` in order, in one transaction; true if
--- every publish gave true (TxPubSub.ts 591). The list is copied at the call.
---@param p leffect.TxPubSub
---@param list table
---@return leffect.Effect
function TxPubSub.publishAll(p, list)
  checkTxPubSub(p, "TxPubSub.publishAll")
  checkList(list, "TxPubSub.publishAll")
  local values = { n = list.n or #list }
  for i = 1, values.n do
    values[i] = list[i]
  end
  return tx(flatMap(TxRef.get(p._shutdownRef), function(shut)
    if shut then
      return exitSucceed(false)
    end
    local all = true
    return each(values, function(value)
      return map(publishOne(p, value), function(accepted)
        if not accepted then
          all = false
        end
      end)
    end, function()
      return all
    end)
  end))
end

-- Subscribing --------------------------------------------------------------------

---@param p leffect.TxPubSub
---@return leffect.Effect
local function newQueue(p)
  local strategy = p.strategy
  if strategy == "bounded" then
    return TxQueue.bounded(p._capacity)
  elseif strategy == "dropping" then
    return TxQueue.dropping(p._capacity)
  elseif strategy == "sliding" then
    return TxQueue.sliding(p._capacity)
  end
  return TxQueue.unbounded()
end

---@param p leffect.TxPubSub
---@return leffect.Effect
local function acquire(p)
  return flatMap(newQueue(p), function(queue)
    return map(
      TxRef.update(p._subscribersRef, function(list)
        local n = list.n
        local out = { n = n + 1 }
        for i = 1, n do
          out[i] = list[i]
        end
        out[n + 1] = queue
        return out
      end),
      function()
        return queue
      end
    )
  end)
end

---@param p leffect.TxPubSub
---@param queue leffect.TxQueue
---@return leffect.Effect
local function release(p, queue)
  return flatMap(
    TxRef.update(p._subscribersRef, function(list)
      local out, n = {}, 0
      for i = 1, list.n do
        if list[i] ~= queue then
          n = n + 1
          out[n] = list[i]
        end
      end
      out.n = n
      return out
    end),
    function()
      return map(TxQueue.shutdown(queue), function() end)
    end
  )
end

--- A new subscriber queue, which gets each message published after it
--- subscribed. Needs a Scope, whose close releases the subscriber
--- (TxPubSub.ts 715).
---@param p leffect.TxPubSub
---@return leffect.Effect
function TxPubSub.subscribe(p)
  checkTxPubSub(p, "TxPubSub.subscribe")
  return Effect.acquireRelease(tx(acquire(p)), function(queue)
    return tx(release(p, queue))
  end)
end

--- The first half of `subscribe`, to run inside a transaction: a new
--- subscriber queue (TxPubSub.ts 740).
---@param p leffect.TxPubSub
---@return leffect.Effect
function TxPubSub.acquireSubscriber(p)
  checkTxPubSub(p, "TxPubSub.acquireSubscriber")
  return acquire(p)
end

--- The second half of `subscribe`, to run inside a transaction: removes the
--- queue from the subscribers, and shuts it down (TxPubSub.ts 774).
---@param p leffect.TxPubSub
---@param queue leffect.TxQueue
---@return leffect.Effect
function TxPubSub.releaseSubscriber(p, queue)
  checkTxPubSub(p, "TxPubSub.releaseSubscriber")
  checkTxQueue(queue, "TxPubSub.releaseSubscriber")
  return release(p, queue)
end

-- Shutting down ------------------------------------------------------------------

--- Marks the hub shut down and shuts down every subscriber queue, the first
--- time (TxPubSub.ts 887).
---@param p leffect.TxPubSub
---@return leffect.Effect
function TxPubSub.shutdown(p)
  checkTxPubSub(p, "TxPubSub.shutdown")
  return tx(flatMap(TxRef.get(p._shutdownRef), function(already)
    if already then
      return exitVoid
    end
    return flatMap(TxRef.set(p._shutdownRef, true), function()
      return flatMap(TxRef.get(p._subscribersRef), function(list)
        return each(list, TxQueue.shutdown, function() end)
      end)
    end)
  end))
end

--- Retries until the hub is shut down (TxPubSub.ts 923).
---@param p leffect.TxPubSub
---@return leffect.Effect
function TxPubSub.awaitShutdown(p)
  checkTxPubSub(p, "TxPubSub.awaitShutdown")
  return tx(flatMap(TxRef.get(p._shutdownRef), function(shut)
    if shut then
      return exitVoid
    end
    return Effect.txRetry
  end))
end

for _, name in ipairs({
  "capacity",
  "size",
  "isEmpty",
  "isNonEmpty",
  "isFull",
  "isShutdown",
  "publish",
  "publishAll",
  "subscribe",
  "acquireSubscriber",
  "releaseSubscriber",
  "shutdown",
  "awaitShutdown",
}) do
  methods[name] = TxPubSub[name]
end

return TxPubSub
