# The schemas and their checks

Part XI (M11) of the [Leffect specifications](README.md).

## 90. The schemas

Each section gives what the schema accepts, what it decodes to, and its
messages. The messages come from v4 under Node, written for Lua: lists
count from 1 (§88.5), and `nil` stands for `null` and `undefined`. §93.3
says how a message is made from an issue.

### 90.1 Primitives

| Schema | Accepts | Expected text |
|---|---|---|
| `String` | a string | `string` |
| `Number` | a number, NaN and the infinities included | `number` |
| `Boolean` | `true` or `false` | `boolean` |
| `Null`, `Undefined` | nil | `nil` |
| `Void` | any value, and decodes it to nil | `void` |
| `Never` | no value | `never` |
| `Unknown` | any value, unchanged | `unknown` |
| `Any` | any value, unchanged | `any` |

A rejected value gives `InvalidType` (§93.1). Under Node,
`decodeUnknownSync(String)(1)` fails with `Expected string`, and with
`reportInput` with `Expected string, got 1`. For nil, Leffect prints
`Expected string, got nil`, where v4 prints `got null` or
`got undefined`.

### 90.2 Literals

- **`Schema.Literal(value)`** accepts the values equal (`==`) to `value`,
  which must be a string, a number or a boolean. Its expected text is the
  value's `leffect.format` text: `"a"`, `1`, `true`. Under Node,
  `Literal("a")` rejects `"b"` with `Expected "a"`. A number that isn't
  finite raises at level 2, as v4 throws
  `A numeric literal must be finite, got NaN`.
- **`Schema.Literals(values)`** is a union (§90.6) of one `Literal` per
  value. Under Node, `Literals({ "a", "b" })` rejects `"c"` with
  `Expected "a" | "b"`.

### 90.3 Struct

**`Schema.Struct(fields)`** describes a table with named fields. `fields`
maps string names to schemas. A name that isn't a string, or a value that
isn't a schema, raises at level 2.

To decode an input, the struct does this:
1. If the input isn't a table, or is a non-empty list (§88.5), it fails
   with `InvalidType`: `Expected object`.
2. With `onExcessProperty = "error"`, each key of the input that isn't a
   field name is excess, in sorted order (§88.5). It gives
   `UnexpectedKey` at the key's path. v4 checks excess keys before the
   fields, and so does Leffect.
3. It decodes each field, in sorted name order. The field's value is
   `input[name]`, read with plain indexing, so `__index` counts, as v4's
   `in` counts inherited keys. A nil value is `MISSING` (§88.6). A field
   that fails gives its issue at the field's path. A field that decodes to
   `MISSING` is left out if it is optional, and gives `MissingKey` if not.
4. With `errors = "first"`, the first issue ends the decode. With `"all"`,
   it collects every issue. The issues become one `Composite`.
5. Else it succeeds with a new table that holds the decoded fields. The
   input's other keys and its metatable are not copied.

Under Node, with `P = Struct({ a = String, b = Number })`:
- `{ a = 1, b = "x" }` fails with `Expected string\n  at ["a"]`, and with
  `errors = "all"` with `Expected string\n  at ["a"]\nExpected number\n  at ["b"]`;
- `{}` fails with `Missing key\n  at ["a"]`;
- `1` and `{ 1 }` fail with `Expected object`;
- `{ a = "x", b = 1, c = 2 }` decodes to `{ a = "x", b = 1 }`; with
  `onExcessProperty = "error"` it fails with
  `Expected no excess property\n  at ["c"]`, and with `reportInput` too,
  with `Unexpected key with value 2\n  at ["c"]`;
- `Struct({ a = Struct({ b = Array(Number) }) })` with
  `{ a = { b = { 1, "x" } } }` fails with
  `Expected number\n  at ["a"]["b"][2]` (v4: `[1]`).

**The empty struct**, `Struct({})`, accepts any value but nil, unchanged,
as v4's accepts any value but `null` and `undefined`. Its expected text is
`object | array`.

### 90.4 Tuple and Array

- **`Schema.Tuple(elements)`** describes a list with one schema per
  position. `elements` is a list of schemas.
- **`Schema.Array(value)`** describes a list whose items all have the
  schema `value`.

To decode an input, they do this:
1. If the input isn't a list (§88.5), it fails with `InvalidType`:
   `Expected array`.
2. A tuple decodes each element `i` from 1 to the number of elements. An
   index past the input's end is `MISSING`. An optional element that is
   missing is left out. A required one gives `MissingKey` at `[i]`.
3. An array decodes each item from 1 to the input's length.
4. A tuple reports each item past its elements as `UnexpectedKey`, after
   the elements, whatever `onExcessProperty` says, as v4 does.
5. The issues and the result follow steps 4 and 5 of §90.3. The result is
   a new list.

Under Node:
- `Tuple({ String, Number })` rejects `{ "a" }` with `Missing key\n  at [2]`,
  and `{ "a", 1, true }` with `Expected no excess property\n  at [3]`;
- `Array(Number)` rejects `{ 1, "x", "y" }` with `Expected number\n  at [2]`,
  and with `errors = "all"` also at `[3]`;
- `Array(Number)` rejects `{ a = 1 }` with `Expected array`;
- `Tuple({ String, optionalKey(Number) })` decodes `{ "a" }` to `{ "a" }`.

A required element after an optional one raises at level 2, as v4 throws
TypeScript's error 1257.

### 90.5 Record

**`Schema.Record(key, value)`** describes a table whose keys all have the
schema `key` and whose values all have the schema `value`.

A key schema is `String`, `Number`, a `Literal`, `Literals`, or a union of
these, with or without checks. As in v4:
- A literal key is a required field. Under Node,
  `Record(Literals({ "a", "b" }), Number)` rejects `{ a = 1 }` with
  `Missing key\n  at ["b"]`.
- Any other key schema selects keys of the input: `String` the string
  keys, `Number` the number keys, each only if it passes the key schema's
  checks, and a union the keys its members select. Each selected key, in
  sorted order, is decoded with the key schema, and its value with
  `value`. A failure gives its issue at the key's path.
- A key that nothing selects is excess: dropped, or reported with
  `onExcessProperty = "error"`. Under Node,
  `Record(String:check(isMinLength(2)), Number)` decodes `{ a = 1 }` to
  `{}`, and with `"error"` rejects it with
  `Expected no excess property\n  at ["a"]`.

Any other key schema raises at level 2, as v4 throws
`Invalid index signature parameter Boolean`. So does an index signature
whose value schema is optional (`optionalKey` or `optional`): a key a
record doesn't select is already allowed to be absent.

In v4 every key is a string, and a `Number` key schema selects the string
keys that read as numbers. A Lua key can be a number, so `Number` selects
number keys: `Record(Number, String)` decodes `{ [1] = "a", x = "b" }` to
`{ [1] = "a" }`, as v4 decodes `{ 1: "a", x: "b" }` to `{ "1": "a" }`. A
table whose keys are 1 to n is a list, and `Record` rejects it, as any
object schema does (§88.5). Decode it with `Array`.

### 90.6 Union

**`Schema.Union(members, options)`** accepts a value that one of its
members accepts. `members` is a list of schemas. `options.mode` is
`"anyOf"`, the default, or `"oneOf"`.

To decode an input, the union does this:
1. It picks the candidates: the members that can accept the input (below).
   With none, it fails with `AnyOf(node, {}, input)`, whose message is
   `Expected <the union's expected text>`.
2. With one candidate, it decodes with it. A failure becomes
   `AnyOf(node, { issue }, input)`.
3. With several, it decodes with each, in member order. In `"anyOf"` mode
   the first success wins, and later members aren't tried. In `"oneOf"`
   mode it tries all of them, and a second success fails with
   `OneOf(node, successes, input)`. When all fail, the issues become
   `AnyOf(node, issues, input)`.

**Candidates.** The rules are v4's `getCandidateIndex`, with Lua's kinds
of value:
- The input's kind is its `type`, but a table is `array` when it is a
  non-empty list, `object` when it isn't a list, and both when it is `{}`.
- A member's kinds come from its encoded side: `Null` nil, `String`
  string, `Number` number, `Boolean` boolean, a `Literal` the type of its
  value, `Tuple` and `Array` array, `Struct` and `Record` object, the
  empty struct every kind but nil, a union its members' kinds. `Never` is
  never a candidate. A declaration, `Void`, `Unknown`, `Any`, a suspend,
  and a member with a middleware link take every kind.
- A member's tags are its required fields, or required tuple elements,
  whose schema is a `Literal`. A union member's tags are the tags all its
  members share. A member with tags is discriminated.
- A member without tags is a candidate when its kinds hold the input's
  kind. A `Literal` member is one only when it equals the input, unless
  the union has discriminated members.
- For a table input, discriminated members are picked by their tags. If
  every discriminated member has a tag at one key, and the input has a
  value there, the candidates are those whose tag equals it, or none.
  Else they are the members with a tag the input matches. Then any
  candidate with a tag that the input has with another value is dropped.
  In Lua, a key is present when its value isn't nil.
- The candidates keep member order.

**Expected text.** A union's expected text is its `expected` annotation if
it has one, `never` with no members, or its members' texts joined by
` | `, each once. Each member's text comes from its encoded side:
- a struct with literal fields gives `{ "_tag": "A", ... }`: each literal
  field as `"name": text`, with `?` after the name of an optional one;
- a tuple with literal elements gives `[ "a", ... ]`, with `?` after an
  optional one;
- any other member gives its expected text (§93.3).

v4 writes `readonly` before these: `{ readonly "_tag": "A", ... }`. Lua
has no read-only tables, so Leffect doesn't (§14).

Under Node:
- `Union({ String, Number })` rejects `true` with `Expected string | number`,
  and with `reportInput` with `Expected string | number, got true`;
- with `A = Struct({ _tag = Literal("A"), a = String })` and `B` alike with
  `b = Number`, `Union({ A, B })` rejects `{ _tag = "C" }`, `{}` and `1`
  with `Expected { "_tag": "A", ... } | { "_tag": "B", ... }`, and
  `{ _tag = "A", a = 1 }` with `Expected string\n  at ["a"]`;
- `Union({ Struct({ a = String }), Struct({ b = Number }) })` tries both
  members on `{ a = 1 }`, and fails with
  `Expected string\n  at ["a"]\nMissing key\n  at ["b"]`;
- `Union({ String:check(isMinLength(2)), Number })` rejects `"a"` with
  `Expected a value with a length of at least 2`;
- `Union({ Literal("x"), Struct({ a = String }) })` rejects `"y"` with
  `Expected "x" | object`;
- `Union({})` rejects `1` with `Expected never`;
- `Union({ String, String:check(isMinLength(1)) }, { mode = "oneOf" })`
  rejects `"ab"` with `Expected exactly one member to match`, and with
  `reportInput` with `Expected exactly one member to match the input "ab"`;
- `Union({ Struct({ a = optionalKey(String) }), Array(Number) })` decodes
  `{ 1, 2 }` with the array member.

### 90.7 NullOr, optional and optionalKey

- **`NullOr(s)`**, **`UndefinedOr(s)`** and **`NullishOr(s)`** are one
  function: `Union({ s, Null })` (§88.5). Under Node, `NullOr(String)`
  rejects `1` with `Expected string | null`, and `NullishOr(String)` with
  `Expected string | null | undefined`. Leffect prints
  `Expected string | nil` for all three.
- **`optionalKey(s)`** is `s` marked optional. As a struct field or a
  tuple element, it may be missing (§88.6). When `s` has links, the last
  link's `to` is marked too, so the encoded side may be missing as well.
  Elsewhere it changes nothing: `optionalKey(String)` rejects a top-level
  nil with `Expected string`, as in v4.
- **`optional(s)`** is `optionalKey(NullOr(s))`, as v4's is
  `optionalKey(Union([s, Undefined]))`. As a field it accepts the same
  tables as `optionalKey(s)`, since a Lua table can't hold a nil field.
  The two differ in messages and at the top level: under Node,
  `Struct({ a = optional(String) })` rejects `{ a = 1 }` with
  `Expected string | nil\n  at ["a"]` (v4: `string | undefined`), and
  `optional(String)` accepts a top-level nil.

### 90.8 suspend

**`Schema.suspend(f)`** is the schema that `f()` returns. `f` is called
when the schema is first used, and its result is kept. It makes recursive
schemas:

```lua
local Tree
Tree = Schema.Struct({
  v = Schema.Number,
  kids = Schema.Array(Schema.suspend(function() return Tree end)),
})
```

Under Node, a bad `v` two levels down fails with
`Expected number\n  at ["kids"][0]["kids"][0]["v"]`. Leffect prints
`[1]` for `[0]`. Checks can't be added to a suspend: `check` raises at
level 2, as v4 throws `Cannot add checks to Suspend`. In a union, a
suspend is a candidate for every kind. Its expected text is its schema's.

### 90.9 declare

**`Schema.declare(is, annotations)`** describes values that a function
recognizes, such as functions or userdata. It accepts a value, unchanged,
when `is(value)` is true, and gives `InvalidType` otherwise.
`annotations.expected` names the type in messages. Under Node, a
declaration with `expected = "a function"` rejects `1` with
`Expected a function`. Without it, the message is `Expected <Declaration>`.
In a union, a declaration is a candidate for every kind.

`declareConstructor`, for declarations with type parameters, is below the
cut line (§94.5).

### 90.10 Annotations

- **`Schema.annotate(s, annotations)`** merges `annotations` into the
  node's annotations. When the node has checks, they go into the last
  check's annotations instead, as in v4. So
  `String:check(isMinLength(2)):annotate({ message = "m" })` changes the
  check's message, not the message for a value that isn't a string.
- **`Schema.annotateKey(s, annotations)`** merges `annotations` into the
  annotations of the key context (§88.4), which belong to `s` as a field.

M11 reads these keys:

| Key | Read from | Effect |
|---|---|---|
| `identifier` | a node | the node's expected text: `Expected MyStr` |
| `expected` | a check, an `InvalidValue`, a union, a declaration | the expected text |
| `message` | a node, a check, an issue | replaces the issue's message |
| `messageMissingKey` | a key | replaces `Missing key` |
| `messageUnexpectedKey` | a node | replaces the excess-key message |

`expected` on a primitive changes nothing: under Node,
`String:annotate({ expected = "text" })` still rejects `1` with
`Expected string`. Other keys, such as `title`, `description`, `examples`
and `default`, are kept and not read. v4 reads them for JSON Schema and
documentation (§95). §93.4 says where a message is looked for.

## 91. Checks

A check is a filter or a group of filters. It runs on a decoded value and
can reject it with an issue.

### 91.1 `makeFilter`

**`Schema.makeFilter(f, annotations, abort)`** makes a filter.
`f(value, ast, options)` returns one of these:

| Result | Meaning |
|---|---|
| nil or `true` | the value passes |
| `false` | `InvalidValue(nil, value)` |
| a string | `InvalidValue({ message = s }, value)` |
| an issue (§93.1) | that issue |
| `{ path = keys, issue = x }` | `Pointer(keys, x)`, where a string `x` becomes `InvalidValue({ message = x }, value)` |
| a list of the above | none: the value passes; one: that one; more: `Composite(ast, issues, value)` |

An issue is told apart by its metatable, a pointer entry by its `path`
field, and any other table is a list. `annotations` sets the filter's
`expected` text and `message` (§90.10). When `abort` is true, a failure of
this filter stops the checks after it, even with `errors = "all"`.

Under Node, on `String`:
- a filter that returns `false` rejects `"a"` with `Expected <filter>`,
  and with `reportInput` with `Expected <filter>, got "a"`;
- with `{ expected = "a thing" }`, the message is `Expected a thing`, and
  with `{ message = "nope" }`, it is `nope`;
- a filter that returns `"too short"` gives `too short`;
- a filter that returns `{ "e1", "e2" }` gives `e1\ne2`;
- on `Struct({ a = String })`, a filter that returns
  `{ path = { "a" }, issue = "bad a" }` gives `bad a\n  at ["a"]`.

### 91.2 Filter methods and groups

- **`filter:annotate(annotations)`** returns the filter with the
  annotations merged.
- **`filter:abort()`** returns the filter, aborting.
- **`filter:and_(other, annotations)`** returns a group of the two.
- **`Schema.makeFilterGroup(checks, annotations)`** returns a group: its
  checks run in order as one check. A failure inside a group reports the
  member filter that failed, with that filter's text and message. The
  group's own annotations don't show in messages: under Node,
  `makeFilterGroup({ isMinLength(3), isPattern("^a") }, { expected =
  "a good string" })` still reports both members' texts. An empty list
  raises at level 2.

A filter is a table with `_tag = "Filter"`, a group one with
`_tag = "FilterGroup"`.

### 91.3 Running checks

**`Schema.check(s, c1, c2, ...)`** adds the checks after the node's
checks, and raises at level 2 when given none. They run on the decoded value, after the type check, and for a
container after its children succeed: a struct's check doesn't run when a
field fails, as under Node.

With `errors = "first"`, the first check that fails stops the checks.
With `"all"`, they all run, unless an aborting filter fails. Each failure
gives `Filter(filter, issue, value)`, and the failures together give
`Composite(node, issues, value)`. `disableChecks` skips them. When
encoding, the checks of the type side run on the input (§89.3).

Under Node, `String:check(isMinLength(3), isPattern("^a"))` rejects `"b"`
with `Expected a value with a length of at least 3`, and with
`errors = "all"` adds `\nExpected a string matching ...`. With
`isMinLength(3):abort()` first, `"all"` gives the first line only.

### 91.4 The filters

| Filter | Passes when | Expected text |
|---|---|---|
| `isMinLength(n)` | its length is at least `n` | `a value with a length of at least <n>` |
| `isMaxLength(n)` | its length is at most `n` | `a value with a length of at most <n>` |
| `isBetweenLength(a, b)` | its length is from `a` to `b` | `a value with a length between <a> and <b>`; `a value with a length of <a>` when `a == b` |
| `isNonEmpty()` | its length is at least 1 | `a value with a length of at least 1` |
| `isPattern(p)` | `string.find(v, p)` | `a string matching the pattern <p>` |
| `isTrimmed()` | `v` has no whitespace (`%s`) at either end | `a string with no leading or trailing whitespace` |
| `isGreaterThan(n)` | `v > n` | `a value greater than <n>` |
| `isGreaterThanOrEqualTo(n)` | `v >= n` | `a value greater than or equal to <n>` |
| `isLessThan(n)` | `v < n` | `a value less than <n>` |
| `isLessThanOrEqualTo(n)` | `v <= n` | `a value less than or equal to <n>` |
| `isBetween(o)` | `o.minimum <= v <= o.maximum`, strict at a bound marked `exclusiveMinimum` or `exclusiveMaximum` | `a value between <min> and <max>`, with ` (excluded)` after an excluded bound |
| `isInt()` | `v` is finite, `v == floor(v)`, and `abs(v) <= 2^53 - 1` | `an integer` |
| `isFinite()` | `v` isn't NaN or infinite | `a finite number` |

These rules apply to the table:
- `<n>` is the number's `leffect.format` text (§66.4): `1.5`, `1e+21`,
  and `0` for `-0`, as v4's `format` gives. The two differ at the
  extremes. JavaScript writes whole numbers below 1e21 in full, where
  Leffect writes an exponent from about 1e16: under Node,
  `isGreaterThan(1e20)` gives `a value greater than 100000000000000000000`,
  and Leffect gives `a value greater than 1e+20`. Below 1e-4, JavaScript
  writes `0.00001` and `1e-7`, and Leffect `1e-05` and `1e-07`. §14 has a
  row.
- A length is the byte count of a string, or the length of a list, found
  by a key scan (§88.5), never by `#`. Any other value fails a length
  filter, a table that isn't a list included, as in v4, where such a value
  has no `length`. A length filter takes a finite number, floors it, and
  uses 0 for a negative one, as v4's `normalizeCardinality`. A number that
  isn't finite raises at level 2.
- `isPattern` takes a Lua pattern. `string.find(v, p)` finds it anywhere,
  unless it starts with `^`. `<p>` is the pattern as given, unquoted, as
  v4 prints the RegExp's source: `a string matching the pattern ^a`. v4
  takes a RegExp and prints `a string matching the RegExp <source>`
  (§14).
- The comparisons order numbers as v4's `Order.Number` does: NaN is less
  than every other number. So `isLessThan` and `isLessThanOrEqualTo`
  accept NaN, and `isGreaterThan`, `isGreaterThanOrEqualTo` and
  `isBetween` reject it, as under Node. A bound that isn't a finite number
  raises at level 2, as v4 throws `Expected a finite number`.
- `isInt` is v4's `Number.isSafeInteger`. It goes by value, so a Lua 5.4
  float such as `2.0` is an integer.
- Each filter takes optional annotations last, merged over its own:
  `isMinLength(2, { message = "short!" })` gives `short!`.
- A filter fails a value of a type it doesn't take: the comparisons fail
  a value that isn't a number, and `isPattern` and `isTrimmed` one that
  isn't a string. v4 differs at the edges: its `Order.Number` puts a
  string above every number, its RegExp reads a number as its text, and
  its `trim` throws on a number (§14).
- `isPattern` checks its pattern when made, and raises at level 2 for a
  malformed one.

Under Node, the texts are those of the table, for example
`Expected a value between 1 (excluded) and 5 (excluded)` and
`Expected a value greater than 1e+21`.

### 91.5 `Int`, `Finite` and `NonEmptyString`

| Schema | Is |
|---|---|
| `Int` | `Number:check(isInt())` |
| `Finite` | `Number:check(isFinite())` |
| `NonEmptyString` | `String:check(isNonEmpty())` |

Under Node, `Int` rejects `1.5` and `2^53` with `Expected an integer`,
`Finite` rejects NaN with `Expected a finite number`, and
`NonEmptyString` rejects `""` with
`Expected a value with a length of at least 1`.
