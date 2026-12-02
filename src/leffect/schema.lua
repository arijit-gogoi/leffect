--- Schema: describe a value, check that a value has that shape (decoding),
--- turn it into another form and back (transformations), and say what is
--- wrong when it can't (specifications/88-schema.md to 94-more-schemas.md).
---
--- ```lua
--- local Schema = require("leffect").Schema
--- local Person = Schema.Struct({ name = Schema.String, age = Schema.Int })
--- local person = Schema.decodeUnknownSync(Person)({ name = "Ada", age = 36 })
--- ```
---
--- A schema is a table with a field `ast`, its node, and methods. Functions
--- take the schema first; the combinators are also methods.

local Effect = require("leffect.effect")
local Format = require("leffect.format")
local Option = require("leffect.option")
local Result = require("leffect.result")
local SchemaAST = require("leffect.schemaast")
local SchemaGetter = require("leffect.schemagetter")
local SchemaIssue = require("leffect.schemaissue")
local SchemaParser = require("leffect.schemaparser")
local SchemaTransformation = require("leffect.schematransformation")
local core = require("leffect.core")

local error, getmetatable, ipairs, next, pcall, rawget, select, setmetatable, tonumber, tostring, type =
  error, getmetatable, ipairs, next, pcall, rawget, select, setmetatable, tonumber, tostring, type
local byte, find, format, lower, rep, sub, upper =
  string.byte, string.find, string.format, string.lower, string.rep, string.sub, string.upper
local abs, floor, fmod, huge, max, min =
  math.abs, math.floor, math.fmod, math.huge, math.max, math.min

local isExit, exitSucceed, exitFailCause = core.isExit, core.exitSucceed, core.exitFailCause
local mapCause = SchemaParser.mapCause
local formatNumber = Format.number

---@class leffect.Schema
---@field ast leffect.SchemaAST
---@field fields table?
---@field elements leffect.Schema[]?
---@field value leffect.Schema?
---@field key leffect.Schema?
---@field members leffect.Schema[]?
---@field literal any
---@field literals any[]?
---@field from leffect.Schema?
---@field to leffect.Schema?
local Methods = {}

---@class leffect.SchemaError
---@field _tag "SchemaError"
---@field issue leffect.SchemaIssue
---@field message string

local Schema = {}

local SchemaMT = { __index = Methods, __name = "leffect.Schema" }

--- A schema of `ast`, with `fields` copied onto it.
---@param ast leffect.SchemaAST
---@param fields table?
---@return leffect.Schema
local function make(ast, fields)
  local schema = { ast = ast }
  if fields ~= nil then
    for key, value in next, fields do
      schema[key] = value
    end
  end
  return setmetatable(schema, SchemaMT)
end

--- A schema with the fields of `schema` and the node `ast` (v4's `rebuild`).
---@param schema leffect.Schema
---@param ast leffect.SchemaAST
---@return leffect.Schema
local function rebuild(schema, ast)
  local out = {}
  for key, value in next, schema do
    out[key] = value
  end
  out.ast = ast
  return setmetatable(out, SchemaMT)
end

---@param value any
---@return boolean
local function isSchema(value)
  return getmetatable(value) == SchemaMT
end

--- True for a schema.
Schema.isSchema = isSchema

---@param value any
---@param name string
local function checkSchema(value, name)
  if not isSchema(value) then
    error("Schema." .. name .. ": expected a schema, got " .. type(value), 3)
  end
end

---@param value any
---@param name string
local function checkAnnotations(value, name)
  if value ~= nil and type(value) ~= "table" then
    error("Schema." .. name .. ": the annotations must be a table, got " .. type(value), 3)
  end
end

---@param value any
---@param name string
local function checkFunction(value, name)
  if type(value) ~= "function" then
    error("Schema." .. name .. ": expected a function, got " .. type(value), 3)
  end
end

--- `list` as a list of schemas, or raises at level 3.
---@param list any
---@param name string
---@param what string
---@return leffect.SchemaAST[]
local function schemaList(list, name, what)
  local n = type(list) == "table" and SchemaAST.listLength(list) or nil
  if n == nil then
    error("Schema." .. name .. ": expected a list of schemas, got " .. type(list), 3)
  end
  local asts = {}
  for i = 1, n do
    local schema = list[i]
    if not isSchema(schema) then
      error(
        "Schema." .. name .. ": " .. what .. " " .. i .. " must be a schema, got " .. type(schema),
        3
      )
    end
    asts[i] = schema.ast
  end
  return asts
end

-- SchemaError (§89.6) ---------------------------------------------------------------

local SchemaErrorMT = {
  __name = "leffect.SchemaError",
  __index = function(err, key)
    if key == "message" then
      return SchemaIssue.defaultFormatter(rawget(err, "issue"))
    end
    return nil
  end,
  __tostring = function(err)
    return "SchemaError(" .. err.message .. ")"
  end,
}

--- The error of a failed decode or encode: `{ _tag = "SchemaError", issue }`.
--- Its `message` is the issue's default text, computed when read.
---@param issue leffect.SchemaIssue
---@return leffect.SchemaError
function Schema.SchemaError(issue)
  if not SchemaIssue.isIssue(issue) then
    error("Schema.SchemaError: expected an issue, got " .. type(issue), 2)
  end
  return setmetatable({ _tag = "SchemaError", issue = issue }, SchemaErrorMT)
end
local SchemaError = Schema.SchemaError

--- True for a SchemaError.
---@param value any
---@return boolean
function Schema.isSchemaError(value)
  return getmetatable(value) == SchemaErrorMT
end
local isSchemaError = Schema.isSchemaError

-- Primitives (§90.1) ----------------------------------------------------------------

Schema.String = make(SchemaAST.string)
Schema.Number = make(SchemaAST.number)
Schema.Boolean = make(SchemaAST.boolean)
--- nil. `Undefined` is the same schema (§88.5).
Schema.Null = make(SchemaAST.null)
Schema.Undefined = Schema.Null
Schema.Void = make(SchemaAST.void)
Schema.Never = make(SchemaAST.never)
Schema.Unknown = make(SchemaAST.unknown)
Schema.Any = make(SchemaAST.any)

-- Literals (§90.2) ------------------------------------------------------------------

---@param value any
---@param name string
local function checkLiteral(value, name)
  local kind = type(value)
  if kind ~= "string" and kind ~= "number" and kind ~= "boolean" then
    error("Schema." .. name .. ": expected a string, a number or a boolean, got " .. kind, 3)
  end
  if kind == "number" and (value ~= value or value == huge or value == -huge) then
    error("Schema." .. name .. ": a numeric literal must be finite, got " .. formatNumber(value), 3)
  end
end

--- The values equal to `value`, a string, a number or a boolean.
---@param value string|number|boolean
---@return leffect.Schema
function Schema.Literal(value)
  checkLiteral(value, "Literal")
  return make(SchemaAST.Literal(value), { literal = value })
end

--- A union of one `Literal` per value.
---@param values (string|number|boolean)[]
---@return leffect.Schema
function Schema.Literals(values)
  local n = type(values) == "table" and SchemaAST.listLength(values) or nil
  if n == nil then
    error("Schema.Literals: expected a list of literals, got " .. type(values), 2)
  end
  local members, asts = {}, {}
  for i = 1, n do
    checkLiteral(values[i], "Literals")
    members[i] = make(SchemaAST.Literal(values[i]), { literal = values[i] })
    asts[i] = members[i].ast
  end
  return make(SchemaAST.Union(asts), { literals = values, members = members })
end

-- Struct, Tuple, Array and Record (§90.3 to §90.5) -----------------------------------

--- A table with named fields: `fields` maps string names to schemas.
---@param fields table<string, leffect.Schema>
---@return leffect.Schema
function Schema.Struct(fields)
  if type(fields) ~= "table" then
    error("Schema.Struct: expected a table of fields, got " .. type(fields), 2)
  end
  local props = {}
  for _, name in ipairs(SchemaAST.sortedKeys(fields)) do
    if type(name) ~= "string" then
      error("Schema.Struct: field names must be strings, got " .. type(name), 2)
    end
    local schema = fields[name]
    if not isSchema(schema) then
      error('Schema.Struct: field "' .. name .. '" must be a schema, got ' .. type(schema), 2)
    end
    props[#props + 1] = { name = name, type = schema.ast }
  end
  return make(SchemaAST.Objects(props, {}), { fields = fields })
end

---@param elements leffect.SchemaAST[]
---@param rest leffect.SchemaAST[]
---@param name string
local function checkOptionalElements(elements, rest, name)
  local hasOptional = false
  for _, element in ipairs(elements) do
    if SchemaAST.isOptional(element) then
      hasOptional = true
    elseif hasOptional then
      error("Schema." .. name .. ": a required element cannot follow an optional element", 3)
    end
  end
  if hasOptional and rest[2] ~= nil then
    error("Schema." .. name .. ": a required element cannot follow an optional element", 3)
  end
  for i = 2, #rest do
    if SchemaAST.isOptional(rest[i]) then
      error("Schema." .. name .. ": an optional element cannot follow a rest element", 3)
    end
  end
end

--- A list with one schema per position.
---@param elements leffect.Schema[]
---@return leffect.Schema
function Schema.Tuple(elements)
  local asts = schemaList(elements, "Tuple", "element")
  checkOptionalElements(asts, {}, "Tuple")
  return make(SchemaAST.Arrays(asts, {}), { elements = elements })
end

--- A list whose items all have the schema `value`.
---@param value leffect.Schema
---@return leffect.Schema
function Schema.Array(value)
  checkSchema(value, "Array")
  return make(SchemaAST.Arrays({}, { value.ast }), { value = value })
end

--- A table whose keys have the schema `key` and values the schema `value`.
---@param key leffect.Schema
---@param value leffect.Schema
---@return leffect.Schema
function Schema.Record(key, value)
  checkSchema(key, "Record")
  checkSchema(value, "Record")
  local literals, parameters = SchemaAST.parseParameter(key.ast)
  local props, indexes = {}, {}
  for i, literal in ipairs(literals) do
    props[i] = { name = literal, type = value.ast }
  end
  local valueAST = value.ast
  for i, parameter in ipairs(parameters) do
    if not SchemaAST.isIndexSignatureParameter(parameter) then
      error("Schema.Record: invalid index signature parameter " .. parameter._tag, 2)
    end
    if
      SchemaAST.isOptional(valueAST)
      or (valueAST.encoding ~= nil and SchemaAST.isOptional(SchemaAST.toEncoded(valueAST)))
    then
      error("Schema.Record: an index signature's value can't be optional", 2)
    end
    indexes[i] = { parameter = parameter, type = valueAST }
  end
  return make(SchemaAST.Objects(props, indexes), { key = key, value = value })
end

-- Union, NullOr, optional, suspend and declare (§90.6 to §90.9) ---------------------

--- A value one of `members` accepts. `options.mode` is `"anyOf"` or
--- `"oneOf"`.
---@param members leffect.Schema[]
---@param options { mode: string? }?
---@return leffect.Schema
function Schema.Union(members, options)
  local asts = schemaList(members, "Union", "member")
  if options ~= nil and type(options) ~= "table" then
    error("Schema.Union: the options must be a table, got " .. type(options), 2)
  end
  local mode = options ~= nil and options.mode == "oneOf" and "oneOf" or "anyOf"
  return make(SchemaAST.Union(asts, mode), { members = members })
end

--- `Union({ schema, Null })`. `UndefinedOr` and `NullishOr` are the same
--- function (§88.5).
---@param schema leffect.Schema
---@return leffect.Schema
function Schema.NullOr(schema)
  checkSchema(schema, "NullOr")
  return make(
    SchemaAST.Union({ schema.ast, SchemaAST.null }),
    { members = { schema, Schema.Null } }
  )
end
Schema.UndefinedOr = Schema.NullOr
Schema.NullishOr = Schema.NullOr

--- `schema` marked optional: as a field or an element, it may be missing.
---@param schema leffect.Schema
---@return leffect.Schema
function Schema.optionalKey(schema)
  checkSchema(schema, "optionalKey")
  return make(SchemaAST.optionalKey(schema.ast), { schema = schema })
end

--- `optionalKey(NullOr(schema))`.
---@param schema leffect.Schema
---@return leffect.Schema
function Schema.optional(schema)
  checkSchema(schema, "optional")
  return make(SchemaAST.optional(schema.ast), { schema = Schema.NullOr(schema) })
end

--- The schema `f()` returns, called on first use: for recursive schemas.
---@param f fun(): leffect.Schema
---@return leffect.Schema
function Schema.suspend(f)
  checkFunction(f, "suspend")
  return make(SchemaAST.Suspend(function()
    local schema = f()
    if not isSchema(schema) then
      error("Schema.suspend: the function must return a schema, got " .. type(schema), 0)
    end
    return schema.ast
  end))
end

--- A declaration with type parameters (§94.5). `run(parameters)` returns a
--- function `(input, ast, options)` that gives an effect of the decoded
--- value, failing with an issue.
---@param typeParameters leffect.Schema[]
---@param run fun(parameters: leffect.Schema[]): fun(input: any, ast: leffect.SchemaAST, options: table): leffect.Effect
---@param annotations table?
---@return leffect.Schema
function Schema.declareConstructor(typeParameters, run, annotations)
  local asts = schemaList(typeParameters, "declareConstructor", "type parameter")
  checkFunction(run, "declareConstructor")
  checkAnnotations(annotations, "declareConstructor")
  return make(SchemaAST.Declaration(asts, function(parameters)
    local schemas = {}
    for i, ast in ipairs(parameters) do
      schemas[i] = make(ast)
    end
    return run(schemas)
  end, annotations))
end

--- The values `is` recognizes, unchanged. `annotations.expected` names them.
---@param is fun(value: any): boolean
---@param annotations table?
---@return leffect.Schema
function Schema.declare(is, annotations)
  checkFunction(is, "declare")
  checkAnnotations(annotations, "declare")
  return make(SchemaAST.Declaration({}, function()
    return function(input, ast, options)
      if is(input) then
        return exitSucceed(input)
      end
      return Effect.fail(SchemaIssue.InvalidType(ast, input, options))
    end
  end, annotations))
end

-- Combinators (§88.3, §89.3, §90.10, §92.3) --------------------------------------

--- `schema` with `annotations` merged (§90.10).
---@param schema leffect.Schema
---@param annotations table
---@return leffect.Schema
function Schema.annotate(schema, annotations)
  checkSchema(schema, "annotate")
  if type(annotations) ~= "table" then
    error("Schema.annotate: the annotations must be a table, got " .. type(annotations), 2)
  end
  return rebuild(schema, SchemaAST.annotate(schema.ast, annotations))
end

--- `schema` with `annotations` merged into its key context.
---@param schema leffect.Schema
---@param annotations table
---@return leffect.Schema
function Schema.annotateKey(schema, annotations)
  checkSchema(schema, "annotateKey")
  if type(annotations) ~= "table" then
    error("Schema.annotateKey: the annotations must be a table, got " .. type(annotations), 2)
  end
  return rebuild(schema, SchemaAST.annotateKey(schema.ast, annotations))
end

--- `schema` with the checks added after its own (§91.3).
---@param schema leffect.Schema
---@param ... table checks
---@return leffect.Schema
function Schema.check(schema, ...)
  checkSchema(schema, "check")
  local n = select("#", ...)
  if n == 0 then
    error("Schema.check: expected at least one check", 2)
  end
  local checks = { ... }
  for i = 1, n do
    if not SchemaAST.isCheck(checks[i]) then
      error("Schema.check: argument " .. i .. " must be a check, got " .. type(checks[i]), 2)
    end
  end
  if schema.ast._tag == "Suspend" then
    error("Schema.check: cannot add checks to Suspend", 2)
  end
  return rebuild(schema, SchemaAST.appendChecks(schema.ast, checks))
end

---@param transformation any
---@param name string
---@return leffect.SchemaTransformation
local function toTransformation(transformation, name)
  if transformation == nil then
    return SchemaTransformation.passthrough()
  elseif SchemaTransformation.isTransformation(transformation) then
    return transformation
  elseif
    type(transformation) == "table"
    and SchemaGetter.isGetter(transformation.decode)
    and SchemaGetter.isGetter(transformation.encode)
  then
    return SchemaTransformation.makeTransformation(transformation)
  end
  error(
    "Schema."
      .. name
      .. ": expected a transformation, a table of getters or nil, got "
      .. type(transformation),
    3
  )
end

--- The schema whose encoded side is `from` and type side `to` (§92.3).
---@param from leffect.Schema
---@param to leffect.Schema
---@param transformation any a Transformation, `{ decode, encode }` getters, or nil
---@return leffect.Schema
function Schema.decodeTo(from, to, transformation)
  checkSchema(from, "decodeTo")
  checkSchema(to, "decodeTo")
  local t = toTransformation(transformation, "decodeTo")
  return make(SchemaAST.decodeTo(from.ast, to.ast, t), { from = from, to = to })
end

--- The schema whose type side is `schema` and encoded side `to`:
--- `decodeTo(to, schema, transformation)`.
---@param schema leffect.Schema
---@param to leffect.Schema
---@param transformation any
---@return leffect.Schema
function Schema.encodeTo(schema, to, transformation)
  checkSchema(schema, "encodeTo")
  checkSchema(to, "encodeTo")
  local t = toTransformation(transformation, "encodeTo")
  return make(SchemaAST.decodeTo(to.ast, schema.ast, t), { from = to, to = schema })
end

--- `schema` with its sides swapped: decoding it encodes (§89.3).
---@param schema leffect.Schema
---@return leffect.Schema
function Schema.flip(schema)
  checkSchema(schema, "flip")
  return make(SchemaAST.flip(schema.ast))
end

--- The type side of `schema`: its links removed.
---@param schema leffect.Schema
---@return leffect.Schema
function Schema.toType(schema)
  checkSchema(schema, "toType")
  return make(SchemaAST.toType(schema.ast))
end

--- The encoded side of `schema`: `toType(flip(schema))`.
---@param schema leffect.Schema
---@return leffect.Schema
function Schema.toEncoded(schema)
  checkSchema(schema, "toEncoded")
  return make(SchemaAST.toEncoded(schema.ast))
end

-- Checks (§91) -------------------------------------------------------------------------

---@param a table?
---@param b table?
---@return table
local function merge(a, b)
  local out = {}
  for _, t in ipairs({ a or {}, b or {} }) do
    for key, value in next, t do
      out[key] = value
    end
  end
  return out
end

--- A filter: `f(value, ast, options)` returns nil or true to pass, false, a
--- string, an issue, `{ path, issue }` or a list of these to fail (§91.1).
---@param f fun(value: any, ast: leffect.SchemaAST, options: table): any
---@param annotations table?
---@param abort boolean?
---@return table
function Schema.makeFilter(f, annotations, abort)
  checkFunction(f, "makeFilter")
  checkAnnotations(annotations, "makeFilter")
  return SchemaAST.makeFilter(f, annotations, abort)
end

--- A group of checks that run in order as one check (§91.2).
---@param checks table[]
---@param annotations table?
---@return table
function Schema.makeFilterGroup(checks, annotations)
  local n = type(checks) == "table" and SchemaAST.listLength(checks) or nil
  if n == nil or n == 0 then
    error("Schema.makeFilterGroup: expected a non-empty list of checks", 2)
  end
  local list = {}
  for i = 1, n do
    if not SchemaAST.isCheck(checks[i]) then
      error("Schema.makeFilterGroup: check " .. i .. " must be a check, got " .. type(checks[i]), 2)
    end
    list[i] = checks[i]
  end
  checkAnnotations(annotations, "makeFilterGroup")
  return SchemaAST.FilterGroup(list, annotations)
end

---@param f fun(value: any): boolean
---@param own table
---@param annotations table?
---@param name string
---@return table
local function filter(f, own, annotations, name)
  checkAnnotations(annotations, name)
  return SchemaAST.makeFilter(f, merge(own, annotations))
end

--- A finite number floored, and 0 for a negative one, or raises (v4's
--- `normalizeCardinality`).
---@param n any
---@param name string
---@return number
local function cardinality(n, name)
  if type(n) ~= "number" then
    error("Schema." .. name .. ": expected a finite number, got " .. type(n), 3)
  elseif n ~= n or n == huge or n == -huge then
    error("Schema." .. name .. ": expected a finite number, got " .. formatNumber(n), 3)
  end
  return max(0, floor(n))
end

--- The length of a string (its bytes) or of a list (by a key scan); nil for
--- any other value.
---@param value any
---@return integer?
local function lengthOf(value)
  local kind = type(value)
  if kind == "string" then
    return #value
  elseif kind == "table" then
    return SchemaAST.listLength(value)
  end
  return nil
end

---@param n number
---@param annotations table?
---@param name string
---@return table
local function minLength(n, annotations, name)
  return filter(function(value)
    local length = lengthOf(value)
    return length ~= nil and length >= n
  end, {
    expected = "a value with a length of at least " .. formatNumber(n),
    ["~structural"] = true,
  }, annotations, name)
end

--- A length of at least `n`.
---@param n number
---@param annotations table?
---@return table
function Schema.isMinLength(n, annotations)
  return minLength(cardinality(n, "isMinLength"), annotations, "isMinLength")
end

--- A length of at least 1.
---@param annotations table?
---@return table
function Schema.isNonEmpty(annotations)
  return minLength(1, annotations, "isNonEmpty")
end

--- A length of at most `n`.
---@param n number
---@param annotations table?
---@return table
function Schema.isMaxLength(n, annotations)
  n = cardinality(n, "isMaxLength")
  return filter(function(value)
    local length = lengthOf(value)
    return length ~= nil and length <= n
  end, {
    expected = "a value with a length of at most " .. formatNumber(n),
    ["~structural"] = true,
  }, annotations, "isMaxLength")
end

--- A length from `a` to `b`.
---@param a number
---@param b number
---@param annotations table?
---@return table
function Schema.isBetweenLength(a, b, annotations)
  a = cardinality(a, "isBetweenLength")
  b = cardinality(b, "isBetweenLength")
  local expected = a == b and "a value with a length of " .. formatNumber(a)
    or "a value with a length between " .. formatNumber(a) .. " and " .. formatNumber(b)
  return filter(function(value)
    local length = lengthOf(value)
    return length ~= nil and length >= a and length <= b
  end, { expected = expected, ["~structural"] = true }, annotations, "isBetweenLength")
end

--- A string in which `string.find` finds the Lua pattern `p`.
---@param p string
---@param annotations table?
---@return table
function Schema.isPattern(p, annotations)
  if type(p) ~= "string" then
    error("Schema.isPattern: expected a pattern string, got " .. type(p), 2)
  end
  local ok, err = pcall(find, "", p)
  if not ok then
    error("Schema.isPattern: invalid pattern: " .. tostring(err), 2)
  end
  return filter(function(s)
    return type(s) == "string" and find(s, p) ~= nil
  end, { expected = "a string matching the pattern " .. p }, annotations, "isPattern")
end

local trim = SchemaGetter._trim

--- A string with no whitespace (`%s`) at either end.
---@param annotations table?
---@return table
function Schema.isTrimmed(annotations)
  return filter(function(s)
    return type(s) == "string" and trim(s) == s
  end, { expected = "a string with no leading or trailing whitespace" }, annotations, "isTrimmed")
end

--- v4's `Order.Number`: NaN equals NaN and is less than every other number.
---@param a number
---@param b number
---@return integer
local function compare(a, b)
  if a == b then
    return 0
  elseif a ~= a then
    return b ~= b and 0 or -1
  elseif b ~= b then
    return 1
  end
  return a < b and -1 or 1
end

---@param n any
---@param name string
---@return number
local function bound(n, name)
  if type(n) ~= "number" then
    error("Schema." .. name .. ": expected a finite number, got " .. type(n), 3)
  elseif n ~= n or n == huge or n == -huge then
    error("Schema." .. name .. ": expected a finite number, got " .. formatNumber(n), 3)
  end
  return n
end

---@param name string
---@param text string
---@param test fun(order: integer): boolean
local function comparison(name, text, test)
  return function(n, annotations)
    bound(n, name)
    return filter(function(value)
      return type(value) == "number" and test(compare(value, n))
    end, { expected = text .. formatNumber(n) }, annotations, name)
  end
end

--- Greater than `n`.
Schema.isGreaterThan = comparison("isGreaterThan", "a value greater than ", function(order)
  return order == 1
end)

--- Greater than or equal to `n`.
Schema.isGreaterThanOrEqualTo = comparison(
  "isGreaterThanOrEqualTo",
  "a value greater than or equal to ",
  function(order)
    return order >= 0
  end
)

--- Less than `n`.
Schema.isLessThan = comparison("isLessThan", "a value less than ", function(order)
  return order == -1
end)

--- Less than or equal to `n`.
Schema.isLessThanOrEqualTo = comparison(
  "isLessThanOrEqualTo",
  "a value less than or equal to ",
  function(order)
    return order <= 0
  end
)

--- From `o.minimum` to `o.maximum`, strict at a bound marked
--- `exclusiveMinimum` or `exclusiveMaximum`.
---@param o { minimum: number, maximum: number, exclusiveMinimum: boolean?, exclusiveMaximum: boolean? }
---@param annotations table?
---@return table
function Schema.isBetween(o, annotations)
  if type(o) ~= "table" then
    error("Schema.isBetween: expected a table of bounds, got " .. type(o), 2)
  end
  local minimum, maximum = bound(o.minimum, "isBetween"), bound(o.maximum, "isBetween")
  local lowOpen, highOpen =
    o.exclusiveMinimum and true or false, o.exclusiveMaximum and true or false
  local expected = "a value between "
    .. formatNumber(minimum)
    .. (lowOpen and " (excluded)" or "")
    .. " and "
    .. formatNumber(maximum)
    .. (highOpen and " (excluded)" or "")
  return filter(function(value)
    if type(value) ~= "number" then
      return false
    end
    local low, high = compare(value, minimum), compare(value, maximum)
    return (lowOpen and low == 1 or not lowOpen and low >= 0)
      and (highOpen and high == -1 or not highOpen and high <= 0)
  end, { expected = expected }, annotations, "isBetween")
end

local MAX_SAFE = 9007199254740991

--- An integer, from `-(2^53 - 1)` to `2^53 - 1`, by value.
---@param annotations table?
---@return table
function Schema.isInt(annotations)
  return filter(function(n)
    return type(n) == "number" and n == floor(n) and abs(n) <= MAX_SAFE
  end, { expected = "an integer" }, annotations, "isInt")
end

--- A number that isn't NaN or infinite.
---@param annotations table?
---@return table
function Schema.isFinite(annotations)
  return filter(function(n)
    return type(n) == "number" and n == n and n ~= huge and n ~= -huge
  end, { expected = "a finite number" }, annotations, "isFinite")
end

-- Ready-made schemas (§91.5, §92.4) ------------------------------------------------

Schema.Int = Schema.check(Schema.Number, Schema.isInt())
Schema.Finite = Schema.check(Schema.Number, Schema.isFinite())
Schema.NonEmptyString = Schema.check(Schema.String, Schema.isNonEmpty())
Schema.Trimmed = Schema.check(Schema.String, Schema.isTrimmed())

---@param expected string
---@return leffect.Schema
local function encodedString(expected)
  return Schema.annotate(Schema.String, { expected = expected })
end

Schema.NumberFromString = Schema.decodeTo(
  encodedString("a string that will be decoded as a number"),
  Schema.Number,
  SchemaTransformation.numberFromString
)
Schema.FiniteFromString = Schema.decodeTo(
  encodedString("a string that will be decoded as a finite number"),
  Schema.Finite,
  SchemaTransformation.numberFromString
)
Schema.Trim = Schema.decodeTo(
  encodedString("a string that will be decoded as a trimmed string"),
  Schema.Trimmed,
  SchemaTransformation.trim()
)

-- Runners (§89.4, §89.5) -------------------------------------------------------------

--- `cause` with each Fail's issue in a SchemaError.
---@param cause leffect.Cause
---@return leffect.Exit
local function schemaErrors(cause)
  return exitFailCause(mapCause(cause, SchemaError))
end

--- `effect`, failing with SchemaErrors for its issues (v4's
--- `fromIssueEffect`).
---@param effect any
---@return leffect.Effect
local function fromIssueEffect(effect)
  if isExit(effect) then
    if effect._tag == "Success" then
      return effect
    end
    return schemaErrors(effect.cause)
  end
  return core.catchCause(effect, schemaErrors)
end

---@param schema leffect.Schema
---@param encode boolean
---@return leffect.SchemaAST
local function sideOf(schema, encode)
  if encode then
    return SchemaAST.flip(schema.ast)
  end
  return schema.ast
end

---@param name string
---@param encode boolean
local function effectRunner(name, encode)
  return function(schema, options)
    checkSchema(schema, name)
    local run = SchemaParser.effectRunner(sideOf(schema, encode), options)
    return function(input, override)
      return fromIssueEffect(run(input, override))
    end
  end
end

---@param name string
---@param encode boolean
local function exitRunner(name, encode)
  return function(schema, options)
    checkSchema(schema, name)
    local run = SchemaParser.effectRunner(sideOf(schema, encode), options)
    return function(input, override)
      return Effect.runSyncExit(fromIssueEffect(run(input, override)))
    end
  end
end

---@param name string
---@param encode boolean
local function resultRunner(name, encode)
  return function(schema, options)
    checkSchema(schema, name)
    local run = SchemaParser.exitRunner(sideOf(schema, encode), options)
    return function(input, override)
      local exit = run(input, override)
      if exit._tag == "Success" then
        return Result.succeed(exit.value)
      end
      return Result.fail(SchemaError(SchemaParser.issueOrRaise(exit)))
    end
  end
end

---@param name string
---@param encode boolean
local function optionRunner(name, encode)
  return function(schema, options)
    checkSchema(schema, name)
    return SchemaParser.optionRunner(sideOf(schema, encode), options)
  end
end

--- The value of `exit`; raises its SchemaError, or as `runSync` does.
---@param exit leffect.Exit
---@return any
local function valueOrRaise(exit)
  if exit._tag == "Success" then
    return exit.value
  end
  local reasons = exit.cause.reasons
  local first = reasons[1]
  if first == nil then
    return SchemaParser.raise(exit.cause)
  end
  for _, reason in ipairs(reasons) do
    if reason._tag ~= "Fail" or not isSchemaError(reason.error) then
      SchemaParser.raise(exit.cause)
    end
  end
  error(first.error, 0)
end

---@param name string
---@param encode boolean
local function syncRunner(name, encode)
  return function(schema, options)
    checkSchema(schema, name)
    local run = SchemaParser.effectRunner(sideOf(schema, encode), options)
    return function(input, override)
      return valueOrRaise(Effect.runSyncExit(fromIssueEffect(run(input, override))))
    end
  end
end

--- `decodeUnknownEffect(schema, options)(input, options)`: an effect of the
--- value, failing with a SchemaError.
Schema.decodeUnknownEffect = effectRunner("decodeUnknownEffect", false)
--- The Exit of the same, run at once.
Schema.decodeUnknownExit = exitRunner("decodeUnknownExit", false)
--- `Result.succeed(value)` or `Result.fail(schemaError)`.
Schema.decodeUnknownResult = resultRunner("decodeUnknownResult", false)
--- `Option.some(value)` or `Option.none()`.
Schema.decodeUnknownOption = optionRunner("decodeUnknownOption", false)
--- The value, or raises the SchemaError.
Schema.decodeUnknownSync = syncRunner("decodeUnknownSync", false)

Schema.encodeUnknownEffect = effectRunner("encodeUnknownEffect", true)
Schema.encodeUnknownExit = exitRunner("encodeUnknownExit", true)
Schema.encodeUnknownResult = resultRunner("encodeUnknownResult", true)
Schema.encodeUnknownOption = optionRunner("encodeUnknownOption", true)
Schema.encodeUnknownSync = syncRunner("encodeUnknownSync", true)

Schema.decodeEffect = Schema.decodeUnknownEffect
Schema.decodeExit = Schema.decodeUnknownExit
Schema.decodeResult = Schema.decodeUnknownResult
Schema.decodeOption = Schema.decodeUnknownOption
Schema.decodeSync = Schema.decodeUnknownSync
Schema.encodeEffect = Schema.encodeUnknownEffect
Schema.encodeExit = Schema.encodeUnknownExit
Schema.encodeResult = Schema.encodeUnknownResult
Schema.encodeOption = Schema.encodeUnknownOption
Schema.encodeSync = Schema.encodeUnknownSync

--- A function that tells whether a value is of the type side of `schema`.
---@param schema leffect.Schema
---@return fun(value: any): boolean
function Schema.is(schema)
  checkSchema(schema, "is")
  return SchemaParser.is(schema.ast)
end

--- Returns nothing when `input` is of the type side of `schema`; raises the
--- SchemaError otherwise.
---@param schema leffect.Schema
---@param input any
function Schema.asserts(schema, input)
  checkSchema(schema, "asserts")
  local run = SchemaParser.runner(SchemaAST.toType(schema.ast))
  local exit = Effect.runSyncExit(SchemaParser.protect(run, input, nil))
  if exit._tag == "Failure" then
    error(SchemaError(SchemaParser.issueOrRaise(exit)), 0)
  end
end

local makers = setmetatable({}, { __mode = "k" })

---@param schema leffect.Schema
---@return fun(input: any, options: table?): leffect.Effect
local function maker(schema)
  local run = makers[schema]
  if run == nil then
    run = SchemaParser.makeEffect(schema.ast)
    makers[schema] = run
  end
  return run
end

---@param options any
---@param name string
local function checkMakeOptions(options, name)
  if options ~= nil and type(options) ~= "table" then
    error("Schema." .. name .. ": the options must be a table, got " .. type(options), 3)
  end
end

--- An effect of a value of the type side, built from `input` with the
--- constructor defaults filled; it fails with the issue (§89.5).
---@param input any
---@param options { disableChecks: boolean?, parseOptions: table? }?
---@return leffect.Effect
function Methods:makeEffect(input, options)
  checkSchema(self, "makeEffect")
  checkMakeOptions(options, "makeEffect")
  return maker(self)(input, options)
end

--- The value `makeEffect` gives, or raises the SchemaError.
---@param input any
---@param options { disableChecks: boolean?, parseOptions: table? }?
---@return any
function Methods:make(input, options)
  checkSchema(self, "make")
  checkMakeOptions(options, "make")
  local exit = Effect.runSyncExit(maker(self)(input, options))
  if exit._tag == "Success" then
    return exit.value
  end
  error(SchemaError(SchemaParser.issueOrRaise(exit)), 0)
end

--- `some` of the value `makeEffect` gives, or `none()`.
---@param input any
---@param options { disableChecks: boolean?, parseOptions: table? }?
---@return leffect.Option
function Methods:makeOption(input, options)
  checkSchema(self, "makeOption")
  checkMakeOptions(options, "makeOption")
  local exit = Effect.runSyncExit(maker(self)(input, options))
  if exit._tag == "Success" then
    return Option.some(exit.value)
  end
  SchemaParser.issueOrRaise(exit)
  return Option.none()
end

Methods.annotate = Schema.annotate
Methods.annotateKey = Schema.annotateKey
Methods.check = Schema.check
Methods.decodeTo = Schema.decodeTo
Methods.encodeTo = Schema.encodeTo

-- Below the cut line: more checks (§94.1) -------------------------------------------

---@param s any
---@param name string
local function checkString(s, name)
  if type(s) ~= "string" then
    error("Schema." .. name .. ": expected a string, got " .. type(s), 3)
  end
end

--- A string that starts with `s`.
---@param s string
---@param annotations table?
---@return table
function Schema.isStartingWith(s, annotations)
  checkString(s, "isStartingWith")
  return filter(function(value)
    return type(value) == "string" and sub(value, 1, #s) == s
  end, { expected = "a string starting with " .. Format.format(s) }, annotations, "isStartingWith")
end

--- A string that ends with `s`.
---@param s string
---@param annotations table?
---@return table
function Schema.isEndingWith(s, annotations)
  checkString(s, "isEndingWith")
  return filter(function(value)
    return type(value) == "string" and (#s == 0 or sub(value, -#s) == s)
  end, { expected = "a string ending with " .. Format.format(s) }, annotations, "isEndingWith")
end

--- A string that contains `s`.
---@param s string
---@param annotations table?
---@return table
function Schema.isIncluding(s, annotations)
  checkString(s, "isIncluding")
  return filter(function(value)
    return type(value) == "string" and find(value, s, 1, true) ~= nil
  end, { expected = "a string including " .. Format.format(s) }, annotations, "isIncluding")
end

--- A string equal to its `string.lower`.
---@param annotations table?
---@return table
function Schema.isLowercased(annotations)
  return filter(function(value)
    return type(value) == "string" and lower(value) == value
  end, { expected = "a string with all characters in lowercase" }, annotations, "isLowercased")
end

--- A string equal to its `string.upper`.
---@param annotations table?
---@return table
function Schema.isUppercased(annotations)
  return filter(function(value)
    return type(value) == "string" and upper(value) == value
  end, { expected = "a string with all characters in uppercase" }, annotations, "isUppercased")
end

--- The shortest decimal text of `x` that reads back as `x`, in `%e` form.
---@param x number
---@return string
local function shortest(x)
  for p = 0, 16 do
    local s = format("%." .. p .. "e", x)
    if tonumber(s) == x then
      return s
    end
  end
  return format("%.16e", x)
end

--- The digits and exponent of `|n|`: `|n| = digits * 10^exponent` (v4's
--- `toScientificInteger`). A whole number keeps all its digits.
---@param n number
---@return string digits
---@return integer exponent
local function scientific(n)
  local a = abs(n)
  if a == floor(a) then
    return format("%.0f", a), 0
  end
  local mantissa, exponent = shortest(a):match("^([%d%.]+)e([+-]%d+)$")
  local digits = mantissa:gsub("%.", "")
  return digits, tonumber(exponent) - #digits + 1
end

local BASE = 10000000

--- The limbs of a digit string, base 10^7, lowest first.
---@param s string
---@return number[]
local function limbs(s)
  local out, i = {}, #s
  while i >= 1 do
    local j = max(1, i - 6)
    out[#out + 1] = tonumber(sub(s, j, i))
    i = j - 1
  end
  while out[2] ~= nil and out[#out] == 0 do
    out[#out] = nil
  end
  return out
end

---@param a number[]
---@param b number[]
---@return integer
local function compareLimbs(a, b)
  if #a ~= #b then
    return #a < #b and -1 or 1
  end
  for i = #a, 1, -1 do
    if a[i] ~= b[i] then
      return a[i] < b[i] and -1 or 1
    end
  end
  return 0
end

--- `a = a - b`, for `a >= b`.
---@param a number[]
---@param b number[]
local function subtract(a, b)
  local borrow = 0
  for i = 1, #a do
    local v = a[i] - (b[i] or 0) - borrow
    if v < 0 then
      v = v + BASE
      borrow = 1
    else
      borrow = 0
    end
    a[i] = v
  end
  while a[2] ~= nil and a[#a] == 0 do
    a[#a] = nil
  end
end

--- Whether the digit string `a` is a multiple of the digit string `b`, by
--- long division.
---@param a string
---@param b string
---@return boolean
local function divisible(a, b)
  local divisor = limbs(b)
  local r = { 0 }
  for i = 1, #a do
    local carry = byte(a, i) - 48
    for k = 1, #r do
      local v = r[k] * 10 + carry
      carry = floor(v / BASE)
      r[k] = v - carry * BASE
    end
    if carry > 0 then
      r[#r + 1] = carry
    end
    while compareLimbs(r, divisor) >= 0 do
      subtract(r, divisor)
    end
  end
  return r[2] == nil and r[1] == 0
end

--- Whether `value` is a multiple of `divisor` (v4's `Number.remainder` is
--- 0): `fmod` for two whole numbers, else the decimal texts scaled to
--- integers.
---@param value any
---@param divisor number
---@return boolean
local function isMultiple(value, divisor)
  if type(value) ~= "number" or value ~= value or value == huge or value == -huge then
    return false
  end
  if value == floor(value) and divisor == floor(divisor) then
    return fmod(value, divisor) == 0
  end
  local a, ea = scientific(value)
  local b, eb = scientific(divisor)
  local e = min(ea, eb)
  return divisible(a .. rep("0", ea - e), b .. rep("0", eb - e))
end

--- A multiple of `n`, which must be finite and not 0.
---@param n number
---@param annotations table?
---@return table
function Schema.isMultipleOf(n, annotations)
  if type(n) ~= "number" or n ~= n or n == huge or n == -huge or n == 0 then
    local got = type(n) == "number" and formatNumber(n) or type(n)
    error("Schema.isMultipleOf: expected a finite non-zero number, got " .. got, 2)
  end
  local divisor = abs(n)
  return filter(
    function(value)
      return isMultiple(value, divisor)
    end,
    { expected = "a value that is a multiple of " .. formatNumber(divisor) },
    annotations,
    "isMultipleOf"
  )
end

--- One byte.
Schema.Char = Schema.check(Schema.String, Schema.isBetweenLength(1, 1))

-- Defaults (§94.2) -------------------------------------------------------------------

---@param value any
---@param name string
local function checkEffect(value, name)
  if not core.isEffect(value) then
    error("Schema." .. name .. ": expected an effect, got " .. type(value), 3)
  end
end

--- `schema` with a constructor default: `make` fills a missing field with
--- the value of `effect`.
---@param schema leffect.Schema
---@param effect leffect.Effect
---@return leffect.Schema
function Schema.withConstructorDefault(schema, effect)
  checkSchema(schema, "withConstructorDefault")
  checkEffect(effect, "withConstructorDefault")
  return make(SchemaAST.withConstructorDefault(schema.ast, effect), { schema = schema })
end

--- `effect` failing with the issues of its SchemaErrors.
---@param effect any
---@return leffect.Effect
local function toIssueEffect(effect)
  local function toIssues(cause)
    return exitFailCause(mapCause(cause, function(err)
      if isSchemaError(err) then
        return err.issue
      end
      return err
    end))
  end
  if isExit(effect) then
    if effect._tag == "Success" then
      return effect
    end
    return toIssues(effect.cause)
  end
  return core.catchCause(effect, toIssues)
end

---@param name string
---@param optionalize fun(ast: leffect.SchemaAST): leffect.SchemaAST
local function decodingDefault(name, optionalize)
  return function(schema, effect, options)
    checkSchema(schema, name)
    checkEffect(effect, name)
    if options ~= nil and type(options) ~= "table" then
      error("Schema." .. name .. ": the options must be a table, got " .. type(options), 2)
    end
    local encode = options ~= nil and options.encodingStrategy == "omit" and SchemaGetter.omit()
      or SchemaGetter.passthrough()
    local from = make(optionalize(SchemaAST.toEncoded(schema.ast)))
    local t =
      SchemaTransformation.Transformation(SchemaGetter.withDefault(toIssueEffect(effect)), encode)
    return make(SchemaAST.decodeTo(from.ast, schema.ast, t), { from = from, to = schema })
  end
end

--- A field whose missing value decodes to the value of `effect`.
--- `options.encodingStrategy` is `"passthrough"` or `"omit"`.
Schema.withDecodingDefaultKey = decodingDefault("withDecodingDefaultKey", SchemaAST.optionalKey)

--- The same with `optional`.
Schema.withDecodingDefault = decodingDefault("withDecodingDefault", SchemaAST.optional)

-- tag and TaggedStruct (§94.3) -------------------------------------------------------

--- `Literal(value)` with the constructor default `value`.
---@param value string|number|boolean
---@return leffect.Schema
function Schema.tag(value)
  checkLiteral(value, "tag")
  return Schema.withConstructorDefault(Schema.Literal(value), Effect.succeed(value))
end

--- `Struct(fields)` with the field `_tag = tag(value)`.
---@param value string|number|boolean
---@param fields table<string, leffect.Schema>
---@return leffect.Schema
function Schema.TaggedStruct(value, fields)
  checkLiteral(value, "TaggedStruct")
  if type(fields) ~= "table" then
    error("Schema.TaggedStruct: expected a table of fields, got " .. type(fields), 2)
  end
  local all = {}
  for key, field in next, fields do
    all[key] = field
  end
  all._tag = Schema.tag(value)
  return Schema.Struct(all)
end

-- The rest forms (§94.4) -------------------------------------------------------------

--- A tuple followed by a rest: `rest[1]` is the schema of the rest's items,
--- and the others are elements after it.
---@param tuple leffect.Schema
---@param rest leffect.Schema[]
---@return leffect.Schema
function Schema.TupleWithRest(tuple, rest)
  checkSchema(tuple, "TupleWithRest")
  local ast = tuple.ast
  if ast.encoding ~= nil then
    error("Schema.TupleWithRest: a schema with a link isn't supported", 2)
  end
  if ast._tag ~= "Arrays" then
    error("Schema.TupleWithRest: expected a tuple, got " .. ast._tag, 2)
  end
  local asts = schemaList(rest, "TupleWithRest", "rest element")
  checkOptionalElements(ast.elements, asts, "TupleWithRest")
  return make(SchemaAST.Arrays(ast.elements, asts, ast.checks), { schema = tuple, rest = rest })
end

--- A list of at least one item: `TupleWithRest(Tuple({ value }), { value })`.
---@param value leffect.Schema
---@return leffect.Schema
function Schema.NonEmptyArray(value)
  checkSchema(value, "NonEmptyArray")
  return make(SchemaAST.Arrays({ value.ast }, { value.ast }), { value = value })
end

--- A struct with the index signatures of `records`.
---@param struct leffect.Schema
---@param records leffect.Schema[]
---@return leffect.Schema
function Schema.StructWithRest(struct, records)
  checkSchema(struct, "StructWithRest")
  local asts = schemaList(records, "StructWithRest", "record")
  local base = struct.ast
  local all = { base }
  for i, ast in ipairs(asts) do
    all[i + 1] = ast
  end
  for _, ast in ipairs(all) do
    if ast.encoding ~= nil then
      error("Schema.StructWithRest: a schema with a link isn't supported", 2)
    end
    if ast._tag ~= "Objects" then
      error("Schema.StructWithRest: expected a struct or a record, got " .. ast._tag, 2)
    end
  end
  local props, indexes, checks, names = {}, {}, base.checks, {}
  for _, ps in ipairs(base.propertySignatures) do
    props[#props + 1] = ps
    names[ps.name] = true
  end
  for _, is in ipairs(base.indexSignatures) do
    indexes[#indexes + 1] = is
  end
  for _, record in ipairs(asts) do
    for _, ps in ipairs(record.propertySignatures) do
      if names[ps.name] then
        error("Schema.StructWithRest: duplicate field " .. Format.format(ps.name), 2)
      end
      names[ps.name] = true
      props[#props + 1] = ps
    end
    for _, is in ipairs(record.indexSignatures) do
      indexes[#indexes + 1] = is
    end
    if record.checks ~= nil then
      local combined = {}
      for _, check in ipairs(checks or {}) do
        combined[#combined + 1] = check
      end
      for _, check in ipairs(record.checks) do
        combined[#combined + 1] = check
      end
      checks = combined
    end
  end
  return make(SchemaAST.Objects(props, indexes, checks), { schema = struct, records = records })
end

-- Option and Result (§94.5) ----------------------------------------------------------

--- `onSuccess` of the value, or the failure mapped by `onFailure`, at once
--- for an Exit.
---@param effect any
---@param onSuccess fun(value: any): any
---@param onFailure fun(issue: leffect.SchemaIssue): leffect.SchemaIssue
---@return leffect.Effect
local function mapBothEager(effect, onSuccess, onFailure)
  local function failure(cause)
    return exitFailCause(mapCause(cause, onFailure))
  end
  if isExit(effect) then
    if effect._tag == "Success" then
      return exitSucceed(onSuccess(effect.value))
    end
    return failure(effect.cause)
  end
  return core.catchCause(core.map(effect, onSuccess), failure)
end

---@param ast leffect.SchemaAST
---@param key string
---@param input any
---@param options table
local function atKey(ast, key, input, options)
  return function(issue)
    return SchemaIssue.Composite(ast, { SchemaIssue.Pointer({ key }, issue) }, input, options)
  end
end

--- An Option whose value has the schema `value`.
---@param value leffect.Schema
---@return leffect.Schema
function Schema.Option(value)
  checkSchema(value, "Option")
  local ast = SchemaAST.Declaration({ value.ast }, function(parameters)
    local decode = SchemaParser.runner(parameters[1])
    return function(input, self, options)
      if not Option.isOption(input) then
        return Effect.fail(SchemaIssue.InvalidType(self, input, options))
      end
      if input._tag == "None" then
        return exitSucceed(Option.none())
      end
      return mapBothEager(
        decode(input.value, options),
        Option.some,
        atKey(self, "value", input, options)
      )
    end
  end, { expected = "Option" })
  return make(ast, { value = value })
end

--- A Result whose success has the schema `success`, and failure `failure`.
---@param success leffect.Schema
---@param failure leffect.Schema
---@return leffect.Schema
function Schema.Result(success, failure)
  checkSchema(success, "Result")
  checkSchema(failure, "Result")
  local ast = SchemaAST.Declaration({ success.ast, failure.ast }, function(parameters)
    local decodeSuccess = SchemaParser.runner(parameters[1])
    local decodeFailure = SchemaParser.runner(parameters[2])
    return function(input, self, options)
      if not Result.isResult(input) then
        return Effect.fail(SchemaIssue.InvalidType(self, input, options))
      end
      if input._tag == "Success" then
        return mapBothEager(
          decodeSuccess(input.success, options),
          Result.succeed,
          atKey(self, "success", input, options)
        )
      end
      return mapBothEager(
        decodeFailure(input.failure, options),
        Result.fail,
        atKey(self, "failure", input, options)
      )
    end
  end, { expected = "Result" })
  return make(ast, { success = success, failure = failure })
end

--- nil decodes to `none()`, and a value to `some` of it.
---@param schema leffect.Schema
---@return leffect.Schema
function Schema.OptionFromNullOr(schema)
  checkSchema(schema, "OptionFromNullOr")
  return Schema.decodeTo(
    Schema.NullOr(schema),
    Schema.Option(Schema.toType(schema)),
    SchemaTransformation.optionFromNullOr()
  )
end
Schema.OptionFromUndefinedOr = Schema.OptionFromNullOr
Schema.OptionFromNullishOr = Schema.OptionFromNullOr

--- A missing field decodes to `none()`, and `none()` encodes to a missing
--- field.
---@param schema leffect.Schema
---@return leffect.Schema
function Schema.OptionFromOptionalKey(schema)
  checkSchema(schema, "OptionFromOptionalKey")
  return Schema.decodeTo(
    Schema.optionalKey(schema),
    Schema.Option(Schema.toType(schema)),
    SchemaTransformation.optionFromOptionalKey()
  )
end

--- `OptionFromOptionalKey` with `optional`.
---@param schema leffect.Schema
---@return leffect.Schema
function Schema.OptionFromOptional(schema)
  checkSchema(schema, "OptionFromOptional")
  return Schema.decodeTo(
    Schema.optional(schema),
    Schema.Option(Schema.toType(schema)),
    SchemaTransformation.optionFromOptional()
  )
end

return Schema
