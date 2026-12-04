--- TxHashMap: a HashMap in a TxRef, changed in transactions
--- (specifications/120-more-tx.md §120.5, 4.1.5's `TxHashMap` module).
---
--- ```lua
--- local stock = Effect.runSync(TxHashMap.make({ "apples", 3 }, { "pears", 0 }))
--- local sell = Effect.tx(Effect.gen(function(run)
---   local left = Option.getOrElse(run(TxHashMap.get(stock, "apples")), function() return 0 end)
---   if left == 0 then return run(Effect.txRetry) end -- waits for a restock
---   run(TxHashMap.set(stock, "apples", left - 1))
--- end))
--- ```
---
--- Its public field `ref` is the TxRef of its HashMap, as in v4. A HashMap
--- never changes once made (§118), so each change writes the new map that
--- HashMap's function returns, which shares its structure with the old one.
--- A `set` that changes nothing writes the same map: the version stays, but
--- the commit wakes the waiters (§113.3). A `remove` or `modify` of a
--- missing key writes nothing. A read is a `TxRef.get`, so `size`,
--- `isEmpty` and `isNonEmpty` wake no one.

local Effect = require("leffect.effect")
local HashMap = require("leffect.hashmap")
local Option = require("leffect.option")
local TxRef = require("leffect.txref")
local core = require("leffect.core")
local runtime = require("leffect.runtime")

local error, getmetatable, select, setmetatable, type =
  error, getmetatable, select, setmetatable, type

local describe = runtime.describe
local exitSucceed, exitVoid = core.exitSucceed, core.exitVoid
local flatMap, map = core.flatMap, core.map
local tx = Effect.tx

--- v4's `TxHashMap.Key`: a key of the map.
---@alias leffect.TxHashMap.Key any
--- v4's `TxHashMap.Value`: a value of the map.
---@alias leffect.TxHashMap.Value any
--- v4's `TxHashMap.Entry`: a pair `{ key, value }`.
---@alias leffect.TxHashMap.Entry { [1]: leffect.TxHashMap.Key, [2]: leffect.TxHashMap.Value }

---A HashMap in a TxRef, changed in transactions.
---@class leffect.TxHashMap
---@field ref leffect.TxRef The HashMap.

local methods = {}

local TxHashMapMT = { __index = methods, __name = "leffect.TxHashMap" }

local TxHashMap = {}

---@param value any
---@param name string
local function check(value, name)
  if getmetatable(value) ~= TxHashMapMT then
    error(name .. ": expected a TxHashMap, got " .. describe(value), 3)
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
local function checkNumber(value, name)
  if type(value) ~= "number" then
    error(name .. ": expected a number, got " .. describe(value), 3)
  end
end

---@param value any
---@param name string
local function checkHashMap(value, name)
  if not HashMap.isHashMap(value) then
    error(name .. ": expected a HashMap, got " .. describe(value), 3)
  end
end

--- A copy of the first `n` elements of `list`, read now, as v4's
--- `Array.from`. With `asPairs`, each element must be a pair.
---@param list any
---@param name string
---@param asPairs boolean?
---@return table
local function snapshot(list, name, asPairs)
  if type(list) ~= "table" then
    error(name .. ": expected a list, got " .. describe(list), 3)
  end
  local n = list.n or #list
  local out = { n = n }
  for i = 1, n do
    local element = list[i]
    if asPairs and type(element) ~= "table" then
      error(name .. ": expected a pair, got " .. describe(element), 3)
    end
    out[i] = element
  end
  return out
end

--- A new TxHashMap holding `hashMap`: v4's private `fromHashMap`.
---@param hashMap leffect.HashMap
---@return leffect.Effect
local function fromHashMap(hashMap)
  return map(TxRef.make(hashMap), function(ref)
    return setmetatable({ ref = ref }, TxHashMapMT)
  end)
end

--- `f(hashMap)` of the map, read in one transaction when outside one.
---@param m leffect.TxHashMap
---@param f fun(hashMap: leffect.HashMap): any
---@return leffect.Effect
local function read(m, f)
  return map(TxRef.get(m.ref), f)
end

-- Making ---------------------------------------------------------------------------

--- An effect that succeeds with a new empty TxHashMap (TxHashMap.ts 262).
---@return leffect.Effect
function TxHashMap.empty()
  return core.suspend(function()
    return fromHashMap(HashMap.empty())
  end)
end

--- An effect that succeeds with a new TxHashMap of the pairs `{ key, value }`
--- given as arguments. It reads the pairs when it runs, as in v4
--- (TxHashMap.ts 299).
---@param ... leffect.TxHashMap.Entry
---@return leffect.Effect
function TxHashMap.make(...)
  local entries = snapshot({ n = select("#", ...), ... }, "TxHashMap.make", true)
  return core.suspend(function()
    return fromHashMap(HashMap.fromIterable(entries))
  end)
end

--- An effect that succeeds with a new TxHashMap of the pairs in `list`. The
--- map is built at the call (TxHashMap.ts 343).
---@param list leffect.TxHashMap.Entry[]
---@return leffect.Effect
function TxHashMap.fromIterable(list)
  local hashMap = HashMap.fromIterable(snapshot(list, "TxHashMap.fromIterable", true))
  return fromHashMap(hashMap)
end

--- Whether `value` is a TxHashMap (TxHashMap.ts 1979).
---@param value any
---@return boolean
function TxHashMap.isTxHashMap(value)
  return getmetatable(value) == TxHashMapMT
end

-- Reading --------------------------------------------------------------------------

--- `some(value)` of the key, or `none()` (TxHashMap.ts 382).
---@param m leffect.TxHashMap
---@param key any
---@return leffect.Effect
function TxHashMap.get(m, key)
  check(m, "TxHashMap.get")
  return read(m, function(hashMap)
    return HashMap.get(hashMap, key)
  end)
end

--- `get`, with the key's hash from the caller (§118.2) (TxHashMap.ts 2027).
---@param m leffect.TxHashMap
---@param key any
---@param h number
---@return leffect.Effect
function TxHashMap.getHash(m, key, h)
  check(m, "TxHashMap.getHash")
  checkNumber(h, "TxHashMap.getHash")
  return read(m, function(hashMap)
    return HashMap.getHash(hashMap, key, h)
  end)
end

--- Whether the key is there (TxHashMap.ts 608).
---@param m leffect.TxHashMap
---@param key any
---@return leffect.Effect
function TxHashMap.has(m, key)
  check(m, "TxHashMap.has")
  return read(m, function(hashMap)
    return HashMap.has(hashMap, key)
  end)
end

--- `has`, with the key's hash from the caller (TxHashMap.ts 2180).
---@param m leffect.TxHashMap
---@param key any
---@param h number
---@return leffect.Effect
function TxHashMap.hasHash(m, key, h)
  check(m, "TxHashMap.hasHash")
  checkNumber(h, "TxHashMap.hasHash")
  return read(m, function(hashMap)
    return HashMap.hasHash(hashMap, key, h)
  end)
end

--- The number of entries. Reads only (TxHashMap.ts 883).
---@param m leffect.TxHashMap
---@return leffect.Effect
function TxHashMap.size(m)
  check(m, "TxHashMap.size")
  return read(m, HashMap.size)
end

--- Whether the map is empty. Reads only (TxHashMap.ts 918).
---@param m leffect.TxHashMap
---@return leffect.Effect
function TxHashMap.isEmpty(m)
  check(m, "TxHashMap.isEmpty")
  return read(m, HashMap.isEmpty)
end

--- Whether the map has an entry. Reads only (TxHashMap.ts 949).
---@param m leffect.TxHashMap
---@return leffect.Effect
function TxHashMap.isNonEmpty(m)
  check(m, "TxHashMap.isNonEmpty")
  return read(m, function(hashMap)
    return not HashMap.isEmpty(hashMap)
  end)
end

--- The keys, as a list with `n` (TxHashMap.ts 1319).
---@param m leffect.TxHashMap
---@return leffect.Effect
function TxHashMap.keys(m)
  check(m, "TxHashMap.keys")
  return read(m, HashMap.keys)
end

--- The values, as a list with `n` (TxHashMap.ts 1359).
---@param m leffect.TxHashMap
---@return leffect.Effect
function TxHashMap.values(m)
  check(m, "TxHashMap.values")
  return read(m, HashMap.toValues)
end

--- The pairs `{ key, value }`, as a list with `n` (TxHashMap.ts 1390).
---@param m leffect.TxHashMap
---@return leffect.Effect
function TxHashMap.entries(m)
  check(m, "TxHashMap.entries")
  return read(m, HashMap.toEntries)
end

--- `values` (TxHashMap.ts 4043).
---@param m leffect.TxHashMap
---@return leffect.Effect
function TxHashMap.toValues(m)
  check(m, "TxHashMap.toValues")
  return read(m, HashMap.toValues)
end

--- `entries` (TxHashMap.ts 4001).
---@param m leffect.TxHashMap
---@return leffect.Effect
function TxHashMap.toEntries(m)
  check(m, "TxHashMap.toEntries")
  return read(m, HashMap.toEntries)
end

--- The HashMap itself (TxHashMap.ts 1435).
---@param m leffect.TxHashMap
---@return leffect.Effect
function TxHashMap.snapshot(m)
  check(m, "TxHashMap.snapshot")
  return TxRef.get(m.ref)
end

--- `HashMap.reduce` of the map (TxHashMap.ts 2783).
---@param m leffect.TxHashMap
---@param zero any
---@param f fun(accumulator: any, value: any, key: any): any
---@return leffect.Effect
function TxHashMap.reduce(m, zero, f)
  check(m, "TxHashMap.reduce")
  checkFunction(f, "TxHashMap.reduce")
  return read(m, function(hashMap)
    return HashMap.reduce(hashMap, zero, f)
  end)
end

--- Whether `predicate(value, key)` is truthy for an entry
--- (TxHashMap.ts 3127).
---@param m leffect.TxHashMap
---@param predicate fun(value: any, key: any): any
---@return leffect.Effect
function TxHashMap.hasBy(m, predicate)
  check(m, "TxHashMap.hasBy")
  checkFunction(predicate, "TxHashMap.hasBy")
  return read(m, function(hashMap)
    return HashMap.hasBy(hashMap, predicate)
  end)
end

--- `some({ key, value })` for the first entry whose `predicate(value, key)`
--- is truthy, or `none()` (TxHashMap.ts 3260).
---@param m leffect.TxHashMap
---@param predicate fun(value: any, key: any): any
---@return leffect.Effect
function TxHashMap.findFirst(m, predicate)
  check(m, "TxHashMap.findFirst")
  checkFunction(predicate, "TxHashMap.findFirst")
  return read(m, function(hashMap)
    return HashMap.findFirst(hashMap, predicate)
  end)
end

--- Whether `predicate(value, key)` is truthy for an entry
--- (TxHashMap.ts 3389).
---@param m leffect.TxHashMap
---@param predicate fun(value: any, key: any): any
---@return leffect.Effect
function TxHashMap.some(m, predicate)
  check(m, "TxHashMap.some")
  checkFunction(predicate, "TxHashMap.some")
  return read(m, function(hashMap)
    return HashMap.some(hashMap, predicate)
  end)
end

--- Whether `predicate(value, key)` is truthy for every entry
--- (TxHashMap.ts 3523).
---@param m leffect.TxHashMap
---@param predicate fun(value: any, key: any): any
---@return leffect.Effect
function TxHashMap.every(m, predicate)
  check(m, "TxHashMap.every")
  checkFunction(predicate, "TxHashMap.every")
  return read(m, function(hashMap)
    return HashMap.every(hashMap, predicate)
  end)
end

-- Changing -------------------------------------------------------------------------

--- Writes `HashMap.set` of the map (TxHashMap.ts 491).
---@param m leffect.TxHashMap
---@param key any
---@param value any
---@return leffect.Effect
function TxHashMap.set(m, key, value)
  check(m, "TxHashMap.set")
  return TxRef.update(m.ref, function(hashMap)
    return HashMap.set(hashMap, key, value)
  end)
end

--- Removes the key, and succeeds with true. If the key is missing, it
--- writes nothing, and succeeds with false (TxHashMap.ts 718).
---@param m leffect.TxHashMap
---@param key any
---@return leffect.Effect
function TxHashMap.remove(m, key)
  check(m, "TxHashMap.remove")
  return tx(flatMap(TxRef.get(m.ref), function(hashMap)
    if not HashMap.has(hashMap, key) then
      return exitSucceed(false)
    end
    return map(TxRef.set(m.ref, HashMap.remove(hashMap, key)), function()
      return true
    end)
  end))
end

--- Writes a new empty map, made at the call, as in v4 (TxHashMap.ts 848).
---@param m leffect.TxHashMap
---@return leffect.Effect
function TxHashMap.clear(m)
  check(m, "TxHashMap.clear")
  local empty = HashMap.empty()
  return TxRef.set(m.ref, empty)
end

--- If the key is there, writes the value `f(value)`, and succeeds with
--- `some` of the old value. Otherwise it writes nothing, and succeeds with
--- `none()` (TxHashMap.ts 1001).
---@param m leffect.TxHashMap
---@param key any
---@param f fun(value: any): any
---@return leffect.Effect
function TxHashMap.modify(m, key, f)
  check(m, "TxHashMap.modify")
  checkFunction(f, "TxHashMap.modify")
  return tx(flatMap(TxRef.get(m.ref), function(hashMap)
    local current = HashMap.get(hashMap, key)
    if current._tag == "Some" then
      local new = f(current.value)
      return map(TxRef.set(m.ref, HashMap.set(hashMap, key, new)), function()
        return current
      end)
    end
    return exitSucceed(Option.none())
  end))
end

--- `f` gets the key's Option. `some(v)` writes `v`, and `none()` removes
--- the key if it is there. Otherwise it writes nothing (TxHashMap.ts 1166).
---@param m leffect.TxHashMap
---@param key any
---@param f fun(current: leffect.Option): leffect.Option
---@return leffect.Effect
function TxHashMap.modifyAt(m, key, f)
  check(m, "TxHashMap.modifyAt")
  checkFunction(f, "TxHashMap.modifyAt")
  return tx(flatMap(TxRef.get(m.ref), function(hashMap)
    local current = HashMap.get(hashMap, key)
    local new = f(current)
    if not Option.isOption(new) then
      error("TxHashMap.modifyAt: f must return an Option, got " .. describe(new), 0)
    end
    if new._tag == "Some" then
      return TxRef.set(m.ref, HashMap.set(hashMap, key, new.value))
    elseif current._tag == "Some" then
      return TxRef.set(m.ref, HashMap.remove(hashMap, key))
    end
    return exitVoid
  end))
end

--- Writes the union of the map with `other`, a HashMap, whose values win
--- (TxHashMap.ts 1485).
---@param m leffect.TxHashMap
---@param other leffect.HashMap
---@return leffect.Effect
function TxHashMap.union(m, other)
  check(m, "TxHashMap.union")
  checkHashMap(other, "TxHashMap.union")
  return TxRef.update(m.ref, function(hashMap)
    return HashMap.union(hashMap, other)
  end)
end

--- Writes the map without the keys of `keys`, a list copied at the call
--- (TxHashMap.ts 1635).
---@param m leffect.TxHashMap
---@param keys table
---@return leffect.Effect
function TxHashMap.removeMany(m, keys)
  check(m, "TxHashMap.removeMany")
  local copy = snapshot(keys, "TxHashMap.removeMany")
  return TxRef.update(m.ref, function(hashMap)
    return HashMap.removeMany(hashMap, copy)
  end)
end

--- Writes the map with the pairs of `entries` set, a list copied at the
--- call (TxHashMap.ts 1803).
---@param m leffect.TxHashMap
---@param entries leffect.TxHashMap.Entry[]
---@return leffect.Effect
function TxHashMap.setMany(m, entries)
  check(m, "TxHashMap.setMany")
  local copy = snapshot(entries, "TxHashMap.setMany", true)
  return TxRef.update(m.ref, function(hashMap)
    return HashMap.setMany(hashMap, copy)
  end)
end

-- Deriving -------------------------------------------------------------------------

--- In one transaction, a new TxHashMap of `f(hashMap)` of the map.
---@param m leffect.TxHashMap
---@param f fun(hashMap: leffect.HashMap): leffect.HashMap
---@return leffect.Effect
local function derive(m, f)
  return tx(flatMap(TxRef.get(m.ref), function(hashMap)
    return fromHashMap(f(hashMap))
  end))
end

--- A new TxHashMap with the values `f(value, key)` (TxHashMap.ts 2346).
---@param m leffect.TxHashMap
---@param f fun(value: any, key: any): any
---@return leffect.Effect
function TxHashMap.map(m, f)
  check(m, "TxHashMap.map")
  checkFunction(f, "TxHashMap.map")
  return derive(m, function(hashMap)
    return HashMap.map(hashMap, f)
  end)
end

--- A new TxHashMap of the entries whose `predicate(value, key)` is truthy
--- (TxHashMap.ts 2510).
---@param m leffect.TxHashMap
---@param predicate fun(value: any, key: any): any
---@return leffect.Effect
function TxHashMap.filter(m, predicate)
  check(m, "TxHashMap.filter")
  checkFunction(predicate, "TxHashMap.filter")
  return derive(m, function(hashMap)
    return HashMap.filter(hashMap, predicate)
  end)
end

--- A new TxHashMap of the success values of `f(value, key)`, a Result
--- (TxHashMap.ts 2949).
---@param m leffect.TxHashMap
---@param f fun(value: any, key: any): leffect.Result
---@return leffect.Effect
function TxHashMap.filterMap(m, f)
  check(m, "TxHashMap.filterMap")
  checkFunction(f, "TxHashMap.filterMap")
  return derive(m, function(hashMap)
    return HashMap.filterMap(hashMap, f)
  end)
end

--- A new TxHashMap of the values inside the values that are `some`
--- (TxHashMap.ts 3960).
---@param m leffect.TxHashMap
---@return leffect.Effect
function TxHashMap.compact(m)
  check(m, "TxHashMap.compact")
  return derive(m, HashMap.compact)
end

--- Runs the effects `f(value, key)` one at a time, in the map's order. It
--- makes no transaction of its own: outside one, the read is a transaction
--- and the effects run after it; inside one, they join it
--- (TxHashMap.ts 3650).
---@param m leffect.TxHashMap
---@param f fun(value: any, key: any): leffect.Effect
---@return leffect.Effect
function TxHashMap.forEach(m, f)
  check(m, "TxHashMap.forEach")
  checkFunction(f, "TxHashMap.forEach")
  return flatMap(TxRef.get(m.ref), function(hashMap)
    local entries = HashMap.toEntries(hashMap)
    local function step(i)
      if i > entries.n then
        return exitVoid
      end
      local pair = entries[i]
      local effect = f(pair[2], pair[1])
      if not core.isEffect(effect) then
        error("TxHashMap.forEach: f must return an effect, got " .. describe(effect), 0)
      end
      return flatMap(effect, function()
        return step(i + 1)
      end)
    end
    return step(1)
  end)
end

--- In one transaction, a new TxHashMap with, for each entry in order, the
--- entries of the TxHashMap that `f(value, key)` succeeds with
--- (TxHashMap.ts 3785).
---@param m leffect.TxHashMap
---@param f fun(value: any, key: any): leffect.Effect
---@return leffect.Effect
function TxHashMap.flatMap(m, f)
  check(m, "TxHashMap.flatMap")
  checkFunction(f, "TxHashMap.flatMap")
  return tx(flatMap(TxRef.get(m.ref), function(hashMap)
    return flatMap(fromHashMap(HashMap.empty()), function(result)
      local entries = HashMap.toEntries(hashMap)
      local function step(i)
        if i > entries.n then
          return exitSucceed(result)
        end
        local pair = entries[i]
        local effect = f(pair[2], pair[1])
        if not core.isEffect(effect) then
          error("TxHashMap.flatMap: f must return an effect, got " .. describe(effect), 0)
        end
        return flatMap(effect, function(other)
          if getmetatable(other) ~= TxHashMapMT then
            error(
              "TxHashMap.flatMap: f's effect must succeed with a TxHashMap, got " .. describe(other),
              0
            )
          end
          return flatMap(TxRef.get(other.ref), function(otherMap)
            local added = HashMap.toEntries(otherMap)
            return flatMap(
              TxRef.update(result.ref, function(current)
                return HashMap.setMany(current, added)
              end),
              function()
                return step(i + 1)
              end
            )
          end)
        end)
      end
      return step(1)
    end)
  end))
end

for _, name in ipairs({
  "get",
  "getHash",
  "has",
  "hasHash",
  "set",
  "remove",
  "clear",
  "size",
  "isEmpty",
  "isNonEmpty",
  "modify",
  "modifyAt",
  "keys",
  "values",
  "entries",
  "toValues",
  "toEntries",
  "snapshot",
  "union",
  "removeMany",
  "setMany",
  "map",
  "filter",
  "filterMap",
  "compact",
  "reduce",
  "hasBy",
  "findFirst",
  "some",
  "every",
  "forEach",
  "flatMap",
}) do
  methods[name] = TxHashMap[name]
end

return TxHashMap
