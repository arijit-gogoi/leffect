--- TxPriorityQueue: a queue that keeps its elements sorted, in transactions
--- (specifications/120-more-tx.md §120.4, 4.1.5's `TxPriorityQueue` module).
---
--- ```lua
--- local byPriority = function(a, b) return a.priority - b.priority end
--- local jobs = Effect.runSync(TxPriorityQueue.empty(byPriority))
--- local add = TxPriorityQueue.offer(jobs, { priority = 2, name = "mail" })
--- local next = TxPriorityQueue.take(jobs) -- retries while the queue is empty
--- ```
---
--- Its public fields are `ref`, the TxRef of its sorted list with `n`, and
--- `ord`, the order function (§112.6). `order(a, b)` returns a negative
--- number when `a` comes first, 0 when the two tie, and a positive number
--- when `b` comes first, as a v4 Order does (decision 192). Ties keep their
--- arrival order. Each write makes a new list, except where v4's Chunks keep
--- one: every empty queue holds one shared empty list, and `takeUpTo` of 0
--- or less writes the list it found. So versions count as v4's do (§120.4).

local Effect = require("leffect.effect")
local Option = require("leffect.option")
local TxRef = require("leffect.txref")
local core = require("leffect.core")
local runtime = require("leffect.runtime")

local error, floor, getmetatable, min, select, setmetatable, type =
  error, math.floor, getmetatable, math.min, select, setmetatable, type

local describe = runtime.describe
local exitSucceed = core.exitSucceed
local flatMap, map = core.flatMap, core.map
local tx = Effect.tx

---An order function: negative when `a` comes first, 0 when the two tie,
---positive when `b` comes first.
---@alias leffect.TxPriorityQueue.Order fun(a: any, b: any): number

---A queue that keeps its elements sorted.
---@class leffect.TxPriorityQueue
---@field ref leffect.TxRef The elements, sorted, as a list with n.
---@field ord leffect.TxPriorityQueue.Order The order function.

local methods = {}

local TxPriorityQueueMT = { __index = methods, __name = "leffect.TxPriorityQueue" }

local TxPriorityQueue = {}

--- The list of every empty queue, as v4's empty Chunk is one value. No
--- function changes it, and none hands it out.
local EMPTY = { n = 0 }

---@param value any
---@param name string
local function checkQueue(value, name)
  if getmetatable(value) ~= TxPriorityQueueMT then
    error(name .. ": expected a TxPriorityQueue, got " .. describe(value), 3)
  end
end

---@param value any
---@param name string
local function checkFunction(value, name)
  if type(value) ~= "function" then
    error(name .. ": expected a function, got " .. describe(value), 3)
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
local function checkNumber(value, name)
  if type(value) ~= "number" then
    error(name .. ": expected a number, got " .. describe(value), 3)
  end
end

-- Lists ----------------------------------------------------------------------------

--- A new list with the elements of `list`.
---@param list table
---@return table
local function copy(list)
  local n = list.n
  local out = { n = n }
  for i = 1, n do
    out[i] = list[i]
  end
  return out
end

--- The first `n` elements of `list` read at the call, sorted stably by
--- `order` into a new list, as v4's `Array.prototype.sort` does: a merge
--- sort that takes the later element first only when `order(later,
--- earlier)` is negative. An empty result is EMPTY.
---@param list table
---@param n integer
---@param order leffect.TxPriorityQueue.Order
---@return table
local function sortedCopy(list, n, order)
  if n == 0 then
    return EMPTY
  end
  local a, b = {}, {}
  for i = 1, n do
    a[i] = list[i]
  end
  local width = 1
  while width < n do
    local start = 1
    while start <= n do
      local middle = min(start + width, n + 1)
      local stop = min(start + 2 * width, n + 1)
      local left, right, k = start, middle, start
      while left < middle and right < stop do
        if order(a[right], a[left]) < 0 then
          b[k] = a[right]
          right = right + 1
        else
          b[k] = a[left]
          left = left + 1
        end
        k = k + 1
      end
      for i = left, middle - 1 do
        b[k] = a[i]
        k = k + 1
      end
      for i = right, stop - 1 do
        b[k] = a[i]
        k = k + 1
      end
      start = stop
    end
    a, b = b, a
    width = width * 2
  end
  a.n = n
  return a
end

--- v4's `mergeSorted`: a new list of the elements of `list` and of the
--- sorted `values`, each value after the elements it ties with. A value's
--- place is searched from the last value's, galloping, then halving
--- (TxPriorityQueue.ts 97). An empty result is EMPTY.
---@param list table
---@param values table
---@param order leffect.TxPriorityQueue.Order
---@return table
local function mergeSorted(list, values, order)
  local length = list.n
  local out, i, k = {}, 1, 0
  for v = 1, values.n do
    local value = values[v]
    local low, high, step = i, i, 1
    while high <= length and order(list[high], value) <= 0 do
      low = high + 1
      high = high + step
      step = step * 2
    end
    high = min(high, length + 1)
    while low < high do
      local middle = floor((low + high) / 2)
      if order(list[middle], value) <= 0 then
        low = middle + 1
      else
        high = middle
      end
    end
    for j = i, low - 1 do
      k = k + 1
      out[k] = list[j]
    end
    i = low
    k = k + 1
    out[k] = value
  end
  for j = i, length do
    k = k + 1
    out[k] = list[j]
  end
  if k == 0 then
    return EMPTY
  end
  out.n = k
  return out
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

--- v4's `Chunk.take`, as a new list.
---@param list table
---@param n number
---@return table
local function take(list, n)
  local count = min(normalize(n), list.n)
  local out = { n = count }
  for i = 1, count do
    out[i] = list[i]
  end
  return out
end

--- v4's `Chunk.drop`: the list itself when `n` is 0 or less, EMPTY when it
--- drops everything, and otherwise a new list.
---@param list table
---@param n number
---@return table
local function drop(list, n)
  local count = normalize(n)
  local length = list.n
  if count <= 0 then
    return list
  elseif count >= length then
    return EMPTY
  end
  local out = { n = length - count }
  for i = count + 1, length do
    out[i - count] = list[i]
  end
  return out
end

--- v4's `Chunk.filter`: a new list of the elements for which `keep(a, i)` is
--- truthy, where `i` is the element's position, from 1. An empty result is
--- EMPTY.
---@param list table
---@param keep fun(a: any, i: integer): any
---@return table
local function filter(list, keep)
  local out, k = {}, 0
  for i = 1, list.n do
    local a = list[i]
    if keep(a, i) then
      k = k + 1
      out[k] = a
    end
  end
  if k == 0 then
    return EMPTY
  end
  out.n = k
  return out
end

-- Making ---------------------------------------------------------------------------

---@param order leffect.TxPriorityQueue.Order
---@param list table
---@return leffect.Effect
local function make(order, list)
  return map(TxRef.make(list), function(ref)
    return setmetatable({ ref = ref, ord = order }, TxPriorityQueueMT)
  end)
end

--- A new empty queue (TxPriorityQueue.ts 145).
---@param order leffect.TxPriorityQueue.Order
---@return leffect.Effect
function TxPriorityQueue.empty(order)
  checkFunction(order, "TxPriorityQueue.empty")
  return make(order, EMPTY)
end

--- A new queue with the elements of `list`, which are read and sorted at
--- the call (TxPriorityQueue.ts 175).
---@param order leffect.TxPriorityQueue.Order
---@param list table
---@return leffect.Effect
function TxPriorityQueue.fromIterable(order, list)
  checkFunction(order, "TxPriorityQueue.fromIterable")
  checkList(list, "TxPriorityQueue.fromIterable")
  return make(order, sortedCopy(list, list.n or #list, order))
end

--- A new queue with the arguments after `order` (TxPriorityQueue.ts 209).
---@param order leffect.TxPriorityQueue.Order
---@param ... any
---@return leffect.Effect
function TxPriorityQueue.make(order, ...)
  checkFunction(order, "TxPriorityQueue.make")
  return make(order, sortedCopy({ ... }, select("#", ...), order))
end

--- Whether `value` is a TxPriorityQueue (TxPriorityQueue.ts 839).
---@param value any
---@return boolean
function TxPriorityQueue.isTxPriorityQueue(value)
  return getmetatable(value) == TxPriorityQueueMT
end

-- Reading --------------------------------------------------------------------------

---@param list table
---@return integer
local function length(list)
  return list.n
end

--- The number of elements. Reads only (TxPriorityQueue.ts 232).
---@param q leffect.TxPriorityQueue
---@return leffect.Effect
function TxPriorityQueue.size(q)
  checkQueue(q, "TxPriorityQueue.size")
  return map(TxRef.get(q.ref), length)
end

--- Whether the queue is empty (TxPriorityQueue.ts 254).
---@param q leffect.TxPriorityQueue
---@return leffect.Effect
function TxPriorityQueue.isEmpty(q)
  checkQueue(q, "TxPriorityQueue.isEmpty")
  return map(TxRef.get(q.ref), function(list)
    return list.n == 0
  end)
end

--- Whether the queue has an element (TxPriorityQueue.ts 276).
---@param q leffect.TxPriorityQueue
---@return leffect.Effect
function TxPriorityQueue.isNonEmpty(q)
  checkQueue(q, "TxPriorityQueue.isNonEmpty")
  return map(TxRef.get(q.ref), function(list)
    return list.n > 0
  end)
end

--- The first element, left in the queue. Retries while the queue is empty
--- (TxPriorityQueue.ts 303).
---@param q leffect.TxPriorityQueue
---@return leffect.Effect
function TxPriorityQueue.peek(q)
  checkQueue(q, "TxPriorityQueue.peek")
  return tx(flatMap(TxRef.get(q.ref), function(list)
    if list.n == 0 then
      return Effect.txRetry
    end
    return exitSucceed(list[1])
  end))
end

--- `some` of the first element, left in the queue, or `none()`
--- (TxPriorityQueue.ts 338).
---@param q leffect.TxPriorityQueue
---@return leffect.Effect
function TxPriorityQueue.peekOption(q)
  checkQueue(q, "TxPriorityQueue.peekOption")
  return map(TxRef.get(q.ref), function(list)
    if list.n == 0 then
      return Option.none()
    end
    return Option.some(list[1])
  end)
end

--- The elements in order, as a new list (TxPriorityQueue.ts 816).
---@param q leffect.TxPriorityQueue
---@return leffect.Effect
function TxPriorityQueue.toArray(q)
  checkQueue(q, "TxPriorityQueue.toArray")
  return map(TxRef.get(q.ref), copy)
end

-- Offering -------------------------------------------------------------------------

--- Adds `a` in its place, after the elements it ties with
--- (TxPriorityQueue.ts 363).
---@param q leffect.TxPriorityQueue
---@param a any
---@return leffect.Effect
function TxPriorityQueue.offer(q, a)
  checkQueue(q, "TxPriorityQueue.offer")
  local values = { n = 1, a }
  return TxRef.update(q.ref, function(list)
    return mergeSorted(list, values, q.ord)
  end)
end

--- Adds the elements of `list` in their places. The list is read and
--- sorted at the call (TxPriorityQueue.ts 437).
---@param q leffect.TxPriorityQueue
---@param list table
---@return leffect.Effect
function TxPriorityQueue.offerAll(q, list)
  checkQueue(q, "TxPriorityQueue.offerAll")
  checkList(list, "TxPriorityQueue.offerAll")
  local values = sortedCopy(list, list.n or #list, q.ord)
  return TxRef.update(q.ref, function(current)
    return mergeSorted(current, values, q.ord)
  end)
end

-- Taking ---------------------------------------------------------------------------

--- Takes the first element. Retries while the queue is empty
--- (TxPriorityQueue.ts 510).
---@param q leffect.TxPriorityQueue
---@return leffect.Effect
function TxPriorityQueue.take(q)
  checkQueue(q, "TxPriorityQueue.take")
  return tx(flatMap(TxRef.get(q.ref), function(list)
    if list.n == 0 then
      return Effect.txRetry
    end
    return map(TxRef.set(q.ref, drop(list, 1)), function()
      return list[1]
    end)
  end))
end

--- Takes every element, and succeeds with them in order. Never waits
--- (TxPriorityQueue.ts 541).
---@param q leffect.TxPriorityQueue
---@return leffect.Effect
function TxPriorityQueue.takeAll(q)
  checkQueue(q, "TxPriorityQueue.takeAll")
  return map(
    TxRef.modify(q.ref, function(list)
      return list, EMPTY
    end),
    copy
  )
end

--- Takes the first element, as `some`, or succeeds with `none()`
--- (TxPriorityQueue.ts 567).
---@param q leffect.TxPriorityQueue
---@return leffect.Effect
function TxPriorityQueue.takeOption(q)
  checkQueue(q, "TxPriorityQueue.takeOption")
  return TxRef.modify(q.ref, function(list)
    if list.n == 0 then
      return Option.none(), list
    end
    return Option.some(list[1]), drop(list, 1)
  end)
end

--- Takes the first `n` elements, and succeeds with them in order. Never
--- waits. `n` rounds down (TxPriorityQueue.ts 596).
---@param q leffect.TxPriorityQueue
---@param n number
---@return leffect.Effect
function TxPriorityQueue.takeUpTo(q, n)
  checkQueue(q, "TxPriorityQueue.takeUpTo")
  checkNumber(n, "TxPriorityQueue.takeUpTo")
  return TxRef.modify(q.ref, function(list)
    return take(list, n), drop(list, n)
  end)
end

-- Filtering ------------------------------------------------------------------------

--- Removes the elements for which `predicate(a)` is truthy
--- (TxPriorityQueue.ts 673).
---@param q leffect.TxPriorityQueue
---@param predicate fun(a: any): any
---@return leffect.Effect
function TxPriorityQueue.removeIf(q, predicate)
  checkQueue(q, "TxPriorityQueue.removeIf")
  checkFunction(predicate, "TxPriorityQueue.removeIf")
  return TxRef.update(q.ref, function(list)
    return filter(list, function(a)
      return not predicate(a)
    end)
  end)
end

--- Keeps only the elements for which `predicate(a, i)` is truthy, where `i`
--- is the element's position in the queue, from 1. v4 passes the predicate
--- to `Chunk.filter`, which adds the index (TxPriorityQueue.ts 745).
---@param q leffect.TxPriorityQueue
---@param predicate fun(a: any, i: integer): any
---@return leffect.Effect
function TxPriorityQueue.retainIf(q, predicate)
  checkQueue(q, "TxPriorityQueue.retainIf")
  checkFunction(predicate, "TxPriorityQueue.retainIf")
  return TxRef.update(q.ref, function(list)
    return filter(list, predicate)
  end)
end

for _, name in ipairs({
  "size",
  "isEmpty",
  "isNonEmpty",
  "peek",
  "peekOption",
  "offer",
  "offerAll",
  "take",
  "takeAll",
  "takeOption",
  "takeUpTo",
  "removeIf",
  "retainIf",
  "toArray",
}) do
  methods[name] = TxPriorityQueue[name]
end

return TxPriorityQueue
