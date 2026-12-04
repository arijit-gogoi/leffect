--- Equal: structural equality (specifications/44-equality.md §44–§45, 4.1.5's
--- `Equal` module).
---
--- ```lua
--- Equal.equals({ a = { 1, 2 } }, { a = { 1, 2 } }) --> true
--- ```
---
--- Tables compare structurally: the same metatable (or none), the same keys,
--- and equal values under each key. A table whose metatable has a function
--- `__equals` decides for itself, and must define a matching `__hash`.
--- Numbers compare by value, and NaN equals NaN. Every other value compares
--- by identity.
---
--- As in v4, results for the outermost pair are cached across calls: a table
--- must not change after its first comparison (§44.4).

local Hash = require("leffect.hash")

local error, getmetatable, next, pcall, rawequal, rawget, setmetatable, type =
  error, getmetatable, next, pcall, rawequal, rawget, setmetatable, type

local hash = Hash.hash
local byReference = Hash._byReference

local WEAK_KEYS = { __mode = "k" }

local Equal = {}

--- The metatable field that defines a type's equality.
Equal.symbol = "__equals"

-- The pairs on the current comparison's path: the coinductive assumptions.
local pathLeft, pathRight, pathLength = {}, {}, 0
-- Each outermost pair's result, by the first value, then the second.
local results = setmetatable({}, WEAK_KEYS)

---@param value any
---@return table? metatable
---@return function? equals
local function protocol(value)
  local mt = getmetatable(value)
  if type(mt) ~= "table" then
    return nil, nil
  end
  local f = rawget(mt, "__equals")
  if type(f) == "function" then
    return mt, f
  end
  return mt, nil
end

local equals

--- Whether a key compares by identity, so `rawget` finds its match.
---@param key any
---@return boolean
local function identityKey(key)
  local kind = type(key)
  if kind == "table" then
    return byReference[key] ~= nil
  elseif kind == "userdata" then
    local _, f = protocol(key)
    return f == nil
  end
  return true
end

--- Matches the entries of `left` and `right` one to one, within groups of
--- equal key hashes (v4's `compareHashed`). Both lists have the same length.
---@param left table[] `{ key, value }` pairs.
---@param right table[]
---@return boolean
local function compareHashed(left, right)
  local groups = {}
  for i = 1, #right do
    local entry = right[i]
    local h = hash(entry[1])
    local group = groups[h]
    if group then
      group[#group + 1] = entry
    else
      groups[h] = { entry }
    end
  end
  for i = 1, #left do
    local entry = left[i]
    local group = groups[hash(entry[1])]
    local found = false
    if group then
      for j = 1, #group do
        local other = group[j]
        if equals(entry[1], other[1]) and equals(entry[2], other[2]) then
          group[j] = group[#group]
          group[#group] = nil
          found = true
          break
        end
      end
    end
    if not found then
      return false
    end
  end
  return true
end

local compareObjects

--- Compares the raw entries of two tables (§44.2). Nested tables go
--- straight to `compareObjects`, so each level costs two frames: LuaJIT's
--- Lua stack is small (§48).
---@param a table
---@param b table
---@return boolean
local function compareFields(a, b)
  local countA, pendingA = 0, nil
  for k, v in next, a do
    countA = countA + 1
    if identityKey(k) then
      local w = rawget(b, k)
      if w == nil then
        return false
      elseif not rawequal(v, w) then
        local same
        if
          type(v) == "table"
          and type(w) == "table"
          and not byReference[v]
          and not byReference[w]
        then
          same = compareObjects(v, w)
        else
          same = equals(v, w)
        end
        if not same then
          return false
        end
      end
    else
      pendingA = pendingA or {}
      pendingA[#pendingA + 1] = { k, v }
    end
  end
  local countB, pendingB = 0, nil
  for k, v in next, b do
    countB = countB + 1
    if not identityKey(k) then
      pendingB = pendingB or {}
      pendingB[#pendingB + 1] = { k, v }
    end
  end
  if countA ~= countB then
    return false
  elseif pendingA == nil or pendingB == nil then
    return pendingA == pendingB
  elseif #pendingA ~= #pendingB then
    return false
  end
  return compareHashed(pendingA, pendingB)
end

-- Set by `compareTop` while it starts a comparison.
local starting = false

---@param a table|userdata
---@param b table|userdata
---@return boolean
local function compareTop(a, b)
  local known = results[a]
  if known == nil then
    known = setmetatable({}, WEAK_KEYS)
    results[a] = known
  end
  local result = known[b]
  if result == nil then
    starting = true
    local ok, value = pcall(compareObjects, a, b)
    starting = false
    if not ok then
      pathLeft, pathRight, pathLength = {}, {}, 0
      error(value, 0)
    end
    result = value
    known[b] = result
  end
  return result
end

--- Two tables or two userdata, neither the other nor marked by reference.
--- v4's `compareObjects`, `compareOnPath` and `compareStructure` in one.
---@param a table|userdata
---@param b table|userdata
---@return boolean
function compareObjects(a, b)
  local n = pathLength
  for i = n, 1, -1 do
    if rawequal(pathLeft[i], a) and rawequal(pathRight[i], b) then
      return true
    end
  end
  if n == 0 then
    if not starting then
      return compareTop(a, b)
    end
    starting = false
  end
  if hash(a) ~= hash(b) then
    return false
  end
  local mtA, f = protocol(a)
  local mtB, g = protocol(b)
  if (f == nil) ~= (g == nil) then
    return false
  elseif f then
    return f(a, b) and true or false
  elseif type(a) ~= "table" or not rawequal(mtA, mtB) then
    return false
  end
  n = n + 1
  pathLength = n
  pathLeft[n], pathRight[n] = a, b
  local result = compareFields(a --[[@as table]], b --[[@as table]])
  pathLeft[n], pathRight[n] = nil, nil
  pathLength = n - 1
  return result
end

--- Whether `a` and `b` are equal (§44.1). Never raises on built-in values.
---@param a any
---@param b any
---@return boolean
function equals(a, b)
  if rawequal(a, b) then
    return true
  end
  local kind = type(a)
  if kind ~= type(b) then
    return false
  elseif kind == "number" then
    return a ~= a and b ~= b
  elseif kind ~= "table" and kind ~= "userdata" then
    return false
  elseif byReference[a] or byReference[b] then
    return false
  end
  return compareObjects(a, b)
end

Equal.equals = equals

--- Whether `value` is a table or userdata whose metatable has a function
--- `__equals`.
---@param value any
---@return boolean
function Equal.isEqual(value)
  local kind = type(value)
  if kind ~= "table" and kind ~= "userdata" then
    return false
  end
  local _, f = protocol(value)
  return f ~= nil
end

--- `Equal.equals`, as an equivalence.
---@return fun(a: any, b: any): boolean
function Equal.asEquivalence()
  return equals
end

--- Marks `t` to compare by reference, and returns it.
---@generic T: table
---@param t T
---@return T
function Equal.byReferenceUnsafe(t)
  local kind = type(t)
  if kind ~= "table" and kind ~= "userdata" then
    error("Equal.byReferenceUnsafe: expected a table, got " .. kind, 2)
  end
  byReference[t] = true
  return t
end

-- Internal, for the effect metatable (§47.2): compares two tables as if
-- neither had `__equals`.
---@param a table
---@param b table
---@return boolean
function Equal._fields(a, b)
  return rawequal(getmetatable(a), getmetatable(b)) and compareFields(a, b)
end

-- Internal, for the transaction commit and HashMap's `set` (§113.3, §118.2,
-- decision 199): v4's `Object.is`. Two values are the same when they are
-- `rawequal`, except that NaN is the same as NaN, and 0 and -0.0 differ.
---@param a any
---@param b any
---@return boolean
function Equal._same(a, b)
  if type(a) == "number" and type(b) == "number" then
    if a ~= a then
      return b ~= b
    elseif a == 0 and b == 0 then
      return 1 / a == 1 / b
    end
    return a == b
  end
  return rawequal(a, b)
end

return Equal
