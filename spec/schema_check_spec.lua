-- Schema checks (specifications/90-schemas.md §91). Expected values come
-- from v4 4.1.5 under Node (%TEMP%/v4scripts/schema.mjs to schema4.mjs),
-- adapted by §88.5.

local leffect = require("leffect")
local Schema = leffect.Schema
local SchemaIssue = leffect.SchemaIssue
local H = require("spec.schema_helpers")

local ok, fails = H.ok, H.fails
local all = { errors = "all" }
local report = { reportInput = true }

local function str(check, input, options)
  return fails(Schema.String:check(check), input, options)
end

local function num(check, input, options)
  return fails(Schema.Number:check(check), input, options)
end

local function passes(schema, input)
  local value = ok(schema, input)
  if value ~= value then
    return true
  end
  return value == input
end

describe("Schema checks (§91)", function()
  describe("makeFilter (§91.1)", function()
    it("passes on nil and true", function()
      assert.are.equal("a", ok(Schema.String:check(Schema.makeFilter(function() end)), "a"))
      assert.are.equal(
        "a",
        ok(
          Schema.String:check(Schema.makeFilter(function()
            return true
          end)),
          "a"
        )
      )
      assert.are.equal(
        "a",
        ok(
          Schema.String:check(Schema.makeFilter(function()
            return {}
          end)),
          "a"
        )
      )
    end)

    it("gives its arguments to the function", function()
      local got
      local check = Schema.makeFilter(function(value, ast, options)
        got = { value = value, tag = ast._tag, options = options }
      end)
      ok(Schema.String:check(check), "a", { errors = "all" })
      assert.are.equal("a", got.value)
      assert.are.equal("String", got.tag)
      assert.are.equal("all", got.options.errors)
    end)

    it("rejects with InvalidValue on false", function()
      local check = Schema.makeFilter(function()
        return false
      end)
      assert.are.equal("Expected <filter>", str(check, "a"))
      assert.are.equal('Expected <filter>, got "a"', str(check, "a", report))
      assert.are.equal(
        "Composite(String;Filter(InvalidValue(nil)))",
        H.tree(H.issue(Schema.String:check(check), "a"))
      )
    end)

    it("takes a string as the message", function()
      local check = Schema.makeFilter(function(s)
        return #s > 1 or "too short"
      end)
      assert.are.equal("too short", str(check, "a"))
      assert.are.equal(
        'Composite(String;Filter(InvalidValue({"message":"too short"})))',
        H.tree(H.issue(Schema.String:check(check), "a"))
      )
    end)

    it("takes an issue as it is", function()
      local function returning(issue)
        return Schema.makeFilter(function()
          return issue
        end)
      end
      assert.are.equal(
        "inner",
        str(returning(SchemaIssue.InvalidValue({ message = "inner" })), "a")
      )
      assert.are.equal("Missing key", str(returning(SchemaIssue.MissingKey(nil)), "a"))
      local outer = Schema.makeFilter(function()
        return SchemaIssue.InvalidValue({ expected = "inner thing" })
      end, { expected = "outer" })
      assert.are.equal("Expected inner thing", str(outer, "a"))
    end)

    it("takes a path and an issue as a Pointer", function()
      local S = Schema.Struct({ a = Schema.String }):check(Schema.makeFilter(function()
        return { path = { "a" }, issue = "bad a" }
      end))
      assert.are.equal('bad a\n  at ["a"]', fails(S, { a = "x" }))
      assert.are.equal(
        'Composite(Objects;Filter(Pointer(["a"],InvalidValue({"message":"bad a"}))))',
        H.tree(H.issue(S, { a = "x" }))
      )
      local Inner = Schema.Struct({ a = Schema.String }):check(Schema.makeFilter(function()
        return { path = { "a", 2 }, issue = SchemaIssue.MissingKey(nil) }
      end))
      assert.are.equal('Missing key\n  at ["a"][2]', fails(Inner, { a = "x" }))
    end)

    it("makes one issue from a list of one, and a Composite from more", function()
      local one = Schema.makeFilter(function()
        return { "e1" }
      end)
      assert.are.equal("e1", str(one, "a"))
      local two = Schema.makeFilter(function()
        return { "e1", "e2" }
      end)
      assert.are.equal("e1\ne2", str(two, "a"))
      assert.are.equal("e1\ne2", str(two, "a", all))
      assert.are.equal(
        'Composite(String;Filter(Composite(String;InvalidValue({"message":"e1"}),InvalidValue({"message":"e2"}))))',
        H.tree(H.issue(Schema.String:check(two), "a"))
      )
    end)

    it("reads expected and message from its annotations", function()
      local function never(annotations)
        return Schema.makeFilter(function()
          return false
        end, annotations)
      end
      assert.are.equal("Expected a thing", str(never({ expected = "a thing" }), "a"))
      assert.are.equal(
        'Expected a thing, got "a"',
        str(never({ expected = "a thing" }), "a", report)
      )
      assert.are.equal("nope", str(never({ message = "nope" }), "a"))
      local listed = Schema.makeFilter(function()
        return { "e1", "e2" }
      end, { message = "M" })
      assert.are.equal("M\nM", str(listed, "a"))
    end)
  end)

  describe("filter methods and groups (§91.2)", function()
    it("makes filters and groups", function()
      local f = Schema.isMinLength(3)
      assert.are.equal("Filter", f._tag)
      assert.are.equal("FilterGroup", Schema.makeFilterGroup({ f })._tag)
      assert.are.equal("FilterGroup", f:and_(Schema.isMaxLength(5))._tag)
    end)

    it("annotates and aborts a copy", function()
      local f = Schema.isMinLength(3)
      local g = f:annotate({ message = "short" })
      assert.are.equal("short", str(g, "a"))
      assert.are.equal("Expected a value with a length of at least 3", str(f, "a"))
      assert.is_false(f.aborted)
      assert.is_true(f:abort().aborted)
      local group = Schema.makeFilterGroup({ f }):annotate({ title = "T" })
      assert.are.equal("T", group.annotations.title)
    end)

    it("runs a group's members in order, reporting the member that failed", function()
      local pair = { Schema.isMinLength(3), Schema.isPattern("^a") }
      local both =
        "Expected a value with a length of at least 3\nExpected a string matching the pattern ^a"
      assert.are.equal(both, str(Schema.makeFilterGroup(pair), "b", all))
      assert.are.equal(
        both,
        str(Schema.makeFilterGroup(pair, { expected = "a good string" }), "b", all)
      )
      assert.are.equal(
        "Expected a value with a length of at least 3",
        str(pair[1]:and_(pair[2]), "b")
      )
      assert.are.equal(
        "Expected a value with a length of at least 3",
        str(pair[1]:and_(pair[2], { expected = "both" }), "b")
      )
      local inner = Schema.makeFilterGroup({
        Schema.makeFilter(function()
          return true
        end),
        Schema.makeFilter(function()
          return false
        end),
      })
      assert.are.equal("Expected <filter>", str(inner, "b"))
      local nested = Schema.makeFilterGroup({
        Schema.makeFilterGroup({ Schema.isMinLength(3) }),
        Schema.isMaxLength(0),
      })
      assert.are.equal(
        "Expected a value with a length of at least 3\nExpected a value with a length of at most 0",
        str(nested, "b", all)
      )
    end)
  end)

  describe("running checks (§91.3)", function()
    it("stops at the first failure unless errors is all", function()
      local S = Schema.String:check(Schema.isMinLength(3), Schema.isPattern("^a"))
      assert.are.equal("Expected a value with a length of at least 3", fails(S, "b"))
      assert.are.equal(
        "Expected a value with a length of at least 3\nExpected a string matching the pattern ^a",
        fails(S, "b", all)
      )
      assert.are.equal(
        "Composite(String;Filter(InvalidValue(nil)),Filter(InvalidValue(nil)))",
        H.tree(H.issue(S, "b", all))
      )
    end)

    it("stops after an aborting filter, even with errors all", function()
      local S = Schema.String:check(Schema.isMinLength(3):abort(), Schema.isPattern("^a"))
      assert.are.equal("Expected a value with a length of at least 3", fails(S, "b", all))
      local G = Schema.String:check(
        Schema.makeFilterGroup({ Schema.isMinLength(3):abort(), Schema.isPattern("^a") }),
        Schema.isMaxLength(0)
      )
      assert.are.equal("Expected a value with a length of at least 3", fails(G, "b", all))
    end)

    it("runs a container's checks after its children succeed", function()
      local S = Schema.Struct({ a = Schema.String }):check(Schema.makeFilter(function()
        return false
      end, { expected = "x" }))
      assert.are.equal('Expected string\n  at ["a"]', fails(S, { a = 1 }))
      assert.are.equal("Expected x", fails(S, { a = "1" }))
      local AB = Schema.Struct({ a = Schema.String, b = Schema.String })
        :check(Schema.makeFilter(function()
          return false
        end))
      assert.are.equal(
        'Expected string\n  at ["a"]\nExpected string\n  at ["b"]',
        fails(AB, { a = 1, b = 2 }, all)
      )
      local U = Schema.Union({ Schema.String, Schema.Number }):check(Schema.makeFilter(function(x)
        return type(x) == "string"
      end, { expected = "a str" }))
      assert.are.equal("Expected a str", fails(U, 1))
      assert.are.equal(
        "Expected a value with a length of at least 2",
        fails(Schema.Array(Schema.Number):check(Schema.isMinLength(2)), { 1 })
      )
    end)

    it("skips them with disableChecks", function()
      assert.are.equal(
        "a",
        ok(Schema.String:check(Schema.isMinLength(3)), "a", { disableChecks = true })
      )
    end)
  end)

  describe("the filters (§91.4)", function()
    it("checks lengths", function()
      assert.are.equal(
        "Expected a value with a length of at least 3",
        str(Schema.isMinLength(3), "ab")
      )
      assert.are.equal(
        'Expected a value with a length of at least 3, got "ab"',
        str(Schema.isMinLength(3), "ab", report)
      )
      assert.are.equal(
        "Expected a value with a length of at most 1",
        str(Schema.isMaxLength(1), "ab")
      )
      assert.are.equal(
        "Expected a value with a length between 3 and 5",
        str(Schema.isBetweenLength(3, 5), "ab")
      )
      assert.are.equal(
        "Expected a value with a length of 3",
        str(Schema.isBetweenLength(3, 3), "ab")
      )
      assert.are.equal("Expected a value with a length of at least 1", str(Schema.isNonEmpty(), ""))
      assert.are.equal("abc", ok(Schema.String:check(Schema.isBetweenLength(3, 5)), "abc"))
    end)

    it("counts bytes, and list items by a key scan", function()
      assert.are.equal("\195\169", ok(Schema.String:check(Schema.isMinLength(2)), "\195\169"))
      local Two = Schema.Unknown:check(Schema.isMinLength(2))
      assert.are.same({ 1, 2 }, ok(Two, { 1, 2 }))
      local text = "Expected a value with a length of at least 2"
      assert.are.equal(text, fails(Two, { 1, nil, 3 }))
      assert.are.equal(text, fails(Two, { a = 1, b = 2 }))
      assert.are.equal(text, fails(Two, 5))
      local One = Schema.Unknown:check(Schema.isMinLength(1))
      assert.are.equal("Expected a value with a length of at least 1", fails(One, { a = 1 }))
      local list = setmetatable({ 1 }, {
        __len = function()
          return 9
        end,
      })
      assert.are.equal(text, fails(Two, list))
    end)

    it("normalizes length bounds, and raises for one that isn't finite", function()
      assert.are.equal(
        "Expected a value with a length of at least 2",
        str(Schema.isMinLength(2.7), "a")
      )
      assert.are.equal("a", ok(Schema.String:check(Schema.isMinLength(-1)), "a"))
      assert.are.equal(
        "Expected a value with a length of at most 0",
        str(Schema.isMaxLength(-3), "a")
      )
      assert.has_error(function()
        Schema.isMinLength(math.huge)
      end, "Schema.isMinLength: expected a finite number, got Infinity")
      assert.has_error(function()
        Schema.isBetweenLength(1, 0 / 0)
      end, "Schema.isBetweenLength: expected a finite number, got NaN")
    end)

    it("matches a Lua pattern anywhere, unless anchored", function()
      assert.are.equal(
        "Expected a string matching the pattern ^a",
        str(Schema.isPattern("^a"), "b")
      )
      assert.are.equal("ba", ok(Schema.String:check(Schema.isPattern("a")), "ba"))
      assert.are.equal(
        "Expected a string matching the pattern %d+",
        str(Schema.isPattern("%d+"), "x")
      )
    end)

    it("checks whitespace at both ends", function()
      local text = "Expected a string with no leading or trailing whitespace"
      assert.are.equal(text, str(Schema.isTrimmed(), " a"))
      assert.are.equal(text, str(Schema.isTrimmed(), "a\n"))
      assert.are.equal("a b", ok(Schema.String:check(Schema.isTrimmed()), "a b"))
    end)

    it("compares numbers", function()
      assert.are.equal("Expected a value greater than 1", num(Schema.isGreaterThan(1), 1))
      assert.are.equal(
        "Expected a value greater than or equal to 1",
        num(Schema.isGreaterThanOrEqualTo(1), 0)
      )
      assert.are.equal("Expected a value less than 1", num(Schema.isLessThan(1), 1))
      assert.are.equal(
        "Expected a value less than or equal to 1",
        num(Schema.isLessThanOrEqualTo(1), 2)
      )
      assert.are.equal(
        "Expected a value between 1 and 5",
        num(Schema.isBetween({ minimum = 1, maximum = 5 }), 0)
      )
      assert.are.equal(
        "Expected a value between 1 (excluded) and 5 (excluded)",
        num(
          Schema.isBetween({
            minimum = 1,
            maximum = 5,
            exclusiveMinimum = true,
            exclusiveMaximum = true,
          }),
          1
        )
      )
      assert.are.equal(
        "Expected a value between 1 (excluded) and 5",
        num(Schema.isBetween({ minimum = 1, maximum = 5, exclusiveMinimum = true }), 1)
      )
      assert.are.equal(
        "Expected a value between 1 and 5 (excluded)",
        num(Schema.isBetween({ minimum = 1, maximum = 5, exclusiveMaximum = true }), 5)
      )
      assert.are.equal(
        3,
        ok(Schema.Number:check(Schema.isBetween({ minimum = 1, maximum = 5 })), 3)
      )
    end)

    it("orders NaN below every number", function()
      local nan = 0 / 0
      assert.is_true(passes(Schema.Number:check(Schema.isLessThan(1)), nan))
      assert.is_true(passes(Schema.Number:check(Schema.isLessThanOrEqualTo(1)), nan))
      assert.are.equal("Expected a value greater than 1", num(Schema.isGreaterThan(1), nan))
      assert.are.equal(
        "Expected a value greater than or equal to 1",
        num(Schema.isGreaterThanOrEqualTo(1), nan)
      )
      assert.are.equal(
        "Expected a value between 1 and 5",
        num(Schema.isBetween({ minimum = 1, maximum = 5 }), nan)
      )
      local negativeZero = -1 / math.huge
      assert.are.equal(
        "Expected a value greater than 0",
        num(Schema.isGreaterThan(negativeZero), 0)
      )
      assert.is_true(passes(Schema.Number:check(Schema.isGreaterThanOrEqualTo(0)), negativeZero))
    end)

    it("prints bounds with leffect.format", function()
      assert.are.equal("Expected a value greater than 1.5", num(Schema.isGreaterThan(1.5), 1))
      assert.are.equal(
        "Expected a value greater than 0",
        num(Schema.isGreaterThan(-1 / math.huge), -1)
      )
      assert.are.equal("Expected a value greater than 1e+21", num(Schema.isGreaterThan(1e21), 0))
      assert.are.equal("Expected a value greater than 1e+20", num(Schema.isGreaterThan(1e20), 0))
      assert.are.equal(
        "Expected a value between 0.5 and 1e+21",
        num(Schema.isBetween({ minimum = 0.5, maximum = 1e21 }), 0)
      )
    end)

    it("raises for a bound that isn't finite", function()
      assert.has_error(function()
        Schema.isGreaterThan(0 / 0)
      end, "Schema.isGreaterThan: expected a finite number, got NaN")
      assert.has_error(function()
        Schema.isLessThanOrEqualTo(math.huge)
      end, "Schema.isLessThanOrEqualTo: expected a finite number, got Infinity")
      assert.has_error(function()
        Schema.isBetween({ minimum = 1, maximum = math.huge })
      end, "Schema.isBetween: expected a finite number, got Infinity")
    end)

    it("checks integers by value, up to 2^53 - 1", function()
      assert.are.equal("Expected an integer", num(Schema.isInt(), 1.5))
      assert.are.equal(2 ^ 53 - 1, ok(Schema.Int, 2 ^ 53 - 1))
      assert.are.equal(-(2 ^ 53) + 1, ok(Schema.Int, -(2 ^ 53) + 1))
      assert.are.equal("Expected an integer", fails(Schema.Int, 2 ^ 53))
      assert.are.equal("Expected an integer", fails(Schema.Int, 2 ^ 60))
      assert.are.equal(2.0, ok(Schema.Int, 2.0))
      assert.are.equal("Expected an integer", fails(Schema.Int, 0 / 0))
      assert.are.equal("Expected an integer", fails(Schema.Int, math.huge))
    end)

    it("checks finite numbers", function()
      assert.are.equal("Expected a finite number", num(Schema.isFinite(), math.huge))
      assert.are.equal("Expected a finite number", fails(Schema.Finite, 0 / 0))
      assert.are.equal(1.5, ok(Schema.Finite, 1.5))
    end)

    it("merges annotations given last", function()
      assert.are.equal("short!", str(Schema.isMinLength(2, { message = "short!" }), "a"))
      assert.are.equal("Expected big", num(Schema.isGreaterThan(5, { expected = "big" }), 1))
    end)
  end)

  describe("Int, Finite and NonEmptyString (§91.5)", function()
    it("are checked primitives", function()
      assert.are.equal("Expected an integer", fails(Schema.Int, 1.5))
      assert.are.equal("Expected a finite number", fails(Schema.Finite, 0 / 0))
      assert.are.equal(
        "Expected a value with a length of at least 1",
        fails(Schema.NonEmptyString, "")
      )
      assert.are.equal("Expected number", fails(Schema.Int, "1"))
    end)
  end)
end)
