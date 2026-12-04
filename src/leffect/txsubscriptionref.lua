--- TxSubscriptionRef: a TxRef whose changes are published to subscribers
--- (specifications/120-more-tx.md §120.2, 4.1.5's `TxSubscriptionRef`
--- module).
---
--- ```lua
--- local r = Effect.runSync(TxSubscriptionRef.make(0))
--- local watch = Stream.runForEach(TxSubscriptionRef.changesStream(r), print)
--- local bump = TxSubscriptionRef.update(r, function(n) return n + 1 end)
--- ```
---
--- It holds its value in a TxRef and an unbounded TxPubSub, in private
--- fields, as v4 marks them internal (§112.6). Each change sets the value and
--- publishes the new value, in one transaction. A value set again is
--- published again: nothing is deduplicated.

local Effect = require("leffect.effect")
local Stream = require("leffect.stream")
local TxPubSub = require("leffect.txpubsub")
local TxQueue = require("leffect.txqueue")
local TxRef = require("leffect.txref")
local core = require("leffect.core")
local runtime = require("leffect.runtime")

local error, getmetatable, select, setmetatable, type =
  error, getmetatable, select, setmetatable, type

local describe = runtime.describe
local flatMap, map = core.flatMap, core.map
local tx = Effect.tx

---A TxRef whose changes are published to subscribers.
---@class leffect.TxSubscriptionRef
---@field _ref leffect.TxRef Private: the value.
---@field _pubsub leffect.TxPubSub Private: the hub of the changes, unbounded.

local methods = {}

local TxSubscriptionRefMT = { __index = methods, __name = "leffect.TxSubscriptionRef" }

local TxSubscriptionRef = {}

local MODIFY_ARITY = "TxSubscriptionRef.modify: f must return the result and the new value"

---@param value any
---@param name string
local function check(value, name)
  if getmetatable(value) ~= TxSubscriptionRefMT then
    error(name .. ": expected a TxSubscriptionRef, got " .. describe(value), 3)
  end
end

---@param f any
---@param name string
local function checkFunction(f, name)
  if type(f) ~= "function" then
    error(name .. ": expected a function, got " .. describe(f), 3)
  end
end

local function counted(...)
  return select("#", ...), ...
end

--- v4's `modify`: `f(current)` returns the result and the new value. Sets
--- the value and publishes it, in one transaction.
---@param r leffect.TxSubscriptionRef
---@param f fun(current: any): any, any
---@return leffect.Effect
local function modify(r, f)
  return tx(flatMap(TxRef.get(r._ref), function(current)
    local count, result, new = counted(f(current))
    if count < 2 then
      error(MODIFY_ARITY, 0)
    end
    return flatMap(TxRef.set(r._ref, new), function()
      return map(TxPubSub.publish(r._pubsub, new), function()
        return result
      end)
    end)
  end))
end

--- A new TxSubscriptionRef holding `value` (TxSubscriptionRef.ts 123).
---@param value any
---@return leffect.Effect
function TxSubscriptionRef.make(value)
  return tx(flatMap(TxRef.make(value), function(ref)
    return map(TxPubSub.unbounded(), function(pubsub)
      return setmetatable({ _ref = ref, _pubsub = pubsub }, TxSubscriptionRefMT)
    end)
  end))
end

--- Whether `value` is a TxSubscriptionRef (TxSubscriptionRef.ts 904).
---@param value any
---@return boolean
function TxSubscriptionRef.isTxSubscriptionRef(value)
  return getmetatable(value) == TxSubscriptionRefMT
end

--- The value (TxSubscriptionRef.ts 166).
---@param r leffect.TxSubscriptionRef
---@return leffect.Effect
function TxSubscriptionRef.get(r)
  check(r, "TxSubscriptionRef.get")
  return TxRef.get(r._ref)
end

--- `f(current)` returns the result and the new value. Sets and publishes
--- the new value, and succeeds with the result (TxSubscriptionRef.ts 198).
---@param r leffect.TxSubscriptionRef
---@param f fun(current: any): any, any
---@return leffect.Effect
function TxSubscriptionRef.modify(r, f)
  check(r, "TxSubscriptionRef.modify")
  checkFunction(f, "TxSubscriptionRef.modify")
  return modify(r, f)
end

--- Sets and publishes `value` (TxSubscriptionRef.ts 260).
---@param r leffect.TxSubscriptionRef
---@param value any
---@return leffect.Effect
function TxSubscriptionRef.set(r, value)
  check(r, "TxSubscriptionRef.set")
  return modify(r, function()
    return nil, value
  end)
end

--- Sets and publishes `f(current)` (TxSubscriptionRef.ts 298).
---@param r leffect.TxSubscriptionRef
---@param f fun(current: any): any
---@return leffect.Effect
function TxSubscriptionRef.update(r, f)
  check(r, "TxSubscriptionRef.update")
  checkFunction(f, "TxSubscriptionRef.update")
  return modify(r, function(current)
    return nil, f(current)
  end)
end

--- Sets and publishes `value`, and succeeds with the old value
--- (TxSubscriptionRef.ts 337).
---@param r leffect.TxSubscriptionRef
---@param value any
---@return leffect.Effect
function TxSubscriptionRef.getAndSet(r, value)
  check(r, "TxSubscriptionRef.getAndSet")
  return modify(r, function(current)
    return current, value
  end)
end

--- Sets and publishes `f(current)`, and succeeds with the old value
--- (TxSubscriptionRef.ts 375).
---@param r leffect.TxSubscriptionRef
---@param f fun(current: any): any
---@return leffect.Effect
function TxSubscriptionRef.getAndUpdate(r, f)
  check(r, "TxSubscriptionRef.getAndUpdate")
  checkFunction(f, "TxSubscriptionRef.getAndUpdate")
  return modify(r, function(current)
    return current, f(current)
  end)
end

--- Sets and publishes `f(current)`, and succeeds with it
--- (TxSubscriptionRef.ts 413).
---@param r leffect.TxSubscriptionRef
---@param f fun(current: any): any
---@return leffect.Effect
function TxSubscriptionRef.updateAndGet(r, f)
  check(r, "TxSubscriptionRef.updateAndGet")
  checkFunction(f, "TxSubscriptionRef.updateAndGet")
  return modify(r, function(current)
    local new = f(current)
    return new, new
  end)
end

---@param r leffect.TxSubscriptionRef
---@return leffect.Effect
local function changes(r)
  return Effect.acquireRelease(
    tx(flatMap(TxPubSub.acquireSubscriber(r._pubsub), function(queue)
      return flatMap(TxRef.get(r._ref), function(current)
        return map(TxQueue.offer(queue, current), function()
          return queue
        end)
      end)
    end)),
    function(queue)
      return tx(TxPubSub.releaseSubscriber(r._pubsub, queue))
    end
  )
end

--- A new subscriber queue that starts with the current value, then gets
--- each change, made in one transaction. Needs a Scope, whose close
--- releases the subscriber (TxSubscriptionRef.ts 822).
---@param r leffect.TxSubscriptionRef
---@return leffect.Effect
function TxSubscriptionRef.changes(r)
  check(r, "TxSubscriptionRef.changes")
  return changes(r)
end

--- A stream of the current value, then of each change. The stream's end
--- releases its subscriber (TxSubscriptionRef.ts 870).
---@param r leffect.TxSubscriptionRef
---@return leffect.Stream
function TxSubscriptionRef.changesStream(r)
  check(r, "TxSubscriptionRef.changesStream")
  return Stream.unwrap(map(changes(r), function(queue)
    return Stream.fromEffectRepeat(tx(TxQueue.take(queue)))
  end))
end

for _, name in ipairs({
  "get",
  "set",
  "update",
  "modify",
  "getAndSet",
  "getAndUpdate",
  "updateAndGet",
  "changes",
  "changesStream",
}) do
  methods[name] = TxSubscriptionRef[name]
end

return TxSubscriptionRef
