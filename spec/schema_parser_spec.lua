-- Schema: decoding and encoding (specifications/88-schema.md §89), and
-- invariants 46 to 49. Expected values come from v4 4.1.5 under Node
-- (%TEMP%/v4scripts/schema.mjs to schema4.mjs), adapted by §88.5.

local leffect = require("leffect")
local Cause = leffect.Cause
local Effect = leffect.Effect
local Exit = leffect.Exit
local Option = leffect.Option
local Result = leffect.Result
local Schema = leffect.Schema
local SchemaGetter = leffect.SchemaGetter
local SchemaIssue = leffect.SchemaIssue
local SchemaTransformation = leffect.SchemaTransformation
local TestScheduler = require("leffect.scheduler.test")
local H = require("spec.schema_helpers")
local h = require("spec.helpers")

local ok, fails = H.ok, H.fails
local P = Schema.Struct({ a = Schema.String, b = Schema.Number })

--- A schema whose decode sleeps 1 ms, then gives 7.
local Sleepy = Schema.String:decodeTo(
  Schema.Number,
  SchemaTransformation.transformEffect({
    decode = function()
      return Effect.as(Effect.sleep(1), 7)
    end,
    encode = function()
      return Effect.succeed("a")
    end,
  })
)

local function boomFilter(value)
  return Schema.makeFilter(function()
    error(value)
  end)
end

describe("Schema decoding and encoding (§89)", function()
  describe("parse options (§89.1)", function()
    it("stops at the first issue unless errors is all", function()
      assert.are.equal('Expected string\n  at ["a"]', fails(P, { a = 1, b = "x" }))
      assert.are.equal(
        'Expected string\n  at ["a"]',
        fails(P, { a = 1, b = "x" }, { errors = "ALL" })
      )
      assert.are.equal(
        'Expected string\n  at ["a"]\nExpected number\n  at ["b"]',
        fails(P, { a = 1, b = "x" }, { errors = "all" })
      )
    end)

    it("reports excess keys only when onExcessProperty is error", function()
      assert.are.same(
        { a = "x", b = 1 },
        ok(P, { a = "x", b = 1, c = 2 }, { onExcessProperty = "Error" })
      )
      assert.are.equal(
        'Expected no excess property\n  at ["c"]',
        fails(P, { a = "x", b = 1, c = 2 }, { onExcessProperty = "error" })
      )
    end)

    it("skips checks, not transformations, with disableChecks", function()
      local S = Schema.Struct({ a = Schema.String:check(Schema.isMinLength(3)) })
      assert.are.same({ a = "x" }, ok(S, { a = "x" }, { disableChecks = true }))
      assert.are.equal(1, ok(Schema.FiniteFromString, "1", { disableChecks = true }))
      local nan = ok(Schema.FiniteFromString, "x", { disableChecks = true })
      assert.is_true(nan ~= nan)
    end)

    it("merges a runner's options with each call's, the call's winning", function()
      local all = Schema.decodeUnknownSync(P, { errors = "all" })
      local ok1, err1 = pcall(all, { a = 1, b = "x" })
      assert.is_false(ok1)
      assert.are.equal('Expected string\n  at ["a"]\nExpected number\n  at ["b"]', err1.message)
      local ok2, err2 = pcall(all, { a = 1, b = "x" }, { errors = "first" })
      assert.is_false(ok2)
      assert.are.equal('Expected string\n  at ["a"]', err2.message)
    end)
  end)

  describe("the parser (§89.2)", function()
    it("returns an Exit when no effect runs (invariant 47)", function()
      local run = Schema.decodeUnknownEffect(
        Schema.Struct({ a = Schema.NumberFromString, b = Schema.Array(Schema.Trim) })
      )
      local success = run({ a = "1", b = { " x " } }) --[[@as leffect.Exit.Success]]
      assert.is_true(Exit.isExit(success))
      assert.are.same({ a = 1, b = { "x" } }, success.value)
      local failure = run({ a = 1 })
      assert.is_true(Exit.isExit(failure))
      assert.is_true(Exit.isExit(Schema.encodeUnknownEffect(Schema.NumberFromString)(1)))
      assert.is_true(
        Exit.isExit(
          Schema.decodeUnknownEffect(Schema.Union({ Schema.String, Schema.Number }))(true)
        )
      )
    end)

    it("waits for an effect, and continues the container after it", function()
      local scheduler = TestScheduler.new()
      local exit = scheduler:run(Schema.decodeUnknownEffect(Sleepy)("a"))
      assert.are.equal(7, h.valueOf(exit))
      local T = Schema.Tuple({ Sleepy, Schema.String, Sleepy })
      exit = scheduler:run(Schema.decodeUnknownEffect(T)({ "x", 1, "y" }, { errors = "all" }))
      assert.are.equal("Expected string\n  at [2]", H.errorOf(exit).message)
      exit = scheduler:run(Schema.decodeUnknownEffect(Schema.Union({ Sleepy, Schema.Number }))("x"))
      assert.are.equal(7, h.valueOf(exit))
      exit = scheduler:run(
        Schema.decodeUnknownEffect(Schema.Record(Schema.String, Sleepy))({ a = "x", b = "y" })
      )
      assert.are.same({ a = 7, b = 7 }, h.valueOf(exit))
      local Big = Schema.Struct({ a = Sleepy }):check(Schema.makeFilter(function(o)
        return o.a > 7
      end, { expected = "big" }))
      exit = scheduler:run(Schema.decodeUnknownEffect(Big)({ a = "x" }))
      assert.are.equal("Expected big", H.errorOf(exit).message)
      exit =
        scheduler:run(Schema.decodeUnknownEffect(Schema.Struct({ a = Sleepy, b = Schema.String }))({
          a = "x",
          b = 1,
        }))
      assert.are.equal('Expected string\n  at ["b"]', H.errorOf(exit).message)
    end)

    it("gives the same result each time the effect runs", function()
      local scheduler = TestScheduler.new()
      local effect = Schema.decodeUnknownEffect(Schema.Array(Sleepy))({ "a", "b" })
      assert.are.same({ 7, 7 }, h.valueOf(scheduler:run(effect)))
      assert.are.same({ 7, 7 }, h.valueOf(scheduler:run(effect)))
      local S = Schema.Struct({ a = Sleepy, b = Schema.String, c = Schema.String })
      local failing = Schema.decodeUnknownEffect(S, { errors = "all" })({ a = "x", b = 1, c = 2 })
      local text = 'Expected string\n  at ["b"]\nExpected string\n  at ["c"]'
      assert.are.equal(text, H.errorOf(scheduler:run(failing)).message)
      assert.are.equal(text, H.errorOf(scheduler:run(failing)).message)
    end)

    it(
      "runs the synchronous runners without a scheduler, failing on an effect that waits",
      function()
        local exit = Schema.decodeUnknownExit(Sleepy)("a")
        local reason = exit.cause.reasons[1]
        assert.are.equal("Die", reason._tag)
        assert.are.equal("AsyncFiberError", reason.defect._tag)
        local okSync, err = pcall(Schema.decodeUnknownSync(Sleepy), "a")
        assert.is_false(okSync)
        assert.are.equal("AsyncFiberError", err._tag)
      end
    )

    it("turns a Lua error in a filter, a getter or a declaration into a defect", function()
      local boom = { "boom" }
      local cases = {
        { Schema.String:check(boomFilter(boom)), "a" },
        {
          Schema.String:decodeTo(
            Schema.Number,
            SchemaTransformation.transform({
              decode = function()
                error(boom)
              end,
              encode = tostring,
            })
          ),
          "a",
        },
        {
          Schema.declare(function()
            error(boom)
          end),
          "a",
        },
        { Schema.Struct({ a = Schema.String:check(boomFilter(boom)) }), { a = "a" } },
        { Schema.Array(Schema.String:check(boomFilter(boom))), { "a" } },
      }
      for _, case in ipairs(cases) do
        local exit = Schema.decodeUnknownExit(case[1])(case[2], { errors = "all" })
        local reasons = exit.cause.reasons
        assert.are.equal(1, #reasons)
        assert.are.equal("Die", reasons[1]._tag)
        assert.are.equal(boom, reasons[1].defect)
        assert.matches("stack traceback:", reasons[1].trace, 1, true)
      end
      local okSync, err = pcall(Schema.decodeUnknownSync(cases[1][1]), "a")
      assert.is_false(okSync)
      assert.are.equal(boom, err)
    end)

    it("keeps a string error's traceback", function()
      local exit = Schema.decodeUnknownExit(Schema.String:check(boomFilter("boom")))("a")
      local reason = exit.cause.reasons[1]
      assert.matches("boom", reason.defect)
      assert.matches("stack traceback:", reason.trace, 1, true)
    end)

    it("fails with InvalidValue when the result is missing", function()
      local Omit = Schema.String:decodeTo(Schema.String, {
        decode = SchemaGetter.omit(),
        encode = SchemaGetter.passthrough(),
      })
      assert.are.equal("Expected a valid value", fails(Omit, "a"))
      assert.are.equal("InvalidValue(nil)", H.tree(H.issue(Omit, "a")))
    end)

    it("never changes its input (invariant 46)", function()
      local input = { a = " 1 ", b = { " x ", " y " }, c = "drop" }
      local S = Schema.Struct({ a = Schema.NumberFromString, b = Schema.Array(Schema.Trim) })
      assert.are.same({ a = 1, b = { "x", "y" } }, ok(S, input))
      assert.are.same({ a = " 1 ", b = { " x ", " y " }, c = "drop" }, input)
      fails(S, { a = 1, b = input.b })
      assert.are.same({ " x ", " y " }, input.b)
    end)
  end)

  describe("encoding (§89.3)", function()
    it("decodes the flipped schema", function()
      assert.are.equal("12", H.encodes(Schema.NumberFromString, 12))
      assert.are.equal("Expected number", H.encodeFails(Schema.NumberFromString, "x"))
      assert.are.equal(
        "Encoding(InvalidType(Number))",
        H.tree(H.errorOf(Schema.encodeUnknownExit(Schema.NumberFromString)("x")).issue)
      )
      local Flipped = Schema.flip(Schema.NumberFromString)
      assert.are.equal("5", ok(Flipped, 5))
      assert.are.equal("Expected number", fails(Flipped, "5"))
      assert.are.equal(5, ok(Schema.flip(Flipped), "5"))
    end)

    it("runs the type side's checks on the input", function()
      local LenChk = Schema.String:decodeTo(
        Schema.Number:check(Schema.isGreaterThan(2)),
        SchemaTransformation.transform({
          decode = function(s)
            return #s
          end,
          encode = function(n)
            return string.rep("x", n)
          end,
        })
      )
      assert.are.equal("Expected a value greater than 2", fails(LenChk, "ab"))
      assert.are.equal("Composite(Number;Filter(InvalidValue(nil)))", H.tree(H.issue(LenChk, "ab")))
      assert.are.equal("Expected a value greater than 2", H.encodeFails(LenChk, 1))
      local issue = H.errorOf(Schema.encodeUnknownExit(LenChk)(1)).issue
      assert.are.equal("Encoding(Composite(Number;Filter(InvalidValue(nil))))", H.tree(issue))
      assert.are.equal("xxx", H.encodes(LenChk, 3))
    end)

    it("runs a container's checks on the input, after its children", function()
      local Pos = Schema.Struct({ a = Schema.NumberFromString }):check(Schema.makeFilter(function(o)
        return o.a > 0
      end, { expected = "positive a" }))
      assert.are.same({ a = "1" }, H.encodes(Pos, { a = 1 }))
      assert.are.equal("Expected positive a", H.encodeFails(Pos, { a = -1 }))
      assert.are.equal('Expected number\n  at ["a"]', H.encodeFails(Pos, { a = "x" }))
      assert.are.equal("Expected positive a", fails(Pos, { a = "-1" }))
      assert.are.equal("Expected positive a", fails(Schema.toType(Pos), { a = -1 }))
    end)

    it("keeps checks in toEncoded only where they hold", function()
      local Pos = Schema.Struct({ a = Schema.NumberFromString }):check(Schema.makeFilter(function(o)
        return o.a > 0
      end, { expected = "positive a" }))
      assert.are.same({ a = "x" }, ok(Schema.toEncoded(Pos), { a = "x" }))
      local Plain = Schema.Struct({ a = Schema.Number }):check(Schema.makeFilter(function(o)
        return o.a > 0
      end, { expected = "positive a" }))
      assert.are.equal("Expected positive a", fails(Schema.toEncoded(Plain), { a = -1 }))
      local Two = Schema.Array(Schema.NumberFromString):check(Schema.isMinLength(2))
      local encoded = Schema.toEncoded(Two)
      assert.are.equal("Expected a value with a length of at least 2", fails(encoded, { "1" }))
      assert.are.same({ "1", "x" }, ok(encoded, { "1", "x" }))
      assert.are.equal("Expected a value with a length of at least 2", H.encodeFails(Two, { 1 }))
    end)

    it("takes one side with toType and toEncoded", function()
      local T = Schema.toType(Schema.NumberFromString)
      assert.are.equal("Expected number", fails(T, "5"))
      assert.are.equal(5, ok(T, 5))
      local E = Schema.toEncoded(Schema.NumberFromString)
      assert.are.equal("5", ok(E, "5"))
      assert.are.equal("Expected string", fails(E, 5))
      local S = Schema.toType(Schema.Struct({ a = Schema.NumberFromString }))
      assert.are.same({ a = 1 }, ok(S, { a = 1 }))
    end)

    it("encodes a struct field by field", function()
      local S = Schema.Struct({ a = Schema.NumberFromString, b = Schema.String })
      assert.are.same({ a = "1", b = "s" }, H.encodes(S, { a = 1, b = "s" }))
      assert.are.equal(
        'Expected number\n  at ["a"]',
        H.encodeFails(Schema.Struct({ a = Schema.NumberFromString }), { a = "s" })
      )
      assert.are.equal(
        'Missing key\n  at ["a"]',
        H.encodeFails(Schema.Struct({ a = Schema.NumberFromString }), {})
      )
      assert.are.same(
        {},
        H.encodes(Schema.Struct({ a = Schema.optionalKey(Schema.NumberFromString) }), {})
      )
      assert.are.equal(
        "Expected a value with a length of at least 2",
        H.encodeFails(Schema.String:check(Schema.isMinLength(2)), "a")
      )
    end)

    it("encodes a union by its encoded sides", function()
      local U = Schema.Union({ Schema.NumberFromString, Schema.Boolean })
      assert.are.equal("1", H.encodes(U, 1))
      assert.are.equal("Expected number | boolean", H.encodeFails(U, "x"))
    end)

    it("is decoding the flipped schema (invariant 49)", function()
      local schemas = {
        Schema.NumberFromString,
        Schema.Trim,
        Schema.Struct({ a = Schema.NumberFromString, b = Schema.optionalKey(Schema.Trim) }),
        Schema.Array(Schema.FiniteFromString),
        Schema.Union({ Schema.NumberFromString, Schema.Boolean }),
        Schema.Tuple({ Schema.String, Schema.NumberFromString }),
      }
      local inputs = { 1, "x", " a ", { a = 2 }, { a = "s" }, { 1, 2 }, true, { "a", 3 }, {} }
      for _, schema in ipairs(schemas) do
        for _, input in ipairs(inputs) do
          local a = Schema.encodeUnknownExit(schema)(input)
          local b = Schema.decodeUnknownExit(Schema.flip(schema))(input)
          assert.are.equal(a._tag, b._tag)
          if a._tag == "Success" then
            assert.are.same(a.value, b.value)
          else
            assert.are.equal(H.errorOf(a).message, H.errorOf(b).message)
          end
        end
      end
    end)
  end)

  describe("the runners (§89.4)", function()
    it("decodes with each runner", function()
      local exit = Effect.runSyncExit(Schema.decodeUnknownEffect(Schema.String)(1))
      assert.are.equal("Expected string", H.errorOf(exit).message)
      assert.are.equal("a", Effect.runSync(Schema.decodeUnknownEffect(Schema.String)("a")))
      assert.are.equal(
        "Expected string",
        H.errorOf(Schema.decodeUnknownExit(Schema.String)(1)).message
      )
      local failed = Schema.decodeUnknownResult(Schema.String)(1)
      assert.is_true(Result.isFailure(failed))
      assert.is_true(Schema.isSchemaError(failed.failure))
      assert.are.equal("Expected string", failed.failure.message)
      assert.are.same(Result.succeed("a"), Schema.decodeUnknownResult(Schema.String)("a"))
      assert.is_true(Option.isNone(Schema.decodeUnknownOption(Schema.String)(1)))
      assert.are.same(Option.some("a"), Schema.decodeUnknownOption(Schema.String)("a"))
      assert.are.equal("a", Schema.decodeUnknownSync(Schema.String)("a"))
      local okSync, err = pcall(Schema.decodeUnknownSync(Schema.String), 1)
      assert.is_false(okSync)
      assert.is_true(Schema.isSchemaError(err))
      assert.are.equal("SchemaError(Expected string)", tostring(err))
    end)

    it("encodes with each runner", function()
      local exit = Effect.runSyncExit(Schema.encodeUnknownEffect(Schema.NumberFromString)("x"))
      assert.are.equal("Expected number", H.errorOf(exit).message)
      assert.are.equal("1", Schema.encodeUnknownExit(Schema.NumberFromString)(1).value)
      assert.are.same(Option.some("1"), Schema.encodeUnknownOption(Schema.NumberFromString)(1))
      assert.is_true(Option.isNone(Schema.encodeUnknownOption(Schema.NumberFromString)("x")))
      assert.are.equal(
        "Expected number",
        Schema.encodeUnknownResult(Schema.NumberFromString)("x").failure.message
      )
      assert.are.equal("3", Schema.encodeUnknownSync(Schema.NumberFromString)(3))
      local okSync, err = pcall(Schema.encodeUnknownSync(Schema.NumberFromString), "x")
      assert.is_false(okSync)
      assert.are.equal("SchemaError(Expected number)", tostring(err))
    end)

    it("names each runner twice", function()
      for _, side in ipairs({ "decode", "encode" }) do
        for _, kind in ipairs({ "Effect", "Exit", "Result", "Option", "Sync" }) do
          assert.are.equal(Schema[side .. "Unknown" .. kind], Schema[side .. kind])
        end
      end
    end)

    it("raises other causes as runSync does", function()
      local boom = { "boom" }
      local Throwing = Schema.String:check(boomFilter(boom))
      for _, runner in ipairs({
        Schema.decodeUnknownOption,
        Schema.decodeUnknownResult,
        Schema.decodeUnknownSync,
      }) do
        local okRun, err = pcall(runner(Throwing), "a")
        assert.is_false(okRun)
        assert.are.equal(boom, err)
      end
      local exit = Effect.runSyncExit(Schema.decodeUnknownEffect(Throwing)("a"))
      assert.are.equal("Die", exit.cause.reasons[1]._tag)
    end)

    it("fails with one SchemaError per Fail reason", function()
      local Twice = Schema.String:decodeTo(
        Schema.Number,
        SchemaTransformation.transformEffect({
          decode = function()
            return Effect.failCause(
              Cause.combine(
                Cause.fail(SchemaIssue.InvalidValue({ message = "one" })),
                Cause.fail(SchemaIssue.InvalidValue({ message = "two" }))
              )
            )
          end,
          encode = function()
            return Effect.succeed("")
          end,
        })
      )
      local exit = Schema.decodeUnknownExit(Twice)("a")
      local reasons = exit.cause.reasons
      assert.are.equal(2, #reasons)
      assert.are.equal("one", reasons[1].error.message)
      assert.are.equal("two", reasons[2].error.message)
    end)
  end)

  describe("is, asserts and the constructors (§89.5)", function()
    it("tests the type side with is", function()
      assert.is_true(Schema.is(Schema.String)("a"))
      assert.is_false(Schema.is(Schema.String)(1))
      assert.is_false(Schema.is(Schema.NumberFromString)("1"))
      assert.is_true(Schema.is(Schema.NumberFromString)(1))
      local boom = { "boom" }
      local okIs, err = pcall(Schema.is(Schema.String:check(boomFilter(boom))), "a")
      assert.is_false(okIs)
      assert.are.equal(boom, err)
    end)

    it("raises the SchemaError with asserts", function()
      assert.is_nil(Schema.asserts(Schema.String, "a"))
      local okA, err = pcall(Schema.asserts, Schema.String, 1)
      assert.is_false(okA)
      assert.is_true(Schema.isSchemaError(err))
      assert.are.equal("Expected string", (err --[[@as leffect.SchemaError]]).message)
      assert.is_false((pcall(Schema.asserts, Schema.NumberFromString, "1")))
    end)

    it("builds values of the type side with make", function()
      assert.are.equal("a", Schema.String:make("a"))
      local Short = Schema.String:check(Schema.isMinLength(2))
      local okMake, err = pcall(Short.make, Short, "a")
      assert.is_false(okMake)
      assert.is_true(Schema.isSchemaError(err))
      assert.are.equal("Expected a value with a length of at least 2", err.message)
      assert.are.equal("a", Short:make("a", { disableChecks = true }))
      local S = Schema.Struct({ a = Schema.String })
      assert.are.same({ a = "x" }, S:make({ a = "x", b = 1 }))
      assert.is_false(
        (pcall(S.make, S, { a = "x", b = 1 }, { parseOptions = { onExcessProperty = "error" } }))
      )
      assert.are.equal(1, Schema.NumberFromString:make(1))
      assert.is_false((pcall(Schema.NumberFromString.make, Schema.NumberFromString, "1")))
    end)

    it("gives an Option with makeOption, and the issue with makeEffect", function()
      local S = Schema.Struct({ a = Schema.String })
      assert.are.same(Option.some({ a = "x" }), S:makeOption({ a = "x" }))
      assert.is_true(Option.isNone(S:makeOption({ a = 1 })))
      local exit = Effect.runSyncExit(Schema.String:makeEffect(1))
      local issue = exit.cause.reasons[1].error
      assert.is_true(SchemaIssue.isIssue(issue))
      assert.is_false(Schema.isSchemaError(issue))
      assert.are.equal("Expected string", SchemaIssue.defaultFormatter(issue))
      exit = Effect.runSyncExit(S:makeEffect({}))
      assert.are.equal(
        'Composite(Objects;Pointer(["a"],MissingKey(nil)))',
        H.tree(exit.cause.reasons[1].error)
      )
    end)
  end)

  describe("SchemaError (§89.6)", function()
    it("holds the issue, and computes its message when read", function()
      local calls = 0
      local input = setmetatable({}, {
        __tostring = function()
          calls = calls + 1
          return "IN"
        end,
      })
      local exit = Schema.decodeUnknownExit(Schema.String)(input, { reportInput = true })
      local err = H.errorOf(exit)
      assert.are.equal("SchemaError", err._tag)
      assert.is_true(SchemaIssue.isIssue(err.issue))
      assert.are.equal(0, calls)
      assert.are.equal("Expected string, got IN", err.message)
      assert.are.equal(1, calls)
    end)

    it("is made by Schema.SchemaError, and told apart by isSchemaError", function()
      local err = Schema.SchemaError(SchemaIssue.MissingKey(nil))
      assert.is_true(Schema.isSchemaError(err))
      assert.are.equal("Missing key", err.message)
      assert.are.equal("SchemaError(Missing key)", tostring(err))
      assert.is_false(Schema.isSchemaError({ _tag = "SchemaError" }))
    end)

    it("prints with Cause.pretty by its tag", function()
      local exit = Effect.runSyncExit(Schema.decodeUnknownEffect(Schema.String)(1))
      local first = Cause.pretty(exit.cause):match("^[^\n]*")
      assert.are.equal("SchemaError: Expected string", first)
    end)
  end)
end)
