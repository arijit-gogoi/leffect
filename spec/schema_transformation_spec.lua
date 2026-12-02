-- Schema transformations (specifications/92-transformations.md §92).
-- Expected values come from v4 4.1.5 under Node (%TEMP%/v4scripts/
-- schema.mjs to schema4.mjs), adapted by §88.5.

local leffect = require("leffect")
local Effect = leffect.Effect
local Option = leffect.Option
local Schema = leffect.Schema
local SchemaGetter = leffect.SchemaGetter
local SchemaIssue = leffect.SchemaIssue
local SchemaTransformation = leffect.SchemaTransformation
local H = require("spec.schema_helpers")

local ok, fails = H.ok, H.fails
local passthrough = SchemaGetter.passthrough()

--- An optional string field decoded with the getter `decode`.
local function field(decode)
  return Schema.Struct({
    a = Schema.optionalKey(Schema.String):decodeTo(Schema.optionalKey(Schema.String), {
      decode = decode,
      encode = passthrough,
    }),
  })
end

local function isNegativeZero(n)
  return n == 0 and 1 / n < 0
end

describe("Schema transformations (§92)", function()
  describe("getters (§92.1)", function()
    it("passes a value and a missing one through Passthrough", function()
      assert.are.equal("Passthrough", passthrough._tag)
      assert.are.same({}, ok(field(passthrough), {}))
      assert.are.same({ a = "x" }, ok(field(passthrough), { a = "x" }))
    end)

    it("calls Transform and TransformEffect for values, never for a missing one", function()
      local calls = 0
      local count = SchemaGetter.transform(function(s)
        calls = calls + 1
        return s .. "!"
      end)
      assert.are.equal("Transform", count._tag)
      assert.are.same({}, ok(field(count), {}))
      assert.are.equal(0, calls)
      assert.are.same({ a = "x!" }, ok(field(count), { a = "x" }))
      assert.are.equal(1, calls)
      local effectful = SchemaGetter.transformEffect(function(s, options)
        calls = calls + 1
        assert.is_table(options)
        return Effect.succeed(s .. "?")
      end)
      assert.are.equal("TransformEffect", effectful._tag)
      assert.are.same({}, ok(field(effectful), {}))
      assert.are.equal(1, calls)
      assert.are.same({ a = "x?" }, ok(field(effectful), { a = "x" }))
    end)

    it("shows a missing value as none() to the Optional kinds", function()
      local seen = {}
      local optional = SchemaGetter.transformOptional(function(o)
        seen[#seen + 1] = Option.isSome(o)
        return Option.isNone(o) and Option.some("none") or o
      end)
      assert.are.equal("TransformOptional", optional._tag)
      assert.are.same({ a = "none" }, ok(field(optional), {}))
      assert.are.same({ a = "x" }, ok(field(optional), { a = "x" }))
      assert.are.same({ false, true }, seen)
      local effectful = SchemaGetter.transformOptionalEffect(function(o, options)
        assert.is_table(options)
        return Effect.succeed(Option.isNone(o) and Option.some("e") or o)
      end)
      assert.are.equal("TransformOptionalEffect", effectful._tag)
      assert.are.same({ a = "e" }, ok(field(effectful), {}))
      local dropping = SchemaGetter.transformOptional(function()
        return Option.none()
      end)
      assert.are.same({}, ok(field(dropping), { a = "x" }))
    end)

    it("shows nil as some(nil)", function()
      local S = Schema.NullOr(Schema.String):decodeTo(Schema.String, {
        decode = SchemaGetter.transformOptional(function(o)
          return Option.some(Option.isSome(o) and "some" or "none")
        end),
        encode = passthrough,
      })
      assert.are.equal("some", ok(S, nil))
    end)

    it("succeeds with succeed, and fails with fail", function()
      assert.are.same({ a = "s" }, ok(field(SchemaGetter.succeed("s")), {}))
      assert.are.same({ a = "s" }, ok(field(SchemaGetter.succeed("s")), { a = "x" }))
      local failing = SchemaGetter.fail(function(o, options)
        assert.is_table(options)
        return SchemaIssue.InvalidValue({ message = "nope " .. tostring(Option.isSome(o)) })
      end)
      assert.are.equal(
        "nope true",
        fails(
          Schema.String:decodeTo(Schema.String, { decode = failing, encode = passthrough }),
          "a"
        )
      )
      assert.are.equal('nope false\n  at ["a"]', fails(field(failing), {}))
      local issue = H.issue(field(failing), {})
      assert.are.equal(
        'Composite(Objects;Pointer(["a"],Encoding(InvalidValue({"message":"nope false"}))))',
        H.tree(issue)
      )
    end)

    it("fails with Forbidden from forbidden and forbiddenEncoding", function()
      local Forb = Schema.String:decodeTo(
        Schema.Number,
        SchemaTransformation.Transformation(
          SchemaGetter.transform(function(s)
            return #s
          end),
          SchemaGetter.forbidden(function(o)
            return "cannot encode " .. tostring(Option.isSome(o))
          end)
        )
      )
      assert.are.equal("cannot encode true", H.encodeFails(Forb, 1))
      local issue =
        H.errorOf(leffect.Schema.encodeUnknownExit(Forb)(1, { reportInput = true })).issue
      assert.are.equal("Encoding(Forbidden)", H.tree(issue))
      assert.is_true(SchemaIssue.hasInput(issue.issue))
      assert.are.equal(1, issue.issue.input)
      local Never = Schema.String:decodeTo(
        Schema.Number,
        SchemaTransformation.Transformation(SchemaGetter.Number(), SchemaGetter.forbiddenEncoding)
      )
      assert.are.equal("Encoding is not supported", H.encodeFails(Never, 1))
    end)

    it("drops a value with omit", function()
      local Omit = Schema.String:decodeTo(
        Schema.String,
        { decode = SchemaGetter.omit(), encode = passthrough }
      )
      assert.are.equal("Expected a valid value", fails(Omit, "a"))
      assert.are.equal('Missing key\n  at ["a"]', fails(Schema.Struct({ a = Omit }), { a = "x" }))
      assert.are.same({}, ok(Schema.Struct({ a = Schema.optionalKey(Omit) }), { a = "x" }))
    end)

    it("fills a missing value or nil with withDefault", function()
      local d = SchemaGetter.withDefault(Effect.succeed("d"))
      assert.are.same({ a = "d" }, ok(field(d), {}))
      assert.are.same({ a = "x" }, ok(field(d), { a = "x" }))
      local Top = Schema.NullOr(Schema.String)
        :decodeTo(Schema.String, { decode = d, encode = passthrough })
      assert.are.equal("d", ok(Top, nil))
      local Bad =
        SchemaGetter.withDefault(Effect.fail(SchemaIssue.InvalidValue({ message = "no default" })))
      assert.are.equal('no default\n  at ["a"]', fails(field(Bad), {}))
    end)

    it("fails for a missing value with required", function()
      local function req(annotations)
        return Schema.Struct({
          a = Schema.optionalKey(Schema.String):decodeTo(Schema.String, {
            decode = SchemaGetter.required(annotations),
            encode = passthrough,
          }),
        })
      end
      assert.are.equal('Missing key\n  at ["a"]', fails(req(), {}))
      assert.are.equal(
        'Composite(Objects;Pointer(["a"],Encoding(MissingKey(nil))))',
        H.tree(H.issue(req(), {}))
      )
      assert.are.equal('need it\n  at ["a"]', fails(req({ messageMissingKey = "need it" }), {}))
      assert.are.same({ a = "x" }, ok(req(), { a = "x" }))
    end)

    it("reads numbers with Number(), by JavaScript's grammar", function()
      local S = Schema.String:decodeTo(
        Schema.Number,
        { decode = SchemaGetter.Number(), encode = SchemaGetter.String() }
      )
      local cases = {
        { "12", 12 },
        { "", 0 },
        { "  ", 0 },
        { " 1 ", 1 },
        { "\t\n5\n", 5 },
        { "1e3", 1000 },
        { "0x10", 16 },
        { "0X1A", 26 },
        { "0b1", 1 },
        { "0B11", 3 },
        { "0o17", 15 },
        { ".5", 0.5 },
        { "1.", 1 },
        { "+5", 5 },
        { "-.5e1", -5 },
        { "00012", 12 },
        { "1e+5", 100000 },
        { "Infinity", math.huge },
        { " +Infinity ", math.huge },
        { "-Infinity", -math.huge },
        { "1e500", math.huge },
        { "-1e500", -math.huge },
        { "9007199254740993", 9007199254740992 },
      }
      for _, case in ipairs(cases) do
        assert.are.equal(case[2], ok(S, case[1]))
      end
      local nans = {
        "abc",
        "infinity",
        "inf",
        "nan",
        "-0x10",
        "0x1p4",
        "1_000",
        "1e",
        "Infinityx",
        "+-1",
        "0x",
        "0b",
        "0b2",
        "1 2",
        ".",
      }
      for _, input in ipairs(nans) do
        local n = ok(S, input)
        assert.are.same({ input, true }, { input, n ~= n })
      end
      assert.is_true(isNegativeZero(ok(S, "-0")))
      assert.is_true(isNegativeZero(ok(S, " -0.0 ")))
    end)

    it("prints values with String()", function()
      local S = Schema.Unknown:decodeTo(
        Schema.String,
        { decode = SchemaGetter.String(), encode = passthrough }
      )
      assert.are.equal("1.5", ok(S, 1.5))
      assert.are.equal("12", ok(S, 12))
      assert.are.equal("NaN", ok(S, 0 / 0))
      assert.are.equal("Infinity", ok(S, math.huge))
      assert.are.equal("1e+21", ok(S, 1e21))
      assert.are.equal("0", ok(S, -1 / math.huge))
      assert.are.equal("true", ok(S, true))
      assert.are.equal("s", ok(S, "s"))
    end)

    it("removes whitespace at both ends with trim()", function()
      local S = Schema.String:decodeTo(
        Schema.String,
        { decode = SchemaGetter.trim(), encode = passthrough }
      )
      assert.are.equal("a", ok(S, " \t a \n"))
      assert.are.equal("a b", ok(S, "a b"))
    end)
  end)

  describe("transformations (§92.2)", function()
    it("pairs two getters, and flips them", function()
      local d, e = SchemaGetter.Number(), SchemaGetter.String()
      local t = SchemaTransformation.Transformation(d, e)
      assert.are.equal("Transformation", t._tag)
      assert.are.equal(d, t.decode)
      assert.are.equal(e, t.encode)
      local f = t:flip()
      assert.are.equal(e, f.decode)
      assert.are.equal(d, f.encode)
      assert.is_true(SchemaTransformation.isTransformation(t))
      assert.is_false(SchemaTransformation.isTransformation({ decode = d, encode = e }))
    end)

    it("makes a Transformation from a table, and keeps one as it is", function()
      local d, e = SchemaGetter.Number(), SchemaGetter.String()
      local t = SchemaTransformation.makeTransformation({ decode = d, encode = e })
      assert.is_true(SchemaTransformation.isTransformation(t))
      assert.are.equal(d, t.decode)
      assert.are.equal(t, SchemaTransformation.makeTransformation(t))
    end)

    it("wraps functions in getters", function()
      local t = SchemaTransformation.transform({
        decode = function(s)
          return #s
        end,
        encode = function(n)
          return string.rep("x", n)
        end,
      })
      assert.are.equal("Transform", t.decode._tag)
      local Len = Schema.String:decodeTo(Schema.Number, t)
      assert.are.equal(3, ok(Len, "abc"))
      assert.are.equal("xx", H.encodes(Len, 2))
      local te = SchemaTransformation.transformEffect({
        decode = function(s)
          return Effect.succeed(#s)
        end,
        encode = function(n)
          return Effect.succeed(string.rep("y", n))
        end,
      })
      assert.are.equal("TransformEffect", te.decode._tag)
      assert.are.equal("yy", H.encodes(Schema.String:decodeTo(Schema.Number, te), 2))
      local to = SchemaTransformation.transformOptional({
        decode = function(o)
          return o
        end,
        encode = function(o)
          return o
        end,
      })
      assert.are.equal("TransformOptional", to.encode._tag)
      assert.are.equal("Passthrough", SchemaTransformation.passthrough().decode._tag)
    end)

    it("has numberFromString and trim()", function()
      local n = SchemaTransformation.numberFromString
      assert.is_true(SchemaTransformation.isTransformation(n))
      assert.are.equal(5, ok(Schema.String:decodeTo(Schema.Number, n), "5"))
      local t = SchemaTransformation.trim()
      assert.are.equal("Passthrough", t.encode._tag)
      assert.are.equal("a", ok(Schema.String:decodeTo(Schema.String, t), " a "))
    end)
  end)

  describe("decodeTo and encodeTo (§92.3)", function()
    it("appends a link to the type side's node", function()
      local t = SchemaTransformation.numberFromString
      local s = Schema.String:decodeTo(Schema.Number, t)
      assert.are.equal("Number", s.ast._tag)
      assert.are.equal(1, #s.ast.encoding)
      assert.are.equal(Schema.String.ast, s.ast.encoding[1].to)
      assert.are.equal(t, s.ast.encoding[1].transformation)
      local two = Schema.String:decodeTo(Schema.NumberFromString, SchemaTransformation.trim())
      assert.are.equal(2, #two.ast.encoding)
      assert.are.equal(7, ok(two, " 7 "))
      assert.are.equal("7", H.encodes(two, 7))
    end)

    it("takes a Transformation, a table of getters or nil", function()
      local getters = { decode = SchemaGetter.Number(), encode = SchemaGetter.String() }
      assert.are.equal(5, ok(Schema.String:decodeTo(Schema.Number, getters), "5"))
      local plain = Schema.String:decodeTo(Schema.String)
      assert.are.equal("Passthrough", plain.ast.encoding[1].transformation.decode._tag)
      assert.are.equal("x", ok(plain, "x"))
      assert.are.equal(
        7,
        ok(Schema.Trim:decodeTo(Schema.Number, SchemaTransformation.numberFromString), " 7 ")
      )
      assert.are.equal(
        "7",
        H.encodes(Schema.Trim:decodeTo(Schema.Number, SchemaTransformation.numberFromString), 7)
      )
    end)

    it("swaps the sides with encodeTo", function()
      local S = Schema.Number:encodeTo(
        Schema.String,
        SchemaTransformation.transform({
          decode = function(s)
            return tonumber(s)
          end,
          encode = function(n)
            return tostring(n)
          end,
        })
      )
      assert.are.equal(5, ok(S, "5"))
      assert.are.equal("Number", S.ast._tag)
    end)

    it("fails a transformEffect with the issue it gives", function()
      local function failing(make)
        return Schema.String:decodeTo(
          Schema.Number,
          SchemaTransformation.transformEffect({
            decode = function(s, options)
              if s == "ok" then
                return Effect.succeed(1)
              end
              return Effect.fail(make(s, options))
            end,
            encode = function()
              return Effect.succeed("ok")
            end,
          })
        )
      end
      local NotOk = failing(function(s)
        return SchemaIssue.InvalidValue({ message = "not ok" }, s)
      end)
      assert.are.equal("not ok", fails(NotOk, "no"))
      assert.are.equal(1, ok(NotOk, "ok"))
      local Plain = failing(function(s, options)
        return SchemaIssue.InvalidValue(nil, s, options)
      end)
      assert.are.equal("Expected a valid value", fails(Plain, "no"))
      assert.are.equal('Invalid data "no"', fails(Plain, "no", { reportInput = true }))
      assert.are.equal(
        'Expected a valid value\n  at ["a"]',
        fails(Schema.Struct({ a = Plain }), { a = "no" })
      )
      local Typed = failing(function(s, options)
        return SchemaIssue.InvalidType(Schema.Number.ast, s, options)
      end)
      assert.are.equal("Expected number", fails(Typed, "no"))
    end)
  end)

  describe("ready-made schemas (§92.4)", function()
    it("decodes numbers from strings", function()
      assert.are.equal(12, ok(Schema.NumberFromString, "12"))
      local nan = ok(Schema.NumberFromString, "abc")
      assert.is_true(nan ~= nan)
      assert.are.equal(0, ok(Schema.NumberFromString, ""))
      assert.are.equal(1, ok(Schema.NumberFromString, " 1 "))
      assert.are.equal(math.huge, ok(Schema.NumberFromString, "Infinity"))
      assert.are.equal("Expected string", fails(Schema.NumberFromString, 1))
      assert.are.equal("Encoding(InvalidType(String))", H.tree(H.issue(Schema.NumberFromString, 1)))
      local struct = ok(Schema.Struct({ a = Schema.NumberFromString }), { a = "x1" })
      assert.is_true(struct.a ~= struct.a)
    end)

    it("encodes numbers to strings", function()
      assert.are.equal("12", H.encodes(Schema.NumberFromString, 12))
      assert.are.equal("1.5", H.encodes(Schema.NumberFromString, 1.5))
      assert.are.equal("NaN", H.encodes(Schema.NumberFromString, 0 / 0))
      assert.are.equal("-0", H.encodes(Schema.NumberFromString, -1 / math.huge))
      assert.are.equal("1e+21", H.encodes(Schema.NumberFromString, 1e21))
      assert.are.equal("-Infinity", H.encodes(Schema.NumberFromString, -math.huge))
      assert.are.equal("Expected number", H.encodeFails(Schema.NumberFromString, "x"))
    end)

    it("checks finite numbers with FiniteFromString", function()
      assert.are.equal("Expected a finite number", fails(Schema.FiniteFromString, "abc"))
      assert.are.equal(1.5, ok(Schema.FiniteFromString, "1.5"))
    end)

    it("trims with Trim, and checks with Trimmed", function()
      assert.are.equal("a", ok(Schema.Trim, "  a "))
      assert.are.equal("Expected string", fails(Schema.Trim, 1))
      local text = "Expected a string with no leading or trailing whitespace"
      assert.are.equal(text, H.encodeFails(Schema.Trim, "  a "))
      local issue = H.errorOf(Schema.encodeUnknownExit(Schema.Trim)("  a ")).issue
      assert.are.equal("Encoding(Composite(String;Filter(InvalidValue(nil))))", H.tree(issue))
      assert.are.equal(text, fails(Schema.Trimmed, " a"))
    end)

    it("annotates their encoded sides as v4 does", function()
      assert.are.equal(
        "a string that will be decoded as a number",
        Schema.NumberFromString.from.ast.annotations.expected
      )
      assert.are.equal(
        "a string that will be decoded as a finite number",
        Schema.FiniteFromString.from.ast.annotations.expected
      )
      assert.are.equal(
        "a string that will be decoded as a trimmed string",
        Schema.Trim.from.ast.annotations.expected
      )
    end)
  end)
end)
