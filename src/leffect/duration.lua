--- Duration: a span of time (specifications/58-duration.md §58, 4.1.5's
--- `Duration` module).
---
--- ```lua
--- local d = Duration.fromInputUnsafe("1.5 seconds") -- or 1500, or { seconds = 1.5 }
--- print(Duration.seconds(1):sum("500 millis"):format()) --> 1s 500ms
--- ```
---
--- A Duration holds whole milliseconds, whole nanoseconds or an infinity, as
--- v4's does. v4 holds nanoseconds as `bigint`; here they are floats, exact up
--- to 2^53 ns (decision 87). Every function that takes a duration takes any
--- `Duration.Input`, which `fromInputUnsafe` decodes. A number means
--- milliseconds.

local Hash = require("leffect.hash")
local Option = require("leffect.option")

local error, getmetatable, pcall, setmetatable, tonumber, tostring, type =
  error, getmetatable, pcall, setmetatable, tonumber, tostring, type
local floor, fmod, huge = math.floor, math.fmod, math.huge
local format = string.format

---@class leffect.Duration.Value
---@field _tag "Millis"|"Nanos"|"Infinity"|"NegativeInfinity"
---@field millis number? Set for "Millis": a whole number.
---@field nanos number? Set for "Nanos": a whole number.

---@class leffect.Duration
---@field value leffect.Duration.Value
---@field isFinite fun(self: leffect.Duration): boolean
---@field isZero fun(self: leffect.Duration): boolean
---@field isNegative fun(self: leffect.Duration): boolean
---@field isPositive fun(self: leffect.Duration): boolean
---@field match fun(self: leffect.Duration, cases: leffect.Duration.Cases): any
---@field matchPair fun(self: leffect.Duration, that: leffect.Duration.Input, cases: leffect.Duration.PairCases): any
---@field toNanosUnsafe fun(self: leffect.Duration): number
---@field toMicros fun(self: leffect.Duration): number
---@field toMillis fun(self: leffect.Duration): number
---@field toSeconds fun(self: leffect.Duration): number
---@field toMinutes fun(self: leffect.Duration): number
---@field toHours fun(self: leffect.Duration): number
---@field toDays fun(self: leffect.Duration): number
---@field toWeeks fun(self: leffect.Duration): number
---@field toHrTime fun(self: leffect.Duration): number[]
---@field equals fun(self: leffect.Duration, that: leffect.Duration.Input): boolean
---@field isLessThan fun(self: leffect.Duration, that: leffect.Duration.Input): boolean
---@field isLessThanOrEqualTo fun(self: leffect.Duration, that: leffect.Duration.Input): boolean
---@field isGreaterThan fun(self: leffect.Duration, that: leffect.Duration.Input): boolean
---@field isGreaterThanOrEqualTo fun(self: leffect.Duration, that: leffect.Duration.Input): boolean
---@field between fun(self: leffect.Duration, bounds: leffect.Duration.Bounds): boolean
---@field min fun(self: leffect.Duration, that: leffect.Duration.Input): leffect.Duration
---@field max fun(self: leffect.Duration, that: leffect.Duration.Input): leffect.Duration
---@field clamp fun(self: leffect.Duration, bounds: leffect.Duration.Bounds): leffect.Duration
---@field sum fun(self: leffect.Duration, that: leffect.Duration.Input): leffect.Duration
---@field subtract fun(self: leffect.Duration, that: leffect.Duration.Input): leffect.Duration
---@field times fun(self: leffect.Duration, n: number): leffect.Duration
---@field divideUnsafe fun(self: leffect.Duration, n: number): leffect.Duration
---@field divide fun(self: leffect.Duration, n: number): leffect.Option
---@field toNanos fun(self: leffect.Duration): leffect.Option
---@field formatIso fun(self: leffect.Duration): leffect.Option
---@field abs fun(self: leffect.Duration): leffect.Duration
---@field negate fun(self: leffect.Duration): leffect.Duration
---@field parts fun(self: leffect.Duration): leffect.Duration.Parts
---@field format fun(self: leffect.Duration): string

---A duration given as a table of units, such as `{ minutes = 2 }`.
---@class leffect.Duration.Object
---@field weeks number?
---@field days number?
---@field hours number?
---@field minutes number?
---@field seconds number?
---@field milliseconds number?
---@field microseconds number?
---@field nanoseconds number?

---A Duration, a number of milliseconds, a string such as `"1.5 seconds"`, a
---pair `{ seconds, nanos }`, or a table such as `{ minutes = 2 }`.
---@alias leffect.Duration.Input leffect.Duration|number|string|number[]|leffect.Duration.Object

local Duration = {}

local DurationMT = { __name = "leffect.Duration" }

---@return leffect.Duration
local function new(value)
  return setmetatable({ value = value }, DurationMT)
end

local zero = new({ _tag = "Millis", millis = 0.0 })
local infinity = new({ _tag = "Infinity" })
local negativeInfinity = new({ _tag = "NegativeInfinity" })

--- The duration of length 0.
Duration.zero = zero
--- The infinite duration.
Duration.infinity = infinity
--- The negative infinite duration.
Duration.negativeInfinity = negativeInfinity

-- Numbers -------------------------------------------------------------------

-- Every stored number is a float, so that Lua 5.4's integers never wrap.

local function isFiniteNumber(n)
  return n - n == 0
end

local function isInteger(n)
  return n == floor(n) and n - n == 0
end

-- 0 - x, so that negating 0 gives 0 and not -0.
local function neg(x)
  return 0 - x
end

-- Rounds half away from zero, as v4's roundTiesAwayFromZero: the subtraction
-- is exact, where floor(a + 0.5) rounds 0.49999999999999994 up.
local function roundTiesAwayFromZero(x)
  local a = x < 0 and -x or x
  local r = floor(a) * 1.0
  if a - r >= 0.5 then
    r = r + 1
  end
  if r == 0 then
    return 0.0
  end
  return x < 0 and -r or r
end

-- a and d are whole and not negative: the quotient and the remainder, exact
-- below 2^53, where floor(a / d) can round up.
local function divmod(a, d)
  local r = fmod(a, d)
  return (a - r) / d, r
end

-- A whole number as JavaScript writes it, below 1e21: never "100.0".
local function whole(n)
  return format("%.0f", n)
end

-- Making values -------------------------------------------------------------

local function makeNanosValue(nanos)
  return new({ _tag = "Nanos", nanos = nanos * 1.0 })
end

--- v4's make for a number: milliseconds.
---@param ms number
---@return leffect.Duration
local function makeMillis(ms)
  if ms ~= ms or ms == 0 then
    return zero
  elseif ms == huge then
    return infinity
  elseif ms == -huge then
    return negativeInfinity
  elseif ms ~= floor(ms) then
    return makeNanosValue(roundTiesAwayFromZero(ms * 1e6))
  end
  return new({ _tag = "Millis", millis = ms * 1.0 })
end

--- v4's make for a bigint: a whole number of nanoseconds.
---@param nanos number
---@return leffect.Duration
local function makeNanos(nanos)
  if nanos == 0 then
    return zero
  end
  return makeNanosValue(nanos)
end

--- v4's fromNanosNumber: rounds a finite number of nanoseconds.
local function fromNanosNumber(nanos)
  if isFiniteNumber(nanos) then
    return makeNanos(roundTiesAwayFromZero(nanos))
  end
  return makeMillis(nanos)
end

local function checkNumber(n, name)
  if type(n) ~= "number" then
    error("Duration." .. name .. ": expected a number, got " .. type(n), 3)
  end
end

--- `n` nanoseconds. A fraction rounds, with ties away from zero.
---@param n number
---@return leffect.Duration
function Duration.nanos(n)
  checkNumber(n, "nanos")
  return fromNanosNumber(n)
end

--- `n` microseconds.
---@param n number
---@return leffect.Duration
function Duration.micros(n)
  checkNumber(n, "micros")
  return fromNanosNumber(n * 1e3)
end

--- `n` milliseconds.
---@param n number
---@return leffect.Duration
function Duration.millis(n)
  checkNumber(n, "millis")
  return makeMillis(n)
end

--- `n` seconds.
---@param n number
---@return leffect.Duration
function Duration.seconds(n)
  checkNumber(n, "seconds")
  return makeMillis(n * 1e3)
end

--- `n` minutes.
---@param n number
---@return leffect.Duration
function Duration.minutes(n)
  checkNumber(n, "minutes")
  return makeMillis(n * 6e4)
end

--- `n` hours.
---@param n number
---@return leffect.Duration
function Duration.hours(n)
  checkNumber(n, "hours")
  return makeMillis(n * 3.6e6)
end

--- `n` days.
---@param n number
---@return leffect.Duration
function Duration.days(n)
  checkNumber(n, "days")
  return makeMillis(n * 8.64e7)
end

--- `n` weeks.
---@param n number
---@return leffect.Duration
function Duration.weeks(n)
  checkNumber(n, "weeks")
  return makeMillis(n * 6.048e8)
end

-- Input (§58.2) ---------------------------------------------------------------

---@return any -- never returns
local function invalid(input)
  error("Invalid Input: " .. tostring(input), 0)
end

-- Milliseconds per unit, for the units parsed as milliseconds.
local MILLIS_PER = {
  milli = 1,
  millis = 1,
  second = 1e3,
  seconds = 1e3,
  minute = 6e4,
  minutes = 6e4,
  hour = 3.6e6,
  hours = 3.6e6,
  day = 8.64e7,
  days = 8.64e7,
  week = 6.048e8,
  weeks = 6.048e8,
}

-- Nanoseconds per unit, for the units parsed as nanoseconds.
local NANOS_PER = { nano = 1, nanos = 1, micro = 1e3, micros = 1e3 }

--- v4's parseNanos: the decimal `input` times `scale`, rounded with ties away
--- from zero. `scale` is `m * 10^e`. The whole part and the fraction are
--- scaled apart, and powers of ten cancel before any division, so ordinary
--- inputs never pass 2^53 on the way.
---@param input string
---@param m number
---@param e integer
---@return number
local function parseNanos(input, m, e)
  local negative = input:sub(1, 1) == "-"
  local wholePart, fraction = input:match("^%-?(%d+)%.?(%d*)$")
  fraction = fraction:gsub("0+$", "")
  local scale = m * 10 ^ e
  local total = tonumber(wholePart) * scale
  local k = #fraction
  if k > 0 then
    local f = tonumber(fraction) * m
    if e >= k then
      total = total + f * 10 ^ (e - k)
    else
      local den = 10 ^ (k - e)
      local q, r = divmod(f, den)
      if r * 2 >= den then
        q = q + 1
      end
      total = total + q
    end
  end
  return negative and neg(total) or total
end

-- m and e for each unit's nanoseconds, m * 10^e.
local SCALE = {
  [1] = { 1, 0 },
  [1e3] = { 1, 3 },
  [1e6] = { 1, 6 },
  [1e9] = { 1, 9 },
  [6e10] = { 6, 10 },
  [3.6e12] = { 36, 11 },
  [8.64e13] = { 864, 11 },
  [6.048e14] = { 6048, 11 },
}

local function parseScaled(input, nanosPerUnit)
  local s = SCALE[nanosPerUnit]
  return parseNanos(input, s[1], s[2])
end

--- v4's fromMillisString: keeps milliseconds only when they are exact.
local function fromMillisString(input, scale)
  local ms = tonumber(input) * scale
  if not isFiniteNumber(ms) then
    return makeMillis(ms)
  end
  local nanos = parseScaled(input, scale * 1e6)
  if isInteger(ms) and ms * 1e6 == nanos then
    return makeMillis(ms)
  end
  return makeNanos(nanos)
end

local function fromString(input)
  if input == "Infinity" then
    return infinity
  elseif input == "-Infinity" then
    return negativeInfinity
  end
  local number, unit = input:match("^(%-?%d+%.?%d*)%s+(%a+)$")
  if number == nil or number:sub(-1) == "." then
    return invalid(input)
  end
  local nanosPer = NANOS_PER[unit]
  if nanosPer then
    return makeNanos(parseScaled(number, nanosPer))
  end
  local millisPer = MILLIS_PER[unit]
  if millisPer then
    return fromMillisString(number, millisPer)
  end
  return invalid(input)
end

local function fromPair(input)
  local s, n = input[1], input[2]
  if type(s) ~= "number" or type(n) ~= "number" or input[3] ~= nil then
    return invalid(input)
  end
  if s ~= s or n ~= n then
    return zero
  elseif s == -huge or n == -huge then
    return negativeInfinity
  elseif s == huge or n == huge then
    return infinity
  end
  local nanos = s * 1e9 + n
  if isFiniteNumber(nanos) and isInteger(s) and isInteger(n) then
    return makeNanos(nanos)
  end
  return fromNanosNumber(nanos)
end

local FIELDS = {
  "weeks",
  "days",
  "hours",
  "minutes",
  "seconds",
  "milliseconds",
  "microseconds",
  "nanoseconds",
}

local NANOS_PER_FIELD = {
  weeks = 6.048e14,
  days = 8.64e13,
  hours = 3.6e12,
  minutes = 6e10,
  seconds = 1e9,
  milliseconds = 1e6,
  microseconds = 1e3,
  nanoseconds = 1,
}

-- JavaScript's truthiness for a number: 0 and NaN are unset.
local function set(v)
  return v ~= nil and v == v and v ~= 0
end

--- v4's sumObjectNanos: the exact sum, or nil if a field has a fraction.
local function sumObjectNanos(obj)
  local nanos = 0.0
  for i = 1, #FIELDS do
    local name = FIELDS[i]
    local v = obj[name]
    if set(v) then
      if not isInteger(v) then
        return nil
      end
      nanos = nanos + v * NANOS_PER_FIELD[name]
    end
  end
  return nanos
end

local function fromObject(input)
  for i = 1, #FIELDS do
    local v = input[FIELDS[i]]
    if v ~= nil and type(v) ~= "number" then
      return invalid(input)
    end
  end
  local ms = 0.0
  if set(input.weeks) then
    ms = ms + input.weeks * 6.048e8
  end
  if set(input.days) then
    ms = ms + input.days * 8.64e7
  end
  if set(input.hours) then
    ms = ms + input.hours * 3.6e6
  end
  if set(input.minutes) then
    ms = ms + input.minutes * 6e4
  end
  if set(input.seconds) then
    ms = ms + input.seconds * 1e3
  end
  if set(input.milliseconds) then
    ms = ms + input.milliseconds
  end
  local us, ns = input.microseconds, input.nanoseconds
  if not set(us) and not set(ns) then
    if not isFiniteNumber(ms) then
      return makeMillis(ms)
    end
    local exact = sumObjectNanos(input)
    if exact == nil or ms * 1e6 == exact then
      return makeMillis(ms)
    end
    return makeNanos(exact)
  end
  local nanos = ms * 1e6 + (us or 0) * 1e3 + (ns or 0)
  local exact = isFiniteNumber(nanos) and sumObjectNanos(input) or nil
  if exact == nil then
    return fromNanosNumber(nanos)
  end
  return makeNanos(exact)
end

--- Decodes any duration input, or raises `Invalid Input: <input>` (§58.2).
---@param input leffect.Duration.Input
---@return leffect.Duration
function Duration.fromInputUnsafe(input)
  local kind = type(input)
  if kind == "number" then
    return makeMillis(input)
  elseif kind == "string" then
    return fromString(input)
  elseif kind == "table" then
    local mt = getmetatable(input)
    if mt == DurationMT then
      return input --[[@as leffect.Duration]]
    elseif mt ~= nil then
      return invalid(input)
    elseif input[1] ~= nil then
      return fromPair(input)
    end
    return fromObject(input)
  end
  return invalid(input)
end

local decode = Duration.fromInputUnsafe

-- Checks --------------------------------------------------------------------

--- Whether `value` is a Duration.
---@param value any
---@return boolean
function Duration.isDuration(value)
  return getmetatable(value) == DurationMT
end

--- Whether the duration is neither infinity.
---@param self leffect.Duration.Input
---@return boolean
function Duration.isFinite(self)
  local tag = decode(self).value._tag
  return tag ~= "Infinity" and tag ~= "NegativeInfinity"
end

--- Whether the duration is 0.
---@param self leffect.Duration.Input
---@return boolean
function Duration.isZero(self)
  local v = decode(self).value
  if v._tag == "Millis" then
    return v.millis == 0
  elseif v._tag == "Nanos" then
    return v.nanos == 0
  end
  return false
end

--- Whether the duration is below 0.
---@param self leffect.Duration.Input
---@return boolean
function Duration.isNegative(self)
  local v = decode(self).value
  if v._tag == "Millis" then
    return v.millis < 0
  elseif v._tag == "Nanos" then
    return v.nanos < 0
  end
  return v._tag == "NegativeInfinity"
end

--- Whether the duration is above 0.
---@param self leffect.Duration.Input
---@return boolean
function Duration.isPositive(self)
  local v = decode(self).value
  if v._tag == "Millis" then
    return v.millis > 0
  elseif v._tag == "Nanos" then
    return v.nanos > 0
  end
  return v._tag == "Infinity"
end

-- Matching ------------------------------------------------------------------

---@class leffect.Duration.Cases
---@field onMillis fun(millis: number): any
---@field onNanos fun(nanos: number): any
---@field onInfinity fun(): any
---@field onNegativeInfinity (fun(): any)? Defaults to `onInfinity`.

--- Calls the case for the duration's form.
---@param self leffect.Duration.Input
---@param cases leffect.Duration.Cases
---@return any
function Duration.match(self, cases)
  local v = decode(self).value
  local tag = v._tag
  if tag == "Millis" then
    return cases.onMillis(v.millis)
  elseif tag == "Nanos" then
    return cases.onNanos(v.nanos)
  elseif tag == "Infinity" then
    return cases.onInfinity()
  end
  return (cases.onNegativeInfinity or cases.onInfinity)()
end

local function isInfinite(d)
  local tag = d.value._tag
  return tag == "Infinity" or tag == "NegativeInfinity"
end

--- The whole number of nanoseconds of a finite Duration.
local function nanosOf(d)
  local v = d.value
  if v._tag == "Millis" then
    return v.millis * 1e6
  end
  return v.nanos
end

---@class leffect.Duration.PairCases
---@field onMillis fun(self: number, that: number): any
---@field onNanos fun(self: number, that: number): any
---@field onInfinity fun(self: leffect.Duration, that: leffect.Duration): any

--- Calls `onInfinity` if either is infinite, `onMillis` if both are
--- milliseconds, and `onNanos` with both in nanoseconds otherwise.
---@param self leffect.Duration.Input
---@param that leffect.Duration.Input
---@param cases leffect.Duration.PairCases
---@return any
function Duration.matchPair(self, that, cases)
  self, that = decode(self), decode(that)
  if isInfinite(self) or isInfinite(that) then
    return cases.onInfinity(self, that)
  end
  if self.value._tag == "Millis" and that.value._tag == "Millis" then
    return cases.onMillis(self.value.millis, that.value.millis)
  end
  return cases.onNanos(nanosOf(self), nanosOf(that))
end

local matchPair = Duration.matchPair

-- Conversion ----------------------------------------------------------------

-- toMicros multiplies its milliseconds, as v4 does; the others divide.
local function converter(millisPer, nanosPer)
  return function(self)
    local v = decode(self).value
    local tag = v._tag
    if tag == "Millis" then
      if millisPer == "times1e3" then
        return v.millis * 1e3
      end
      return v.millis / millisPer
    elseif tag == "Nanos" then
      return v.nanos / nanosPer
    elseif tag == "Infinity" then
      return huge
    end
    return -huge
  end
end

--- The duration in microseconds, as a number.
Duration.toMicros = converter("times1e3", 1e3)
--- The duration in milliseconds, as a number.
Duration.toMillis = converter(1, 1e6)
--- The duration in seconds, as a number.
Duration.toSeconds = converter(1e3, 1e9)
--- The duration in minutes, as a number.
Duration.toMinutes = converter(6e4, 6e10)
--- The duration in hours, as a number.
Duration.toHours = converter(3.6e6, 3.6e12)
--- The duration in days, as a number.
Duration.toDays = converter(8.64e7, 8.64e13)
--- The duration in weeks, as a number.
Duration.toWeeks = converter(6.048e8, 6.048e14)

--- The duration in whole nanoseconds. Raises for an infinity.
---@param self leffect.Duration.Input
---@return number
function Duration.toNanosUnsafe(self)
  local d = decode(self)
  if isInfinite(d) then
    error("Cannot convert infinite duration to nanos", 2)
  end
  return nanosOf(d)
end

--- A pair `{ seconds, nanos }`, as Node's `process.hrtime` gives.
---@param self leffect.Duration.Input
---@return number[]
function Duration.toHrTime(self)
  local v = decode(self).value
  local tag = v._tag
  if tag == "Infinity" then
    return { huge, 0 }
  elseif tag == "NegativeInfinity" then
    return { -huge, 0 }
  end
  local s, ns
  local negative
  if tag == "Millis" then
    negative = v.millis < 0
    local ms
    s, ms = divmod(negative and -v.millis or v.millis, 1e3)
    ns = ms * 1e6
  else
    negative = v.nanos < 0
    s, ns = divmod(negative and -v.nanos or v.nanos, 1e9)
  end
  if negative then
    return { neg(s), neg(ns) }
  end
  return { s, ns }
end

-- Order ---------------------------------------------------------------------

local function compare(a, b)
  return a < b and -1 or (a > b and 1 or 0)
end

local orderCases = {
  onMillis = compare,
  onNanos = compare,
  onInfinity = function(self, that)
    local s, t = self.value._tag, that.value._tag
    if s == t then
      return 0
    elseif s == "Infinity" then
      return 1
    elseif s == "NegativeInfinity" then
      return -1
    elseif t == "Infinity" then
      return -1
    end
    return 1
  end,
}

--- -1, 0 or 1, as `self` is shorter than, as long as, or longer than `that`.
---@param self leffect.Duration.Input
---@param that leffect.Duration.Input
---@return integer
function Duration.Order(self, that)
  return matchPair(self, that, orderCases)
end

local Order = Duration.Order

local function same(a, b)
  return a == b
end

local equivalenceCases = {
  onMillis = same,
  onNanos = same,
  onInfinity = function(self, that)
    return self.value._tag == that.value._tag
  end,
}

--- Whether the two are the same length, whatever their forms.
---@param self leffect.Duration.Input
---@param that leffect.Duration.Input
---@return boolean
function Duration.Equivalence(self, that)
  return matchPair(self, that, equivalenceCases)
end

local Equivalence = Duration.Equivalence

--- The same as `Equivalence`.
Duration.equals = Equivalence

--- Whether `self` is shorter than `that`.
---@param self leffect.Duration.Input
---@param that leffect.Duration.Input
---@return boolean
function Duration.isLessThan(self, that)
  return Order(self, that) == -1
end

--- Whether `self` is no longer than `that`.
---@param self leffect.Duration.Input
---@param that leffect.Duration.Input
---@return boolean
function Duration.isLessThanOrEqualTo(self, that)
  return Order(self, that) ~= 1
end

--- Whether `self` is longer than `that`.
---@param self leffect.Duration.Input
---@param that leffect.Duration.Input
---@return boolean
function Duration.isGreaterThan(self, that)
  return Order(self, that) == 1
end

--- Whether `self` is no shorter than `that`.
---@param self leffect.Duration.Input
---@param that leffect.Duration.Input
---@return boolean
function Duration.isGreaterThanOrEqualTo(self, that)
  return Order(self, that) ~= -1
end

---@class leffect.Duration.Bounds
---@field minimum leffect.Duration.Input
---@field maximum leffect.Duration.Input

--- Whether `self` is within the bounds, both included.
---@param self leffect.Duration.Input
---@param bounds leffect.Duration.Bounds
---@return boolean
function Duration.between(self, bounds)
  return Order(self, bounds.minimum) ~= -1 and Order(self, bounds.maximum) ~= 1
end

--- The shorter of the two; `self` when they are equal.
---@param self leffect.Duration.Input
---@param that leffect.Duration.Input
---@return leffect.Duration
function Duration.min(self, that)
  self, that = decode(self), decode(that)
  if self == that or Order(self, that) < 1 then
    return self
  end
  return that
end

--- The longer of the two; `self` when they are equal.
---@param self leffect.Duration.Input
---@param that leffect.Duration.Input
---@return leffect.Duration
function Duration.max(self, that)
  self, that = decode(self), decode(that)
  if self == that or Order(self, that) > -1 then
    return self
  end
  return that
end

--- `self`, kept within the bounds.
---@param self leffect.Duration.Input
---@param bounds leffect.Duration.Bounds
---@return leffect.Duration
function Duration.clamp(self, bounds)
  return Duration.min(bounds.maximum, Duration.max(bounds.minimum, self))
end

-- Arithmetic ----------------------------------------------------------------

local sumCases = {
  onMillis = function(a, b)
    return makeMillis(a + b)
  end,
  onNanos = function(a, b)
    return makeNanos(a + b)
  end,
  onInfinity = function(self, that)
    local s, t = self.value._tag, that.value._tag
    if
      (s == "Infinity" and t == "NegativeInfinity") or (s == "NegativeInfinity" and t == "Infinity")
    then
      return zero
    elseif s == "Infinity" or t == "Infinity" then
      return infinity
    end
    return negativeInfinity
  end,
}

--- The sum of the two. An infinity plus the other infinity is zero, as in v4.
---@param self leffect.Duration.Input
---@param that leffect.Duration.Input
---@return leffect.Duration
function Duration.sum(self, that)
  return matchPair(self, that, sumCases)
end

local subtractCases = {
  onMillis = function(a, b)
    return makeMillis(a - b)
  end,
  onNanos = function(a, b)
    return makeNanos(a - b)
  end,
  onInfinity = function(self, that)
    local s, t = self.value._tag, that.value._tag
    if s == "Infinity" then
      return t == "Infinity" and zero or infinity
    elseif s == "NegativeInfinity" then
      return t == "NegativeInfinity" and zero or negativeInfinity
    end
    return t == "Infinity" and negativeInfinity or infinity
  end,
}

--- `self` minus `that`.
---@param self leffect.Duration.Input
---@param that leffect.Duration.Input
---@return leffect.Duration
function Duration.subtract(self, that)
  return matchPair(self, that, subtractCases)
end

local function signed(n, positive, negative)
  if n > 0 then
    return positive
  elseif n < 0 then
    return negative
  end
  return zero
end

--- `self` times `n`.
---@param self leffect.Duration.Input
---@param n number
---@return leffect.Duration
function Duration.times(self, n)
  local v = decode(self).value
  local tag = v._tag
  if tag == "Millis" then
    return makeMillis(v.millis * n)
  elseif tag == "Nanos" then
    if isInteger(n) then
      return makeNanos(v.nanos * n)
    end
    -- v4 computes exactly in bigint past 2^53; a float can't.
    return fromNanosNumber(v.nanos * n)
  elseif tag == "Infinity" then
    return signed(n, infinity, negativeInfinity)
  end
  return signed(n, negativeInfinity, infinity)
end

--- `self` divided by `n`. Dividing by a non-finite number gives zero. As in
--- v4, nanoseconds divide as a `bigint` does: by a whole number, truncating
--- toward zero; by a fraction, giving zero; by 0, giving an infinity whose
--- sign follows IEEE 754.
---@param self leffect.Duration.Input
---@param n number
---@return leffect.Duration
function Duration.divideUnsafe(self, n)
  if not isFiniteNumber(n) then
    return zero
  end
  local v = decode(self).value
  local tag = v._tag
  if tag == "Millis" then
    return makeMillis(v.millis / n)
  elseif tag == "Nanos" then
    local nanos = v.nanos --[[@as number]]
    if n == 0 then
      if nanos == 0 then
        return zero
      end
      return ((nanos > 0) == (1 / n > 0)) and infinity or negativeInfinity
    elseif not isInteger(n) then
      return zero
    end
    local r = fmod(nanos, n)
    return makeNanos((nanos - r) / n)
  elseif tag == "Infinity" then
    return signed(n, infinity, negativeInfinity)
  end
  return signed(n, negativeInfinity, infinity)
end

--- The duration without its sign. Either infinity gives `infinity`.
---@param self leffect.Duration.Input
---@return leffect.Duration
function Duration.abs(self)
  local d = decode(self)
  local v = d.value
  local tag = v._tag
  if tag == "Millis" then
    return v.millis < 0 and makeMillis(-v.millis) or d
  elseif tag == "Nanos" then
    return v.nanos < 0 and makeNanos(-v.nanos) or d
  end
  return infinity
end

--- The duration with its sign flipped.
---@param self leffect.Duration.Input
---@return leffect.Duration
function Duration.negate(self)
  local d = decode(self)
  local v = d.value
  local tag = v._tag
  if tag == "Millis" then
    return v.millis == 0 and d or makeMillis(-v.millis)
  elseif tag == "Nanos" then
    return v.nanos == 0 and d or makeNanos(-v.nanos)
  elseif tag == "Infinity" then
    return negativeInfinity
  end
  return infinity
end

-- Text (§58.4) ----------------------------------------------------------------

---@class leffect.Duration.Parts
---@field days number
---@field hours number
---@field minutes number
---@field seconds number
---@field millis number
---@field nanos number

--- The duration split into days, hours, minutes, seconds, milliseconds and
--- nanoseconds. Each part has the duration's sign.
---@param self leffect.Duration.Input
---@return leffect.Duration.Parts
function Duration.parts(self)
  local v = decode(self).value
  local tag = v._tag
  if tag == "Infinity" or tag == "NegativeInfinity" then
    local x = tag == "Infinity" and huge or -huge
    return { days = x, hours = x, minutes = x, seconds = x, millis = x, nanos = x }
  end
  local negative, ms, nanos
  if tag == "Millis" then
    negative = v.millis < 0
    ms, nanos = negative and -v.millis or v.millis, 0.0
  else
    negative = v.nanos < 0
    ms, nanos = divmod(negative and -v.nanos or v.nanos, 1e6)
  end
  local sec, millis = divmod(ms, 1e3)
  local min, seconds = divmod(sec, 60)
  local hr, minutes = divmod(min, 60)
  local days, hours = divmod(hr, 24)
  local p = {
    days = days,
    hours = hours,
    minutes = minutes,
    seconds = seconds,
    millis = millis,
    nanos = nanos,
  }
  if negative then
    for k, x in pairs(p) do
      p[k] = neg(x)
    end
  end
  return p
end

--- The duration as text, such as `"1d 2h 3m 4s 5ms 6ns"`. Zero is `"0"`.
---@param self leffect.Duration.Input
---@return string
function Duration.format(self)
  local d = decode(self)
  local tag = d.value._tag
  if tag == "Infinity" then
    return "Infinity"
  elseif tag == "NegativeInfinity" then
    return "-Infinity"
  elseif Duration.isZero(d) then
    return "0"
  elseif Duration.isNegative(d) then
    return "-" .. Duration.format(Duration.abs(d))
  end
  local p = Duration.parts(d)
  local pieces = {}
  local function add(n, suffix)
    if n ~= 0 then
      pieces[#pieces + 1] = whole(n) .. suffix
    end
  end
  add(p.days, "d")
  add(p.hours, "h")
  add(p.minutes, "m")
  add(p.seconds, "s")
  add(p.millis, "ms")
  add(p.nanos, "ns")
  return table.concat(pieces, " ")
end

--- v4's toString: `"100 millis"`, `"1500000 nanos"`, `"Infinity"` or
--- `"-Infinity"`.
---@param self leffect.Duration.Input
---@return string
function Duration.toString(self)
  local v = decode(self).value
  local tag = v._tag
  if tag == "Millis" then
    return whole(v.millis) .. " millis"
  elseif tag == "Nanos" then
    return whole(v.nanos) .. " nanos"
  end
  return tag == "Infinity" and "Infinity" or "-Infinity"
end

-- Option forms (specifications/69-runtime-options.md §70.1) -------------------------

--- `fromInputUnsafe` as an Option: an invalid input gives `none()`.
---@param input any
---@return leffect.Option
function Duration.fromInput(input)
  local ok, d = pcall(decode, input)
  if ok then
    return Option.some(d)
  end
  return Option.none()
end

--- `toNanosUnsafe` as an Option: an infinity or an invalid input gives
--- `none()`.
---@param self leffect.Duration.Input
---@return leffect.Option
function Duration.toNanos(self)
  local ok, d = pcall(decode, self)
  if not ok or isInfinite(d) then
    return Option.none()
  end
  return Option.some(nanosOf(d))
end

--- `divideUnsafe` as an Option, as v4's `divide`: `none()` for a non-finite
--- `n`, for 0 and -0, and for a `Nanos` value divided by a fraction.
---@param self leffect.Duration.Input
---@param n number
---@return leffect.Option
function Duration.divide(self, n)
  local d = decode(self)
  if type(n) ~= "number" or not isFiniteNumber(n) or n == 0 then
    return Option.none()
  elseif d.value._tag == "Nanos" and not isInteger(n) then
    return Option.none()
  end
  return Option.some(Duration.divideUnsafe(d, n))
end

-- ISO 8601, below the cut line (§70.1) -----------------------------------------

local NANOS_PER_SECOND = 1e9
local NANOS_PER_MINUTE = 6e10
local NANOS_PER_HOUR = 3.6e12
local NANOS_PER_DAY = 8.64e13
local NANOS_PER_WEEK = 6.048e14

local TIME_UNITS = {
  { "H", NANOS_PER_HOUR },
  { "M", NANOS_PER_MINUTE },
  { "S", NANOS_PER_SECOND },
}

-- Nanoseconds in `count` units and the fraction digits `fraction` (up to 9).
local function isoComponent(count, fraction, scale)
  local total = tonumber(count) * scale
  if fraction then
    total = total + tonumber(fraction .. ("0"):rep(9 - #fraction)) * (scale / NANOS_PER_SECOND)
  end
  return total
end

--- Parses an ISO 8601 duration, as v4's `fromIso`: an optional sign, `P`,
--- then weeks and days, then `T` with hours, minutes and seconds. Only the
--- last time component may have a fraction. Anything else gives `none()`.
---@param input string
---@return leffect.Option
function Duration.fromIso(input)
  if type(input) ~= "string" then
    return Option.none()
  end
  local len = #input
  local i, sign = 1, 1
  local first = input:sub(1, 1)
  if first == "+" or first == "-" then
    sign = first == "-" and -1 or 1
    i = 2
  end
  if input:sub(i, i) ~= "P" then
    return Option.none()
  end
  i = i + 1
  if i > len then
    return Option.none()
  end
  local total = 0
  local w, afterW = input:match("^(%d+)W()", i)
  if w then
    total = total + isoComponent(w, nil, NANOS_PER_WEEK)
    i = afterW
  end
  local d, afterD = input:match("^(%d+)D()", i)
  if d then
    total = total + isoComponent(d, nil, NANOS_PER_DAY)
    i = afterD
  end
  if i <= len then
    if input:sub(i, i) ~= "T" then
      return Option.none()
    end
    i = i + 1
    if i > len then
      return Option.none()
    end
    local hadFraction = false
    for _, unit in ipairs(TIME_UNITS) do
      local count, fraction, after = input:match("^(%d+)[.,](%d+)" .. unit[1] .. "()", i)
      if not count then
        count, after = input:match("^(%d+)" .. unit[1] .. "()", i)
      end
      if count then
        if hadFraction or (fraction and #fraction > 9) then
          return Option.none()
        end
        hadFraction = fraction ~= nil
        total = total + isoComponent(count, fraction, unit[2])
        i = after
      end
    end
    if i <= len then
      return Option.none()
    end
  end
  local nanos = sign * total
  local ms = nanos / 1e6
  if fmod(nanos, 1e6) == 0 and ms <= 9007199254740991 and ms >= -9007199254740991 then
    return Option.some(makeMillis(ms))
  end
  return Option.some(makeNanos(nanos))
end

local NANOS_UNITS =
  { day = NANOS_PER_DAY, hour = NANOS_PER_HOUR, minute = NANOS_PER_MINUTE, second = 1e9 }
local MILLIS_UNITS = { day = 8.64e7, hour = 3.6e6, minute = 6e4, second = 1e3 }

--- Formats a finite Duration as ISO 8601, as v4's `formatIso`; an infinity
--- gives `none()`. A `Millis` value is split in whole milliseconds, so it
--- stays exact.
---@param self leffect.Duration.Input
---@return leffect.Option
function Duration.formatIso(self)
  local v = decode(self).value
  local tag = v._tag
  if tag == "Infinity" or tag == "NegativeInfinity" then
    return Option.none()
  end
  local n, units, fractionScale
  if tag == "Millis" then
    n, units, fractionScale = v.millis, MILLIS_UNITS, 1e6
  else
    n, units, fractionScale = v.nanos, NANOS_UNITS, 1
  end
  local a = n < 0 and -n or n
  local days, rest = divmod(a, units.day)
  local hours
  hours, rest = divmod(rest, units.hour)
  local minutes
  minutes, rest = divmod(rest, units.minute)
  local seconds, fraction = divmod(rest, units.second)
  fraction = fraction * fractionScale
  local time = ""
  if hours ~= 0 then
    time = time .. whole(hours) .. "H"
  end
  if minutes ~= 0 then
    time = time .. whole(minutes) .. "M"
  end
  if fraction ~= 0 then
    local digits = (format("%09.0f", fraction):gsub("0+$", ""))
    time = time .. whole(seconds) .. "." .. digits .. "S"
  elseif seconds ~= 0 then
    time = time .. whole(seconds) .. "S"
  end
  local out = n < 0 and "-P" or "P"
  if days ~= 0 then
    out = out .. whole(days) .. "D"
  end
  if time ~= "" then
    out = out .. "T" .. time
  end
  if out == "P" then
    out = "PT0S"
  end
  return Option.some(out)
end

-- Equality (§58.5) and methods ----------------------------------------------------

DurationMT.__tostring = Duration.toString

DurationMT.__equals = function(self, that)
  return getmetatable(that) == DurationMT and Equivalence(self, that)
end

DurationMT.__hash = function(self)
  if isInfinite(self) then
    return Hash.structure(self.value)
  end
  return Hash.number(nanosOf(self))
end

local methods = {}
for _, name in ipairs({
  "isFinite",
  "isZero",
  "isNegative",
  "isPositive",
  "match",
  "matchPair",
  "toNanosUnsafe",
  "toMicros",
  "toMillis",
  "toSeconds",
  "toMinutes",
  "toHours",
  "toDays",
  "toWeeks",
  "toHrTime",
  "equals",
  "isLessThan",
  "isLessThanOrEqualTo",
  "isGreaterThan",
  "isGreaterThanOrEqualTo",
  "between",
  "min",
  "max",
  "clamp",
  "sum",
  "subtract",
  "times",
  "divideUnsafe",
  "divide",
  "toNanos",
  "formatIso",
  "abs",
  "negate",
  "parts",
  "format",
}) do
  methods[name] = Duration[name]
end
DurationMT.__index = methods

return Duration
