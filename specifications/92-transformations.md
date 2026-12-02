# Transformations, issues and messages

Part XI (M11) of the [Leffect specifications](README.md).

## 92. Transformations

A transformation turns a value of one schema into a value of another, and
back. It is a pair of getters: `decode` from the encoded side to the type
side, and `encode` the other way.

### 92.1 Getters

**SchemaGetter** makes getters. A getter is a table with a `_tag` and a
function `transform`, called with a dot, and a shared metatable:
`SchemaGetter.isGetter(u)` tests it, as `isTransformation` does for
transformations (§92.2). It is one of five kinds:

| Kind | Made by | `transform` takes | `transform` returns |
|---|---|---|---|
| `Passthrough` | `passthrough()` | | (the value passes unchanged, `MISSING` included) |
| `Transform` | `transform(f)` | a value | the new value |
| `TransformOptional` | `transformOptional(f)` | an Option | an Option |
| `TransformEffect` | `transformEffect(f)` | a value and the parse options | an effect of the new value, failing with an issue |
| `TransformOptionalEffect` | `transformOptionalEffect(f)` | an Option and the parse options | an effect of an Option, failing with an issue |

`Transform` and `TransformEffect` pass `MISSING` through without calling
`f`. The Optional kinds see `MISSING` as `none()`, and a result of
`none()` gives `MISSING` (§88.6). A value of nil is `some(nil)`, not
`none()`.

These getters are built on the five, as in v4:
- `succeed(v)` gives `some(v)` for any input.
- `fail(f)` fails with the issue `f(option, options)`.
- `forbidden(message)` fails with
  `Forbidden({ message = message(option) }, value)`. `forbiddenEncoding`
  is `forbidden` with the message `Encoding is not supported`.
- `omit()` gives `none()` for any input: the value becomes `MISSING`.
- `withDefault(effect)` gives the effect's value for `none()` or
  `some(nil)`, and passes any other value.
- `required(annotations)` fails with `MissingKey(annotations)` for
  `none()`.
- `Number()` turns a string into a number by the grammar of JavaScript's
  `Number(s)`, once the whitespace (`%s`) at both ends is removed:
  - an empty string gives 0;
  - `Infinity`, with an optional sign, gives plus or minus infinity;
  - `0b`, `0o` or `0x` (or `0B`, `0O`, `0X`) with their digits gives that
    integer, with no sign;
  - a decimal numeral gives its value, `-0` included: an optional sign,
    digits with an optional point, and an optional exponent;
  - anything else gives NaN.

  `tonumber` alone isn't enough: it differs between the runtimes (LuaJIT
  reads `inf`, `nan` and `0b1`, and Lua 5.4 reads `-0` as the integer 0),
  and it reads Lua's hexadecimal floats and signed hexadecimal, which
  JavaScript doesn't. Under Node, `"-0x10"`, `"0x1p4"` and `"1_000"` give
  NaN, and `"0b1"` gives 1.

  A value that isn't a string: a number gives itself, a boolean 1 or 0,
  and anything else NaN, nil included (JavaScript's `Number(undefined)`;
  its `Number(null)` is 0).
- `String()` turns a value into a string: a number gives its
  `leffect.format` text (`"12"`, `"1.5"`, `"NaN"`, `"Infinity"`,
  `"1e+21"`), which is JavaScript's `String(n)` except at the extremes
  (§91.4); a string is unchanged; any other value gives `tostring(v)`.
- `trim()` removes the whitespace (`%s`) at both ends of a string.
  JavaScript's `trim` also removes Unicode spaces.

### 92.2 Transformations

**SchemaTransformation** makes transformations:
- **`Transformation(decode, encode)`** returns
  `{ _tag = "Transformation", decode = decode, encode = encode }` with a
  shared metatable. `t:flip()` returns `Transformation(t.encode, t.decode)`.
- **`makeTransformation({ decode = g1, encode = g2 })`** returns a
  Transformation of the two getters. A Transformation is returned
  unchanged.
- **`isTransformation(u)`** tests the metatable.
- **`transform({ decode = f, encode = g })`**,
  **`transformEffect({ decode = f, encode = g })`** and
  **`transformOptional({ decode = f, encode = g })`** wrap `f` and `g` in
  the SchemaGetter function of the same name.
- **`passthrough()`** passes both ways.
- **`numberFromString`** decodes with `SchemaGetter.Number()`. It encodes
  with `SchemaGetter.String()`, except that `-0` encodes to `"-0"`, as in
  v4.
- **`trim()`** is `Transformation(SchemaGetter.trim(),
  SchemaGetter.passthrough())`.

v4 also has middleware, which transforms the whole decode effect, for
`catchDecoding` and its relatives. It is left out (§95).

### 92.3 `decodeTo` and `encodeTo`

- **`Schema.decodeTo(from, to, transformation)`** is a schema whose
  encoded side is `from` and whose type side is `to`. It decodes with
  `from`, applies `transformation.decode`, and decodes the result with
  `to`. It encodes the other way, with `transformation.encode`.
  `transformation` is a Transformation, a `{ decode = g1, encode = g2 }`
  table of getters, or nil, which passes both ways.
- **`Schema.encodeTo(s, to, transformation)`** is the schema whose type
  side is `s` and whose encoded side is `to`: `decodeTo(to, s,
  transformation)`. It is v4's `encodeTo(to, transformation)(s)`.

In the AST, the result of `decodeTo` is `to`'s node with one more link,
`{ to = from.ast, transformation = t }`, after its links, as v4's
`appendTransformation` makes it. Decoding starts at the last link (§89.2),
so it decodes with `from` first.

Under Node, with `Len = String:decodeTo(Number, SchemaTransformation.transform({
decode = function(s) return #s end, encode = function(n) return
string.rep("x", n) end }))`:
- `Len` decodes `"abc"` to 3, and encodes 2 to `"xx"`;
- with `Number:check(isGreaterThan(2))` as `to`, decoding `"ab"` fails
  with `Expected a value greater than 2`, and encoding 1 fails with the
  same text inside an `Encoding` issue.

Under Node, a `transformEffect` whose decode fails:
- with `InvalidValue({ message = "not ok" })` gives `not ok`;
- with `InvalidValue(nil, input, options)` gives `Expected a valid value`,
  and with `reportInput` `Invalid data "no"`;
- as a struct field, gives `Expected a valid value\n  at ["a"]`.

A getter that raises a Lua error gives a defect (§89.2), and so does a
`transformEffect` getter that returns something other than an effect, or
an Optional getter that returns something other than an Option. With an encode
getter `forbidden(function() return "cannot encode" end)`, encoding fails
with `cannot encode`, and with `forbiddenEncoding` with
`Encoding is not supported`.

### 92.4 Ready-made transformed schemas

| Schema | Is |
|---|---|
| `NumberFromString` | `S:decodeTo(Number, SchemaTransformation.numberFromString)`, where `S` is `String:annotate({ expected = "a string that will be decoded as a number" })` |
| `FiniteFromString` | `S:decodeTo(Finite, SchemaTransformation.numberFromString)`, where `S` is `String` with `expected = "a string that will be decoded as a finite number"` |
| `Trimmed` | `String:check(isTrimmed())` |
| `Trim` | `S:decodeTo(Trimmed, SchemaTransformation.trim())`, where `S` is `String` with `expected = "a string that will be decoded as a trimmed string"` |

`isTrimmed()` is in §91.4. The `expected` annotations are v4's. They
don't change messages (§90.10): `NumberFromString` still rejects 1 with
`Expected string`.

Under Node:
- `NumberFromString` decodes `"12"` to 12, `"abc"` to NaN, `""` to 0,
  `" 1 "` to 1, `"1e3"` to 1000, `"0x10"` to 16, and `"Infinity"` to
  infinity. It rejects 1 with `Expected string`, inside an `Encoding`
  issue.
- It encodes 12 to `"12"`, 1.5 to `"1.5"`, NaN to `"NaN"` and `-0` to
  `"-0"`, and rejects `"x"` with `Expected number`.
- `FiniteFromString` rejects `"abc"` with `Expected a finite number`.
- `Trim` decodes `"  a "` to `"a"` and rejects 1 with `Expected string`.
  Encoding `"  a "` fails with
  `Expected a string with no leading or trailing whitespace`, because the
  type side's check runs on the input (§89.3).

## 93. Issues and messages

### 93.1 Issue kinds

**SchemaIssue** makes issues. An issue is a table with a `_tag` and the
fields below, with a shared metatable. `SchemaIssue.isIssue(u)` tests the
metatable.

| Kind | Made by | Fields | Means |
|---|---|---|---|
| `InvalidType` | `InvalidType(ast, input, options)` | `ast` | the value has the wrong type |
| `InvalidValue` | `InvalidValue(annotations, input, options)` | `annotations` | a check or a getter rejected the value |
| `MissingKey` | `MissingKey(annotations)` | `annotations` | a required field or element is missing |
| `UnexpectedKey` | `UnexpectedKey(ast, input, options)` | `ast` | a key or item that nothing describes |
| `Forbidden` | `Forbidden(annotations, input, options)` | `annotations` | a forbidden getter ran |
| `OneOf` | `OneOf(ast, successes, input, options)` | `ast`, `successes` | a `"oneOf"` union matched more than once |
| `Filter` | `Filter(filter, issue, input, options)` | `filter`, `issue` | a check failed |
| `Encoding` | `Encoding(ast, issue, input, options)` | `ast`, `issue` | a step of a link failed |
| `Pointer` | `Pointer(path, issue)` | `path`, `issue` | an issue at a field, an element or a key |
| `Composite` | `Composite(ast, issues, input, options)` | `ast`, `issues` | the issues of a container, or of its checks |
| `AnyOf` | `AnyOf(ast, issues, input, options)` | `ast`, `issues` | no union member matched |

The first six are leaves. `successes` holds the nodes of the members that
matched. `path` is a list of keys. `issues` is a list, empty only in an
`AnyOf` with no candidates.

### 93.2 Reported input

When `options.reportInput` is true, a constructor that takes an input and
the options keeps the input: the issue gets `input`, and `hasInput = true`.
v4 tests `"input" in issue`. A Lua table can't hold a nil input, so
Leffect marks it. `SchemaIssue.hasInput(issue)` returns `hasInput`. The
parser never reports `MISSING`. An issue made by user code keeps its input
only if the code passes the options on, as in v4.

### 93.3 The default formatter

`SchemaIssue.makeFormatterDefault()` returns a function from an issue to
a string. `SchemaIssue.defaultFormatter` is one such function. It formats
an issue with an empty path and no override, by these rules:
- `Filter`: its issue, with the override if there is one, else with the
  filter's message (below) as the override.
- `Encoding`: its issue, with the same override.
- `Pointer`: its issue, with the path extended by `[key]` for each key of
  `path`. A key prints as its `leffect.format` text: `["a"]`, `[2]`.
- `Composite`, and `AnyOf` with issues: the texts of its issues, joined by
  `\n`.
- `AnyOf` with no issues: the override, else its own message (§93.4),
  else `Expected <the union's expected text>`.
- A leaf: the override, else its own message, else:
  - `InvalidType`: `Expected <the node's expected text>`;
  - `InvalidValue`: `Expected <its expected annotation>` if it has one;
    else `Invalid data <input>` with a reported input; else
    `Expected a valid value`;
  - `MissingKey`: `Missing key`;
  - `UnexpectedKey`: `Unexpected key with value <input>` with a reported
    input, else `Expected no excess property`;
  - `Forbidden`: `Forbidden operation`;
  - `OneOf`: `Expected exactly one member to match the input <input>` with
    a reported input, else `Expected exactly one member to match`.
- The texts `Expected <text>` that name an expected text, for an
  `InvalidType`, an `InvalidValue`, an `AnyOf` and a filter, get
  `, got <input>` when their issue has a reported input. A message from an
  annotation never does.
- `<input>` is the input's `leffect.format` text: `1`, `"ab"`, `{"a":1}`,
  `nil`.
- For a leaf, or an `AnyOf` with no issues, whose path isn't empty, the
  text is `<message>\n  at <path>`. A `Composite`'s text is only its
  issues' texts, each with its own path.
- An override passes down to every issue below it. Under Node, a filter
  with `{ message = "M" }` that returns `{ "e1", "e2" }` gives `M\nM`.

**A filter's message** is the filter's own message, or else its issue's
own message (§93.4). If neither exists and its issue is an
`InvalidValue`, it is `Expected <text>`. The text is the `InvalidValue`'s
`expected` annotation, or else the check's text:
- the check's `expected` annotation;
- else `<filter>` for a filter;
- else, for a group, its members' texts joined by ` & `.

Else the filter has no message, and its issue is formatted.

**A node's expected text** is its `identifier` annotation, read from its
last check's annotations when it has checks (§90.10). Else it comes from
its kind:
- the primitives: the table of §90.1;
- `Literal`: its value's text;
- `Arrays`: `array`;
- `Objects`: `object`, or `object | array` when it has no fields and no
  index signatures;
- `Union`: §90.6;
- `Suspend`: its schema's text;
- `Declaration`: its `expected` annotation, or `<Declaration>`.

### 93.4 Messages from annotations

An issue's own message replaces the formatter's text. It is looked for in
these places:
- `Pointer` and `Composite`: none;
- `Encoding`: its issue's own message;
- `Filter`: its filter's annotations;
- `InvalidValue`, `MissingKey` and `Forbidden`: their `annotations`;
- `InvalidType`, `UnexpectedKey`, `OneOf` and `AnyOf`: their node's
  annotations. The checks' annotations don't count here.

The key is `messageMissingKey` for `MissingKey`, `messageUnexpectedKey`
for `UnexpectedKey`, and `message` for the others. Only a string counts.

Under Node:
- `String:annotate({ message = "custom" })` rejects 1 with `custom`.
- `String:annotate({ identifier = "MyStr" })` rejects 1 with
  `Expected MyStr`. A struct with `identifier = "Person"` rejects 1 with
  `Expected Person`.
- `Struct({ a = String:annotateKey({ messageMissingKey = "need a" }) })`
  rejects `{}` with `need a\n  at ["a"]`.
- `Struct({ a = String }):annotate({ messageUnexpectedKey = "no extra" })`
  with `onExcessProperty = "error"` rejects `{ a = "x", b = 1 }` with
  `no extra\n  at ["b"]`.
- A `message` on a struct replaces `Expected object` for 1, but not its
  fields' issues: `{ a = 1 }` still gives `Expected string\n  at ["a"]`.
- A `message` on `Union({ String, Number })` replaces
  `Expected string | number`, but not a member's issue.

v4's Standard Schema formatter, and the hooks that change leaf and check
messages, are left out (§95).
