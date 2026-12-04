--- HashMap: an immutable map whose keys compare with Equal and hash with Hash
--- (specifications/118-hashmap.md §118, 4.1.5's `HashMap` module).
---
--- ```lua
--- local m = HashMap.make({ "a", 1 }, { "b", 2 })
--- m:set("c", 3):get("c") --> some(3)
--- ```
---
--- A HashMap is data, not an effect, as Option is. Each change returns a new
--- map, which shares most of its nodes with the old one, except in mutation
--- mode (§118.4). It is v4's hash array mapped trie, written without bitwise
--- operators (§118.1, decision 196). Entries are pairs `{ key, value }`, and
--- a key or a value may be nil.

local Equal = require("leffect.equal")
local Hash = require("leffect.hash")
local Option = require("leffect.option")
local Result = require("leffect.result")
local fmt = require("leffect.format")

local concat, error, floor, fmod, getmetatable, select, setmetatable, type =
  table.concat, error, math.floor, math.fmod, getmetatable, select, setmetatable, type

local equals, same = Equal.equals, Equal._same
local hash, hashNumber, combine = Hash.hash, Hash.number, Hash.combine
local some, none, isOption, isResult = Option.some, Option.none, Option.isOption, Result.isResult

--- v4's `HashMap.UpdateFn`: gets the current Option, returns the new one.
---@alias leffect.HashMap.UpdateFn fun(current: leffect.Option): leffect.Option
--- v4's `HashMap.Key`: a key of the map.
---@alias leffect.HashMap.Key any
--- v4's `HashMap.Value`: a value of the map.
---@alias leffect.HashMap.Value any
--- v4's `HashMap.Entry`: a pair `{ key, value }`.
---@alias leffect.HashMap.Entry { [1]: leffect.HashMap.Key, [2]: leffect.HashMap.Value }

---@class leffect.HashMap
---@field _root table? Private: the trie's root node, nil when empty.
---@field _size integer Private: the number of entries.
---@field _edit integer? Private: the mutation's token, nil outside mutation mode.
---@field size fun(self: leffect.HashMap): integer
---@field isEmpty fun(self: leffect.HashMap): boolean
---@field get fun(self: leffect.HashMap, key: any): leffect.Option
---@field getHash fun(self: leffect.HashMap, key: any, hash: number): leffect.Option
---@field getUnsafe fun(self: leffect.HashMap, key: any): any
---@field has fun(self: leffect.HashMap, key: any): boolean
---@field hasHash fun(self: leffect.HashMap, key: any, hash: number): boolean
---@field hasBy fun(self: leffect.HashMap, predicate: fun(value: any, key: any): any): boolean
---@field set fun(self: leffect.HashMap, key: any, value: any): leffect.HashMap
---@field remove fun(self: leffect.HashMap, key: any): leffect.HashMap
---@field removeMany fun(self: leffect.HashMap, keys: table): leffect.HashMap
---@field setMany fun(self: leffect.HashMap, entries: table): leffect.HashMap
---@field modify fun(self: leffect.HashMap, key: any, f: fun(value: any): any): leffect.HashMap
---@field modifyAt fun(self: leffect.HashMap, key: any, f: leffect.HashMap.UpdateFn): leffect.HashMap
---@field modifyHash fun(self: leffect.HashMap, key: any, hash: number, f: leffect.HashMap.UpdateFn): leffect.HashMap
---@field union fun(self: leffect.HashMap, that: leffect.HashMap): leffect.HashMap
---@field keys fun(self: leffect.HashMap): table
---@field values fun(self: leffect.HashMap): table
---@field entries fun(self: leffect.HashMap): table
---@field toValues fun(self: leffect.HashMap): table
---@field toEntries fun(self: leffect.HashMap): table
---@field forEach fun(self: leffect.HashMap, f: fun(value: any, key: any))
---@field reduce fun(self: leffect.HashMap, zero: any, f: fun(accumulator: any, value: any, key: any): any): any
---@field map fun(self: leffect.HashMap, f: fun(value: any, key: any): any): leffect.HashMap
---@field flatMap fun(self: leffect.HashMap, f: fun(value: any, key: any): leffect.HashMap): leffect.HashMap
---@field filter fun(self: leffect.HashMap, predicate: fun(value: any, key: any): any): leffect.HashMap
---@field filterMap fun(self: leffect.HashMap, f: fun(value: any, key: any): leffect.Result): leffect.HashMap
---@field compact fun(self: leffect.HashMap): leffect.HashMap
---@field findFirst fun(self: leffect.HashMap, predicate: fun(value: any, key: any): any): leffect.Option
---@field some fun(self: leffect.HashMap, predicate: fun(value: any, key: any): any): boolean
---@field every fun(self: leffect.HashMap, predicate: fun(value: any, key: any): any): boolean
---@field beginMutation fun(self: leffect.HashMap): leffect.HashMap
---@field endMutation fun(self: leffect.HashMap): leffect.HashMap
---@field mutate fun(self: leffect.HashMap, f: fun(mutable: leffect.HashMap)): leffect.HashMap

local HashMap = {}

local HashMapMT = { __name = "leffect.HashMap" }

local P = 2147483647
local SEED = Hash.string("HashMap")

-- 32^d, for the levels d = 0 to 6 of the trie (§118.1).
local SCALE = { 1, 32, 1024, 32768, 1048576, 33554432, 1073741824 }
-- v4's MAX_INDEX_NODE and MIN_ARRAY_NODE: a packed branch becomes a 32-slot
-- one past 16 children, and a 32-slot branch a packed one below 8.
local MAX_PACKED, MIN_WIDE = 16, 8

local LEAF, BUCKET, BRANCH = 1, 2, 3

-- The last mutation's token: each `beginMutation` takes the next one.
local lastToken = 0

-- Nodes ------------------------------------------------------------------------
--
-- A leaf is `{ kind = LEAF, edit, hash, key, value }`. A bucket is
-- `{ kind = BUCKET, edit, hash, entries }`, with two pairs or more in the
-- order they arrived. A branch is `{ kind = BRANCH, edit, count, wide }`,
-- with its children under the slots 1 to 32: the fragment plus 1. `wide`
-- says whether it stands for v4's 32-slot kind or for the packed one
-- (§118.1). `edit` is the token of the mutation that made the node, or nil.

--- The slot, from 1 to 32, of hash `h` at level `depth` (§118.1).
---@param h number
---@param depth integer
---@return integer
local function slot(h, depth)
  return floor(h / SCALE[depth + 1]) % 32 + 1
end

--- Whether a change under the token `edit` may change `node` in place: only
--- if the same mutation made it.
---@param node table
---@param edit integer?
---@return boolean
local function canEdit(node, edit)
  return edit ~= nil and node.edit == edit
end

local function newLeaf(edit, h, key, value)
  return { kind = LEAF, edit = edit, hash = h, key = key, value = value }
end

local function newBucket(edit, h, entries)
  return { kind = BUCKET, edit = edit, hash = h, entries = entries }
end

--- A new branch with the children of `node`.
local function copyBranch(node, edit, wide)
  local out = { kind = BRANCH, edit = edit, count = node.count, wide = wide }
  for i = 1, 32 do
    out[i] = node[i]
  end
  return out
end

--- v4's mergeLeaves: a branch at `depth` that holds two nodes of different
--- hashes, with as many branches below it as their hashes share fragments.
local function merge(edit, depth, h1, node1, h2, node2)
  local branch = { kind = BRANCH, edit = edit, count = 1, wide = false }
  local s1, s2 = slot(h1, depth), slot(h2, depth)
  if s1 == s2 then
    branch[s1] = merge(edit, depth + 1, h1, node1, h2, node2)
  else
    branch[s1], branch[s2] = node1, node2
    branch.count = 2
  end
  return branch
end

local insert

---@return table node
---@return boolean added
local function setLeaf(node, edit, depth, h, key, value)
  if node.hash == h and equals(node.key, key) then
    if same(node.value, value) then
      return node, false
    elseif canEdit(node, edit) then
      -- In place, the leaf keeps its key (§118.4).
      node.value = value
      return node, false
    end
    return newLeaf(edit, h, key, value), false
  elseif node.hash == h then
    return newBucket(edit, h, { { node.key, node.value }, { key, value } }), true
  end
  return merge(edit, depth, node.hash, node, h, newLeaf(edit, h, key, value)), true
end

---@return table node
---@return boolean added
local function setBucket(node, edit, depth, h, key, value)
  if node.hash ~= h then
    return merge(edit, depth, node.hash, node, h, newLeaf(edit, h, key, value)), true
  end
  local entries = node.entries
  local n = #entries
  for i = 1, n do
    local entry = entries[i]
    if equals(entry[1], key) then
      if same(entry[2], value) then
        return node, false
      elseif canEdit(node, edit) then
        entries[i] = { key, value }
        return node, false
      end
      local copy = {}
      for j = 1, n do
        copy[j] = entries[j]
      end
      copy[i] = { key, value }
      return newBucket(edit, h, copy), false
    end
  end
  if canEdit(node, edit) then
    entries[n + 1] = { key, value }
    return node, true
  end
  local copy = {}
  for j = 1, n do
    copy[j] = entries[j]
  end
  copy[n + 1] = { key, value }
  return newBucket(edit, h, copy), true
end

---@return table node
---@return boolean added
local function setBranch(node, edit, depth, h, key, value)
  local s = slot(h, depth)
  local child = node[s]
  if child ~= nil then
    local newChild, added = insert(child, edit, depth + 1, h, key, value)
    if newChild == child then
      return node, added
    elseif canEdit(node, edit) then
      node[s] = newChild
      return node, added
    end
    local copy = copyBranch(node, edit, node.wide)
    copy[s] = newChild
    return copy, added
  end
  local leaf = newLeaf(edit, h, key, value)
  local count = node.count + 1
  if canEdit(node, edit) then
    node[s] = leaf
    node.count = count
    if not node.wide and count > MAX_PACKED then
      -- v4 changes the branch in place, then replaces it by a 32-slot one.
      return copyBranch(node, edit, true), true
    end
    return node, true
  end
  local copy = copyBranch(node, edit, node.wide or count > MAX_PACKED)
  copy[s] = leaf
  copy.count = count
  return copy, true
end

--- Sets `key` to `value` under `node`, which may be nil.
---@return table node
---@return boolean added
function insert(node, edit, depth, h, key, value)
  if node == nil then
    return newLeaf(edit, h, key, value), true
  end
  local kind = node.kind
  if kind == LEAF then
    return setLeaf(node, edit, depth, h, key, value)
  elseif kind == BUCKET then
    return setBucket(node, edit, depth, h, key, value)
  end
  return setBranch(node, edit, depth, h, key, value)
end

local delete

---@return table? node
---@return boolean removed
local function removeBucket(node, edit, h, key)
  if node.hash ~= h then
    return node, false
  end
  local entries = node.entries
  local n = #entries
  local index
  for i = 1, n do
    if equals(entries[i][1], key) then
      index = i
      break
    end
  end
  if index == nil then
    return node, false
  elseif n == 2 then
    -- A bucket left with one entry becomes a new leaf.
    local rest = entries[3 - index]
    return newLeaf(edit, h, rest[1], rest[2]), true
  elseif canEdit(node, edit) then
    for i = index, n - 1 do
      entries[i] = entries[i + 1]
    end
    entries[n] = nil
    return node, true
  end
  local copy = {}
  for i = 1, n do
    if i ~= index then
      copy[#copy + 1] = entries[i]
    end
  end
  return newBucket(edit, h, copy), true
end

---@return table? node
---@return boolean removed
local function removeBranch(node, edit, depth, h, key)
  local s = slot(h, depth)
  local child = node[s]
  if child == nil then
    return node, false
  end
  local newChild, removed = delete(child, edit, depth + 1, h, key)
  if not removed then
    return node, false
  elseif newChild == nil then
    local count = node.count - 1
    if node.wide then
      if count < MIN_WIDE then
        -- v4 replaces the branch by a packed one, and leaves it as it was.
        local copy = copyBranch(node, edit, false)
        copy[s] = nil
        copy.count = count
        return copy, true
      end
    elseif count == 0 then
      return nil, true
    elseif count == 1 then
      -- A branch left with one leaf becomes that leaf.
      for i = 1, 32 do
        local rest = node[i]
        if i ~= s and rest ~= nil then
          if rest.kind == LEAF then
            return rest, true
          end
          break
        end
      end
    end
    if canEdit(node, edit) then
      node[s] = nil
      node.count = count
      return node, true
    end
    local copy = copyBranch(node, edit, node.wide)
    copy[s] = nil
    copy.count = count
    return copy, true
  elseif newChild == child then
    return node, true
  elseif canEdit(node, edit) then
    node[s] = newChild
    return node, true
  end
  local copy = copyBranch(node, edit, node.wide)
  copy[s] = newChild
  return copy, true
end

--- Removes `key` under `node`.
---@return table? node
---@return boolean removed
function delete(node, edit, depth, h, key)
  local kind = node.kind
  if kind == LEAF then
    if node.hash == h and equals(node.key, key) then
      return nil, true
    end
    return node, false
  elseif kind == BUCKET then
    return removeBucket(node, edit, h, key)
  end
  return removeBranch(node, edit, depth, h, key)
end

--- Whether `key` is under `node`, and its value.
---@param node table?
---@param h number
---@param key any
---@return boolean found
---@return any value
local function find(node, h, key)
  local depth = 0
  while node ~= nil do
    local kind = node.kind
    if kind == LEAF then
      if node.hash == h and equals(node.key, key) then
        return true, node.value
      end
      return false
    elseif kind == BUCKET then
      if node.hash == h then
        local entries = node.entries
        for i = 1, #entries do
          local entry = entries[i]
          if equals(entry[1], key) then
            return true, entry[2]
          end
        end
      end
      return false
    end
    node = node[slot(h, depth)]
    depth = depth + 1
  end
  return false
end

--- Calls `f(key, value)` for each entry under `node`, in the trie's order
--- (§118.1), until `f` returns a truthy value. Returns whether it did.
---@param node table?
---@param f fun(key: any, value: any): any
---@return boolean
local function walk(node, f)
  if node == nil then
    return false
  end
  local kind = node.kind
  if kind == LEAF then
    return f(node.key, node.value) and true or false
  elseif kind == BUCKET then
    local entries = node.entries
    for i = 1, #entries do
      local entry = entries[i]
      if f(entry[1], entry[2]) then
        return true
      end
    end
    return false
  end
  for i = 1, 32 do
    local child = node[i]
    if child ~= nil and walk(child, f) then
      return true
    end
  end
  return false
end

-- Maps -------------------------------------------------------------------------

---@param root table?
---@param size integer
---@param edit integer?
---@return leffect.HashMap
local function makeMap(root, size, edit)
  return setmetatable({ _root = root, _size = size, _edit = edit }, HashMapMT)
end

local function isHashMap(value)
  return getmetatable(value) == HashMapMT
end

local function check(m, name)
  if getmetatable(m) ~= HashMapMT then
    error(name .. ": expected a HashMap, got " .. fmt.format(m), 3)
  end
end

local function checkFunction(f, name)
  if type(f) ~= "function" then
    error(name .. ": expected a function, got " .. fmt.format(f), 3)
  end
end

local function checkList(list, name)
  if type(list) ~= "table" then
    error(name .. ": expected a list, got " .. fmt.format(list), 3)
  end
end

local function checkPair(pair, name)
  if type(pair) ~= "table" then
    error(name .. ": expected a pair, got " .. fmt.format(pair), 3)
  end
end

local function checkHash(h, name)
  if type(h) ~= "number" then
    error(name .. ": expected a number, got " .. fmt.format(h), 3)
  end
end

--- v4's setHash: in mutation mode, changes `m` and returns it.
---@param m leffect.HashMap
---@param key any
---@param h number
---@param value any
---@return leffect.HashMap
local function setHashed(m, key, h, value)
  local edit = m._edit
  local root, added = insert(m._root, edit, 0, h, key, value)
  if edit ~= nil then
    m._root = root
    if added then
      m._size = m._size + 1
    end
    return m
  elseif root == m._root then
    return m
  end
  return makeMap(root, added and m._size + 1 or m._size, nil)
end

--- v4's removeHash: in mutation mode, changes `m` and returns it.
---@param m leffect.HashMap
---@param key any
---@param h number
---@return leffect.HashMap
local function removeHashed(m, key, h)
  local root = m._root
  if root == nil then
    return m
  end
  local edit = m._edit
  local newRoot, removed = delete(root, edit, 0, h, key)
  if not removed then
    return m
  elseif edit ~= nil then
    m._root = newRoot
    m._size = m._size - 1
    return m
  end
  -- Without its last key, a new empty map (§118.2).
  return makeMap(newRoot, m._size - 1, nil)
end

--- A map of the pairs `list[1]` to `list[n]`, outside mutation mode.
---@param list table
---@param n integer
---@param name string
---@return leffect.HashMap
local function build(list, n, name)
  local root, size = nil, 0
  for i = 1, n do
    local pair = list[i]
    if type(pair) ~= "table" then
      error(name .. ": expected a pair, got " .. fmt.format(pair), 3)
    end
    local key = pair[1]
    local added
    root, added = insert(root, nil, 0, hash(key), key, pair[2])
    if added then
      size = size + 1
    end
  end
  return makeMap(root, size, nil)
end

-- Constructors and guards ------------------------------------------------------

--- A new empty map, a different one each time (HashMap.ts 291).
---@return leffect.HashMap
function HashMap.empty()
  return makeMap(nil, 0, nil)
end

--- A map of the pairs `{ key, value }` given as arguments. A later pair with
--- an equal key replaces the earlier value (HashMap.ts 308).
---@param ... table
---@return leffect.HashMap
function HashMap.make(...)
  local m = build({ ... }, select("#", ...), "HashMap.make")
  return m
end

--- A map of the pairs in `list`, counted with `n` or `#` (HashMap.ts 331).
---@param list table
---@return leffect.HashMap
function HashMap.fromIterable(list)
  checkList(list, "HashMap.fromIterable")
  local m = build(list, list.n or #list, "HashMap.fromIterable")
  return m
end

--- Whether `value` is a HashMap (HashMap.ts 231).
---@param value any
---@return boolean
function HashMap.isHashMap(value)
  return isHashMap(value)
end

-- Reading ----------------------------------------------------------------------

--- The number of entries (HashMap.ts 1081).
---@param m leffect.HashMap
---@return integer
function HashMap.size(m)
  check(m, "HashMap.size")
  return m._size
end

--- Whether the map has no entry (HashMap.ts 352).
---@param m leffect.HashMap
---@return boolean
function HashMap.isEmpty(m)
  check(m, "HashMap.isEmpty")
  return m._size == 0
end

--- `some(value)` under `key`, or `none()` (HashMap.ts 376).
---@param m leffect.HashMap
---@param key any
---@return leffect.Option
function HashMap.get(m, key)
  check(m, "HashMap.get")
  local found, value = find(m._root, hash(key), key)
  if found then
    return some(value)
  end
  return none()
end

--- `get`, with the key's hash from the caller, through `Hash.number`
--- (HashMap.ts 454, decision 200).
---@param m leffect.HashMap
---@param key any
---@param h number
---@return leffect.Option
function HashMap.getHash(m, key, h)
  check(m, "HashMap.getHash")
  checkHash(h, "HashMap.getHash")
  local found, value = find(m._root, hashNumber(h), key)
  if found then
    return some(value)
  end
  return none()
end

--- The value under `key`. Raises if the key is missing (HashMap.ts 556,
--- decision 203).
---@param m leffect.HashMap
---@param key any
---@return any
function HashMap.getUnsafe(m, key)
  check(m, "HashMap.getUnsafe")
  local found, value = find(m._root, hash(key), key)
  if not found then
    local text = type(key) == "string" and key or fmt.format(key)
    error("HashMap.getUnsafe: key not found: " .. text, 0)
  end
  return value
end

--- Whether `key` is there (HashMap.ts 660).
---@param m leffect.HashMap
---@param key any
---@return boolean
function HashMap.has(m, key)
  check(m, "HashMap.has")
  return (find(m._root, hash(key), key))
end

--- `has`, with the key's hash from the caller (HashMap.ts 738).
---@param m leffect.HashMap
---@param key any
---@param h number
---@return boolean
function HashMap.hasHash(m, key, h)
  check(m, "HashMap.hasHash")
  checkHash(h, "HashMap.hasHash")
  return (find(m._root, hashNumber(h), key))
end

--- Whether `predicate(value, key)` is truthy for an entry (HashMap.ts 822).
---@param m leffect.HashMap
---@param predicate fun(value: any, key: any): any
---@return boolean
function HashMap.hasBy(m, predicate)
  check(m, "HashMap.hasBy")
  checkFunction(predicate, "HashMap.hasBy")
  return walk(m._root, function(key, value)
    return predicate(value, key)
  end)
end

-- Changing ---------------------------------------------------------------------

--- A map with `key` set to `value`: the map itself if the value is the same
--- (HashMap.ts 884, §118.2).
---@param m leffect.HashMap
---@param key any
---@param value any
---@return leffect.HashMap
function HashMap.set(m, key, value)
  check(m, "HashMap.set")
  return setHashed(m, key, hash(key), value)
end

--- A map without `key`: the map itself if the key is missing (HashMap.ts
--- 1636).
---@param m leffect.HashMap
---@param key any
---@return leffect.HashMap
function HashMap.remove(m, key)
  check(m, "HashMap.remove")
  return removeHashed(m, key, hash(key))
end

--- Removes each key of the list `keys`, in order (HashMap.ts 1697).
---@param m leffect.HashMap
---@param keys table
---@return leffect.HashMap
function HashMap.removeMany(m, keys)
  check(m, "HashMap.removeMany")
  checkList(keys, "HashMap.removeMany")
  local result = m
  for i = 1, keys.n or #keys do
    local key = keys[i]
    result = removeHashed(result, key, hash(key))
  end
  return result
end

--- Sets each pair of the list `entries`, in order (HashMap.ts 1758).
---@param m leffect.HashMap
---@param entries table
---@return leffect.HashMap
function HashMap.setMany(m, entries)
  check(m, "HashMap.setMany")
  checkList(entries, "HashMap.setMany")
  local result = m
  for i = 1, entries.n or #entries do
    local pair = entries[i]
    checkPair(pair, "HashMap.setMany")
    local key = pair[1]
    result = setHashed(result, key, hash(key), pair[2])
  end
  return result
end

--- Sets the key's value to `f(value)`. If the key is missing, returns the
--- map itself, and doesn't call `f` (HashMap.ts 1494).
---@param m leffect.HashMap
---@param key any
---@param f fun(value: any): any
---@return leffect.HashMap
function HashMap.modify(m, key, f)
  check(m, "HashMap.modify")
  checkFunction(f, "HashMap.modify")
  local h = hash(key)
  local found, value = find(m._root, h, key)
  if not found then
    return m
  end
  return setHashed(m, key, h, f(value))
end

--- v4's modifyAt, with the hash given.
---@param m leffect.HashMap
---@param key any
---@param h number
---@param f leffect.HashMap.UpdateFn
---@param name string
---@return leffect.HashMap
local function modifyHashed(m, key, h, f, name)
  local found, value = find(m._root, h, key)
  local updated = f(found and some(value) or none())
  if not isOption(updated) then
    error(name .. ": f must return an Option, got " .. fmt.format(updated), 3)
  elseif updated._tag == "None" then
    return removeHashed(m, key, h)
  end
  return setHashed(m, key, h, updated.value)
end

--- `f` gets `get(m, key)` and returns an Option: `some(v)` sets the key to
--- `v`, and `none()` removes it (HashMap.ts 1256).
---@param m leffect.HashMap
---@param key any
---@param f leffect.HashMap.UpdateFn
---@return leffect.HashMap
function HashMap.modifyAt(m, key, f)
  check(m, "HashMap.modifyAt")
  checkFunction(f, "HashMap.modifyAt")
  local result = modifyHashed(m, key, hash(key), f, "HashMap.modifyAt")
  return result
end

--- `modifyAt`, with the key's hash from the caller (HashMap.ts 1368).
---@param m leffect.HashMap
---@param key any
---@param h number
---@param f leffect.HashMap.UpdateFn
---@return leffect.HashMap
function HashMap.modifyHash(m, key, h, f)
  check(m, "HashMap.modifyHash")
  checkHash(h, "HashMap.modifyHash")
  checkFunction(f, "HashMap.modifyHash")
  local result = modifyHashed(m, key, hashNumber(h), f, "HashMap.modifyHash")
  return result
end

--- Sets each entry of `that` into `m`, in `that`'s order, so `that`'s values
--- win (HashMap.ts 1562).
---@param m leffect.HashMap
---@param that leffect.HashMap
---@return leffect.HashMap
function HashMap.union(m, that)
  check(m, "HashMap.union")
  check(that, "HashMap.union")
  local result = m
  walk(that._root, function(key, value)
    result = setHashed(result, key, hash(key), value)
  end)
  return result
end

-- Listing ----------------------------------------------------------------------

--- A list of the keys, with `n` (HashMap.ts 945).
---@param m leffect.HashMap
---@return table
function HashMap.keys(m)
  check(m, "HashMap.keys")
  local out, n = {}, 0
  walk(m._root, function(key)
    n = n + 1
    out[n] = key
  end)
  -- Counted as visited: a map begun from a map in mutation mode may hold
  -- more entries than its size says (§118.4).
  out.n = n
  return out
end

local function valuesOf(m)
  local out, n = {}, 0
  walk(m._root, function(_, value)
    n = n + 1
    out[n] = value
  end)
  -- Counted as visited: a map begun from a map in mutation mode may hold
  -- more entries than its size says (§118.4).
  out.n = n
  return out
end

local function entriesOf(m)
  local out, n = {}, 0
  walk(m._root, function(key, value)
    n = n + 1
    out[n] = { key, value }
  end)
  -- Counted as visited: a map begun from a map in mutation mode may hold
  -- more entries than its size says (§118.4).
  out.n = n
  return out
end

--- A list of the values, with `n` (HashMap.ts 963).
---@param m leffect.HashMap
---@return table
function HashMap.values(m)
  check(m, "HashMap.values")
  return valuesOf(m)
end

--- A list of the pairs `{ key, value }`, with `n` (HashMap.ts 1026).
---@param m leffect.HashMap
---@return table
function HashMap.entries(m)
  check(m, "HashMap.entries")
  return entriesOf(m)
end

--- The same as `values` (HashMap.ts 994).
---@param m leffect.HashMap
---@return table
function HashMap.toValues(m)
  check(m, "HashMap.toValues")
  return valuesOf(m)
end

--- The same as `entries` (HashMap.ts 1060).
---@param m leffect.HashMap
---@return table
function HashMap.toEntries(m)
  check(m, "HashMap.toEntries")
  return entriesOf(m)
end

-- Folding and building ---------------------------------------------------------

--- Calls `f(value, key)` for each entry (HashMap.ts 1970).
---@param m leffect.HashMap
---@param f fun(value: any, key: any)
function HashMap.forEach(m, f)
  check(m, "HashMap.forEach")
  checkFunction(f, "HashMap.forEach")
  walk(m._root, function(key, value)
    f(value, key)
  end)
end

--- Folds `f(accumulator, value, key)` over the entries, from `zero`
--- (HashMap.ts 2035).
---@param m leffect.HashMap
---@param zero any
---@param f fun(accumulator: any, value: any, key: any): any
---@return any
function HashMap.reduce(m, zero, f)
  check(m, "HashMap.reduce")
  checkFunction(f, "HashMap.reduce")
  local acc = zero
  walk(m._root, function(key, value)
    acc = f(acc, value, key)
  end)
  return acc
end

--- A new map with the same keys, and the values `f(value, key)` (HashMap.ts
--- 1822).
---@param m leffect.HashMap
---@param f fun(value: any, key: any): any
---@return leffect.HashMap
function HashMap.map(m, f)
  check(m, "HashMap.map")
  checkFunction(f, "HashMap.map")
  local result = makeMap(nil, 0, nil)
  walk(m._root, function(key, value)
    result = setHashed(result, key, hash(key), f(value, key))
  end)
  return result
end

--- The union of the maps `f(value, key)`, in order, so a later map's values
--- win (HashMap.ts 1891).
---@param m leffect.HashMap
---@param f fun(value: any, key: any): leffect.HashMap
---@return leffect.HashMap
function HashMap.flatMap(m, f)
  check(m, "HashMap.flatMap")
  checkFunction(f, "HashMap.flatMap")
  local result = makeMap(nil, 0, nil)
  local wrong, bad = false, nil
  walk(m._root, function(key, value)
    local other = f(value, key)
    if not isHashMap(other) then
      wrong, bad = true, other
      return true
    end
    walk(other._root, function(k, v)
      result = setHashed(result, k, hash(k), v)
    end)
  end)
  if wrong then
    error("HashMap.flatMap: f must return a HashMap, got " .. fmt.format(bad), 2)
  end
  return result
end

--- A new map of the entries for which `predicate(value, key)` is truthy
--- (HashMap.ts 2090).
---@param m leffect.HashMap
---@param predicate fun(value: any, key: any): any
---@return leffect.HashMap
function HashMap.filter(m, predicate)
  check(m, "HashMap.filter")
  checkFunction(predicate, "HashMap.filter")
  local result = makeMap(nil, 0, nil)
  walk(m._root, function(key, value)
    if predicate(value, key) then
      result = setHashed(result, key, hash(key), value)
    end
  end)
  return result
end

--- A new map of the success values of `f(value, key)`. Anything else drops
--- its entry, as in v4 (HashMap.ts 2179).
---@param m leffect.HashMap
---@param f fun(value: any, key: any): leffect.Result
---@return leffect.HashMap
function HashMap.filterMap(m, f)
  check(m, "HashMap.filterMap")
  checkFunction(f, "HashMap.filterMap")
  local result = makeMap(nil, 0, nil)
  walk(m._root, function(key, value)
    local r = f(value, key)
    if isResult(r) and r._tag == "Success" then
      result = setHashed(result, key, hash(key), r.success)
    end
  end)
  return result
end

--- A new map of the values inside the values that are `some`. Anything else
--- drops its entry, as in v4 (HashMap.ts 2154).
---@param m leffect.HashMap
---@return leffect.HashMap
function HashMap.compact(m)
  check(m, "HashMap.compact")
  local result = makeMap(nil, 0, nil)
  walk(m._root, function(key, value)
    if isOption(value) and value._tag == "Some" then
      result = setHashed(result, key, hash(key), value.value)
    end
  end)
  return result
end

--- `some({ key, value })` for the first entry whose `predicate(value, key)`
--- is truthy, or `none()` (HashMap.ts 2247).
---@param m leffect.HashMap
---@param predicate fun(value: any, key: any): any
---@return leffect.Option
function HashMap.findFirst(m, predicate)
  check(m, "HashMap.findFirst")
  checkFunction(predicate, "HashMap.findFirst")
  local found
  walk(m._root, function(key, value)
    if predicate(value, key) then
      found = { key, value }
      return true
    end
  end)
  if found then
    return some(found)
  end
  return none()
end

--- Whether `predicate(value, key)` is truthy for an entry (HashMap.ts 2304).
---@param m leffect.HashMap
---@param predicate fun(value: any, key: any): any
---@return boolean
function HashMap.some(m, predicate)
  check(m, "HashMap.some")
  checkFunction(predicate, "HashMap.some")
  return walk(m._root, function(key, value)
    return predicate(value, key)
  end)
end

--- Whether `predicate(value, key)` is truthy for every entry: true for an
--- empty map (HashMap.ts 2363).
---@param m leffect.HashMap
---@param predicate fun(value: any, key: any): any
---@return boolean
function HashMap.every(m, predicate)
  check(m, "HashMap.every")
  checkFunction(predicate, "HashMap.every")
  return not walk(m._root, function(key, value)
    return not predicate(value, key)
  end)
end

-- Mutation mode (§118.4) ---------------------------------------------------------

--- A new map in mutation mode, with `m`'s entries, under a new token
--- (HashMap.ts 1114). `m` doesn't change.
---@param m leffect.HashMap
---@return leffect.HashMap
function HashMap.beginMutation(m)
  check(m, "HashMap.beginMutation")
  lastToken = lastToken + 1
  return makeMap(m._root, m._size, lastToken)
end

--- Ends mutation mode, and returns `m` (HashMap.ts 1143).
---@param m leffect.HashMap
---@return leffect.HashMap
function HashMap.endMutation(m)
  check(m, "HashMap.endMutation")
  m._edit = nil
  return m
end

--- Calls `f` with `beginMutation(m)`, then returns `endMutation` of that map
--- (HashMap.ts 1171).
---@param m leffect.HashMap
---@param f fun(mutable: leffect.HashMap)
---@return leffect.HashMap
function HashMap.mutate(m, f)
  check(m, "HashMap.mutate")
  checkFunction(f, "HashMap.mutate")
  lastToken = lastToken + 1
  local mutable = makeMap(m._root, m._size, lastToken)
  f(mutable)
  mutable._edit = nil
  return mutable
end

-- Equality, hash, text, methods (§118.5) ----------------------------------------

HashMapMT.__equals = function(self, that)
  if not isHashMap(that) or self._size ~= that._size then
    return false
  end
  local root = that._root
  return not walk(self._root, function(key, value)
    local found, other = find(root, hash(key), key)
    return not (found and equals(value, other))
  end)
end

HashMapMT.__hash = function(self)
  local sum = 0
  walk(self._root, function(key, value)
    sum = fmod(sum + combine(hash(key), hash(value)), P)
  end)
  return combine(SEED, sum)
end

HashMapMT.__tostring = function(self)
  local parts, n = {}, 0
  walk(self._root, function(key, value)
    n = n + 1
    parts[n] = "[" .. fmt.format(key) .. "," .. fmt.format(value) .. "]"
  end)
  return "HashMap([" .. concat(parts, ",") .. "])"
end

local methods = {}
for _, name in ipairs({
  "size",
  "isEmpty",
  "get",
  "getHash",
  "getUnsafe",
  "has",
  "hasHash",
  "hasBy",
  "set",
  "remove",
  "removeMany",
  "setMany",
  "modify",
  "modifyAt",
  "modifyHash",
  "union",
  "keys",
  "values",
  "entries",
  "toValues",
  "toEntries",
  "forEach",
  "reduce",
  "map",
  "flatMap",
  "filter",
  "filterMap",
  "compact",
  "findFirst",
  "some",
  "every",
  "beginMutation",
  "endMutation",
  "mutate",
}) do
  methods[name] = HashMap[name]
end
HashMapMT.__index = methods

return HashMap
