-- Schema: the model and the schemas (specifications/88-schema.md §88,
-- specifications/90-schemas.md §90). Expected values come from v4 4.1.5
-- under Node (%TEMP%/v4scripts/schema.mjs to schema4.mjs, output in the
-- matching .out files), adapted by the rules of §88.5: paths count from 1,
-- `nil` stands for `null` and `undefined`, and union texts have no
-- `readonly`.

local leffect = require("leffect")
local Schema = leffect.Schema
local H = require("spec.schema_helpers")

local ok, fails = H.ok, H.fails
local all = { errors = "all" }
local report = { reportInput = true }
local excess = { onExcessProperty = "error" }

describe("Schema (§88, §90)", function()
  describe("schema values (§88.3)", function()
    it("tells schemas apart", function()
      assert.is_true(Schema.isSchema(Schema.String))
      assert.is_true(Schema.isSchema(Schema.Struct({ a = Schema.String })))
      assert.is_false(Schema.isSchema({}))
      assert.is_false(Schema.isSchema(nil))
      assert.is_false(Schema.isSchema(Schema.String.ast))
    end)

    it("gives each schema its node", function()
      assert.are.equal("String", Schema.String.ast._tag)
      assert.are.equal("Objects", Schema.Struct({}).ast._tag)
      assert.are.equal("Arrays", Schema.Array(Schema.Number).ast._tag)
      assert.are.equal("Union", Schema.NullOr(Schema.Number).ast._tag)
      assert.are.equal("a", Schema.Literal("a").ast.literal)
    end)

    it("has methods that equal the functions", function()
      local s = Schema.String
      assert.are.equal(
        fails(Schema.annotate(s, { message = "m" }), 1),
        fails(s:annotate({ message = "m" }), 1)
      )
      local short = Schema.isMinLength(2)
      assert.are.equal(fails(Schema.check(s, short), "a"), fails(s:check(short), "a"))
      local keyed = Schema.Struct({ a = s:annotateKey({ messageMissingKey = "need a" }) })
      local keyed2 = Schema.Struct({ a = Schema.annotateKey(s, { messageMissingKey = "need a" }) })
      assert.are.equal(fails(keyed2, {}), fails(keyed, {}))
      local t = leffect.SchemaTransformation.numberFromString
      assert.are.equal(12, ok(s:decodeTo(Schema.Number, t), "12"))
      assert.are.equal(12, ok(Schema.decodeTo(s, Schema.Number, t), "12"))
      assert.are.equal(12, ok(Schema.Number:encodeTo(s, t), "12"))
      assert.are.equal(12, ok(Schema.encodeTo(Schema.Number, s, t), "12"))
    end)

    it("returns a new schema from each combinator and keeps the old one", function()
      local s = Schema.String
      local t = s:annotate({ message = "m" })
      assert.are_not.equal(s, t)
      assert.are.equal("m", fails(t, 1))
      assert.are.equal("Expected string", fails(s, 1))
      assert.are.equal("Expected string", fails(s:check(Schema.isMinLength(2)), 1))
      assert.are.equal("a", ok(s, "a"))
    end)

    it("keeps the fields of a schema through annotate, annotateKey and check", function()
      local fields = { a = Schema.String }
      local struct = Schema.Struct(fields)
      assert.are.equal(fields, struct.fields)
      assert.are.equal(fields, struct:annotate({ title = "T" }).fields)
      assert.are.equal(fields, struct:check(Schema.makeFilter(function() end)).fields)
      assert.are.equal(fields, struct:annotateKey({ title = "K" }).fields)
      local elements = { Schema.String }
      assert.are.equal(elements, Schema.Tuple(elements):annotate({}).elements)
      assert.are.equal(
        Schema.Number,
        Schema.Array(Schema.Number):check(Schema.isMinLength(1)).value
      )
      local record = Schema.Record(Schema.String, Schema.Number):annotate({})
      assert.are.equal(Schema.String, record.key)
      assert.are.equal(Schema.Number, record.value)
      local members = { Schema.String, Schema.Number }
      assert.are.equal(members, Schema.Union(members):annotate({}).members)
      assert.are.equal("a", Schema.Literal("a"):annotate({}).literal)
      local literals = Schema.Literals({ "a", "b" }):annotate({})
      assert.are.same({ "a", "b" }, literals.literals)
      assert.are.equal("b", literals.members[2].literal)
      local coded = Schema.String:decodeTo(Schema.Number)
      assert.are.equal(Schema.String, coded.from)
      assert.are.equal(Schema.Number, coded:annotate({}).to)
    end)

    it("raises at level 2 for bad arguments", function()
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Schema.Struct(1)
      end, "Schema.Struct: expected a table of fields, got number")
      assert.has_error(function()
        ---@diagnostic disable-next-line: assign-type-mismatch
        Schema.Struct({ a = 1 })
      end, 'Schema.Struct: field "a" must be a schema, got number')
      assert.has_error(function()
        Schema.Struct({ Schema.String })
      end, "Schema.Struct: field names must be strings, got number")
      assert.has_error(function()
        ---@diagnostic disable-next-line: assign-type-mismatch
        Schema.Tuple({ Schema.String, 1 })
      end, "Schema.Tuple: element 2 must be a schema, got number")
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Schema.Array("s")
      end, "Schema.Array: expected a schema, got string")
      assert.has_error(function()
        ---@diagnostic disable-next-line: assign-type-mismatch
        Schema.Union({ 1 })
      end, "Schema.Union: member 1 must be a schema, got number")
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Schema.Literal({})
      end, "Schema.Literal: expected a string, a number or a boolean, got table")
      assert.has_error(function()
        ---@diagnostic disable-next-line: param-type-mismatch
        Schema.decodeUnknownSync(1)
      end, "Schema.decodeUnknownSync: expected a schema, got number")
    end)
  end)

  describe("Lua values (§88.5)", function()
    local Numbers = Schema.Array(Schema.Number)
    local X = Schema.Struct({ x = Schema.optional(Schema.Number) })

    it("reads a list as a table whose keys are exactly 1 to n", function()
      assert.are.same({}, ok(Numbers, {}))
      assert.are.same({ 1, 2 }, ok(Numbers, { 1, 2 }))
      assert.are.equal("Expected array", fails(Numbers, { 1, nil, 3 }))
      assert.are.equal("Expected array", fails(Numbers, { [2] = 1 }))
      assert.are.equal("Expected array", fails(Numbers, { 1, x = 1 }))
      assert.are.equal("Expected array", fails(Numbers, { [1.5] = 1 }))
    end)

    it("reads any table but a non-empty list as a record", function()
      assert.are.same({}, ok(X, {}))
      assert.are.equal("Expected object", fails(X, { 1, 2 }))
      assert.are.same({}, ok(X, { 1, nil, 3 }))
      assert.are.same({}, ok(X, { [2] = 1 }))
      assert.are.same({ x = 1 }, ok(X, { 1, x = 1 }))
    end)

    it("never reads the length operator or __pairs from the input", function()
      local list = setmetatable({ 1, 2 }, {
        __len = function()
          return 5
        end,
        __pairs = function()
          error("no pairs")
        end,
      })
      assert.are.same({ 1, 2 }, ok(Numbers, list))
    end)

    it("visits fields and keys in sorted order", function()
      local ZA = Schema.Struct({ z = Schema.String, a = Schema.String })
      assert.are.equal('Missing key\n  at ["a"]', fails(ZA, {}))
      assert.are.equal('Missing key\n  at ["a"]\nMissing key\n  at ["z"]', fails(ZA, {}, all))
      local A = Schema.Struct({ a = Schema.String })
      local input = { a = "x", c = 1, b = 2, [5] = 3, [true] = 4 }
      assert.are.equal(
        'Expected no excess property\n  at ["b"]\n'
          .. 'Expected no excess property\n  at ["c"]\n'
          .. "Expected no excess property\n  at [5]\n"
          .. "Expected no excess property\n  at [true]",
        fails(A, input, { onExcessProperty = "error", errors = "all" })
      )
    end)

    it("has one nil", function()
      assert.are.equal(Schema.Null, Schema.Undefined)
      assert.are.equal(Schema.NullOr, Schema.UndefinedOr)
      assert.are.equal(Schema.NullOr, Schema.NullishOr)
      assert.are.equal("Expected nil", fails(Schema.Null, 1))
      assert.are.equal("Expected string, got nil", fails(Schema.String, nil, report))
    end)

    it("treats a nil field as missing, and a top-level nil as a value (§88.6)", function()
      assert.are.equal(
        'Missing key\n  at ["a"]',
        fails(Schema.Struct({ a = Schema.NullOr(Schema.String) }), {})
      )
      assert.are.same({}, ok(Schema.Struct({ a = Schema.optional(Schema.String) }), {}))
      assert.is_nil(ok(Schema.Null, nil))
      assert.are.equal("Expected string", fails(Schema.String, nil))
      assert.is_nil(ok(Schema.optional(Schema.String), nil))
      assert.are.equal("Expected string", fails(Schema.optionalKey(Schema.String), nil))
    end)

    it("treats integers and floats with the same value alike", function()
      assert.are.equal(1, ok(Schema.Literal(1), 1.0))
      assert.are.equal(2.0, ok(Schema.Int, 2.0))
    end)
  end)

  describe("primitives (§90.1)", function()
    it("accepts their values", function()
      assert.are.equal("a", ok(Schema.String, "a"))
      local nan = ok(Schema.Number, 0 / 0)
      assert.is_true(nan ~= nan)
      assert.are.equal(math.huge, ok(Schema.Number, math.huge))
      assert.is_false(ok(Schema.Boolean, false))
      local input = { a = 1 }
      assert.are.equal(input, ok(Schema.Unknown, input))
      assert.are.equal(1, ok(Schema.Any, 1))
      assert.is_nil(ok(Schema.Void, 1))
    end)

    it("rejects other values with InvalidType", function()
      assert.are.equal("Expected string", fails(Schema.String, 1))
      assert.are.equal("InvalidType(String)", H.tree(H.issue(Schema.String, 1)))
      assert.are.equal("Expected number", fails(Schema.Number, "x"))
      assert.are.equal("Expected boolean", fails(Schema.Boolean, 1))
      assert.are.equal("Expected never", fails(Schema.Never, 1))
    end)

    it("prints the input with reportInput", function()
      assert.are.equal("Expected string, got 1", fails(Schema.String, 1, report))
      assert.are.equal('Expected string, got {"a":1}', fails(Schema.String, { a = 1 }, report))
    end)
  end)

  describe("literals (§90.2)", function()
    it("accepts the equal value and rejects others", function()
      assert.are.equal("a", ok(Schema.Literal("a"), "a"))
      assert.are.equal('Expected "a"', fails(Schema.Literal("a"), "b"))
      assert.are.equal("Expected 1", fails(Schema.Literal(1), 2))
      local negativeZero = ok(Schema.Literal(0), -1 / math.huge)
      assert.are.equal(-math.huge, 1 / negativeZero)
      assert.are.equal("Expected true", fails(Schema.Literal(true), false))
      assert.are.equal("InvalidType(Literal)", H.tree(H.issue(Schema.Literal("a"), "b")))
    end)

    it("makes a union with Literals", function()
      assert.are.equal('Expected "a" | "b"', fails(Schema.Literals({ "a", "b" }), "c"))
      assert.are.equal('Expected "a" | 1', fails(Schema.Literals({ "a", 1 }), true))
      assert.are.equal(1, ok(Schema.Literals({ "a", 1 }), 1))
    end)

    it("raises for a number that isn't finite", function()
      assert.has_error(function()
        Schema.Literal(0 / 0)
      end, "Schema.Literal: a numeric literal must be finite, got NaN")
      assert.has_error(function()
        Schema.Literal(math.huge)
      end, "Schema.Literal: a numeric literal must be finite, got Infinity")
    end)
  end)

  describe("Struct (§90.3)", function()
    local P = Schema.Struct({ a = Schema.String, b = Schema.Number })

    it("decodes the fields into a new table", function()
      local input = setmetatable({ a = "x", b = 1, c = 2 }, { __name = "In" })
      local value = ok(P, input)
      assert.are.same({ a = "x", b = 1 }, value)
      assert.are_not.equal(input, value)
      assert.is_nil(getmetatable(value))
    end)

    it("reads fields with plain indexing", function()
      local input = setmetatable({ b = 1 }, { __index = { a = "x" } })
      assert.are.same({ a = "x", b = 1 }, ok(P, input))
    end)

    it("reports the first issue, or all of them", function()
      assert.are.equal('Expected string\n  at ["a"]', fails(P, { a = 1, b = "x" }))
      assert.are.equal(
        'Composite(Objects;Pointer(["a"],InvalidType(String)))',
        H.tree(H.issue(P, { a = 1, b = "x" }))
      )
      assert.are.equal(
        'Expected string\n  at ["a"]\nExpected number\n  at ["b"]',
        fails(P, { a = 1, b = "x" }, all)
      )
      assert.are.equal('Missing key\n  at ["a"]', fails(P, {}))
      assert.are.equal('Missing key\n  at ["a"]\nMissing key\n  at ["b"]', fails(P, {}, all))
      local C = Schema.Struct({ a = Schema.String, b = Schema.Number, c = Schema.Boolean })
      assert.are.equal(
        'Missing key\n  at ["a"]\nExpected number\n  at ["b"]\nMissing key\n  at ["c"]',
        fails(C, { b = "x" }, all)
      )
    end)

    it("rejects values that aren't records", function()
      assert.are.equal("Expected object", fails(P, 1))
      assert.are.equal("Expected object", fails(P, { 1 }))
      assert.are.equal("Expected object", fails(P, nil))
      assert.are.equal("InvalidType(Objects)", H.tree(H.issue(P, 1)))
    end)

    it("drops excess keys, or reports them before the fields", function()
      assert.are.same({ a = "x", b = 1 }, ok(P, { a = "x", b = 1, c = 2 }))
      assert.are.equal(
        'Expected no excess property\n  at ["c"]',
        fails(P, { a = "x", b = 1, c = 2 }, excess)
      )
      assert.are.equal(
        'Unexpected key with value 2\n  at ["c"]',
        fails(P, { a = "x", b = 1, c = 2 }, { onExcessProperty = "error", reportInput = true })
      )
      assert.are.equal(
        'Expected no excess property\n  at ["c"]\nExpected no excess property\n  at ["d"]\n'
          .. 'Expected string\n  at ["a"]',
        fails(P, { a = 1, b = 1, c = 2, d = 3 }, { onExcessProperty = "error", errors = "all" })
      )
      local A = Schema.Struct({ a = Schema.String })
      assert.are.equal(
        'Expected no excess property\n  at ["b"]',
        fails(A, { a = 1, b = 1 }, excess)
      )
    end)

    it("puts nested issues at their paths", function()
      local N = Schema.Struct({ a = Schema.Struct({ b = Schema.Array(Schema.Number) }) })
      assert.are.equal('Expected number\n  at ["a"]["b"][2]', fails(N, { a = { b = { 1, "x" } } }))
      assert.are.equal(
        'Expected number, got "x"\n  at ["a"][2]',
        fails(Schema.Struct({ a = Schema.Array(Schema.Number) }), { a = { 1, "x" } }, report)
      )
    end)

    it("accepts any value but nil as the empty struct", function()
      local Empty = Schema.Struct({})
      assert.are.equal(1, ok(Empty, 1))
      assert.are.same({}, ok(Empty, {}))
      local f = function() end
      assert.are.equal(f, ok(Empty, f))
      assert.are.equal("Expected object | array", fails(Empty, nil))
    end)
  end)

  describe("Tuple and Array (§90.4)", function()
    local T = Schema.Tuple({ Schema.String, Schema.Number })

    it("decodes a tuple by position", function()
      assert.are.same({ "a", 1 }, ok(T, { "a", 1 }))
      assert.are.equal("Missing key\n  at [2]", fails(T, { "a" }))
      assert.are.equal("Expected no excess property\n  at [3]", fails(T, { "a", 1, true }))
      assert.are.equal(
        "Unexpected key with value true\n  at [3]",
        fails(T, { "a", 1, true }, report)
      )
      assert.are.equal(
        "Expected no excess property\n  at [3]\nExpected no excess property\n  at [4]",
        fails(T, { "a", 1, true, 4 }, all)
      )
      assert.are.equal("Expected array", fails(T, { a = "a" }))
      assert.are.equal(
        "Composite(Arrays;Pointer([2],MissingKey(nil)))",
        H.tree(H.issue(T, { "a" }))
      )
    end)

    it("leaves out missing optional elements", function()
      assert.are.same(
        { "a" },
        ok(Schema.Tuple({ Schema.String, Schema.optionalKey(Schema.Number) }), { "a" })
      )
      local Three = Schema.Tuple({
        Schema.String,
        Schema.optionalKey(Schema.Number),
        Schema.optionalKey(Schema.Boolean),
      })
      assert.are.same({ "a", 1 }, ok(Three, { "a", 1 }))
    end)

    it("raises for a required element after an optional one", function()
      assert.has_error(function()
        Schema.Tuple({ Schema.optionalKey(Schema.String), Schema.Number })
      end, "Schema.Tuple: a required element cannot follow an optional element")
    end)

    it("decodes every item of an array", function()
      local Numbers = Schema.Array(Schema.Number)
      assert.are.same({ 1, 2 }, ok(Numbers, { 1, 2 }))
      assert.are.equal("Expected number\n  at [2]", fails(Numbers, { 1, "x", "y" }))
      assert.are.equal(
        "Expected number\n  at [2]\nExpected number\n  at [3]",
        fails(Numbers, { 1, "x", "y" }, all)
      )
      assert.are.equal("Expected array", fails(Numbers, { a = 1 }))
    end)
  end)

  describe("Record (§90.5)", function()
    local R = Schema.Record(Schema.String, Schema.Number)

    it("decodes the keys and values it selects", function()
      assert.are.same({ a = 1, b = 2 }, ok(R, { a = 1, b = 2 }))
      assert.are.equal('Expected number\n  at ["b"]', fails(R, { a = 1, b = "x" }))
      assert.are.equal(
        'Expected number\n  at ["a"]\nExpected number\n  at ["b"]',
        fails(R, { a = "x", b = "y" }, all)
      )
      assert.are.equal("Expected object", fails(R, { 1 }))
    end)

    it("drops or reports the keys it doesn't select", function()
      local Long = Schema.Record(Schema.String:check(Schema.isMinLength(2)), Schema.Number)
      assert.are.same({}, ok(Long, { a = 1 }))
      assert.are.equal('Expected no excess property\n  at ["a"]', fails(Long, { a = 1 }, excess))
      local Numbered = Schema.Record(Schema.Number, Schema.String)
      assert.are.same({ [1] = "a" }, ok(Numbered, { [1] = "a", x = "b" }))
      assert.are.equal(
        'Expected no excess property\n  at ["x"]',
        fails(Numbered, { [1] = "a", x = "b" }, excess)
      )
      assert.are.equal("Expected object", fails(Numbered, { "a" }))
    end)

    it("makes literal keys required fields", function()
      local AB = Schema.Record(Schema.Literals({ "a", "b" }), Schema.Number)
      assert.are.equal('Missing key\n  at ["b"]', fails(AB, { a = 1 }))
      local BA = Schema.Record(Schema.Literals({ "b", "a" }), Schema.Number)
      assert.are.equal('Missing key\n  at ["a"]', fails(BA, {}))
      assert.are.same(
        {},
        ok(Schema.Record(Schema.Literal("a"), Schema.optionalKey(Schema.Number)), {})
      )
      local Mixed = Schema.Record(
        Schema.Union({ Schema.Literal("a"), Schema.String:check(Schema.isMinLength(3)) }),
        Schema.Number
      )
      assert.are.same({ a = 1, bcd = 2 }, ok(Mixed, { a = 1, bcd = 2, e = 3 }))
      assert.are.equal(
        'Expected no excess property\n  at ["e"]',
        fails(Mixed, { a = 1, bcd = 2, e = 3 }, excess)
      )
    end)

    it("decodes keys with the key schema", function()
      assert.are.same({ a = 1 }, ok(Schema.Record(Schema.Trim, Schema.Number), { [" a "] = 1 }))
    end)

    it("raises for an invalid key schema and an optional value", function()
      assert.has_error(function()
        Schema.Record(Schema.Boolean, Schema.Number)
      end, "Schema.Record: invalid index signature parameter Boolean")
      assert.has_error(function()
        Schema.Record(Schema.String, Schema.optionalKey(Schema.Number))
      end, "Schema.Record: an index signature's value can't be optional")
    end)
  end)

  describe("Union (§90.6)", function()
    local SN = Schema.Union({ Schema.String, Schema.Number })
    local A = Schema.Struct({ _tag = Schema.Literal("A"), a = Schema.String })
    local B = Schema.Struct({ _tag = Schema.Literal("B"), b = Schema.Number })
    local AB = Schema.Union({ A, B })
    local tags = 'Expected { "_tag": "A", ... } | { "_tag": "B", ... }'

    it("accepts a value one member accepts", function()
      assert.are.equal(1, ok(SN, 1))
      assert.are.equal("Expected string | number", fails(SN, true))
      assert.are.equal("Expected string | number, got true", fails(SN, true, report))
      assert.are.equal("AnyOf(Union;)", H.tree(H.issue(SN, true)))
      assert.are.equal(
        'Expected string | number\n  at ["a"]',
        fails(Schema.Struct({ a = SN }), { a = true })
      )
    end)

    it("reports a single candidate's issue", function()
      local U = Schema.Union({ Schema.String:check(Schema.isMinLength(2)), Schema.Number })
      assert.are.equal("Expected a value with a length of at least 2", fails(U, "a"))
      assert.are.equal(
        "AnyOf(Union;Composite(String;Filter(InvalidValue(nil))))",
        H.tree(H.issue(U, "a"))
      )
    end)

    it("tries every candidate in member order, the first success winning", function()
      local U =
        Schema.Union({ Schema.Struct({ a = Schema.String }), Schema.Struct({ b = Schema.Number }) })
      assert.are.equal('Expected string\n  at ["a"]\nMissing key\n  at ["b"]', fails(U, { a = 1 }))
      local nan = ok(Schema.Union({ Schema.NumberFromString, Schema.String }), "x")
      assert.is_true(nan ~= nan)
      assert.is_nil(ok(Schema.Union({ Schema.Number, Schema.Void }), "s"))
      assert.are.equal("s", ok(Schema.Union({ Schema.Number, Schema.Unknown }), "s"))
    end)

    it("picks tagged members by their tags", function()
      assert.are.equal(tags, fails(AB, { _tag = "C" }))
      assert.are.equal(tags, fails(AB, {}))
      assert.are.equal(tags, fails(AB, 1))
      assert.are.equal('Expected string\n  at ["a"]', fails(AB, { _tag = "A", a = 1 }))
      assert.are.equal(
        tags .. " | number",
        fails(Schema.Union({ A, B, Schema.Number }), { _tag = "C" })
      )
      assert.are.equal(tags .. " | number", fails(Schema.Union({ A, B, Schema.Number }), "s"))
    end)

    it("picks members by tags at different keys", function()
      local K1 = Schema.Struct({ kind = Schema.Literal("a"), x = Schema.String })
      local K2 = Schema.Struct({ type = Schema.Literal("b"), y = Schema.Number })
      local K = Schema.Union({ K1, K2 })
      assert.are.equal('Expected string\n  at ["x"]', fails(K, { kind = "a", x = 1 }))
      assert.are.equal('Expected number\n  at ["y"]', fails(K, { type = "b", y = "s" }))
      assert.are.same({ type = "b", y = 1 }, ok(K, { kind = "z", type = "b", y = 1 }))
      assert.are.equal('Expected { "kind": "a", ... } | { "type": "b", ... }', fails(K, { q = 1 }))
    end)

    it("picks tuples by their literal elements", function()
      local T1 = Schema.Tuple({ Schema.Literal("a"), Schema.String })
      local T2 = Schema.Tuple({ Schema.Literal("b"), Schema.Number })
      assert.are.equal("Expected number\n  at [2]", fails(Schema.Union({ T1, T2 }), { "b", "x" }))
      assert.are.equal(
        'Expected [ "a", ... ] | [ "b", ... ]',
        fails(Schema.Union({ T1, T2 }), { "c", "x" })
      )
      local Opt = Schema.Union({
        Schema.Tuple({ Schema.Literal("a"), Schema.optionalKey(Schema.Literal("b")) }),
        Schema.Number,
      })
      assert.are.equal('Expected [ "a", "b"?, ... ] | number', fails(Opt, "z"))
    end)

    it("keeps literal members only when they equal the input", function()
      local XS = Schema.Union({ Schema.Literal("x"), Schema.Struct({ a = Schema.String }) })
      assert.are.equal('Expected "x" | object', fails(XS, "y"))
      assert.are.equal(
        'Expected "a" | 1',
        fails(Schema.Union({ Schema.Literal("a"), Schema.Literal(1) }), "b")
      )
      local XA = Schema.Union({ Schema.Literal("x"), A })
      assert.are.equal('Expected "x"', fails(XA, "y"))
      assert.are.equal("x", ok(XA, "x"))
    end)

    it("picks by the kind of table", function()
      local U = Schema.Union({
        Schema.Struct({ a = Schema.optionalKey(Schema.String) }),
        Schema.Array(Schema.Number),
      })
      assert.are.same({ 1, 2 }, ok(U, { 1, 2 }))
      assert.are.same({}, ok(U, {}))
      assert.are.equal(
        "Expected array | number",
        fails(Schema.Union({ Schema.Tuple({ Schema.String }), Schema.Number }), true)
      )
      assert.are.equal(
        "Expected object | number",
        fails(Schema.Union({ Schema.Record(Schema.String, Schema.Number), Schema.Number }), true)
      )
    end)

    it("gives each member's encoded text once", function()
      assert.are.equal("Expected never", fails(Schema.Union({}), 1))
      assert.are.equal(
        "Expected string | boolean",
        fails(Schema.Union({ Schema.NumberFromString, Schema.Boolean }), 1)
      )
      assert.are.equal(
        "Expected string | number | boolean",
        fails(Schema.Union({ Schema.Union({ Schema.String, Schema.Number }), Schema.Boolean }), nil)
      )
      assert.are.equal(
        "Expected Name | number",
        fails(
          Schema.Union({ Schema.String:annotate({ identifier = "Name" }), Schema.Number }),
          true
        )
      )
      assert.are.equal("Expected str-or-num", fails(SN:annotate({ expected = "str-or-num" }), true))
      local Opt = Schema.Union({
        Schema.Struct({ k = Schema.optionalKey(Schema.Literal("a")), x = Schema.String }),
        Schema.Number,
      })
      assert.are.equal('Expected { "k"?: "a", ... } | number', fails(Opt, "q"))
      assert.are.equal(
        "Expected object | number",
        fails(Schema.Union({ Schema.Struct({ a = Schema.String }), Schema.Number }), "x")
      )
    end)

    it("fails in oneOf mode when two members match", function()
      local One = Schema.Union(
        { Schema.String, Schema.String:check(Schema.isMinLength(1)) },
        { mode = "oneOf" }
      )
      assert.are.equal("Expected exactly one member to match", fails(One, "ab"))
      assert.are.equal(
        'Expected exactly one member to match the input "ab"',
        fails(One, "ab", report)
      )
      assert.are.equal("OneOf", H.tree(H.issue(One, "ab")))
      assert.are.equal(
        "a",
        ok(Schema.Union({ Schema.String, Schema.Number }, { mode = "oneOf" }), "a")
      )
    end)

    it("reports every failed member", function()
      local U = Schema.Union({
        Schema.String:check(Schema.isMinLength(2)),
        Schema.String:check(Schema.isMaxLength(0)),
      })
      assert.are.equal(
        'Expected a value with a length of at least 2, got "a"\nExpected a value with a length of at most 0, got "a"',
        fails(U, "a", report)
      )
    end)

    it("stops at a member's defect", function()
      local U = Schema.Union({
        Schema.String:check(Schema.makeFilter(function()
          error("boom")
        end)),
        Schema.String,
      })
      local exit = Schema.decodeUnknownExit(U)("a")
      assert.are.equal("Die", exit.cause.reasons[1]._tag)
      assert.matches("boom", exit.cause.reasons[1].defect)
    end)

    it("takes a suspend, a declaration and Void as candidates for every kind", function()
      assert.are.equal(
        "Expected string",
        fails(
          Schema.Union({
            Schema.suspend(function()
              return Schema.String
            end),
            Schema.Number,
          }),
          true
        )
      )
      local Fn = Schema.declare(function(u)
        return type(u) == "function"
      end, { expected = "fn" })
      assert.are.equal("Expected fn", fails(Schema.Union({ Schema.Number, Fn }), "s"))
    end)
  end)

  describe("NullOr, optional and optionalKey (§90.7)", function()
    it("adds nil to a schema", function()
      assert.are.equal("Expected string | nil", fails(Schema.NullOr(Schema.String), 1))
      assert.are.equal("Expected string | nil", fails(Schema.NullishOr(Schema.String), 1))
      assert.are.equal(
        'Expected number | nil, got "x"\n  at ["a"]',
        fails(Schema.Struct({ a = Schema.NullOr(Schema.Number) }), { a = "x" }, report)
      )
    end)

    it("lets a field be missing", function()
      assert.are.same({}, ok(Schema.Struct({ a = Schema.optionalKey(Schema.String) }), {}))
      assert.are.equal(
        'Expected string | nil\n  at ["a"]',
        fails(Schema.Struct({ a = Schema.optional(Schema.String) }), { a = 1 })
      )
      assert.are.equal(
        'Expected string\n  at ["a"]',
        fails(Schema.Struct({ a = Schema.optionalKey(Schema.String) }), { a = 1 })
      )
    end)
  end)

  describe("suspend (§90.8)", function()
    local Tree
    Tree = Schema.Struct({
      v = Schema.Number,
      kids = Schema.Array(Schema.suspend(function()
        return Tree
      end)),
    })

    it("makes recursive schemas", function()
      assert.are.same(
        { v = 1, kids = { { v = 2, kids = {} } } },
        ok(Tree, { v = 1, kids = { { v = 2, kids = {} } } })
      )
      assert.are.equal(
        'Expected number\n  at ["kids"][1]["kids"][1]["v"]',
        fails(Tree, { v = 1, kids = { { v = 2, kids = { { v = "x", kids = {} } } } } })
      )
    end)

    it("calls its function once, on first use", function()
      local calls = 0
      local S = Schema.suspend(function()
        calls = calls + 1
        return Schema.String
      end)
      assert.are.equal(0, calls)
      ok(S, "a")
      ok(S, "b")
      assert.are.equal(1, calls)
    end)

    it("raises when given checks", function()
      assert.has_error(function()
        Schema.suspend(function()
          return Schema.String
        end):check(Schema.isMinLength(1))
      end, "Schema.check: cannot add checks to Suspend")
    end)
  end)

  describe("declare (§90.9)", function()
    it("accepts the values its function recognizes", function()
      local Fn = Schema.declare(function(u)
        return type(u) == "function"
      end, { expected = "a function" })
      local f = function() end
      assert.are.equal(f, ok(Fn, f))
      assert.are.equal("Expected a function", fails(Fn, 1))
      assert.are.equal("InvalidType(Declaration)", H.tree(H.issue(Fn, 1)))
      local Bare = Schema.declare(function()
        return false
      end)
      assert.are.equal("Expected <Declaration>", fails(Bare, 1))
    end)
  end)

  describe("annotations (§90.10)", function()
    it("merges annotations into the node", function()
      local s = Schema.String:annotate({ title = "T" }):annotate({ description = "D" })
      assert.are.equal("T", s.ast.annotations.title)
      assert.are.equal("D", s.ast.annotations.description)
      assert.are.equal("Expected string", fails(s, 1))
    end)

    it("annotates the last check of a checked node", function()
      local s = Schema.String:check(Schema.isMinLength(2)):annotate({ message = "m" })
      assert.are.equal("Expected string", fails(s, 1))
      assert.are.equal("m", fails(s, "a"))
      local named = Schema.String:check(Schema.isMinLength(2)):annotate({ identifier = "X" })
      assert.are.equal("Expected X", fails(named, 1))
      local before = Schema.String:annotate({ identifier = "X" }):check(Schema.isMinLength(2))
      assert.are.equal("Expected string", fails(before, 1))
    end)

    it("annotates the key with annotateKey", function()
      local K = Schema.Struct({ a = Schema.String:annotateKey({ messageMissingKey = "need a" }) })
      assert.are.equal('need a\n  at ["a"]', fails(K, {}))
    end)

    it("reads identifier and message, and not expected, on a primitive", function()
      assert.are.equal("Expected MyStr", fails(Schema.String:annotate({ identifier = "MyStr" }), 1))
      assert.are.equal(
        "Expected Person",
        fails(Schema.Struct({ a = Schema.String }):annotate({ identifier = "Person" }), 1)
      )
      assert.are.equal("Expected string", fails(Schema.String:annotate({ expected = "text" }), 1))
      assert.are.equal("custom", fails(Schema.String:annotate({ message = "custom" }), 1))
    end)
  end)
end)
