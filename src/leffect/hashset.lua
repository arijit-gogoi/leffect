--- HashSet: an immutable set whose elements compare with Equal and hash with
--- Hash (specifications/118-hashmap.md §119, 4.1.5's `HashSet` module).
---
--- ```lua
--- local s = HashSet.make("a", "b")
--- s:add("c"):has("c") --> true
--- ```
---
--- A HashSet is a HashMap from each element to `true` (internal/hashSet.ts
--- 55), so its elements compare, hash and visit in the order that HashMap
--- keys do (§118.1). It is data, not an effect, and has no mutation mode.

local Hash = require("leffect.hash")
local HashMap = require("leffect.hashmap")
local fmt = require("leffect.format")

local concat, error, getmetatable, select, setmetatable, type =
  table.concat, error, getmetatable, select, setmetatable, type

--- v4's `HashSet.Value`: an element of the set.
---@alias leffect.HashSet.Value any

---@class leffect.HashSet
---@field _map leffect.HashMap Private: the map from each element to true.
---@field add fun(self: leffect.HashSet, value: any): leffect.HashSet
---@field remove fun(self: leffect.HashSet, value: any): leffect.HashSet
---@field has fun(self: leffect.HashSet, value: any): boolean
---@field size fun(self: leffect.HashSet): integer
---@field isEmpty fun(self: leffect.HashSet): boolean
---@field union fun(self: leffect.HashSet, that: leffect.HashSet): leffect.HashSet
---@field intersection fun(self: leffect.HashSet, that: leffect.HashSet): leffect.HashSet
---@field difference fun(self: leffect.HashSet, that: leffect.HashSet): leffect.HashSet
---@field isSubset fun(self: leffect.HashSet, that: leffect.HashSet): boolean
---@field map fun(self: leffect.HashSet, f: fun(value: any): any): leffect.HashSet
---@field filter fun(self: leffect.HashSet, predicate: fun(value: any): any): leffect.HashSet
---@field some fun(self: leffect.HashSet, predicate: fun(value: any): any): boolean
---@field every fun(self: leffect.HashSet, predicate: fun(value: any): any): boolean
---@field reduce fun(self: leffect.HashSet, zero: any, f: fun(accumulator: any, value: any): any): any
---@field toValues fun(self: leffect.HashSet): table

local HashSet = {}

local HashSetMT = { __name = "leffect.HashSet" }

local SEED = Hash.string("HashSet")

local mapEmpty, mapSet, mapRemove, mapHas = HashMap.empty, HashMap.set, HashMap.remove, HashMap.has
local mapSize, mapKeys, mapSome, mapEvery = HashMap.size, HashMap.keys, HashMap.some, HashMap.every

---@param map leffect.HashMap
---@return leffect.HashSet
local function wrap(map)
  return setmetatable({ _map = map }, HashSetMT)
end

local function isHashSet(value)
  return getmetatable(value) == HashSetMT
end

local function check(s, name)
  if getmetatable(s) ~= HashSetMT then
    error(name .. ": expected a HashSet, got " .. fmt.format(s), 3)
  end
end

local function checkFunction(f, name)
  if type(f) ~= "function" then
    error(name .. ": expected a function, got " .. fmt.format(f), 3)
  end
end

--- A set of `list[1]` to `list[n]`.
---@param list table
---@param n integer
---@return leffect.HashSet
local function build(list, n)
  local map = mapEmpty()
  for i = 1, n do
    map = mapSet(map, list[i], true)
  end
  return wrap(map)
end

-- Constructors and guards ------------------------------------------------------

--- A new empty set (HashSet.ts 132).
---@return leffect.HashSet
function HashSet.empty()
  return wrap(mapEmpty())
end

--- A set of the arguments, nil among them (HashSet.ts 153).
---@param ... any
---@return leffect.HashSet
function HashSet.make(...)
  return build({ ... }, select("#", ...))
end

--- A set of the elements of `list`, counted with `n` or `#` (HashSet.ts 176).
---@param list table
---@return leffect.HashSet
function HashSet.fromIterable(list)
  if type(list) ~= "table" then
    error("HashSet.fromIterable: expected a list, got " .. fmt.format(list), 2)
  end
  return build(list, list.n or #list)
end

--- Whether `value` is a HashSet (HashSet.ts 198).
---@param value any
---@return boolean
function HashSet.isHashSet(value)
  return isHashSet(value)
end

-- Elements -----------------------------------------------------------------------

--- A set with `value`: the set itself if `value` is there (HashSet.ts 266).
---@param s leffect.HashSet
---@param value any
---@return leffect.HashSet
function HashSet.add(s, value)
  check(s, "HashSet.add")
  local map = s._map
  if mapHas(map, value) then
    return s
  end
  return wrap(mapSet(map, value, true))
end

--- A set without `value`: the set itself if `value` isn't there (HashSet.ts
--- 456).
---@param s leffect.HashSet
---@param value any
---@return leffect.HashSet
function HashSet.remove(s, value)
  check(s, "HashSet.remove")
  local map = s._map
  if mapHas(map, value) then
    return wrap(mapRemove(map, value))
  end
  return s
end

--- Whether `value` is there (HashSet.ts 355).
---@param s leffect.HashSet
---@param value any
---@return boolean
function HashSet.has(s, value)
  check(s, "HashSet.has")
  return mapHas(s._map, value)
end

--- The number of elements (HashSet.ts 529).
---@param s leffect.HashSet
---@return integer
function HashSet.size(s)
  check(s, "HashSet.size")
  return mapSize(s._map)
end

--- Whether the set has no element (HashSet.ts 548).
---@param s leffect.HashSet
---@return boolean
function HashSet.isEmpty(s)
  check(s, "HashSet.isEmpty")
  return mapSize(s._map) == 0
end

--- A list of the elements, with `n`. Not in v4, whose sets are iterable
--- (decision 197).
---@param s leffect.HashSet
---@return table
function HashSet.toValues(s)
  check(s, "HashSet.toValues")
  return mapKeys(s._map)
end

-- Sets of sets -------------------------------------------------------------------

--- The elements of both: always a new set (HashSet.ts 565).
---@param s leffect.HashSet
---@param that leffect.HashSet
---@return leffect.HashSet
function HashSet.union(s, that)
  check(s, "HashSet.union")
  check(that, "HashSet.union")
  local map = s._map
  local values = mapKeys(that._map)
  for i = 1, values.n do
    map = mapSet(map, values[i], true)
  end
  return wrap(map)
end

--- The elements of `s` that `that` has, in `s`'s order (HashSet.ts 618).
---@param s leffect.HashSet
---@param that leffect.HashSet
---@return leffect.HashSet
function HashSet.intersection(s, that)
  check(s, "HashSet.intersection")
  check(that, "HashSet.intersection")
  local map, other = mapEmpty(), that._map
  local values = mapKeys(s._map)
  for i = 1, values.n do
    local value = values[i]
    if mapHas(other, value) then
      map = mapSet(map, value, true)
    end
  end
  return wrap(map)
end

--- The elements of `s` that `that` doesn't have (HashSet.ts 671).
---@param s leffect.HashSet
---@param that leffect.HashSet
---@return leffect.HashSet
function HashSet.difference(s, that)
  check(s, "HashSet.difference")
  check(that, "HashSet.difference")
  local map, other = mapEmpty(), that._map
  local values = mapKeys(s._map)
  for i = 1, values.n do
    local value = values[i]
    if not mapHas(other, value) then
      map = mapSet(map, value, true)
    end
  end
  return wrap(map)
end

--- Whether `that` has every element of `s` (HashSet.ts 731).
---@param s leffect.HashSet
---@param that leffect.HashSet
---@return boolean
function HashSet.isSubset(s, that)
  check(s, "HashSet.isSubset")
  check(that, "HashSet.isSubset")
  local other = that._map
  return mapEvery(s._map, function(_, value)
    return mapHas(other, value)
  end)
end

-- Folding and building -------------------------------------------------------------

--- A set of the values `f(value)`: equal values become one element
--- (HashSet.ts 806).
---@param s leffect.HashSet
---@param f fun(value: any): any
---@return leffect.HashSet
function HashSet.map(s, f)
  check(s, "HashSet.map")
  checkFunction(f, "HashSet.map")
  local map = mapEmpty()
  local values = mapKeys(s._map)
  for i = 1, values.n do
    map = mapSet(map, f(values[i]), true)
  end
  return wrap(map)
end

--- A set of the elements for which `predicate(value)` is truthy (HashSet.ts
--- 875).
---@param s leffect.HashSet
---@param predicate fun(value: any): any
---@return leffect.HashSet
function HashSet.filter(s, predicate)
  check(s, "HashSet.filter")
  checkFunction(predicate, "HashSet.filter")
  local map = mapEmpty()
  local values = mapKeys(s._map)
  for i = 1, values.n do
    local value = values[i]
    if predicate(value) then
      map = mapSet(map, value, true)
    end
  end
  return wrap(map)
end

--- Whether `predicate(value)` is truthy for an element (HashSet.ts 971).
---@param s leffect.HashSet
---@param predicate fun(value: any): any
---@return boolean
function HashSet.some(s, predicate)
  check(s, "HashSet.some")
  checkFunction(predicate, "HashSet.some")
  return mapSome(s._map, function(_, value)
    return predicate(value)
  end)
end

--- Whether `predicate(value)` is truthy for every element (HashSet.ts 1039).
---@param s leffect.HashSet
---@param predicate fun(value: any): any
---@return boolean
function HashSet.every(s, predicate)
  check(s, "HashSet.every")
  checkFunction(predicate, "HashSet.every")
  return mapEvery(s._map, function(_, value)
    return predicate(value)
  end)
end

--- Folds `f(accumulator, value)` over the elements, from `zero` (HashSet.ts
--- 1103).
---@param s leffect.HashSet
---@param zero any
---@param f fun(accumulator: any, value: any): any
---@return any
function HashSet.reduce(s, zero, f)
  check(s, "HashSet.reduce")
  checkFunction(f, "HashSet.reduce")
  local acc = zero
  local values = mapKeys(s._map)
  for i = 1, values.n do
    acc = f(acc, values[i])
  end
  return acc
end

-- Equality, hash, text, methods ----------------------------------------------------

HashSetMT.__equals = function(self, that)
  if not isHashSet(that) or mapSize(self._map) ~= mapSize(that._map) then
    return false
  end
  local other = that._map
  return mapEvery(self._map, function(_, value)
    return mapHas(other, value)
  end)
end

HashSetMT.__hash = function(self)
  return Hash.combine(SEED, Hash.hash(self._map))
end

HashSetMT.__tostring = function(self)
  local values = mapKeys(self._map)
  local parts = {}
  for i = 1, values.n do
    parts[i] = fmt.format(values[i])
  end
  return "HashSet([" .. concat(parts, ",") .. "])"
end

local methods = {}
for _, name in ipairs({
  "add",
  "remove",
  "has",
  "size",
  "isEmpty",
  "union",
  "intersection",
  "difference",
  "isSubset",
  "map",
  "filter",
  "some",
  "every",
  "reduce",
  "toValues",
}) do
  methods[name] = HashSet[name]
end
HashSetMT.__index = methods

return HashSet
