-- Schema issues and their messages (specifications/92-transformations.md
-- §93). Expected values come from v4 4.1.5 under Node (%TEMP%/v4scripts/
-- schema.mjs to schema4.mjs), adapted by §88.5.

local leffect = require("leffect")
local Schema = leffect.Schema
local SchemaGetter = leffect.SchemaGetter
local SchemaIssue = leffect.SchemaIssue
local SchemaTransformation = leffect.SchemaTransformation
local H = require("spec.schema_helpers")

local fails = H.fails
local format = SchemaIssue.defaultFormatter
local report = { reportInput = true }
local StringAST = Schema.String.ast

describe("Schema issues (§93)", function()
  describe("issue kinds (§93.1)", function()
    it("makes each kind with its fields", function()
      local leaf = SchemaIssue.MissingKey({ messageMissingKey = "m" })
      assert.are.equal("MissingKey", leaf._tag)
      assert.are.equal("m", leaf.annotations.messageMissingKey)
      local kinds = {
        { SchemaIssue.InvalidType(StringAST, 1), "InvalidType", "ast", StringAST },
        { SchemaIssue.InvalidValue({ message = "v" }, 1), "InvalidValue", "annotations" },
        { SchemaIssue.UnexpectedKey(StringAST, 1), "UnexpectedKey", "ast", StringAST },
        { SchemaIssue.Forbidden({ message = "f" }, 1), "Forbidden", "annotations" },
        { SchemaIssue.OneOf(StringAST, { StringAST }, 1), "OneOf", "ast", StringAST },
        { SchemaIssue.Filter(Schema.isNonEmpty(), leaf, 1), "Filter", "issue", leaf },
        { SchemaIssue.Encoding(StringAST, leaf, 1), "Encoding", "issue", leaf },
        { SchemaIssue.Pointer({ "a" }, leaf), "Pointer", "issue", leaf },
        { SchemaIssue.Composite(StringAST, { leaf }, 1), "Composite", "ast", StringAST },
        { SchemaIssue.AnyOf(StringAST, {}, 1), "AnyOf", "ast", StringAST },
      }
      for _, case in ipairs(kinds) do
        local issue = case[1]
        assert.are.equal(case[2], issue._tag)
        assert.is_not_nil(issue[case[3]])
        if case[4] ~= nil then
          assert.are.equal(case[4], issue[case[3]])
        end
        assert.is_true(SchemaIssue.isIssue(issue))
      end
      assert.are.same({ "a" }, SchemaIssue.Pointer({ "a" }, leaf).path)
      assert.are.same({ StringAST }, SchemaIssue.OneOf(StringAST, { StringAST }, 1).successes)
      assert.are.same({ leaf }, SchemaIssue.Composite(StringAST, { leaf }).issues)
      assert.are.equal("Filter", SchemaIssue.Filter(Schema.isNonEmpty(), leaf).filter._tag)
    end)

    it("tells issues apart by their metatable", function()
      assert.is_true(SchemaIssue.isIssue(SchemaIssue.MissingKey(nil)))
      assert.is_false(SchemaIssue.isIssue({ _tag = "MissingKey" }))
      assert.is_false(SchemaIssue.isIssue(nil))
    end)
  end)

  describe("reported input (§93.2)", function()
    it("keeps the input only with reportInput, nil included", function()
      local kept = SchemaIssue.InvalidValue(nil, nil, report)
      assert.is_true(SchemaIssue.hasInput(kept))
      assert.is_nil(kept.input)
      assert.is_false(SchemaIssue.hasInput(SchemaIssue.InvalidValue(nil, 1)))
      assert.is_false(SchemaIssue.hasInput(SchemaIssue.InvalidValue(nil, 1, {})))
      local typed = SchemaIssue.InvalidType(StringAST, 1, report)
      assert.is_true(SchemaIssue.hasInput(typed))
      assert.are.equal(1, typed.input)
      assert.is_false(SchemaIssue.hasInput(SchemaIssue.MissingKey(nil)))
    end)

    it("never reports a missing value", function()
      local S = Schema.Struct({
        a = Schema.optionalKey(Schema.String):decodeTo(Schema.String, {
          decode = SchemaGetter.required(),
          encode = SchemaGetter.passthrough(),
        }),
      })
      local issue = H.issue(S, {}, report)
      local encoding = issue.issues[1].issue
      assert.are.equal("Encoding", encoding._tag)
      assert.is_false(SchemaIssue.hasInput(encoding))
      assert.is_true(SchemaIssue.hasInput(issue))
    end)
  end)

  describe("the default formatter (§93.3)", function()
    it("is made by makeFormatterDefault", function()
      local formatter = SchemaIssue.makeFormatterDefault()
      assert.are.equal("Missing key", formatter(SchemaIssue.MissingKey(nil)))
      assert.are.equal("Missing key", format(SchemaIssue.MissingKey(nil)))
    end)

    it("formats each leaf", function()
      assert.are.equal("Expected string", format(SchemaIssue.InvalidType(StringAST, 1)))
      assert.are.equal(
        "Expected string, got nil",
        format(SchemaIssue.InvalidType(StringAST, nil, report))
      )
      assert.are.equal("Expected a valid value", format(SchemaIssue.InvalidValue(nil, 1)))
      assert.are.equal("Invalid data nil", format(SchemaIssue.InvalidValue(nil, nil, report)))
      assert.are.equal(
        "Expected x, got 1",
        format(SchemaIssue.InvalidValue({ expected = "x" }, 1, report))
      )
      assert.are.equal("Missing key", format(SchemaIssue.MissingKey(nil)))
      assert.are.equal(
        "Expected no excess property",
        format(SchemaIssue.UnexpectedKey(StringAST, 1))
      )
      assert.are.equal(
        "Unexpected key with value [1,2]",
        format(SchemaIssue.UnexpectedKey(StringAST, { 1, 2 }, report))
      )
      assert.are.equal("Forbidden operation", format(SchemaIssue.Forbidden(nil, 1)))
      assert.are.equal("Forbidden operation", format(SchemaIssue.Forbidden(nil, 1, report)))
      assert.are.equal(
        "Expected exactly one member to match",
        format(SchemaIssue.OneOf(StringAST, {}, 1))
      )
      assert.are.equal(
        "Expected exactly one member to match the input 1",
        format(SchemaIssue.OneOf(StringAST, {}, 1, report))
      )
    end)

    it("adds paths, with keys printed by leffect.format", function()
      local leaf = SchemaIssue.MissingKey(nil)
      assert.are.equal('Missing key\n  at [1]["a"]', format(SchemaIssue.Pointer({ 1, "a" }, leaf)))
      assert.are.equal("Missing key", format(SchemaIssue.Pointer({}, leaf)))
      assert.are.equal(
        'Missing key\n  at ["a"][true]',
        format(SchemaIssue.Pointer({ "a" }, SchemaIssue.Pointer({ true }, leaf)))
      )
    end)

    it("joins the issues of a Composite and an AnyOf", function()
      local both = { SchemaIssue.MissingKey(nil), SchemaIssue.Forbidden(nil) }
      assert.are.equal(
        "Missing key\nForbidden operation",
        format(SchemaIssue.Composite(StringAST, both))
      )
      assert.are.equal(
        "Missing key\nForbidden operation",
        format(SchemaIssue.AnyOf(StringAST, both))
      )
      assert.are.equal(
        "Missing key",
        format(SchemaIssue.Composite(StringAST, { both[1] }, 1, report))
      )
      local union = Schema.Union({ Schema.String, Schema.Number }).ast
      assert.are.equal("Expected string | number", format(SchemaIssue.AnyOf(union, {}, true)))
      assert.are.equal(
        "Expected string | number, got true",
        format(SchemaIssue.AnyOf(union, {}, true, report))
      )
      assert.are.equal(
        'Expected string | number\n  at ["a"]',
        format(SchemaIssue.Pointer({ "a" }, SchemaIssue.AnyOf(union, {}, true)))
      )
    end)

    it("passes an Encoding through", function()
      assert.are.equal(
        "Missing key",
        format(SchemaIssue.Encoding(StringAST, SchemaIssue.MissingKey(nil), 1, report))
      )
    end)

    it("uses a filter's message as the override of everything below it", function()
      local F = Schema.makeFilter(function()
        return false
      end, { message = "F" })
      local pointer = SchemaIssue.Pointer({ "a" }, SchemaIssue.MissingKey(nil))
      assert.are.equal('F\n  at ["a"]', format(SchemaIssue.Filter(F, pointer)))
      local union = Schema.Union({ Schema.String }).ast
      assert.are.equal("F", format(SchemaIssue.Filter(F, SchemaIssue.AnyOf(union, {}, 1))))
      local both = SchemaIssue.Composite(
        StringAST,
        { SchemaIssue.MissingKey(nil), SchemaIssue.MissingKey(nil) }
      )
      assert.are.equal("F\nF", format(SchemaIssue.Filter(F, both)))
    end)

    it("gives a filter's text from its check, or from its issue's expected", function()
      local plain = Schema.makeFilter(function()
        return false
      end)
      assert.are.equal(
        "Expected <filter>",
        format(SchemaIssue.Filter(plain, SchemaIssue.InvalidValue(nil, "a")))
      )
      assert.are.equal(
        'Expected <filter>, got "a"',
        format(SchemaIssue.Filter(plain, SchemaIssue.InvalidValue(nil, "a"), "a", report))
      )
      assert.are.equal(
        "Expected inner",
        format(SchemaIssue.Filter(plain, SchemaIssue.InvalidValue({ expected = "inner" })))
      )
      assert.are.equal(
        "Missing key",
        format(SchemaIssue.Filter(plain, SchemaIssue.MissingKey(nil)))
      )
    end)

    it("doesn't add the input to a message from an annotation", function()
      assert.are.equal("m", format(SchemaIssue.InvalidValue({ message = "m" }, 1, report)))
      assert.are.equal("custom", fails(Schema.String:annotate({ message = "custom" }), 1, report))
    end)
  end)

  describe("messages from annotations (§93.4)", function()
    it("reads message, messageMissingKey and messageUnexpectedKey, strings only", function()
      assert.are.equal(
        "Missing key",
        format(SchemaIssue.MissingKey({ message = "m", messageMissingKey = 3 }))
      )
      assert.are.equal("Expected a valid value", format(SchemaIssue.InvalidValue({ message = 1 })))
      assert.are.equal("f", format(SchemaIssue.Forbidden({ message = "f" })))
      assert.are.equal(
        'no extra\n  at ["b"]',
        fails(
          Schema.Struct({ a = Schema.String }):annotate({ messageUnexpectedKey = "no extra" }),
          { a = "x", b = 1 },
          { onExcessProperty = "error" }
        )
      )
      assert.are.equal(
        "extra!\n  at [2]",
        fails(
          Schema.Tuple({ Schema.String }):annotate({ messageUnexpectedKey = "extra!" }),
          { "a", 1 }
        )
      )
    end)

    it("replaces a node's own issue, not its children's", function()
      local Person = Schema.Struct({ a = Schema.String }):annotate({ message = "bad person" })
      assert.are.equal("bad person", fails(Person, 1))
      assert.are.equal('Expected string\n  at ["a"]', fails(Person, { a = 1 }))
      local U = Schema.Union({ Schema.String, Schema.Number }):annotate({ message = "str or num" })
      assert.are.equal("str or num", fails(U, true))
      local C = Schema.Union({ Schema.String:check(Schema.isMinLength(2)), Schema.Number })
        :annotate({ message = "str or num" })
      assert.are.equal("Expected a value with a length of at least 2", fails(C, "a"))
      assert.are.equal("lit", fails(Schema.Literal("a"):annotate({ message = "lit" }), "b"))
      local One = Schema.Union({ Schema.String, Schema.String }, { mode = "oneOf" })
        :annotate({ message = "one!" })
      assert.are.equal("one!", fails(One, "a"))
    end)

    it("reads an Encoding's message from its issue", function()
      local Outer = Schema.String
        :annotate({ message = "outer" })
        :decodeTo(Schema.Number, SchemaTransformation.numberFromString)
      assert.are.equal("outer", fails(Outer, 1))
    end)

    it("doesn't read the checks' annotations for an InvalidType", function()
      local S = Schema.String:check(Schema.isMinLength(2)):annotate({ message = "m" })
      assert.are.equal("Expected string", fails(S, 1))
    end)
  end)
end)
