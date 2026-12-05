# Below the cut line, and what M11 leaves out

Part XI (M11) of the [Leffect specifications](README.md).

## 94. Below the cut line

These items come last in the build (§97). The user kept them all
(decisions 140 and 157).

### 94.1 More checks

| Filter | Passes when | Expected text |
|---|---|---|
| `isStartingWith(s)` | `v` starts with `s` | `a string starting with <s>` |
| `isEndingWith(s)` | `v` ends with `s` | `a string ending with <s>` |
| `isIncluding(s)` | `v` contains `s` | `a string including <s>` |
| `isLowercased()` | `string.lower(v) == v` | `a string with all characters in lowercase` |
| `isUppercased()` | `string.upper(v) == v` | `a string with all characters in uppercase` |
| `isMultipleOf(n)` | v4's `Number.remainder(v, n)` is 0 | `a value that is a multiple of <n>` |

`<s>` is the string's `leffect.format` text, `"a"`. The three string
tests compare plain text, not patterns. `isMultipleOf` raises at level 2
unless `n` is finite and not 0, as v4 throws a RangeError, and its text
uses the absolute value of `n`. For two whole numbers, the test is
`math.fmod`. Otherwise its remainder
scales both numbers to integers by the larger count of decimal places in
their texts, so `0.3` is a multiple of `0.1` and `0.35` isn't, as under
Node.

Also:
- `Char` is `String:check(isBetweenLength(1, 1))`: one byte (§88.5).
  Under Node, it rejects `"ab"` with `Expected a value with a length of 1`.
- `SchemaGetter.toLowerCase()` and `toUpperCase()` apply `string.lower`
  and `string.upper`. `SchemaTransformation.toLowerCase()` and
  `toUpperCase()` pair each with `passthrough()`. Under Node,
  `String:decodeTo(String, toLowerCase())` decodes `"AbC"` to `"abc"`.

### 94.2 Defaults

- **`Schema.withConstructorDefault(s, effect)`** gives `s` a constructor
  default. When the field is missing in `make`, `makeOption` or
  `makeEffect`, the effect's value fills it, and is then checked with the
  field's schema. Decoding ignores it (§89.5). The effect must finish
  without waiting, and fails with an issue, as v4's.
- **`Schema.withDecodingDefaultKey(s, effect, options)`** is
  `optionalKey(toEncoded(s)):decodeTo(s, { decode =
  SchemaGetter.withDefault(effect), encode = e })`, as in v4. A missing
  field decodes to the effect's value. `options.encodingStrategy` is
  `"passthrough"`, the default, which keeps the value when encoding, or
  `"omit"`, which leaves the field out. `effect` fails with a
  `SchemaError`, as v4's signature says; the getter takes its issue.
- **`Schema.withDecodingDefault(s, effect, options)`** is the same with
  `optional` for `optionalKey`. A Lua table accepts the same inputs for
  both (§90.7).

A default written as `Effect.succeed(v)` is an Exit, so a decode or a
`make` that uses it stays synchronous (§89.2).

Under Node, with `D = Struct({ a = withDecodingDefaultKey(optionalKey(String),
Effect.succeed("d")) })`:
- `D` decodes `{}` to `{ a = "d" }` and `{ a = "x" }` to `{ a = "x" }`, and
  encodes `{ a = "x" }` to `{ a = "x" }`;
- with `Number` for `String`, decoding `{}` fails with
  `Expected number\n  at ["a"]`.

Under Node, a struct with `a = withConstructorDefault(String,
Effect.succeed("d"))` and `b = Number` makes `{ b = 1 }` into
`{ a = "d", b = 1 }`. Decoding `{ b = 1 }` fails with
`Missing key\n  at ["a"]`.

### 94.3 `tag` and `TaggedStruct`

- **`Schema.tag(value)`** is `withConstructorDefault(Literal(value),
  Effect.succeed(value))`.
- **`Schema.TaggedStruct(value, fields)`** is `Struct(fields)` with the
  field `_tag = tag(value)` added.

In `make`, a union keeps as candidates the members that own a tag key the
input lacks, as v4's constructor mode does, so a member's default can fill
the tag.

Under Node, `TaggedStruct("A", { a = String })` decodes
`{ _tag = "A", a = "x" }`, rejects `{ _tag = "B", a = "x" }` with
`Expected "A"\n  at ["_tag"]`, and makes `{ a = "x" }` into
`{ _tag = "A", a = "x" }`.

### 94.4 The rest forms

- **`Schema.TupleWithRest(tuple, rest)`** is a tuple followed by a rest.
  `rest` is a list: its first schema is the schema of the rest's items,
  and the others are elements after the rest, as TypeScript's
  `[A, ...B[], C]`.
- **`Schema.NonEmptyArray(value)`** is `TupleWithRest(Tuple({ value }),
  { value })`.
- **`Schema.StructWithRest(struct, records)`** is a struct with the index
  signatures of the records. Each key that a record selects must match its
  value schema, a field's key included. A field name that two of them
  declare raises at level 2, as v4 throws `Duplicate identifier`. So does
  a struct or record with a link, and a tuple with a link given to
  `TupleWithRest`.

Under Node:
- `TupleWithRest(Tuple({ String }), { Number, Boolean })` decodes
  `{ "a", 1, 2, true }`; it rejects `{ "a", 1, "x", true }` with
  `Expected number\n  at [3]` and `{ "a" }` with `Missing key\n  at [2]`
  (v4: `[2]` and `[1]`).
- `NonEmptyArray(Number)` rejects `{}` with `Missing key\n  at [1]`
  (v4: `[0]`).
- `StructWithRest(Struct({ a = String }), { Record(String, Number) })`
  rejects `{ a = "x", b = 1 }` with `Expected number\n  at ["a"]`, because
  the record selects `a` too.

### 94.5 Declarations with parameters, Option and Result

- **`Schema.declareConstructor(typeParameters, run, annotations)`** is a
  declaration with type parameters, a list of schemas. `run(parameters)`
  returns a function `(input, ast, options)` that gives an effect of the
  decoded value, failing with an issue. v4 curries it for TypeScript's
  types.
- **`Schema.Option(value)`** accepts an Option (§67) and decodes its
  value: `none()` stays, and `some(x)` gives `some` of `x` decoded with
  `value`. A failure is at `["value"]`. Any other value gives
  `Expected Option`. It encodes the same way.
- **`Schema.Result(success, failure)`** does the same for a Result (§68),
  at `["success"]` or `["failure"]`, with `Expected Result`.
- **`Schema.OptionFromNullOr(value)`**, also named `OptionFromUndefinedOr`
  and `OptionFromNullishOr` (§88.5), is
  `NullOr(value):decodeTo(Option(toType(value)), optionFromNullOr())`:
  nil decodes to `none()`, and a value to `some` of it decoded. `none()`
  encodes to nil. As a struct field, nil is missing (§88.6), so the field
  gives `Missing key`: use `OptionFromOptionalKey` there.
- **`Schema.OptionFromOptionalKey(value)`** is
  `optionalKey(value):decodeTo(Option(toType(value)),
  optionFromOptionalKey())`: a missing field decodes to `none()`, and
  `none()` encodes to a missing field.
- **`Schema.OptionFromOptional(value)`** is the same with `optional`.
- **`SchemaTransformation.optionFromNullOr()`**,
  **`optionFromOptionalKey()`** and **`optionFromOptional()`** are the
  transformations they use.

Under Node:
- `Option(Number)` decodes `some(1)` and `none()`, rejects `some("x")`
  with `Expected number\n  at ["value"]`, and rejects 1 with
  `Expected Option`.
- `Option(NumberFromString)` decodes `some("2")` to `some(2)`, and encodes
  `some(2)` to `some("2")`.
- `Result(Number, String)` rejects `Result.fail(1)` with
  `Expected string\n  at ["failure"]`, and 1 with `Expected Result`.
- `OptionFromNullOr(Number)` decodes nil to `none()` and 1 to `some(1)`,
  rejects `"x"` with `Expected number | nil` (v4: `number | null`), and
  encodes `none()` to nil.
- `Struct({ a = OptionFromOptionalKey(Number) })` decodes `{}` to
  `{ a = none() }`, and encodes `{ a = none() }` to `{}`.

## 95. Left out

M11 leaves these parts of v4's Schema out. Each can come later, on its own.

- **Classes.** `Class`, `TaggedClass`, `ErrorClass`, `TaggedErrorClass`,
  `Opaque` and `instanceOf` make JavaScript classes. Leffect's errors are
  tagged tables, and `TaggedStruct` describes their shape. `TaggedUnion`
  and `toTaggedUnion`, with their `match` helpers, go with them.
- **Struct and tuple helpers.** `mapFields`, `mapElements`, `pick`, `omit`,
  `fieldsAssign`, `extendTo`, `encodeKeys`, `required`, `requiredKey`,
  `mutable`, `mutableKey` and `readonlyKey`. The last three are for
  TypeScript's `readonly`.
- **Middleware.** `middlewareDecoding`, `middlewareEncoding`,
  `catchDecoding`, `catchEncoding` and their `WithContext` forms; `link`,
  `linkDecoding` and `compose`.
- **JSON.** `toCodecJson`, `toCodecStringTree`,
  `toJsonSchemaDocument` and `toStandardJSONSchemaV1`, and the
  `JsonSchema` and `SchemaRepresentation` modules. They turn schemas
  into JSON codecs and documents, and JSON Schema is a large piece of
  its own. M14 adds a JSON parser, and with it builds `Json`,
  `MutableJson`, `JsonObject` and `fromJsonString`, and
  `SchemaGetter.parseJson`, `stringifyJson` and
  `SchemaTransformation.fromJsonString` (§133.1).
  `UnknownFromJsonString` is internal in 4.1.5.
- **Derivations.** `toArbitrary`, which needs fast-check; `toEquivalence`;
  `toFormatter`; `toIso` and the optics; `toDifferJsonPatch`;
  `toEncoderXml`; `toRepresentation` and code generation; the
  `overrideTo*` functions.
- **Standard Schema.** `toStandardSchemaV1`,
  `makeFormatterStandardSchemaV1`, and the leaf and check hooks.
- **AST kinds.** `BigInt`, `Symbol`, `UniqueSymbol`, `ObjectKeyword`,
  `Enum`, `TemplateLiteral` and `TemplateLiteralParser` (§88.4); `brand`
  and `fromBrand`, which are TypeScript types.
- **Leaf schemas of other modules** (§88.1): `Duration`, `Exit`, `Cause`,
  `Defect`, `Error`, `Chunk`, `HashMap`, `HashSet`, `ReadonlyMap`,
  `ReadonlySet`, `Date`, the `DateTime` schemas, `BigDecimal`, `URL`,
  `Uint8Array`, `Redacted`, `RegExp`, `Graph`, `Rational`, `SemVer`,
  `ByteSize`, and the crypto, net and HTTP schemas.
- **More checks.** Code-point lengths, `isUUID`, `isULID`, `isGUID`,
  `isBase64`, `isAscii`, `isCapitalized`, `isUncapitalized`, `isUnique`,
  the property-count checks, `isPropertyNames`, the size checks, `isInt32`,
  `isUint32`, and the BigInt, BigDecimal and Date comparisons.
- **More transformations.** `snakeToCamel`, `splitKeyValue`, the Base64,
  hex and URI codecs, and the date, duration and bigint parsers.
- **`refine`.** It narrows a TypeScript type; `check` does the same work at
  run time.
- **The machinery.** The parse option `concurrency` (§89.1); the compiler
  registry with its JIT and AOT compilers (§89.2); the Promise runners
  (§89.4); `SchemaAST` and `SchemaParser` as public modules (§88.2).
