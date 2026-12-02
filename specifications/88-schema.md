# Schema: the model, decoding and encoding

Part XI (M11) of the [Leffect specifications](README.md).

## 88. Schema: the model

M11 follows 4.1.5's `Schema.ts`, `SchemaAST.ts`, `SchemaParser.ts`,
`SchemaIssue.ts`, `SchemaGetter.ts` and `SchemaTransformation.ts`, and the
parser in `internal/schema/interpreter.ts`. The ground truth is v4 under
Node (`%TEMP%/v4scripts/schema.mjs` and `schema2.mjs`, output in
`schema.out` and `schema2.out`).

A schema describes a value. It can check that a value has that shape
(decoding), turn the value into another form and back (transformations),
and say what is wrong when it can't (issues). Its main use is to decode
data from outside the program, for example a table from a JSON library or
a configuration file.

### 88.1 What Schema needs

Schema uses nothing from Stream, STM or the platform modules. These are
the modules its core uses, and Leffect has all of them:
- Effect, Exit and Cause, to run effectful transformations and to fail;
- Option and Result, for the `Option` and `Result` runners and getters;
- `leffect.format`, for the text of values in messages (§66.4).

v4's `Schema.ts` also has leaf schemas for the values of other modules:
Chunk, HashMap, HashSet, DateTime, BigDecimal, Redacted, the HTTP
Cookies, Headers and UrlParams, and the crypto and net modules. Each leaf
is a schema of that module's data, not a part of Schema. They are left out
(§95), and can come with their modules.

### 88.2 The modules

| Module | File | Public | Holds |
|---|---|---|---|
| `Schema` | `schema.lua` | yes | the schemas, the combinators, the checks, the runners, `SchemaError` |
| `SchemaIssue` | `schemaissue.lua` | yes | the issue kinds and the default formatter (§93) |
| `SchemaGetter` | `schemagetter.lua` | yes | getters, the one-way steps of a transformation (§92.1) |
| `SchemaTransformation` | `schematransformation.lua` | yes | transformations, pairs of getters (§92.2) |
| `SchemaAST` | `schemaast.lua` | no | the nodes, `flip`, `toType`, the expected text, the union candidates |
| `SchemaParser` | `schemaparser.lua` | no | the parser of §89.2, and the runners that fail with issues |

`leffect` exports the four public modules. v4 also exports `SchemaAST` and
`SchemaParser`. In M11 they are internal, as `leffect.format` is: their
functions aren't a stable API yet. The shapes of the nodes are documented
(§88.4), because a schema's `ast` and an issue's `ast` show them.

### 88.3 Schema values

A schema is a table with a field `ast`, the node that describes it (§88.4),
and a shared metatable that gives it methods. A schema is never changed:
each combinator returns a new schema.

Some schemas keep their parts, as v4's do:

| Schema | Fields |
|---|---|
| `Struct(fields)` | `fields` |
| `Tuple(elements)` | `elements` |
| `Array(value)` | `value` |
| `Record(key, value)` | `key`, `value` |
| `Union(members)` | `members` |
| `Literal(literal)` | `literal` |
| `Literals(literals)` | `literals`, `members` |
| `decodeTo(from, to, t)` | `from`, `to` |

`annotate`, `annotateKey` and `check` keep these fields on the new schema.

Leffect's functions take the schema first, and the combinators are also
methods, as Effect's are. v4's data-last forms for `pipe` are left out, as
in M9 (decision 123). These are the methods:

| Method | Same as |
|---|---|
| `s:annotate(annotations)` | `Schema.annotate(s, annotations)` |
| `s:annotateKey(annotations)` | `Schema.annotateKey(s, annotations)` |
| `s:check(c1, c2, ...)` | `Schema.check(s, c1, c2, ...)` |
| `s:decodeTo(to, transformation)` | `Schema.decodeTo(s, to, transformation)` |
| `s:encodeTo(to, transformation)` | `Schema.encodeTo(s, to, transformation)` |
| `s:make(input, options)` | §89.5 |
| `s:makeOption(input, options)` | §89.5 |
| `s:makeEffect(input, options)` | §89.5 |

The runners keep v4's shape: `Schema.decodeUnknownSync(s, options)`
returns a function, and that function takes the input (§89.4).

Methods on schemas, filters (§91.2) and transformations (§92.2) are called
with a colon. The functions a schema calls back are called with a dot:
getters, filter functions, declarations and formatters. `and` is a Lua
keyword, so v4's `filter.and(other)` is `filter:and_(other)`, as `end` is
`end_` (decision 128).

Every constructor and combinator checks its arguments and raises at level
2 with the function's name, for example `Schema.Struct: field "a" must be a
schema, got number`.

### 88.4 The AST

A node is a table with these fields:

| Field | Value |
|---|---|
| `_tag` | the kind, a string |
| `annotations` | a table of annotations (§90.10), or nil |
| `checks` | a list of checks (§91), or nil |
| `encoding` | a list of links (§92.3), or nil |
| `context` | the key context, or nil |

The context belongs to a node used as a struct field or a tuple element.
It has `isOptional` (the key may be absent), `constructorDefault` (§94.2)
and `annotations` (the key's annotations, §90.10).

M11 has these kinds:

| `_tag` | Fields | Schemas |
|---|---|---|
| `Declaration` | `typeParameters`, `run` | `declare` (§90.9) |
| `Null` | | `Null`, `Undefined` |
| `Void` | | `Void` |
| `Never` | | `Never` |
| `Unknown` | | `Unknown` |
| `Any` | | `Any` |
| `String` | | `String` |
| `Number` | | `Number` |
| `Boolean` | | `Boolean` |
| `Literal` | `literal` | `Literal` |
| `Arrays` | `elements`, `rest` | `Tuple`, `Array` |
| `Objects` | `propertySignatures`, `indexSignatures` | `Struct`, `Record` |
| `Union` | `types`, `mode` | `Union`, `Literals`, `NullOr` |
| `Suspend` | `thunk` | `suspend` |

A property signature is `{ name = string, type = node }`. An index
signature is `{ parameter = node, type = node }`. `mode` is `"anyOf"` or
`"oneOf"`.

v4 also has `Undefined` (Leffect's `Null` serves, §88.5), `BigInt`,
`Symbol`, `UniqueSymbol`, `ObjectKeyword`, `Enum` and `TemplateLiteral`.
Lua has no bigint or symbol, `Enum` describes TypeScript enums, and
`TemplateLiteral` needs regular expressions. v4's context also has
`isMutable`, for TypeScript's `readonly`. They are left out (§95).

### 88.5 Lua values

JavaScript and Lua values differ, so M11 makes these rules. Each is a
decision of §98 and a row of §14.

**One nil.** JavaScript has `null` and `undefined`; Lua has nil. As in M8
(decision 102), `Schema.Null` and `Schema.Undefined` are one schema. It
accepts nil, and its expected text is `nil` (v4: `null` and `undefined`).
`NullOr`, `UndefinedOr` and `NullishOr` are one function.

**Lists.** A table is a list when its keys are exactly the integers 1 to
n, for some n of 0 or more. Leffect finds this by walking the keys with
`next`. It never reads `#` from input, because `#` of a table with holes
differs between LuaJIT and Lua 5.4. `{}` is the empty list. A table with a
hole, such as `{ "a", nil, "c" }`, is not a list. `Tuple` and `Array`
accept lists only.

**Records.** `Struct` and `Record` accept any table that isn't a non-empty
list. So `{}` is both an empty list and an empty record. v4's objects
reject arrays; Leffect's reject the tables that only `Array` would accept.
A union that holds both kinds picks by this rule (§90.6), so `{ 1, 2 }`
goes to the array member.

**Key order.** A Lua table has no key order, and `pairs` gives different
orders on the two runtimes. Leffect visits keys in one sorted order, the
order `leffect.format` uses (§77.3): strings first, by byte value, then
numbers, ascending, then other keys by their `tostring` text. Struct
fields, record keys and excess keys are visited in this order. v4 uses the
order of declaration or insertion. The order decides which issue
`errors = "first"` reports, and the order of the issues with
`errors = "all"`.

**Paths.** A list index in an issue's path is the Lua index, from 1. v4's
`[0]` is Leffect's `[1]`.

**Strings.** A string's length is its byte count, `#s`. v4 counts UTF-16
code units. The two agree on ASCII text.

**Numbers.** `Number` accepts every Lua number, NaN and the infinities
included, as v4 does. On Lua 5.4, an integer and a float with the same
value are the same number to every schema. Nothing reads `math.type`,
which LuaJIT doesn't have.

### 88.6 Absent values

In JavaScript, a key can be absent, or present with the value `undefined`.
In Lua, a field whose value is nil is absent. So in a struct or a tuple, a
nil field or element is a missing value, and only missing.

The parser passes a private `MISSING` value for a missing field or element
(§89.2). Each node's own parser passes `MISSING` through unchanged. Then:
- if the field's node is optional (`optionalKey`, `optional`), the field
  stays absent;
- if not, the struct reports `MissingKey` at the field's path (§93.1).

A getter can turn `MISSING` into a value, or a value into `MISSING`
(§92.1). That is how defaults work (§94.2).

This gives a case that differs from v4. A required field whose schema
accepts nil, such as `Struct({ a = NullOr(String) })`, rejects `{}` with
`Missing key` at `["a"]`. v4 gives the same for `{}`, and accepts
`{ a: null }`, which Lua can't express. To accept a nil field, make it
optional: `Struct({ a = optional(String) })`.

At the top level, and as a union member's input, nil is a value, not
`MISSING`. So `decodeUnknownSync(Null)(nil)` succeeds with nil, and
`decodeUnknownSync(String)(nil)` fails with `Expected string`.

## 89. Decoding and encoding

### 89.1 Parse options

Every runner takes an options table, or nil. Its fields are v4's:

| Field | Values | Default |
|---|---|---|
| `errors` | `"first"`: stop at the first issue; `"all"`: collect every issue | `"first"` |
| `onExcessProperty` | `"ignore"`: drop keys no field or index signature covers; `"error"`: report them | `"ignore"` |
| `disableChecks` | `true` skips the checks; transformations and defaults still run | `false` |
| `reportInput` | `true` keeps the rejected input on each issue, and messages print it | `false` |

As in v4, a value other than `"all"` means `"first"`, and a value other
than `"error"` means `"ignore"`. v4's `concurrency` option, which parses
the items of a container concurrently, is left out: Leffect parses in
order (§95).

A runner made with options, `decodeUnknownSync(s, options)`, merges them
with the options of each call. A field of the call's options wins. Under
Node, `decodeUnknownSync(P, { errors: "all" })` reports both fields of a
bad `P`, and the same function called with `{ errors: "first" }` reports
one.

### 89.2 How a schema decodes

A parser takes an input and the options, and gives the decoded value or an
issue. To decode an input with a node, the parser does this:
1. If the node has links L1 to Ln (§92.3), it decodes the input with the
   node `Ln.to`, and applies Ln's decode getter. Then it decodes the result
   with `L(n-1).to` and applies its getter, and so on, down to L1's getter.
   If any of these steps fails, the issue becomes
   `Encoding(node, issue, input)`.
2. It decodes the value with the node's own parser: the type check, and
   the children of a container (§90).
3. Unless `disableChecks` is set, it runs the node's checks on the result
   (§91.3). Their issues become `Composite(node, issues, value)`.

A parser given `MISSING` returns `MISSING` (§88.6). Checks skip it. Only a
getter that takes an Option sees it, as `none()` (§92.1).

A parser returns an Exit when it finished without running an effect. It
returns an effect only when a getter, a declaration or a default returns
an effect that isn't an Exit. A container that gets an effect from a child
continues with the next child when that effect finishes, in the same
order. So a schema without such parts decodes without a fiber:
`Effect.runSyncExit` returns an Exit argument unchanged (§8.2). v4 works
the same way (`effectIsExit`). `Effect.succeed`, `Effect.fail` and
`Effect.die` return Exits, as in v4, so a getter or a default that returns
one keeps the parse synchronous.

A Lua error raised in a check, a getter, a declaration or a default
becomes a Die with the error and its traceback, as in `Effect.sync` (§2).
The parse stops. Under Node, a filter that throws `boom` gives a defect
`Error: boom`, not an issue.

Each node's parser is made on its first use, and kept in a weak table, as
v4 caches it. `flip`, `toType` and `toEncoded` keep their results the same
way. This keeps the nodes of a recursive schema finite (§90.8).

v4 also has a compiler registry, with JIT and AOT compilers that turn a
schema into faster code. Leffect has only the parser of this section
(§95).

### 89.3 Encoding

Encoding is decoding with the flipped schema. `Schema.flip(s)` swaps the
two sides of `s`:
- each link's transformation is flipped (its two getters swap, §92.2);
- the chain of links runs the other way;
- the checks of the type side run on the input, the value to encode.

A container (a struct, a tuple, an array, a record, a union or a
declaration) keeps the checks of its encoded side apart, as v4's
`encodingChecks`. `flip` swaps the two sets, so when encoding, the
container's own checks run on the input once its children are encoded.
`toType` merges them back. `toEncoded` keeps a container's checks only
when no node below it has a link or is a suspend. Otherwise a union keeps
none, and the other containers keep only the length checks of §91.4,
which hold on both sides. Under Node, a struct
`{ a = NumberFromString }` checked with a filter on `a > 0` encodes
`{ a = 1 }` to `{ a = "1" }` and rejects `{ a = -1 }` with the filter's
text, and its `toEncoded` accepts `{ a = "x" }`.

So `encodeUnknownExit(s)(x)` is `decodeUnknownExit(flip(s))(x)`. Under
Node, encoding `12` with `NumberFromString` gives `"12"`, and encoding
`"x"` fails with `Expected number`. Encoding `1` with
`decodeTo(String, Number:check(isGreaterThan(2)), t)` fails with
`Expected a value greater than 2`, inside an `Encoding` issue.

Two more functions take one side of a schema:
- `Schema.toType(s)` is the type side: every link removed, at every
  depth. The checks stay. `toType(NumberFromString)` is `Number`.
- `Schema.toEncoded(s)` is the encoded side: `toType(flip(s))`.
  `toEncoded(NumberFromString)` is `String`.

### 89.4 The runners

Each runner takes a schema and options, and returns a function. That
function takes an input and options (§89.1).

| Runner | The function returns |
|---|---|
| `decodeUnknownEffect(s, o)` | an effect that succeeds with the value, or fails with a `SchemaError` |
| `decodeUnknownExit(s, o)` | an Exit of the same |
| `decodeUnknownResult(s, o)` | `Result.succeed(value)`, or `Result.fail(schemaError)` |
| `decodeUnknownOption(s, o)` | `Option.some(value)`, or `Option.none()` |
| `decodeUnknownSync(s, o)` | the value, or raises the `SchemaError` |

`decodeEffect`, `decodeExit`, `decodeResult`, `decodeOption` and
`decodeSync` are the same functions: in v4 they differ only in the type of
their input. `encodeUnknownEffect` to `encodeUnknownSync`, and
`encodeEffect` to `encodeSync`, do the same for encoding (§89.3). v4's
Promise runners are left out: Lua has no Promise.

The effect fails with one `SchemaError` per Fail reason, each holding that
reason's issue, as v4's `fromIssueEffect` does. Die and Interrupt reasons
stay as they are. The other runners run the effect with
`Effect.runSyncExit`:
- `decodeUnknownExit` returns that Exit. A Die stays in it. An effect that
  doesn't finish gives `Die(AsyncFiberError)`, as `runSyncExit` does (§8.2).
- `decodeUnknownResult`, `decodeUnknownOption` and `decodeUnknownSync`
  give their result for a `SchemaError`. For any other cause they raise as
  `Effect.runSync` does: `error(Cause.squash(cause), 0)`. v4 throws a new
  `Error("Sync adapter can only throw schema errors")` with the cause.
- `decodeUnknownSync` raises the `SchemaError` table itself, as v4 throws
  its `SchemaError`. Under Node, the thrown error prints as
  `SchemaError(Expected string)`.

A decode whose result is missing, as when a getter turns the top-level
value into `MISSING` (§92.1), fails with `InvalidValue`: under Node,
`Expected a valid value`.

Each runner checks that `s` is a schema and raises at level 2 otherwise.

### 89.5 `is`, `asserts` and the constructors

- **`Schema.is(s)`** returns a function that tells whether a value is of
  the type side: it decodes with `toType(s)` and default options, and
  returns `true` or `false`. Under Node, `is(NumberFromString)` gives
  `false` for `"1"` and `true` for `1`. A defect raises, as in
  `decodeUnknownOption`.
- **`Schema.asserts(s, input)`** returns nothing when `is(s)(input)`. Else
  it raises the `SchemaError`. v4 throws `Error("Schema validation
  failed")` with the issue as its cause.
- **`s:make(input, options)`** builds a value of the type side. It decodes
  `input` with `toType(s)`, fills the constructor defaults of missing
  fields (§94.2), and runs the checks. It returns the value, or raises the
  `SchemaError`. v4 throws `Error("Schema validation failed")` with the
  issue as its cause. `options` is v4's: `disableChecks` (a boolean) and
  `parseOptions` (§89.1).
- **`s:makeOption(input, options)`** returns `some(value)` or `none()`.
- **`s:makeEffect(input, options)`** returns an effect that succeeds with
  the value, or fails with the issue itself, as v4's does: not a
  `SchemaError`.

Decoding never fills constructor defaults. Under Node, a struct whose
field has one still reports `Missing key` for that field when decoded.

### 89.6 `SchemaError`

`Schema.SchemaError(issue)` returns `{ _tag = "SchemaError", issue = issue }`
with a shared metatable:
- `err.message` is `SchemaIssue.defaultFormatter(issue)` (§93.3). It is
  computed when read, through `__index`, as v4 computes it in a getter. A
  `SchemaError` made by a parse that never shows it costs no formatting.
- `tostring(err)` is `SchemaError(<message>)`, as v4's `toString`.
- `Schema.isSchemaError(u)` is true for a table with this metatable.

`Cause.pretty` names a tagged table with a string `message` by its tag
(§77.1). Under Node, a failed `decodeUnknownEffect` prints
`SchemaError: Expected string`, and Leffect prints the same.
