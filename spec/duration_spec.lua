-- Duration (specifications/58-duration.md §58). The expected values come
-- from v4 (4.1.5) under Node (§63, decision 97).

local leffect = require("leffect")
local Duration = leffect.Duration
local Effect = leffect.Effect
local Equal = leffect.Equal
local Hash = leffect.Hash

-- A Duration as v4's tag and number, written the same on both runtimes.
local function show(d)
  local v = d.value
  if v._tag == "Millis" then
    return "Millis " .. string.format("%.0f", v.millis)
  elseif v._tag == "Nanos" then
    return "Nanos " .. string.format("%.0f", v.nanos)
  end
  return v._tag
end

local function decoded(input)
  return show(Duration.fromInputUnsafe(input))
end

local nan = 0 / 0
local inf = math.huge
-- LuaJIT folds the literal -0.0 to 0, so negative zero is computed.
local negZero = -1 / inf

describe("Duration", function()
  describe("making values", function()
    it("keeps whole milliseconds, and turns fractions into nanoseconds", function()
      assert.are.equal("Millis 100", show(Duration.millis(100)))
      assert.are.equal("Nanos 1500000", show(Duration.millis(1.5)))
      assert.are.equal("Nanos 100000", show(Duration.millis(0.1)))
      assert.are.equal("Millis -1", show(Duration.millis(-1)))
    end)

    it("gives zero for NaN and -0, and the infinities for ±infinity", function()
      assert.are.equal(Duration.zero, Duration.millis(nan))
      assert.are.equal(Duration.zero, Duration.millis(negZero))
      assert.are.equal(Duration.zero, Duration.nanos(0))
      assert.are.equal(Duration.infinity, Duration.millis(inf))
      assert.are.equal(Duration.negativeInfinity, Duration.millis(-inf))
    end)

    it("rounds nanoseconds with ties away from zero", function()
      assert.are.equal("Nanos 3", show(Duration.nanos(2.5)))
      assert.are.equal("Nanos -3", show(Duration.nanos(-2.5)))
      assert.are.equal(Duration.zero, Duration.nanos(0.49999999999999994))
      -- v4 keeps a fraction of a millisecond that rounds to 0 as Nanos 0.
      assert.are.equal("Nanos 0", show(Duration.millis(1e-7)))
      assert.are.equal("Nanos 1", show(Duration.millis(5e-7)))
      assert.are.equal("Nanos -1", show(Duration.millis(-5e-7)))
    end)

    it("has a constructor for each unit", function()
      assert.are.equal("Nanos 3", show(Duration.nanos(3)))
      assert.are.equal("Nanos 2000", show(Duration.micros(2)))
      assert.are.equal("Millis 1500", show(Duration.seconds(1.5)))
      assert.are.equal("Millis 30000", show(Duration.minutes(0.5)))
      assert.are.equal("Millis 3600000", show(Duration.hours(1)))
      assert.are.equal("Millis 86400000", show(Duration.days(1)))
      assert.are.equal("Millis 604800000", show(Duration.weeks(1)))
      assert.are.equal("Nanos 100", show(Duration.seconds(0.0000001)))
    end)

    it("raises for a constructor given a non-number", function()
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Duration.millis("1")
      end)
    end)
  end)

  describe("fromInputUnsafe", function()
    local corpus = {
      { 100, "Millis 100" },
      { 1.5, "Nanos 1500000" },
      { -1, "Millis -1" },
      { "1 second", "Millis 1000" },
      { "1.5 seconds", "Millis 1500" },
      { "1.1 seconds", "Millis 1100" },
      { "0.1 seconds", "Millis 100" },
      { "0.3 seconds", "Millis 300" },
      { "-1.5 minutes", "Millis -90000" },
      { "-0.5 millis", "Nanos -500000" },
      { "3 nanos", "Nanos 3" },
      { "2 micros", "Nanos 2000" },
      { "2.5 nanos", "Nanos 3" },
      { "-2.5 nanos", "Nanos -3" },
      { "2.5 micros", "Nanos 2500" },
      { "1.123456789 weeks", "Nanos 679466665987200" },
      { "0.0000001 millis", "Millis 0" },
      { "0.0000005 millis", "Nanos 1" },
      { "-0.0000005 millis", "Nanos -1" },
      { "1.0000000001 seconds", "Nanos 1000000000" },
      -- The milliseconds round to a whole number; the nanoseconds stay exact.
      { "9000000000.0000006 millis", "Nanos 9000000000000001" },
      { "0 seconds", "Millis 0" },
      { "-0 seconds", "Millis 0" },
      { "-0.0 millis", "Millis 0" },
      { "01 second", "Millis 1000" },
      { "1  second", "Millis 1000" },
      { "1\tsecond", "Millis 1000" },
      { "Infinity", "Infinity" },
      { "-Infinity", "NegativeInfinity" },
      { "2 nano", "Nanos 2" },
      { "2 nanos", "Nanos 2" },
      { "2 micro", "Nanos 2000" },
      { "2 micros", "Nanos 2000" },
      { "2 milli", "Millis 2" },
      { "2 millis", "Millis 2" },
      { "2 second", "Millis 2000" },
      { "2 seconds", "Millis 2000" },
      { "2 minute", "Millis 120000" },
      { "2 minutes", "Millis 120000" },
      { "2 hour", "Millis 7200000" },
      { "2 hours", "Millis 7200000" },
      { "2 day", "Millis 172800000" },
      { "2 days", "Millis 172800000" },
      { "2 week", "Millis 1209600000" },
      { "2 weeks", "Millis 1209600000" },
      { { 1, 500 }, "Nanos 1000000500" },
      { { 1.5, 0 }, "Nanos 1500000000" },
      { { -1, 5 }, "Nanos -999999995" },
      { { nan, 1 }, "Millis 0" },
      { { inf, 0 }, "Infinity" },
      { { -inf, 1 }, "NegativeInfinity" },
      { { 1, -inf }, "NegativeInfinity" },
      { { inf, -inf }, "NegativeInfinity" },
      { { 1e300, 0 }, "Infinity" },
      { { 0, 0.5 }, "Nanos 1" },
      { { 0, -0.5 }, "Nanos -1" },
      { { 0, 0 }, "Millis 0" },
      { { seconds = 1, milliseconds = 500 }, "Millis 1500" },
      { { microseconds = 1 }, "Nanos 1000" },
      { { days = 0.5 }, "Millis 43200000" },
      { {}, "Millis 0" },
      { { foo = 1 }, "Millis 0" },
      { { seconds = nan }, "Millis 0" },
      { { seconds = nan, nanoseconds = 1 }, "Nanos 1" },
      { { microseconds = nan, nanoseconds = 1 }, "Millis 0" },
      { { seconds = 1.5 }, "Millis 1500" },
      { { milliseconds = 0.5 }, "Nanos 500000" },
      { { seconds = inf }, "Infinity" },
      { { seconds = 1, nanoseconds = inf }, "Infinity" },
      { { seconds = inf, microseconds = 1 }, "Infinity" },
      { { nanoseconds = 1.5 }, "Nanos 2" },
      { { nanoseconds = -2.5 }, "Nanos -3" },
      { { weeks = 1, days = 1, hours = 1, minutes = 1 }, "Millis 694860000" },
      { { seconds = 0.1, milliseconds = 0.2 }, "Nanos 100200000" },
      { { seconds = 1, microseconds = 0.5 }, "Nanos 1000000500" },
    }

    for i, case in ipairs(corpus) do
      local label = type(case[1]) == "table" and ("table #" .. i)
        or string.format("%q", tostring(case[1]))
      it("decodes " .. label .. " as v4 does", function()
        assert.are.equal(case[2], decoded(case[1]))
      end)
    end

    it("decodes a Duration to itself", function()
      local d = Duration.millis(5)
      assert.are.equal(d, Duration.fromInputUnsafe(d))
    end)

    it("raises Invalid Input for anything else", function()
      local bad = {
        "1 fortnight",
        "1.second",
        "1.",
        "1. second",
        "infinity",
        "10",
        " 1 second",
        "1 second ",
        "1 Second",
        "+1 second",
        ".5 second",
        "1e3 millis",
        true,
        { 1, 2, 3 },
        { 1 },
        { 1, "a" },
        { seconds = "1" },
        Effect.succeed(1),
        Effect.void,
      }
      for _, input in ipairs(bad) do
        local ok, err = pcall(Duration.fromInputUnsafe, input)
        assert.is_false(ok)
        assert.are.equal("Invalid Input: " .. tostring(input), err)
      end
      local ok, err = pcall(Duration.fromInputUnsafe, nil)
      assert.is_false(ok)
      assert.are.equal("Invalid Input: nil", err)
    end)
  end)

  describe("conversion", function()
    it("converts milliseconds", function()
      local d = Duration.millis(1500)
      assert.are.equal(1500000, d:toMicros())
      assert.are.equal(1500, d:toMillis())
      assert.are.equal(1.5, d:toSeconds())
      assert.are.equal(0.025, d:toMinutes())
      assert.are.equal(0.0004166666666666667, d:toHours())
      assert.are.equal(0.00001736111111111111, d:toDays())
      assert.are.equal(0.00000248015873015873, d:toWeeks())
      assert.are.equal(1500000000, d:toNanosUnsafe())
      assert.are.same({ 1, 500000000 }, d:toHrTime())
    end)

    it("converts nanoseconds", function()
      local d = Duration.nanos(1234567891)
      assert.are.equal(1234567.891, d:toMicros())
      assert.are.equal(1234.567891, d:toMillis())
      assert.are.equal(1.234567891, d:toSeconds())
      assert.are.equal(0.020576131516666665, d:toMinutes())
      assert.are.equal(0.00034293552527777776, d:toHours())
      assert.are.equal(0.000014288980219907407, d:toDays())
      assert.are.equal(0.000002041282888558201, d:toWeeks())
      assert.are.equal(1234567891, d:toNanosUnsafe())
      assert.are.same({ 1, 234567891 }, d:toHrTime())
    end)

    it("keeps the sign in toHrTime", function()
      assert.are.same({ -1, -500000000 }, Duration.millis(-1500):toHrTime())
      assert.are.same({ -1, -234567891 }, Duration.nanos(-1234567891):toHrTime())
      assert.are.same({ 0, -1 }, Duration.nanos(-1):toHrTime())
    end)

    it("gives ±infinity for the infinities, and toNanosUnsafe raises", function()
      for _, f in ipairs({
        "toMicros",
        "toMillis",
        "toSeconds",
        "toMinutes",
        "toHours",
        "toDays",
        "toWeeks",
      }) do
        assert.are.equal(inf, Duration[f](Duration.infinity))
        assert.are.equal(-inf, Duration[f](Duration.negativeInfinity))
      end
      assert.are.same({ inf, 0 }, Duration.toHrTime(Duration.infinity))
      assert.are.same({ -inf, 0 }, Duration.toHrTime(Duration.negativeInfinity))
      assert.has_error(function()
        Duration.toNanosUnsafe(Duration.infinity)
      end)
    end)

    it("takes any input", function()
      assert.are.equal(1.5, Duration.toSeconds("1.5 seconds"))
      assert.are.equal(1500, Duration.toMillis({ seconds = 1.5 }))
      assert.are.equal(2, Duration.toMillis(2))
    end)
  end)

  describe("matching", function()
    local cases = {
      onMillis = function(ms)
        return "ms " .. ms
      end,
      onNanos = function(ns)
        return "ns " .. ns
      end,
      onInfinity = function()
        return "inf"
      end,
    }

    it("calls the case for the form, with -infinity defaulting to onInfinity", function()
      assert.are.equal("ms 5", Duration.match(Duration.millis(5), cases):gsub("%.0", ""))
      assert.are.equal("ns 7", Duration.match(Duration.nanos(7), cases):gsub("%.0", ""))
      assert.are.equal("inf", Duration.match(Duration.negativeInfinity, cases))
      cases.onNegativeInfinity = function()
        return "-inf"
      end
      assert.are.equal("-inf", Duration.match(Duration.negativeInfinity, cases))
    end)

    it("matches a pair in nanoseconds unless both are milliseconds", function()
      local pair = {
        onMillis = function(a, b)
          return { "ms", a, b }
        end,
        onNanos = function(a, b)
          return { "ns", a, b }
        end,
        onInfinity = function()
          return { "inf" }
        end,
      }
      assert.are.same({ "ms", 1, 2 }, Duration.matchPair(1, 2, pair))
      assert.are.same({ "ns", 1e6, 5 }, Duration.matchPair(1, Duration.nanos(5), pair))
      assert.are.same({ "inf" }, Duration.matchPair(1, "Infinity", pair))
    end)
  end)

  describe("order and equality", function()
    local a, b = Duration.millis(1), Duration.nanos(1e6)

    it("equates the same length in either form, and hashes it alike", function()
      assert.is_true(Duration.equals(a, b))
      assert.is_true(Equal.equals(a, b))
      assert.are.equal(Hash.hash(a), Hash.hash(b))
      -- An integer literal on Lua 5.4 hashes as the float does.
      assert.are.equal(Hash.hash(a), Hash.hash(Duration.nanos(1000000)))
      assert.is_true(Equal.equals(Duration.infinity, Duration.fromInputUnsafe("Infinity")))
      assert.is_false(Equal.equals(Duration.infinity, Duration.negativeInfinity))
      assert.is_false(Equal.equals(a, Duration.millis(2)))
      assert.is_false(Equal.equals(a, 1))
    end)

    it("orders finite values and the infinities", function()
      assert.are.equal(0, Duration.Order(a, b))
      assert.are.equal(1, Duration.Order(Duration.millis(1), Duration.nanos(1)))
      assert.are.equal(1, Duration.Order(Duration.infinity, Duration.millis(1)))
      assert.are.equal(-1, Duration.Order(Duration.negativeInfinity, Duration.millis(1)))
      assert.are.equal(0, Duration.Order(Duration.infinity, Duration.infinity))
      assert.are.equal(1, Duration.Order(Duration.millis(1), Duration.negativeInfinity))
      assert.are.equal(-1, Duration.Order(Duration.negativeInfinity, Duration.infinity))
    end)

    it("compares", function()
      assert.is_true(Duration.isLessThan(1, 2))
      assert.is_false(Duration.isLessThan(a, b))
      assert.is_true(Duration.isLessThanOrEqualTo(a, b))
      assert.is_true(Duration.isGreaterThan(2, 1))
      assert.is_false(Duration.isGreaterThan(a, b))
      assert.is_true(Duration.isGreaterThanOrEqualTo(a, b))
    end)

    it("has between, min, max and clamp, keeping self on a tie", function()
      local bounds = { minimum = Duration.millis(1), maximum = Duration.millis(3) }
      assert.is_true(Duration.between(Duration.millis(2), bounds))
      assert.is_true(Duration.between(Duration.millis(1), bounds))
      assert.is_true(Duration.between(Duration.millis(3), bounds))
      assert.is_false(Duration.between(Duration.millis(4), bounds))
      assert.are.equal(a, Duration.min(a, b))
      assert.are.equal(a, Duration.max(a, b))
      assert.are.equal(b, Duration.min(b, a))
      assert.are.equal(b, Duration.max(b, a))
      assert.are.equal("Millis 1", show(Duration.min(1, 2)))
      assert.are.equal("Millis 2", show(Duration.max(1, 2)))
      assert.are.equal("Millis 3", show(Duration.clamp(Duration.millis(5), bounds)))
      assert.are.equal("Millis 1", show(Duration.clamp(Duration.millis(0), bounds)))
      assert.are.equal("Millis 2", show(Duration.clamp(Duration.millis(2), bounds)))
      -- On a tie, clamp gives the bound, as v4's does.
      assert.are.equal(b, Duration.clamp(a, { minimum = b, maximum = Duration.millis(3) }))
      assert.are.equal(b, Duration.clamp(a, { minimum = Duration.zero, maximum = b }))
    end)
  end)

  describe("arithmetic", function()
    local function cases(list)
      for _, case in ipairs(list) do
        assert.are.equal(case[2], show(case[1]), case[3])
      end
    end

    it("adds and subtracts, with the infinities", function()
      local I, N = Duration.infinity, Duration.negativeInfinity
      cases({
        { Duration.sum(I, N), "Millis 0" },
        { Duration.sum(N, I), "Millis 0" },
        { Duration.sum(I, 1), "Infinity" },
        { Duration.sum(1, N), "NegativeInfinity" },
        { Duration.sum(1, Duration.nanos(1)), "Nanos 1000001" },
        { Duration.sum(1, 2), "Millis 3" },
        { Duration.sum(1, -1), "Millis 0" },
        { Duration.sum(Duration.nanos(5), Duration.nanos(-5)), "Millis 0" },
        { Duration.subtract(I, I), "Millis 0" },
        { Duration.subtract(1, I), "NegativeInfinity" },
        { Duration.subtract(1, N), "Infinity" },
        { Duration.subtract(N, N), "Millis 0" },
        { Duration.subtract(N, 1), "NegativeInfinity" },
        { Duration.subtract(3, Duration.nanos(1)), "Nanos 2999999" },
      })
    end)

    it("multiplies", function()
      local five = Duration.nanos(5)
      cases({
        { Duration.times(2, 3), "Millis 6" },
        { Duration.times(2, 1.5), "Millis 3" },
        { Duration.times(3, 0.1), "Nanos 300000" },
        { Duration.times(2, nan), "Millis 0" },
        { Duration.times(five, 3), "Nanos 15" },
        { Duration.times(five, 0.5), "Nanos 3" },
        { Duration.times(Duration.nanos(-5), 0.5), "Nanos -3" },
        { Duration.times(five, nan), "Millis 0" },
        { Duration.times(five, inf), "Infinity" },
        { Duration.times(Duration.nanos(-5), inf), "NegativeInfinity" },
        { Duration.times(five, 0), "Millis 0" },
        { Duration.times(Duration.infinity, 0), "Millis 0" },
        { Duration.times(Duration.infinity, -2), "NegativeInfinity" },
        { Duration.times(Duration.negativeInfinity, -2), "Infinity" },
        { Duration.times(Duration.infinity, nan), "Millis 0" },
      })
    end)

    it("divides as v4 does", function()
      local ten = Duration.nanos(10)
      cases({
        { Duration.divideUnsafe(10, 2), "Millis 5" },
        { Duration.divideUnsafe(10, 3), "Nanos 3333333" },
        { Duration.divideUnsafe(10, 0), "Infinity" },
        { Duration.divideUnsafe(10, negZero), "NegativeInfinity" },
        { Duration.divideUnsafe(-10, 0), "NegativeInfinity" },
        { Duration.divideUnsafe(Duration.zero, 0), "Millis 0" },
        { Duration.divideUnsafe(10, nan), "Millis 0" },
        { Duration.divideUnsafe(10, inf), "Millis 0" },
        -- Nanoseconds divide as a bigint does.
        { Duration.divideUnsafe(Duration.nanos(7), 2), "Nanos 3" },
        { Duration.divideUnsafe(Duration.nanos(-7), 2), "Nanos -3" },
        { Duration.divideUnsafe(Duration.nanos(7), -2), "Nanos -3" },
        { Duration.divideUnsafe(ten, 2.5), "Millis 0" },
        { Duration.divideUnsafe(ten, 0), "Infinity" },
        { Duration.divideUnsafe(ten, negZero), "NegativeInfinity" },
        { Duration.divideUnsafe(Duration.nanos(-10), 0), "NegativeInfinity" },
        { Duration.divideUnsafe(Duration.nanos(1), 3), "Millis 0" },
        { Duration.divideUnsafe(Duration.infinity, 2), "Infinity" },
        { Duration.divideUnsafe(Duration.infinity, -2), "NegativeInfinity" },
        { Duration.divideUnsafe(Duration.infinity, 0), "Millis 0" },
        { Duration.divideUnsafe(Duration.negativeInfinity, 2), "NegativeInfinity" },
        { Duration.divideUnsafe(Duration.negativeInfinity, negZero), "Millis 0" },
      })
    end)

    it("has abs and negate", function()
      cases({
        { Duration.abs(-1), "Millis 1" },
        { Duration.abs(Duration.nanos(-5)), "Nanos 5" },
        { Duration.abs(Duration.negativeInfinity), "Infinity" },
        { Duration.negate(1), "Millis -1" },
        { Duration.negate(Duration.zero), "Millis 0" },
        { Duration.negate(Duration.infinity), "NegativeInfinity" },
        { Duration.negate(Duration.negativeInfinity), "Infinity" },
        { Duration.negate(Duration.nanos(5)), "Nanos -5" },
      })
    end)

    it("has the checks", function()
      assert.is_true(Duration.isZero(Duration.zero))
      assert.is_true(Duration.isZero(Duration.millis(1e-7)))
      assert.is_false(Duration.isFinite(Duration.infinity))
      assert.is_true(Duration.isFinite(1))
      assert.is_true(Duration.isNegative(Duration.nanos(-1)))
      assert.is_true(Duration.isNegative(Duration.negativeInfinity))
      assert.is_true(Duration.isPositive(Duration.infinity))
      assert.is_false(Duration.isPositive(Duration.zero))
      assert.is_true(Duration.isDuration(Duration.zero))
      assert.is_false(Duration.isDuration({ value = { _tag = "Millis", millis = 0 } }))
    end)
  end)

  describe("text", function()
    it("writes v4's toString on both runtimes", function()
      assert.are.equal("100 millis", tostring(Duration.millis(100)))
      assert.are.equal("1500000 nanos", tostring(Duration.millis(1.5)))
      assert.are.equal("-1 nanos", tostring(Duration.nanos(-1)))
      assert.are.equal("0 millis", tostring(Duration.zero))
      assert.are.equal("Infinity", tostring(Duration.infinity))
      assert.are.equal("-Infinity", tostring(Duration.negativeInfinity))
      assert.are.equal("100000000000000000000 millis", tostring(Duration.millis(1e20)))
    end)

    it("formats", function()
      local d =
        Duration.days(1):sum(Duration.hours(2)):sum(Duration.minutes(3)):sum(Duration.nanos(4))
      assert.are.equal("Nanos 93780000000004", show(d))
      assert.are.equal("1d 2h 3m 4ns", d:format())
      assert.are.equal("93780000000004 nanos", tostring(d))
      assert.are.equal("0", Duration.format(Duration.zero))
      assert.are.equal("-1s 500ms", Duration.format(-1500))
      assert.are.equal("1ms 500000ns", Duration.format(Duration.nanos(1500000)))
      assert.are.equal("-1s 234ms 567891ns", Duration.format(Duration.nanos(-1234567891)))
      assert.are.equal("1d 1h 1m 1s 1ms", Duration.format(90061001))
      assert.are.equal("11574074d 1h 46m 40s", Duration.format(1e15))
      assert.are.equal("Infinity", Duration.format(Duration.infinity))
      assert.are.equal("-Infinity", Duration.format(Duration.negativeInfinity))
    end)

    it("splits into parts", function()
      local d =
        Duration.days(1):sum(Duration.hours(2)):sum(Duration.minutes(3)):sum(Duration.nanos(4))
      assert.are.same(
        { days = 1, hours = 2, minutes = 3, seconds = 0, millis = 0, nanos = 4 },
        d:parts()
      )
      assert.are.same(
        { days = 0, hours = 0, minutes = 0, seconds = -1, millis = -500, nanos = 0 },
        Duration.parts(-1500)
      )
      assert.are.same(
        { days = 0, hours = 0, minutes = 0, seconds = 1, millis = 234, nanos = 567891 },
        Duration.parts(Duration.nanos(1234567891))
      )
      assert.are.same(
        { days = inf, hours = inf, minutes = inf, seconds = inf, millis = inf, nanos = inf },
        Duration.parts(Duration.infinity)
      )
      assert.are.same(
        { days = -inf, hours = -inf, minutes = -inf, seconds = -inf, millis = -inf, nanos = -inf },
        Duration.parts(Duration.negativeInfinity)
      )
    end)
  end)

  describe("methods", function()
    it("chain", function()
      assert.are.equal("1s 500ms", Duration.seconds(1):sum("500 millis"):format())
    end)

    it("are the module functions", function()
      local d = Duration.zero
      for _, name in ipairs({
        "sum",
        "subtract",
        "times",
        "format",
        "toMillis",
        "equals",
        "min",
        "clamp",
      }) do
        assert.are.equal(Duration[name], d[name])
      end
    end)
  end)

  describe("Option forms (§70.1)", function()
    local Option = leffect.Option

    local function shown(opt)
      if opt._tag == "None" then
        return "none"
      end
      return show(opt.value)
    end

    it("fromInput", function()
      assert.are.equal(Option.none(), Duration.fromInput("nope"))
      assert.are.equal("Millis 1000", shown(Duration.fromInput("1 second")))
    end)

    it("toNanos", function()
      assert.are.equal(Option.none(), Duration.toNanos(Duration.infinity))
      assert.are.equal(1e6, Duration.toNanos(Duration.millis(1)).value)
      assert.are.equal(Option.none(), Duration.toNanos("nope"))
    end)

    it("divide, as measured under Node", function()
      local cases = {
        { Duration.millis(1000), 0, "none" },
        { Duration.millis(1000), negZero, "none" },
        { Duration.millis(1000), nan, "none" },
        { Duration.millis(1000), inf, "none" },
        { Duration.millis(1000), 2, "Millis 500" },
        { Duration.nanos(7), 2, "Nanos 3" },
        { Duration.nanos(7), 2.5, "none" },
        { Duration.infinity, -2, "NegativeInfinity" },
        { Duration.infinity, 0, "none" },
        { Duration.zero, 0, "none" },
        { Duration.millis(1000), -3, "Nanos -333333333" },
      }
      for _, case in ipairs(cases) do
        assert.are.equal(case[3], shown(Duration.divide(case[1], case[2])))
      end
      assert.are.equal("Millis 500", shown(Duration.millis(1000):divide(2)))
    end)

    it("agrees with divideUnsafe when it gives some (invariant 39)", function()
      for _, n in ipairs({ 2, -3, 0.5, 7 }) do
        local d = Duration.millis(1000)
        assert.is_true(Duration.equals(Duration.divide(d, n).value, Duration.divideUnsafe(d, n)))
      end
    end)

    it("fromIso on Node's corpus (below the cut line)", function()
      local corpus = {
        { "P", "none" },
        { "PT", "none" },
        { "PT0S", "Millis 0" },
        { "P1M", "none" },
        { "P1Y", "none" },
        { "+P1D", "Millis 86400000" },
        { "-P1D", "Millis -86400000" },
        { "PT1,5S", "Millis 1500" },
        { "PT1.5S", "Millis 1500" },
        { "PT1.5H30M", "none" },
        { "PT1H30.5M", "Millis 5430000" },
        { "PT1.5M30S", "none" },
        { "PT0.1234567891S", "none" },
        { "PT0.123456789S", "Nanos 123456789" },
        { "P1W2D", "Millis 777600000" },
        { "P1.5D", "none" },
        { "PT1H30M", "Millis 5400000" },
        { "-PT1.5S", "Millis -1500" },
        { "PT36H", "Millis 129600000" },
        { "P1DT", "none" },
        { "pt1s", "none" },
        { "PT1S ", "none" },
        { " PT1S", "none" },
        { "P1WT1H1M1.000000001S", "Nanos 608461000000001" },
        { "P0D", "Millis 0" },
        { "PT-1S", "none" },
        { "P1DT0H", "Millis 86400000" },
        { "PTS", "none" },
        { "PT.5S", "none" },
        { "PT1.S", "none" },
        { "--PT1S", "none" },
      }
      for _, case in ipairs(corpus) do
        assert.are.equal(case[2], shown(Duration.fromIso(case[1])), case[1])
      end
      -- Floats, not bigint (§14): the nearest float, where v4 is exact.
      local big = Duration.fromIso("PT9007199254740993S").value
      assert.are.equal("Nanos", big.value._tag)
      assert.are.equal(9007199254740992 * 1e9, big.value.nanos)
      ---@diagnostic disable-next-line: param-type-mismatch
      assert.are.equal(Option.none(), Duration.fromIso(nil))
    end)

    it("formatIso on Node's corpus (below the cut line)", function()
      local corpus = {
        { Duration.minutes(90), "PT1H30M" },
        { Duration.millis(-1500), "-PT1.5S" },
        { Duration.hours(26), "P1DT2H" },
        { Duration.zero, "PT0S" },
        { Duration.nanos(1), "PT0.000000001S" },
        { Duration.weeks(1000), "P7000D" },
        { Duration.millis(1.5), "PT0.0015S" },
        { Duration.millis(9007199254740991), "P104249991DT8H59M0.991S" },
        { Duration.nanos(-1), "-PT0.000000001S" },
        { Duration.millis(100), "PT0.1S" },
        { Duration.sum(Duration.days(1), Duration.millis(1)), "P1DT0.001S" },
      }
      for _, case in ipairs(corpus) do
        assert.are.equal(case[2], Duration.formatIso(case[1]).value)
      end
      assert.are.equal(Option.none(), Duration.formatIso(Duration.infinity))
      assert.are.equal(Option.none(), Duration.formatIso(Duration.negativeInfinity))
      -- Floats, not bigint (§14): the nanosecond is lost in the sum.
      assert.are.equal(
        "P1000000D",
        Duration.formatIso(Duration.sum(Duration.days(1e6), Duration.nanos(1))).value
      )
    end)
  end)
end)
