--- TxHashSet: a HashSet in a TxRef, changed in transactions
--- (specifications/120-more-tx.md §120.6, 4.1.5's `TxHashSet` module).
---
--- ```lua
--- local online = Effect.runSync(TxHashSet.empty())
--- local join = TxHashSet.add(online, "ada")
--- local waitFor = Effect.tx(Effect.flatMap(TxHashSet.has(online, "ada"), function(here)
---   if here then return Effect.void end
---   return Effect.txRetry -- waits until a commit changes the set
--- end))
--- ```
---
--- Its public field `ref` is the TxRef of its HashSet, as in v4. A HashSet
--- never changes once made (§119), so each change writes the new set that
--- HashSet's function returns. An `add` of an element already there writes
--- the same set: the version stays, but the commit wakes the waiters
--- (§113.3). A `remove` of a missing element writes nothing.

local Effect = require("leffect.effect")
local HashSet = require("leffect.hashset")
local TxRef = require("leffect.txref")
local core = require("leffect.core")
local runtime = require("leffect.runtime")

local error, getmetatable, select, setmetatable, type =
  error, getmetatable, select, setmetatable, type

local describe = runtime.describe
local exitSucceed = core.exitSucceed
local flatMap, map = core.flatMap, core.map
local tx = Effect.tx

--- v4's `TxHashSet.Value`: an element of the set.
---@alias leffect.TxHashSet.Value any

---A HashSet in a TxRef, changed in transactions.
---@class leffect.TxHashSet
---@field ref leffect.TxRef The HashSet.

local methods = {}

local TxHashSetMT = { __index = methods, __name = "leffect.TxHashSet" }

local TxHashSet = {}

---@param value any
---@param name string
local function check(value, name)
  if getmetatable(value) ~= TxHashSetMT then
    error(name .. ": expected a TxHashSet, got " .. describe(value), 3)
  end
end

---@param value any
---@param name string
local function checkFunction(value, name)
  if type(value) ~= "function" then
    error(name .. ": expected a function, got " .. describe(value), 3)
  end
end

--- A new TxHashSet holding `set`: v4's `makeTxHashSet` on a new TxRef.
---@param set leffect.HashSet
---@return leffect.Effect
local function fromSet(set)
  return map(TxRef.make(set), function(ref)
    return setmetatable({ ref = ref }, TxHashSetMT)
  end)
end

--- `f(set)` of the set, read in one transaction when outside one.
---@param s leffect.TxHashSet
---@param f fun(set: leffect.HashSet): any
---@return leffect.Effect
local function read(s, f)
  return map(TxRef.get(s.ref), f)
end

--- In one transaction, a new TxHashSet of `f(set)` of the set.
---@param s leffect.TxHashSet
---@param f fun(set: leffect.HashSet): leffect.HashSet
---@return leffect.Effect
local function derive(s, f)
  return tx(flatMap(TxRef.get(s.ref), function(set)
    return fromSet(f(set))
  end))
end

--- In one transaction, `f(set, other)` of the sets of `s` and `that`.
---@param s leffect.TxHashSet
---@param that leffect.TxHashSet
---@param f fun(set: leffect.HashSet, other: leffect.HashSet): any
---@return leffect.Effect
local function both(s, that, f)
  return tx(flatMap(TxRef.get(s.ref), function(set)
    return flatMap(TxRef.get(that.ref), function(other)
      return f(set, other)
    end)
  end))
end

-- Making ---------------------------------------------------------------------------

--- An effect that succeeds with a new empty TxHashSet (TxHashSet.ts 185).
---@return leffect.Effect
function TxHashSet.empty()
  return core.suspend(function()
    return fromSet(HashSet.empty())
  end)
end

--- An effect that succeeds with a new TxHashSet of the arguments
--- (TxHashSet.ts 217).
---@param ... any
---@return leffect.Effect
function TxHashSet.make(...)
  local values = { n = select("#", ...), ... }
  return core.suspend(function()
    return fromSet(HashSet.fromIterable(values))
  end)
end

--- An effect that succeeds with a new TxHashSet of the elements of `list`.
--- The set is built at the call (TxHashSet.ts 252).
---@param list table
---@return leffect.Effect
function TxHashSet.fromIterable(list)
  if type(list) ~= "table" then
    error("TxHashSet.fromIterable: expected a list, got " .. describe(list), 2)
  end
  local set = HashSet.fromIterable(list)
  return fromSet(set)
end

--- An effect that succeeds with a new TxHashSet holding the HashSet `set`
--- (TxHashSet.ts 288).
---@param set leffect.HashSet
---@return leffect.Effect
function TxHashSet.fromHashSet(set)
  if not HashSet.isHashSet(set) then
    error("TxHashSet.fromHashSet: expected a HashSet, got " .. describe(set), 2)
  end
  local made = fromSet(set)
  return made
end

--- Whether `value` is a TxHashSet (TxHashSet.ts 320).
---@param value any
---@return boolean
function TxHashSet.isTxHashSet(value)
  return getmetatable(value) == TxHashSetMT
end

-- Changing -------------------------------------------------------------------------

--- Writes `HashSet.add` of the set (TxHashSet.ts 353).
---@param s leffect.TxHashSet
---@param value any
---@return leffect.Effect
function TxHashSet.add(s, value)
  check(s, "TxHashSet.add")
  return TxRef.update(s.ref, function(set)
    return HashSet.add(set, value)
  end)
end

--- Removes `value`, and succeeds with true. If `value` is missing, it
--- writes nothing, and succeeds with false (TxHashSet.ts 453).
---@param s leffect.TxHashSet
---@param value any
---@return leffect.Effect
function TxHashSet.remove(s, value)
  check(s, "TxHashSet.remove")
  return tx(flatMap(TxRef.get(s.ref), function(set)
    if not HashSet.has(set, value) then
      return exitSucceed(false)
    end
    return map(TxRef.set(s.ref, HashSet.remove(set, value)), function()
      return true
    end)
  end))
end

--- Writes a new empty set, made at the call, as in v4 (TxHashSet.ts 771).
---@param s leffect.TxHashSet
---@return leffect.Effect
function TxHashSet.clear(s)
  check(s, "TxHashSet.clear")
  local empty = HashSet.empty()
  return TxRef.set(s.ref, empty)
end

-- Reading --------------------------------------------------------------------------

--- Whether `value` is there (TxHashSet.ts 567).
---@param s leffect.TxHashSet
---@param value any
---@return leffect.Effect
function TxHashSet.has(s, value)
  check(s, "TxHashSet.has")
  return read(s, function(set)
    return HashSet.has(set, value)
  end)
end

--- The number of elements (TxHashSet.ts 681).
---@param s leffect.TxHashSet
---@return leffect.Effect
function TxHashSet.size(s)
  check(s, "TxHashSet.size")
  return read(s, HashSet.size)
end

--- Whether the set is empty (TxHashSet.ts 710).
---@param s leffect.TxHashSet
---@return leffect.Effect
function TxHashSet.isEmpty(s)
  check(s, "TxHashSet.isEmpty")
  return read(s, HashSet.isEmpty)
end

--- Whether the set has an element (TxHashSet.ts 740).
---@param s leffect.TxHashSet
---@return leffect.Effect
function TxHashSet.isNonEmpty(s)
  check(s, "TxHashSet.isNonEmpty")
  return read(s, function(set)
    return not HashSet.isEmpty(set)
  end)
end

--- Whether `predicate(value)` is truthy for an element (TxHashSet.ts 1162).
---@param s leffect.TxHashSet
---@param predicate fun(value: any): any
---@return leffect.Effect
function TxHashSet.some(s, predicate)
  check(s, "TxHashSet.some")
  checkFunction(predicate, "TxHashSet.some")
  return read(s, function(set)
    return HashSet.some(set, predicate)
  end)
end

--- Whether `predicate(value)` is truthy for every element
--- (TxHashSet.ts 1249).
---@param s leffect.TxHashSet
---@param predicate fun(value: any): any
---@return leffect.Effect
function TxHashSet.every(s, predicate)
  check(s, "TxHashSet.every")
  checkFunction(predicate, "TxHashSet.every")
  return read(s, function(set)
    return HashSet.every(set, predicate)
  end)
end

--- `HashSet.reduce` of the set (TxHashSet.ts 1574).
---@param s leffect.TxHashSet
---@param zero any
---@param f fun(accumulator: any, value: any): any
---@return leffect.Effect
function TxHashSet.reduce(s, zero, f)
  check(s, "TxHashSet.reduce")
  checkFunction(f, "TxHashSet.reduce")
  return read(s, function(set)
    return HashSet.reduce(set, zero, f)
  end)
end

--- The HashSet itself (TxHashSet.ts 1667).
---@param s leffect.TxHashSet
---@return leffect.Effect
function TxHashSet.toHashSet(s)
  check(s, "TxHashSet.toHashSet")
  return TxRef.get(s.ref)
end

-- Deriving -------------------------------------------------------------------------

--- In one transaction, reads both sets, and succeeds with a new TxHashSet
--- of their union (TxHashSet.ts 797).
---@param s leffect.TxHashSet
---@param that leffect.TxHashSet
---@return leffect.Effect
function TxHashSet.union(s, that)
  check(s, "TxHashSet.union")
  check(that, "TxHashSet.union")
  return both(s, that, function(set, other)
    return fromSet(HashSet.union(set, other))
  end)
end

--- In one transaction, reads both sets, and succeeds with a new TxHashSet
--- of the elements of `s` that `that` has (TxHashSet.ts 888).
---@param s leffect.TxHashSet
---@param that leffect.TxHashSet
---@return leffect.Effect
function TxHashSet.intersection(s, that)
  check(s, "TxHashSet.intersection")
  check(that, "TxHashSet.intersection")
  return both(s, that, function(set, other)
    return fromSet(HashSet.intersection(set, other))
  end)
end

--- In one transaction, reads both sets, and succeeds with a new TxHashSet
--- of the elements of `s` that `that` lacks (TxHashSet.ts 979).
---@param s leffect.TxHashSet
---@param that leffect.TxHashSet
---@return leffect.Effect
function TxHashSet.difference(s, that)
  check(s, "TxHashSet.difference")
  check(that, "TxHashSet.difference")
  return both(s, that, function(set, other)
    return fromSet(HashSet.difference(set, other))
  end)
end

--- Whether `that` has every element of `s`, read in one transaction
--- (TxHashSet.ts 1072).
---@param s leffect.TxHashSet
---@param that leffect.TxHashSet
---@return leffect.Effect
function TxHashSet.isSubset(s, that)
  check(s, "TxHashSet.isSubset")
  check(that, "TxHashSet.isSubset")
  return both(s, that, function(set, other)
    return exitSucceed(HashSet.isSubset(set, other))
  end)
end

--- In one transaction, a new TxHashSet of the values `f(value)`
--- (TxHashSet.ts 1339).
---@param s leffect.TxHashSet
---@param f fun(value: any): any
---@return leffect.Effect
function TxHashSet.map(s, f)
  check(s, "TxHashSet.map")
  checkFunction(f, "TxHashSet.map")
  return derive(s, function(set)
    return HashSet.map(set, f)
  end)
end

--- In one transaction, a new TxHashSet of the elements whose
--- `predicate(value)` is truthy (TxHashSet.ts 1431).
---@param s leffect.TxHashSet
---@param predicate fun(value: any): any
---@return leffect.Effect
function TxHashSet.filter(s, predicate)
  check(s, "TxHashSet.filter")
  checkFunction(predicate, "TxHashSet.filter")
  return derive(s, function(set)
    return HashSet.filter(set, predicate)
  end)
end

for _, name in ipairs({
  "add",
  "remove",
  "has",
  "size",
  "isEmpty",
  "isNonEmpty",
  "clear",
  "union",
  "intersection",
  "difference",
  "isSubset",
  "some",
  "every",
  "reduce",
  "map",
  "filter",
  "toHashSet",
}) do
  methods[name] = TxHashSet[name]
end

return TxHashSet
