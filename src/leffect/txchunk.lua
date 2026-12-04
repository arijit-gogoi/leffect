--- TxChunk: a list in a transactional reference
--- (specifications/116-txqueue.md §116, 4.1.5's `TxChunk` module).
---
--- ```lua
--- local c = Effect.runSync(TxChunk.fromIterable({ 1, 2, 3 }))
--- local program = Effect.tx(Effect.gen(function(run)
---   run(TxChunk.append(c, 4))
---   return run(TxChunk.get(c)) -- { 1, 2, 3, 4, n = 4 }
--- end))
--- ```
---
--- A TxChunk holds a list with `n` in a TxRef, the public field `ref`. It
--- owns its lists: every list that goes in is copied when the function is
--- called, and every list that comes out is a copy. No function changes a
--- list in place, so a rollback leaves the committed list as it was
--- (§112.5). Each change makes a new list, in O(n). Positions count from 1,
--- in `map`, `filter` and `slice` (decisions 166, 187). `size`, `isEmpty`
--- and `isNonEmpty` write the list back unchanged, as in v4, so they wake the
--- TxChunk's waiters (decision 194). A change that keeps every element, such
--- as `take` of more than the length, writes the same list, so the version
--- stays, as v4's Chunk returns itself.

local Effect = require("leffect.effect")
local TxRef = require("leffect.txref")
local core = require("leffect.core")
local runtime = require("leffect.runtime")

local error, floor, getmetatable, select, setmetatable, type =
  error, math.floor, getmetatable, select, setmetatable, type

local describe = runtime.describe

---A list in a transactional reference.
---@class leffect.TxChunk
---@field ref leffect.TxRef Holds the list.
---@field get fun(self: leffect.TxChunk): leffect.Effect
---@field set fun(self: leffect.TxChunk, list: table): leffect.Effect
---@field modify fun(self: leffect.TxChunk, f: fun(list: table): (any, table)): leffect.Effect
---@field update fun(self: leffect.TxChunk, f: fun(list: table): table): leffect.Effect
---@field append fun(self: leffect.TxChunk, a: any): leffect.Effect
---@field prepend fun(self: leffect.TxChunk, a: any): leffect.Effect
---@field appendAll fun(self: leffect.TxChunk, list: table): leffect.Effect
---@field prependAll fun(self: leffect.TxChunk, list: table): leffect.Effect
---@field concat fun(self: leffect.TxChunk, other: leffect.TxChunk): leffect.Effect
---@field take fun(self: leffect.TxChunk, n: number): leffect.Effect
---@field drop fun(self: leffect.TxChunk, n: number): leffect.Effect
---@field slice fun(self: leffect.TxChunk, i: number, j: number): leffect.Effect
---@field map fun(self: leffect.TxChunk, f: fun(a: any, i: integer): any): leffect.Effect
---@field filter fun(self: leffect.TxChunk, predicate: fun(a: any, i: integer): any): leffect.Effect
---@field size fun(self: leffect.TxChunk): leffect.Effect
---@field isEmpty fun(self: leffect.TxChunk): leffect.Effect
---@field isNonEmpty fun(self: leffect.TxChunk): leffect.Effect

local methods = {}

local TxChunkMT = { __index = methods, __name = "leffect.TxChunk" }

local TxChunk = {}

---@param value any
---@param name string
local function checkTxChunk(value, name)
  if getmetatable(value) ~= TxChunkMT then
    error(name .. ": expected a TxChunk, got " .. describe(value), 3)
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

--- A copy of `list`, with `n`. A list without `n` counts with `#`.
---@param list table
---@return table
local function copy(list)
  local n = list.n or #list
  local out = { n = n }
  for i = 1, n do
    out[i] = list[i]
  end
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

--- The first `k` elements; the list itself when it keeps them all.
---@param list table
---@param k number
---@return table
local function takeList(list, k)
  local n = list.n
  if k >= n then
    return list
  end
  local out = { n = k }
  for i = 1, k do
    out[i] = list[i]
  end
  return out
end

--- Without the first `k` elements; the list itself when `k` is 0, or when
--- the list is empty.
---@param list table
---@param k number
---@return table
local function dropList(list, k)
  local n = list.n
  if k <= 0 or n == 0 then
    return list
  end
  local m = n - k
  if m < 0 then
    m = 0
  end
  local out = { n = m }
  for i = 1, m do
    out[i] = list[k + i]
  end
  return out
end

--- `a`'s elements, then `b`'s; `a` itself when `b` is empty, and `b` when
--- `a` is.
---@param a table
---@param b table
---@return table
local function concatLists(a, b)
  if b.n == 0 then
    return a
  elseif a.n == 0 then
    return b
  end
  local na, nb = a.n, b.n
  local out = { n = na + nb }
  for i = 1, na do
    out[i] = a[i]
  end
  for i = 1, nb do
    out[na + i] = b[i]
  end
  return out
end

---@param ref leffect.TxRef
---@return leffect.TxChunk
local function wrap(ref)
  return setmetatable({ ref = ref }, TxChunkMT)
end

--- A new TxChunk holding a copy of `list`.
---@param list table
---@return leffect.Effect
function TxChunk.make(list)
  checkList(list, "TxChunk.make")
  return core.map(TxRef.make(copy(list)), wrap)
end

--- A new TxChunk holding a copy of `list`. v4's takes an iterable.
---@param list table
---@return leffect.Effect
function TxChunk.fromIterable(list)
  checkList(list, "TxChunk.fromIterable")
  return core.map(TxRef.make(copy(list)), wrap)
end

--- A new TxChunk holding an empty list.
---@return leffect.Effect
function TxChunk.empty()
  return core.map(TxRef.make({ n = 0 }), wrap)
end

--- A TxChunk on `ref`, a TxRef that holds a list with `n`. The caller
--- doesn't change that list.
---@param ref leffect.TxRef
---@return leffect.TxChunk
function TxChunk.makeUnsafe(ref)
  if not TxRef.isTxRef(ref) then
    error("TxChunk.makeUnsafe: expected a TxRef, got " .. describe(ref), 2)
  end
  return wrap(ref)
end

--- Whether `value` is a TxChunk.
---@param value any
---@return boolean
function TxChunk.isTxChunk(value)
  return getmetatable(value) == TxChunkMT
end

---@return integer count
---@return any result
---@return any new
local function counted(...)
  return select("#", ...), ...
end

--- `f` gets a copy of the list, and returns a result and a new list. Writes
--- a copy of the new list, and succeeds with the result.
---@param c leffect.TxChunk
---@param f fun(list: table): (any, table)
---@return leffect.Effect
function TxChunk.modify(c, f)
  checkTxChunk(c, "TxChunk.modify")
  checkFunction(f, "TxChunk.modify")
  return TxRef.modify(c.ref, function(list)
    local count, result, new = counted(f(copy(list)))
    if count < 2 or type(new) ~= "table" then
      error("TxChunk.modify: f must return the result and the new list", 0)
    end
    return result, copy(new)
  end)
end

--- `f` gets a copy of the list, and returns a new list. Writes a copy of it.
---@param c leffect.TxChunk
---@param f fun(list: table): table
---@return leffect.Effect
function TxChunk.update(c, f)
  checkTxChunk(c, "TxChunk.update")
  checkFunction(f, "TxChunk.update")
  return TxRef.update(c.ref, function(list)
    local new = f(copy(list))
    if type(new) ~= "table" then
      error("TxChunk.update: f must return a list, got " .. describe(new), 0)
    end
    return copy(new)
  end)
end

--- Succeeds with a copy of the list.
---@param c leffect.TxChunk
---@return leffect.Effect
function TxChunk.get(c)
  checkTxChunk(c, "TxChunk.get")
  return core.map(TxRef.get(c.ref), copy)
end

--- Writes a copy of `list`.
---@param c leffect.TxChunk
---@param list table
---@return leffect.Effect
function TxChunk.set(c, list)
  checkTxChunk(c, "TxChunk.set")
  checkList(list, "TxChunk.set")
  return TxRef.set(c.ref, copy(list))
end

--- Adds `a` at the end.
---@param c leffect.TxChunk
---@param a any
---@return leffect.Effect
function TxChunk.append(c, a)
  checkTxChunk(c, "TxChunk.append")
  return TxRef.update(c.ref, function(list)
    local out = copy(list)
    local n = out.n + 1
    out[n], out.n = a, n
    return out
  end)
end

--- Adds `a` at the start.
---@param c leffect.TxChunk
---@param a any
---@return leffect.Effect
function TxChunk.prepend(c, a)
  checkTxChunk(c, "TxChunk.prepend")
  return TxRef.update(c.ref, function(list)
    local n = list.n
    local out = { n = n + 1, a }
    for i = 1, n do
      out[i + 1] = list[i]
    end
    return out
  end)
end

--- Adds the elements of `list`, in their order, at the end.
---@param c leffect.TxChunk
---@param list table
---@return leffect.Effect
function TxChunk.appendAll(c, list)
  checkTxChunk(c, "TxChunk.appendAll")
  checkList(list, "TxChunk.appendAll")
  local other = copy(list)
  return TxRef.update(c.ref, function(current)
    return concatLists(current, other)
  end)
end

--- Adds the elements of `list`, in their order, at the start.
---@param c leffect.TxChunk
---@param list table
---@return leffect.Effect
function TxChunk.prependAll(c, list)
  checkTxChunk(c, "TxChunk.prependAll")
  checkList(list, "TxChunk.prependAll")
  local other = copy(list)
  return TxRef.update(c.ref, function(current)
    return concatLists(other, current)
  end)
end

--- Appends the list of `other`, another TxChunk, in one transaction.
---@param c leffect.TxChunk
---@param other leffect.TxChunk
---@return leffect.Effect
function TxChunk.concat(c, other)
  checkTxChunk(c, "TxChunk.concat")
  checkTxChunk(other, "TxChunk.concat")
  return Effect.tx(core.flatMap(TxRef.get(other.ref), function(list)
    return TxRef.update(c.ref, function(current)
      return concatLists(current, list)
    end)
  end))
end

--- Keeps the first `n` elements. `n` rounds down; 0 or less empties it.
---@param c leffect.TxChunk
---@param n number
---@return leffect.Effect
function TxChunk.take(c, n)
  checkTxChunk(c, "TxChunk.take")
  checkNumber(n, "TxChunk.take")
  local k = normalize(n)
  return TxRef.update(c.ref, function(list)
    return takeList(list, k)
  end)
end

--- Removes the first `n` elements. `n` rounds down; 0 or less changes
--- nothing.
---@param c leffect.TxChunk
---@param n number
---@return leffect.Effect
function TxChunk.drop(c, n)
  checkTxChunk(c, "TxChunk.drop")
  checkNumber(n, "TxChunk.drop")
  local k = normalize(n)
  return TxRef.update(c.ref, function(list)
    return dropList(list, k)
  end)
end

--- Keeps the elements at positions `i` to `j`, from 1, `j` included: v4's
--- `slice(c, i - 1, j)`, which is `take(drop(c, i - 1), j - i + 1)`.
---@param c leffect.TxChunk
---@param i number
---@param j number
---@return leffect.Effect
function TxChunk.slice(c, i, j)
  checkTxChunk(c, "TxChunk.slice")
  checkNumber(i, "TxChunk.slice")
  checkNumber(j, "TxChunk.slice")
  local skip, keep = normalize(i - 1), normalize(j - i + 1)
  return TxRef.update(c.ref, function(list)
    return takeList(dropList(list, skip), keep)
  end)
end

--- Replaces each element `a` with `f(a, i)`, `i` from 1.
---@param c leffect.TxChunk
---@param f fun(a: any, i: integer): any
---@return leffect.Effect
function TxChunk.map(c, f)
  checkTxChunk(c, "TxChunk.map")
  checkFunction(f, "TxChunk.map")
  return TxRef.update(c.ref, function(list)
    local n = list.n
    local out = { n = n }
    for i = 1, n do
      out[i] = f(list[i], i)
    end
    return out
  end)
end

--- Keeps the elements `a` for which `predicate(a, i)` is truthy, `i` from 1.
---@param c leffect.TxChunk
---@param predicate fun(a: any, i: integer): any
---@return leffect.Effect
function TxChunk.filter(c, predicate)
  checkTxChunk(c, "TxChunk.filter")
  checkFunction(predicate, "TxChunk.filter")
  return TxRef.update(c.ref, function(list)
    local out, k = {}, 0
    for i = 1, list.n do
      local a = list[i]
      if predicate(a, i) then
        k = k + 1
        out[k] = a
      end
    end
    out.n = k
    return out
  end)
end

--- Succeeds with the length. Writes the list back unchanged, as v4 does.
---@param c leffect.TxChunk
---@return leffect.Effect
function TxChunk.size(c)
  checkTxChunk(c, "TxChunk.size")
  return TxRef.modify(c.ref, function(list)
    return list.n, list
  end)
end

--- Succeeds with whether the list is empty. Writes it back unchanged.
---@param c leffect.TxChunk
---@return leffect.Effect
function TxChunk.isEmpty(c)
  checkTxChunk(c, "TxChunk.isEmpty")
  return TxRef.modify(c.ref, function(list)
    return list.n == 0, list
  end)
end

--- Succeeds with whether the list has an element. Writes it back unchanged.
---@param c leffect.TxChunk
---@return leffect.Effect
function TxChunk.isNonEmpty(c)
  checkTxChunk(c, "TxChunk.isNonEmpty")
  return TxRef.modify(c.ref, function(list)
    return list.n > 0, list
  end)
end

methods.get = TxChunk.get
methods.set = TxChunk.set
methods.modify = TxChunk.modify
methods.update = TxChunk.update
methods.append = TxChunk.append
methods.prepend = TxChunk.prepend
methods.appendAll = TxChunk.appendAll
methods.prependAll = TxChunk.prependAll
methods.concat = TxChunk.concat
methods.take = TxChunk.take
methods.drop = TxChunk.drop
methods.slice = TxChunk.slice
methods.map = TxChunk.map
methods.filter = TxChunk.filter
methods.size = TxChunk.size
methods.isEmpty = TxChunk.isEmpty
methods.isNonEmpty = TxChunk.isNonEmpty

return TxChunk
