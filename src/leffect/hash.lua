--- Hash: a number for any value, such that equal values get equal numbers
--- (specifications/46-hash.md §46, 4.1.5's `Hash` module).
---
--- ```lua
--- Hash.hash({ 1, 2 }) == Hash.hash({ [2] = 2, [1] = 1 }) --> true
--- ```
---
--- Every hash is an integer from 0 to 2^31 - 2. The arithmetic is plain, mod
--- the prime 2^31 - 1, because the common subset of LuaJIT and Lua 5.4 has no
--- bitwise operators. Every intermediate value stays below 2^53 (§46.1), so a
--- value has the same hash on both runtimes.
---
--- A table's hash is cached across calls, as in v4: a table must not change
--- after its first hash (§44.4). A table with a metatable whose `__hash`
--- field is a function hashes with it (§44.3).

local error, format, fmod, floor, getmetatable, next, pcall, rawget, setmetatable, byte, type =
  error,
  string.format,
  math.fmod,
  math.floor,
  getmetatable,
  next,
  pcall,
  rawget,
  setmetatable,
  string.byte,
  type

local huge = math.huge

local P = 2147483647
local K1, K2, K3, C = 506952114, 99338860, 1119006262, 1831565813
local TWO53 = 9007199254740992

local Hash = {}

--- The metatable field that defines a type's hash.
Hash.symbol = "__hash"

local WEAK_KEYS = { __mode = "k" }

-- Shared with `leffect.equal`: the tables passed to `byReferenceUnsafe`.
local byReference = setmetatable({}, WEAK_KEYS)
-- Each table's hash, unless it went through a back edge (v4's `hashCache`).
local cache = setmetatable({}, WEAK_KEYS)
-- `Hash.random`'s numbers.
local randoms = setmetatable({}, WEAK_KEYS)
local nextRandom = 0
-- The tables being hashed now, and the back edges met so far.
local visiting = {}
local depth = 0
local backEdges = 0

---@param a number In [0, P).
---@param b number In [0, P).
---@return integer
local function mulmod(a, b)
  local al = fmod(a, 65536)
  local ah = floor(a / 65536)
  return fmod(fmod(ah * b, P) * 65536 + al * b, P)
end

---@param h number In [0, P).
---@return integer
local function mix(h)
  return mulmod(fmod(h + C, P), K3)
end

---@param a number In [0, P).
---@param b number In [0, P).
---@return integer
local function combine(a, b)
  return mix(fmod(mulmod(a, K1) + mulmod(b, K2), P))
end

--- The hash of a string, by bytes.
---@param s string
---@return integer
local function hashString(s)
  local h = 5381
  for i = 1, #s do
    h = fmod(h * 33 + byte(s, i), P)
  end
  return h
end

local NAN = hashString("NaN")
local INFINITY = hashString("Infinity")
local NEG_INFINITY = hashString("-Infinity")
local CIRCULAR = hashString("[Circular]")
local TRUE = mix(hashString("true"))
local FALSE = mix(hashString("false"))
local NIL = mix(hashString("nil"))

--- The hash of a number. `1` and `1.0` hash alike, and so do `-0.0` and `0`.
---@param n number
---@return integer
local function hashNumber(n)
  if n ~= n then
    return NAN
  elseif n == huge then
    return INFINITY
  elseif n == -huge then
    return NEG_INFINITY
  elseif n == floor(n) and n < TWO53 and n > -TWO53 then
    local r = fmod(n, P)
    if r < 0 then
      r = r + P
    end
    if r == 0 then
      return 0
    end
    return floor(r)
  end
  return hashString(format("%.17g", n))
end

---@param value any
---@return string
local function describe(value)
  local mt = getmetatable(value)
  local name = type(mt) == "table" and rawget(mt, "__name")
  if type(name) == "string" then
    return name
  end
  return type(value)
end

--- A number given to `value` the first time, then the same number for as
--- long as `value` lives. It counts instead of drawing (decision 70).
---@param value any
---@return integer
function Hash.random(value)
  local h = randoms[value]
  if h == nil then
    nextRandom = nextRandom + 1
    h = mix(fmod(nextRandom, P))
    randoms[value] = h
  end
  return h
end

local random = Hash.random

---@param value any
---@return function?
local function protocol(value)
  local mt = getmetatable(value)
  if type(mt) == "table" then
    local f = rawget(mt, "__hash")
    if type(f) == "function" then
      return f
    end
  end
  return nil
end

local hash

--- The hash of the raw entries of `t`, in any order.
---@param t table
---@return integer
local function structure(t)
  local h = 12289
  for k, v in next, t do
    h = fmod(h + combine(hash(k), hash(v)), P)
  end
  return h
end

--- A table's hash without `__hash`: its entries, and its metatable if it
--- has one (§46.3).
---@param t table
---@return integer
local function fields(t)
  local mt = getmetatable(t)
  if mt ~= nil then
    return combine(random(mt), structure(t))
  end
  return structure(t)
end

---@param t table|userdata
---@param f function
---@return integer
local function viaProtocol(t, f)
  local h = f(t)
  if type(h) ~= "number" then
    error("Hash.hash: " .. describe(t) .. "'s __hash returned a " .. type(h) .. ", not a number", 0)
  end
  return hashNumber(h)
end

--- A table's hash. It walks nested tables by calling itself directly, one
--- frame per level, because LuaJIT's Lua stack is small (§48).
---@param t table
---@return integer
local function hashTable(t)
  if byReference[t] then
    return random(t)
  end
  local cached = cache[t]
  if cached ~= nil then
    return cached
  end
  if visiting[t] then
    backEdges = backEdges + 1
    return CIRCULAR
  end
  visiting[t] = true
  local seen = backEdges
  local f = protocol(t)
  local h
  if f then
    h = viaProtocol(t, f)
  else
    -- `fields`, inlined.
    h = 12289
    for k, v in next, t do
      local hk = type(k) == "table" and hashTable(k) or hash(k)
      local hv = type(v) == "table" and hashTable(v) or hash(v)
      h = fmod(h + combine(hk, hv), P)
    end
    local mt = getmetatable(t)
    if mt ~= nil then
      h = combine(random(mt), h)
    end
  end
  visiting[t] = nil
  if seen == backEdges then
    cache[t] = h
  end
  return h
end

---@param t table
---@return integer
local function hashTableTop(t)
  depth = 1
  local ok, h = pcall(hashTable, t)
  depth = 0
  if not ok then
    visiting = {}
    error(h, 0)
  end
  return h
end

--- The hash of any value (§44.1). Equal values get equal hashes.
---@param value any
---@return integer
function hash(value)
  local kind = type(value)
  if kind == "string" then
    return hashString(value)
  elseif kind == "number" then
    return hashNumber(value)
  elseif kind == "table" then
    if depth == 0 then
      return hashTableTop(value)
    end
    return hashTable(value)
  elseif kind == "boolean" then
    return value and TRUE or FALSE
  elseif kind == "nil" then
    return NIL
  elseif kind == "userdata" then
    local f = protocol(value)
    if f then
      return viaProtocol(value, f)
    end
  end
  return random(value)
end

Hash.hash = hash

--- Combines two hashes, in order.
---@param a number
---@param b number
---@return integer
function Hash.combine(a, b)
  return combine(hashNumber(a), hashNumber(b))
end

Hash.number = hashNumber
Hash.string = hashString

--- The hash of `list[1]` to `list[list.n or #list]`, in order.
---@param list table
---@return integer
function Hash.array(list)
  local h = 6151
  for i = 1, list.n or #list do
    h = combine(h, hash(list[i]))
  end
  return h
end

--- The hash of every raw entry of `t`, in any order.
---@param t table
---@return integer
function Hash.structure(t)
  return structure(t)
end

--- The hash of the raw entries of `t` under the keys in the list `keys`, in
--- any order.
---@param t table
---@param keys any[]
---@return integer
function Hash.structureKeys(t, keys)
  local h = 12289
  for i = 1, #keys do
    local k = keys[i]
    h = fmod(h + combine(hash(k), hash(rawget(t, k))), P)
  end
  return h
end

--- Whether `value` is a table or userdata whose metatable has a function
--- `__hash`.
---@param value any
---@return boolean
function Hash.isHash(value)
  local kind = type(value)
  return (kind == "table" or kind == "userdata") and protocol(value) ~= nil
end

-- Internal, for `leffect.equal` and the effect metatable (§47.2).
Hash._byReference = byReference
Hash._fields = fields

return Hash
