--- Random: the service that draws random numbers
--- (specifications/53-random.md §53–§54, 4.1.5's `Random` module).
---
--- ```lua
--- local roll = Random.nextIntBetween(1, 6) -- an effect
--- local fixed = Random.withSeed(program, "seed") -- the same numbers every run
--- ```
---
--- The default draws with `math.random`. A custom Random is a table with the
--- methods of `leffect.Random`.

local Cause = require("leffect.cause")
local Context = require("leffect.context")
local Effect = require("leffect.effect")
local core = require("leffect.core")

local ceil, error, floor, fmod, huge, log, min, mathRandom, byte, type =
  math.ceil,
  error,
  math.floor,
  math.fmod,
  math.huge,
  math.log,
  math.min,
  math.random,
  string.byte,
  type

---@class leffect.Random
---@field nextDoubleUnsafe fun(self: leffect.Random): number In [0, 1).
---@field nextIntUnsafe fun(self: leffect.Random): integer From -(2^53 - 1) to 2^53 - 1.

local Random = {}

local TWO53 = 2 ^ 53
local TWO54 = 2 ^ 54
local MIN_SAFE = -(TWO53 - 1)

-- v4 scales by MAX_SAFE_INTEGER - MIN_SAFE_INTEGER + 1, which rounds to 2^54
-- as a double. 2^54 is a float here, so 5.4's integers give the same result.
---@param d number
---@return integer
local function scaleInt(d)
  return floor(d * TWO54) + MIN_SAFE
end

---@type leffect.Random
local defaultRandom = {
  nextDoubleUnsafe = function()
    return mathRandom()
  end,
  nextIntUnsafe = function()
    return scaleInt(mathRandom())
  end,
}

--- The Random service. Its default draws with `math.random`, unseeded.
Random.Random = Context.Reference("effect/Random", {
  defaultValue = function()
    return defaultRandom
  end,
})

local RandomKey = Random.Random

--- An effect that succeeds with `f(random)`, for the fiber's Random.
---@param f fun(random: leffect.Random): any
---@return leffect.Effect
local function randomWith(f)
  return core.withFiber(function(fiber)
    return core.exitSucceed(f(Context.get(fiber.context, RandomKey)))
  end)
end

--- Succeeds with a float in [0, 1).
Random.next = randomWith(function(r)
  return r:nextDoubleUnsafe()
end)

--- Succeeds with true or false.
Random.nextBoolean = randomWith(function(r)
  return r:nextDoubleUnsafe() > 0.5
end)

--- Succeeds with a whole number from -(2^53 - 1) to 2^53 - 1.
Random.nextInt = randomWith(function(r)
  return r:nextIntUnsafe()
end)

--- The double just below `x` (§53.3). The common subset has no bit casts and
--- no `math.frexp`, so this works with powers of two.
---@param x number A finite number.
---@return number
local function below(x)
  if x == 0 then
    return -(2 ^ -1074)
  end
  local ax = x < 0 and -x or x
  local e = floor(log(ax, 2))
  while 2 ^ e > ax do
    e = e - 1
  end
  while 2 ^ (e + 1) <= ax do
    e = e + 1
  end
  local spacing = 2 ^ (e - 52 > -1074 and e - 52 or -1074)
  if x > 0 and x == 2 ^ e and e > -1022 then
    return x - spacing / 2
  end
  return x - spacing
end

--- Succeeds with a float in [min, max).
---@param minimum number
---@param maximum number
---@return leffect.Effect
function Random.nextBetween(minimum, maximum)
  return randomWith(function(r)
    local value = r:nextDoubleUnsafe() * (maximum - minimum) + minimum
    -- Rounding can reach the excluded endpoint, even for a draw below 1.
    if
      value ~= maximum
      or minimum >= maximum
      or maximum ~= maximum
      or maximum == huge
      or maximum == -huge
    then
      return value
    end
    return below(maximum)
  end)
end

--- Succeeds with a whole number from `ceil(min)` to `floor(max)`. With
--- `options.halfOpen`, `floor(max)` is left out.
---@param minimum number
---@param maximum number
---@param options { halfOpen: boolean? }?
---@return leffect.Effect
function Random.nextIntBetween(minimum, maximum, options)
  local extra = (options and options.halfOpen == true) and 0 or 1
  return randomWith(function(r)
    local minInt, maxInt = ceil(minimum), floor(maximum)
    return floor(r:nextDoubleUnsafe() * (maxInt - minInt + extra)) + minInt
  end)
end

---@param list table
---@return table copy A list with `n`.
local function copyList(list)
  local len = list.n or #list
  local copy = { n = len }
  for i = 1, len do
    copy[i] = list[i]
  end
  return copy
end

--- Succeeds with a new list, with `n`, holding `list`'s items in a random
--- order. `list` is read when the effect runs.
---@param list table A list, with `n` or `#` giving its length.
---@return leffect.Effect
function Random.shuffle(list)
  return randomWith(function(r)
    local buffer = copyList(list)
    for i = buffer.n, 2, -1 do
      local j = min(i - 1, floor(r:nextDoubleUnsafe() * i)) + 1
      buffer[i], buffer[j] = buffer[j], buffer[i]
    end
    return buffer
  end)
end

--- Succeeds with one of `list`'s items, read when `choice` is called. An
--- empty list fails with `Cause.NoSuchElementError`.
---@param list table A list, with `n` or `#` giving its length.
---@return leffect.Effect
function Random.choice(list)
  local buffer = copyList(list)
  local len = buffer.n
  if len == 0 then
    return Effect.fail(
      Cause.NoSuchElementError("Cannot select a random element from an empty array")
    )
  end
  return randomWith(function(r)
    return buffer[min(len, floor(r:nextDoubleUnsafe() * len) + 1)]
  end)
end

-- ISAAC, ported from v4's ISAAC_CSPRNG with arithmetic (§54.1) ---------------

local W = 4294967296 -- 2^32

-- XOR4[a * 16 + b + 1] is a xor b, for a and b below 16.
local XOR4 = {}
for a = 0, 15 do
  for b = 0, 15 do
    local r, bit, x, y = 0, 1, a, b
    for _ = 1, 4 do
      if x % 2 ~= y % 2 then
        r = r + bit
      end
      x, y, bit = floor(x / 2), floor(y / 2), bit * 2
    end
    XOR4[a * 16 + b + 1] = r
  end
end

---@param a number An unsigned 32-bit word.
---@param b number An unsigned 32-bit word.
---@return number
local function bxor(a, b)
  local r, m = 0, 1
  for _ = 1, 8 do
    local x, y = a % 16, b % 16
    r = r + XOR4[x * 16 + y + 1] * m
    a, b, m = (a - x) / 16, (b - y) / 16, m * 16
  end
  return r
end

---@param x number
---@param y number
---@return number
local function add32(x, y)
  local s = x + y
  if s >= W then
    return s - W
  end
  return s
end

---@param x number
---@param k integer
---@return number
local function shl(x, k)
  return fmod(x * 2 ^ k, W)
end

---@param x number
---@param k integer
---@return number
local function shr(x, k)
  return floor(x / 2 ^ k)
end

--- JavaScript's ToUint32.
---@param n number
---@return number
local function toUint32(n)
  if n ~= n or n == huge or n == -huge then
    return 0
  end
  local t = n >= 0 and floor(n) or ceil(n)
  local r = fmod(t, W)
  if r < 0 then
    r = r + W
  end
  return r
end

--- The seed as words: a number is one word; a string is its bytes, four at a
--- time, little-endian, as v4's `toIntArray`.
---@param seed string|number
---@return number[]
local function seedWords(seed)
  if type(seed) == "number" then
    return { toUint32(seed) }
  end
  local words = {}
  for i = 1, #seed, 4 do
    local b0, b1, b2, b3 = byte(seed, i, i + 3)
    words[#words + 1] = b0 + (b1 or 0) * 256 + (b2 or 0) * 65536 + (b3 or 0) * 16777216
  end
  return words
end

--- A seeded Random, the same numbers as v4's `ISAAC_CSPRNG(seed)`.
---@param seed string|number
---@return leffect.Random
local function isaac(seed)
  local memory, result = {}, {}
  local accumulator, lastResult, counter = 0, 0, 0
  for i = 0, 255 do
    memory[i], result[i] = 0, 0
  end

  local words = seedWords(seed)
  for i = 1, #words do
    local k = (i - 1) % 256
    result[k] = (result[k] + words[i]) % W
  end

  local magic = 2654435769
  local a, b, c, d, e, f, g, h = magic, magic, magic, magic, magic, magic, magic, magic
  local function mix()
    a = bxor(a, shl(b, 11))
    d = add32(d, a)
    b = add32(b, c)
    b = bxor(b, shr(c, 2))
    e = add32(e, b)
    c = add32(c, d)
    c = bxor(c, shl(d, 8))
    f = add32(f, c)
    d = add32(d, e)
    d = bxor(d, shr(e, 16))
    g = add32(g, d)
    e = add32(e, f)
    e = bxor(e, shl(f, 10))
    h = add32(h, e)
    f = add32(f, g)
    f = bxor(f, shr(g, 4))
    a = add32(a, f)
    g = add32(g, h)
    g = bxor(g, shl(h, 8))
    b = add32(b, g)
    h = add32(h, a)
    h = bxor(h, shr(a, 9))
    c = add32(c, h)
    a = add32(a, b)
  end
  for _ = 1, 4 do
    mix()
  end
  for pass = 1, 2 do
    local source = pass == 1 and result or memory
    for i = 0, 255, 8 do
      a = add32(a, source[i])
      b = add32(b, source[i + 1])
      c = add32(c, source[i + 2])
      d = add32(d, source[i + 3])
      e = add32(e, source[i + 4])
      f = add32(f, source[i + 5])
      g = add32(g, source[i + 6])
      h = add32(h, source[i + 7])
      mix()
      memory[i], memory[i + 1], memory[i + 2], memory[i + 3] = a, b, c, d
      memory[i + 4], memory[i + 5], memory[i + 6], memory[i + 7] = e, f, g, h
    end
  end

  local function refill()
    counter = add32(counter, 1)
    lastResult = add32(lastResult, counter)
    for i = 0, 255 do
      local step = i % 4
      if step == 0 then
        accumulator = bxor(accumulator, shl(accumulator, 13))
      elseif step == 1 then
        accumulator = bxor(accumulator, shr(accumulator, 6))
      elseif step == 2 then
        accumulator = bxor(accumulator, shl(accumulator, 2))
      else
        accumulator = bxor(accumulator, shr(accumulator, 16))
      end
      accumulator = add32(memory[(i + 128) % 256], accumulator)
      local x = memory[i]
      local y = add32(memory[floor(x / 4) % 256], add32(accumulator, lastResult))
      memory[i] = y
      local r = add32(memory[floor(y / 1024) % 256], x)
      result[i] = r
      lastResult = r
    end
  end
  refill()
  local generation = 256

  local function nextWord()
    if generation == 0 then
      refill()
      generation = 255
    else
      generation = generation - 1
    end
    return result[generation]
  end

  local function nextDouble()
    local hi = nextWord() % 2097152 -- & 0x1FFFFF: the low 21 bits
    local lo = nextWord()
    return (hi * W + lo) / TWO53
  end

  return {
    nextDoubleUnsafe = function()
      return nextDouble()
    end,
    nextIntUnsafe = function()
      return scaleInt(nextDouble())
    end,
  }
end

--- Runs `self` with a Random seeded by `seed`, a string or a number. Each run
--- starts a fresh generator, which draws v4's numbers for the same seed.
---@param self leffect.Effect
---@param seed string|number
---@return leffect.Effect
function Random.withSeed(self, seed)
  local kind = type(seed)
  if kind ~= "string" and kind ~= "number" then
    error("Random.withSeed: the seed must be a string or a number, got " .. kind, 2)
  end
  return core.suspend(function()
    return Effect.provideService(self, RandomKey, isaac(seed))
  end)
end

-- Internal, for the specs.
Random._below = below
Random._isaac = isaac

return Random
