-- Schema below the cut line (specifications/94-more-schemas.md §94).
-- Expected values come from v4 4.1.5 under Node (%TEMP%/v4scripts/
-- schema.mjs to schema4.mjs), adapted by §88.5.

local leffect = require("leffect")
local Effect = leffect.Effect
local Option = leffect.Option
local Result = leffect.Result
local Schema = leffect.Schema
local SchemaGetter = leffect.SchemaGetter
local SchemaIssue = leffect.SchemaIssue
local SchemaTransformation = leffect.SchemaTransformation
local H = require("spec.schema_helpers")

local ok, fails = H.ok, H.fails

local function str(check, input)
  return fails(Schema.String:check(check), input)
end

--- `"<divisor> | <value> -> <verdict>"`, so a failure names its case.
local function multiple(case)
  local exit = Schema.decodeUnknownExit(Schema.Number:check(Schema.isMultipleOf(case[1])))(case[2])
  return tostring(case[1])
    .. " | "
    .. tostring(case[2])
    .. " -> "
    .. tostring(exit._tag == "Success")
end

local function expect(case, verdict)
  return tostring(case[1]) .. " | " .. tostring(case[2]) .. " -> " .. tostring(verdict)
end

describe("Schema below the cut line (§94)", function()
  describe("more checks (§94.1)", function()
    it("compares plain text", function()
      assert.are.equal('Expected a string starting with "a"', str(Schema.isStartingWith("a"), "b"))
      assert.are.equal("a.b", ok(Schema.String:check(Schema.isStartingWith("a.")), "a.b"))
      assert.are.equal(
        'Expected a string starting with "a."',
        str(Schema.isStartingWith("a."), "ab")
      )
      assert.are.equal('Expected a string ending with "a"', str(Schema.isEndingWith("a"), "b"))
      assert.are.equal("ba", ok(Schema.String:check(Schema.isEndingWith("a")), "ba"))
      assert.are.equal('Expected a string including "a"', str(Schema.isIncluding("a"), "b"))
      assert.are.equal("50%", ok(Schema.String:check(Schema.isIncluding("%")), "50%"))
    end)

    it("checks case", function()
      assert.are.equal(
        "Expected a string with all characters in lowercase",
        str(Schema.isLowercased(), "A")
      )
      assert.are.equal("a1", ok(Schema.String:check(Schema.isLowercased()), "a1"))
      assert.are.equal(
        "Expected a string with all characters in uppercase",
        str(Schema.isUppercased(), "a")
      )
    end)

    it("checks multiples by their decimal texts", function()
      assert.are.equal(
        "Expected a value that is a multiple of 2",
        fails(Schema.Number:check(Schema.isMultipleOf(2)), 3)
      )
      local yes = {
        { 0.1, 0.3 },
        { 2.5, 7.5 },
        { 3, -9 },
        { 1e-7, 3e-7 },
        { 0.1, 0.7 },
        { 2, 1e21 },
        { 1e-300, 1e300 },
        { 2, 1e23 },
        { -2.5, -7.5 },
        { 1.1, 3.3 },
        { 0.001, 1.234 },
        { 3, 0 },
        { 3, -1 / math.huge },
        { 1e-320, 1e-319 },
      }
      for _, case in ipairs(yes) do
        assert.are.equal(expect(case, true), multiple(case))
      end
      local no = {
        { 0.1, 0.35 },
        { 0.3, 1 },
        { 0.1, 0.1 + 0.2 },
        { 0.3, 1e23 },
        { 7, 1e23 },
        { 0.01, 1.234 },
        { 0.5, 1e-320 },
        { 2, 0 / 0 },
        { 2, math.huge },
      }
      for _, case in ipairs(no) do
        assert.are.equal(expect(case, false), multiple(case))
      end
      assert.are.equal(
        "Expected a value that is a multiple of 2.5",
        fails(Schema.Number:check(Schema.isMultipleOf(-2.5)), 1)
      )
    end)

    it("raises for a divisor that is 0 or isn't finite", function()
      assert.has_error(function()
        Schema.isMultipleOf(0)
      end, "Schema.isMultipleOf: expected a finite non-zero number, got 0")
      assert.has_error(function()
        Schema.isMultipleOf(math.huge)
      end, "Schema.isMultipleOf: expected a finite non-zero number, got Infinity")
    end)

    it("has Char, one byte", function()
      assert.are.equal("Expected a value with a length of 1", fails(Schema.Char, "ab"))
      assert.are.equal("a", ok(Schema.Char, "a"))
    end)

    it("changes case with toLowerCase and toUpperCase", function()
      assert.are.equal(
        "abc",
        ok(Schema.String:decodeTo(Schema.String, SchemaTransformation.toLowerCase()), "AbC")
      )
      assert.are.equal(
        "ABC",
        ok(Schema.String:decodeTo(Schema.String, SchemaTransformation.toUpperCase()), "abC")
      )
      assert.are.equal(
        "AbC",
        H.encodes(Schema.String:decodeTo(Schema.String, SchemaTransformation.toLowerCase()), "AbC")
      )
      local up = Schema.String:decodeTo(Schema.String, {
        decode = SchemaGetter.toUpperCase(),
        encode = SchemaGetter.toLowerCase(),
      })
      assert.are.equal("AB", ok(up, "aB"))
      assert.are.equal("ab", H.encodes(up, "aB"))
    end)
  end)

  describe("defaults (§94.2)", function()
    it("fills a missing field when decoding, with withDecodingDefaultKey", function()
      local D = Schema.Struct({
        a = Schema.withDecodingDefaultKey(Schema.optionalKey(Schema.String), Effect.succeed("d")),
      })
      assert.are.same({ a = "d" }, ok(D, {}))
      assert.are.same({ a = "x" }, ok(D, { a = "x" }))
      assert.are.same({ a = "x" }, H.encodes(D, { a = "x" }))
      assert.are.same({}, H.encodes(D, {}))
      local Bad = Schema.Struct({
        a = Schema.withDecodingDefaultKey(Schema.optionalKey(Schema.Number), Effect.succeed("d")),
      })
      assert.are.equal('Expected number\n  at ["a"]', fails(Bad, {}))
    end)

    it("leaves the field out when encoding, with the omit strategy", function()
      local D = Schema.Struct({
        a = Schema.withDecodingDefaultKey(
          Schema.String,
          Effect.succeed("d"),
          { encodingStrategy = "omit" }
        ),
      })
      assert.are.same({ a = "d" }, ok(D, {}))
      assert.are.same({}, H.encodes(D, { a = "x" }))
    end)

    it("takes the issue of a default that fails with a SchemaError", function()
      local err = Schema.SchemaError(SchemaIssue.InvalidValue({ message = "no default" }))
      local D =
        Schema.Struct({ a = Schema.withDecodingDefaultKey(Schema.String, Effect.fail(err)) })
      assert.are.equal('no default\n  at ["a"]', fails(D, {}))
    end)

    it("does the same with withDecodingDefault", function()
      local D = Schema.Struct({
        a = Schema.withDecodingDefault(Schema.optional(Schema.String), Effect.succeed("d")),
      })
      assert.are.same({ a = "d" }, ok(D, {}))
      assert.are.same({ a = "x" }, ok(D, { a = "x" }))
    end)

    it("fills a missing field in make, never when decoding, with withConstructorDefault", function()
      local CD = Schema.Struct({
        a = Schema.withConstructorDefault(Schema.String, Effect.succeed("d")),
        b = Schema.Number,
      })
      assert.are.same({ a = "d", b = 1 }, CD:make({ b = 1 }))
      assert.are.same({ a = "x", b = 1 }, CD:make({ a = "x", b = 1 }))
      assert.are.equal('Missing key\n  at ["a"]', fails(CD, { b = 1 }))
      local okMake, err = pcall(CD.make, CD, { b = "x" })
      assert.is_false(okMake)
      assert.is_true(Schema.isSchemaError(err))
      assert.is_true(Option.isNone(CD:makeOption({ b = "x" })))
    end)

    it("fills nested and tuple defaults, and checks them", function()
      local Nested = Schema.Struct({
        o = Schema.Struct({ a = Schema.withConstructorDefault(Schema.String, Effect.succeed("d")) }),
      })
      assert.are.same({ o = { a = "d" } }, Nested:make({ o = {} }))
      local Checked = Schema.Struct({
        a = Schema.withConstructorDefault(
          Schema.String:check(Schema.isMinLength(3)),
          Effect.succeed("d")
        ),
      })
      assert.is_false((pcall(Checked.make, Checked, {})))
      local Pair = Schema.Tuple({
        Schema.String,
        Schema.withConstructorDefault(Schema.Number, Effect.succeed(0)),
      })
      assert.are.same({ "a", 0 }, Pair:make({ "a" }))
      local Wrong =
        Schema.Struct({ a = Schema.withConstructorDefault(Schema.Number, Effect.succeed("d")) })
      local exit = Effect.runSyncExit(Wrong:makeEffect({}))
      assert.are.equal(
        'Expected number\n  at ["a"]',
        SchemaIssue.defaultFormatter(exit.cause.reasons[1].error)
      )
    end)
  end)

  describe("tag and TaggedStruct (§94.3)", function()
    local TA = Schema.TaggedStruct("A", { a = Schema.String })
    local TB = Schema.TaggedStruct("B", { b = Schema.Number })
    local TU = Schema.Union({ TA, TB })

    it("decodes, rejects and makes tagged structs", function()
      assert.are.same({ _tag = "A", a = "x" }, ok(TA, { _tag = "A", a = "x" }))
      assert.are.equal('Expected "A"\n  at ["_tag"]', fails(TA, { _tag = "B", a = "x" }))
      assert.are.same({ _tag = "A", a = "x" }, TA:make({ a = "x" }))
      assert.are.equal("A", ok(Schema.tag("A"), "A"))
      assert.is_not_nil(Schema.tag("A").ast.context.constructorDefault)
    end)

    it("lets make pick the member whose tag it fills", function()
      assert.are.same({ _tag = "A", a = "x" }, TU:make({ a = "x" }))
      assert.are.same({ _tag = "B", b = 1 }, TU:make({ b = 1 }))
      assert.is_false((pcall(TU.make, TU, { c = 1 })))
      assert.are.equal(
        'Expected { "_tag": "A", ... } | { "_tag": "B", ... }',
        fails(TU, { a = "x" })
      )
      assert.are.equal('Expected number\n  at ["b"]', H.encodeFails(TU, { _tag = "B", b = "x" }))
    end)
  end)

  describe("the rest forms (§94.4)", function()
    it("adds a rest to a tuple", function()
      local TR =
        Schema.TupleWithRest(Schema.Tuple({ Schema.String }), { Schema.Number, Schema.Boolean })
      assert.are.same({ "a", 1, 2, true }, ok(TR, { "a", 1, 2, true }))
      assert.are.same({ "a", true }, ok(TR, { "a", true }))
      assert.are.equal("Expected number\n  at [3]", fails(TR, { "a", 1, "x", true }))
      assert.are.equal("Missing key\n  at [2]", fails(TR, { "a" }))
    end)

    it("has NonEmptyArray", function()
      assert.are.equal("Missing key\n  at [1]", fails(Schema.NonEmptyArray(Schema.Number), {}))
      assert.are.same({ 1, 2 }, ok(Schema.NonEmptyArray(Schema.Number), { 1, 2 }))
      assert.are.equal(Schema.Number, Schema.NonEmptyArray(Schema.Number).value)
    end)

    it("adds index signatures to a struct", function()
      local SR = Schema.StructWithRest(
        Schema.Struct({ a = Schema.String }),
        { Schema.Record(Schema.String, Schema.Number) }
      )
      assert.are.equal('Expected number\n  at ["a"]', fails(SR, { a = "x", b = 1 }))
      local Long = Schema.StructWithRest(
        Schema.Struct({ a = Schema.String }),
        { Schema.Record(Schema.String:check(Schema.isMinLength(2)), Schema.Number) }
      )
      assert.are.same({ a = "x", bb = 1 }, ok(Long, { a = "x", bb = 1, c = 1 }))
      assert.are.equal(
        'Expected no excess property\n  at ["c"]',
        fails(Long, { a = "x", bb = 1, c = 1 }, { onExcessProperty = "error" })
      )
    end)

    it("raises for duplicate fields and for links", function()
      assert.has_error(function()
        Schema.StructWithRest(
          Schema.Struct({ a = Schema.String }),
          { Schema.Record(Schema.Literal("a"), Schema.Number) }
        )
      end, 'Schema.StructWithRest: duplicate field "a"')
      assert.has_error(function()
        Schema.StructWithRest(
          Schema.Struct({ a = Schema.String }):decodeTo(Schema.Struct({ a = Schema.String })),
          {}
        )
      end, "Schema.StructWithRest: a schema with a link isn't supported")
      assert.has_error(function()
        Schema.TupleWithRest(
          Schema.Tuple({ Schema.String }):decodeTo(Schema.Tuple({ Schema.String })),
          { Schema.Number }
        )
      end, "Schema.TupleWithRest: a schema with a link isn't supported")
    end)
  end)

  describe("declarations with parameters, Option and Result (§94.5)", function()
    it("makes declarations with type parameters", function()
      local Box = Schema.declareConstructor({ Schema.NumberFromString }, function(params)
        local decode = Schema.decodeUnknownExit(params[1])
        return function(input, ast, options)
          if type(input) ~= "table" or input.box == nil then
            return Effect.fail(SchemaIssue.InvalidType(ast, input, options))
          end
          local exit = decode(input.box, options)
          if exit._tag == "Failure" then
            return Effect.fail(exit.cause.reasons[1].error.issue)
          end
          return Effect.succeed({ box = exit.value })
        end
      end, { expected = "Box" })
      assert.are.same({ box = 1 }, ok(Box, { box = "1" }))
      assert.are.equal("Expected Box", fails(Box, 1))
      assert.are.equal("Expected string", fails(Box, { box = 1 }))
      assert.are.same({ box = "1" }, H.encodes(Box, { box = 1 }))
    end)

    it("decodes an Option's value", function()
      local O = Schema.Option(Schema.Number)
      assert.are.same(Option.some(1), ok(O, Option.some(1)))
      assert.are.equal(Option.none(), ok(O, Option.none()))
      assert.are.equal('Expected number\n  at ["value"]', fails(O, Option.some("x")))
      assert.are.equal(
        'Composite(Declaration;Pointer(["value"],InvalidType(Number)))',
        H.tree(H.issue(O, Option.some("x")))
      )
      assert.are.equal("Expected Option", fails(O, 1))
      local N = Schema.Option(Schema.NumberFromString)
      assert.are.same(Option.some(2), ok(N, Option.some("2")))
      assert.are.same(Option.some("2"), H.encodes(N, Option.some(2)))
    end)

    it("decodes a Result's success or failure", function()
      local R = Schema.Result(Schema.Number, Schema.String)
      assert.are.same(Result.succeed(1), ok(R, Result.succeed(1)))
      assert.are.same(Result.fail("e"), ok(R, Result.fail("e")))
      assert.are.equal('Expected string\n  at ["failure"]', fails(R, Result.fail(1)))
      assert.are.equal('Expected number\n  at ["success"]', fails(R, Result.succeed("x")))
      assert.are.equal("Expected Result", fails(R, 1))
    end)

    it("decodes an Option from nil or a value with OptionFromNullOr", function()
      local O = Schema.OptionFromNullOr(Schema.Number)
      assert.are.equal(Schema.OptionFromNullOr, Schema.OptionFromUndefinedOr)
      assert.are.equal(Schema.OptionFromNullOr, Schema.OptionFromNullishOr)
      assert.are.equal(Option.none(), ok(O, nil))
      assert.are.same(Option.some(1), ok(O, 1))
      assert.are.equal("Expected number | nil", fails(O, "x"))
      assert.are.equal("Encoding(AnyOf(Union;))", H.tree(H.issue(O, "x")))
      assert.is_nil(H.encodes(O, Option.none()))
      assert.are.equal(2, H.encodes(O, Option.some(2)))
      assert.are.equal('Missing key\n  at ["a"]', fails(Schema.Struct({ a = O }), {}))
    end)

    it(
      "decodes an Option from a missing field with OptionFromOptionalKey and OptionFromOptional",
      function()
        for _, make in ipairs({ Schema.OptionFromOptionalKey, Schema.OptionFromOptional }) do
          local S = Schema.Struct({ a = make(Schema.Number) })
          assert.are.same({ a = Option.none() }, ok(S, {}))
          assert.are.same({ a = Option.some(1) }, ok(S, { a = 1 }))
          assert.are.same({}, H.encodes(S, { a = Option.none() }))
          assert.are.same({ a = 1 }, H.encodes(S, { a = Option.some(1) }))
        end
      end
    )

    it("has the transformations they use", function()
      for _, name in ipairs({ "optionFromNullOr", "optionFromOptionalKey", "optionFromOptional" }) do
        assert.is_true(SchemaTransformation.isTransformation(SchemaTransformation[name]()))
      end
    end)
  end)
end)
