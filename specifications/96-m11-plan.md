# M11 specs, implementation order and decisions

Part XI (M11) of the [Leffect specifications](README.md).

## 96. Specs for M11

Write these before the code. They go in new files:
- `spec/schema_spec.lua` (§88, §90);
- `spec/schema_parser_spec.lua` (§89);
- `spec/schema_check_spec.lua` (§91);
- `spec/schema_transformation_spec.lua` (§92);
- `spec/schema_issue_spec.lua` (§93);
- `spec/schema_more_spec.lua` (§94).

Every existing spec stays unchanged.

**Ground truth.** As in M7 to M10 (decisions 97, 109, 124 and 137): run
each case under Node against `effect@4.1.5`, and write v4's results into
the spec, adapted by the rules of §88.5. The draft's results come from
`%TEMP%/v4scripts/schema.mjs` and `schema2.mjs` (output in `schema.out`
and `schema2.out`). Where v4 and this design disagree, v4 wins, and the
design is corrected first. The Lua-only cases (lists, nil fields, the key
order, paths from 1, byte lengths) come from this design.

**Messages.** Specs compare the whole text of `SchemaError.message`, and
the issue's tree for the cases where §89 to §93 name the kinds.

**The model** (§88)
- `isSchema`; each method of §88.3 equals its function; a combinator
  returns a new schema, and `annotate` and `check` keep the fields of
  §88.3.
- The argument checks raise at level 2 with the function's name.
- Lists: `{}`, `{ 1, 2 }`, `{ 1, nil, 3 }`, `{ [2] = 1 }` and
  `{ 1, x = 1 }` against `Array(Number)` and
  `Struct({ x = optional(Number) })`. A table with a hole gives
  `Expected array` on both runtimes.
- The key order: `Struct({ z = String, a = String })` rejects `{}` with
  `Missing key\n  at ["a"]` (v4: `["z"]`); the order of the issues with
  `errors = "all"`; the order of excess keys, number keys after string
  keys.
- One nil: `Null` and `Undefined` are the same value; `got nil`.
- Absent values: a required `NullOr` field rejects `{}` with
  `Missing key`; an `optional` field accepts it; a top-level nil against
  `Null` and `String`.

**Decoding and encoding** (§89)
- Each option of §89.1, and the merge of a runner's options with a call's.
- A schema without effects: the effect that `decodeUnknownEffect` returns
  is an Exit. Mutation target: a parser that wraps an Exit in an effect.
- A `transformEffect` that sleeps: `decodeUnknownEffect` succeeds on the
  test scheduler; `decodeUnknownExit` gives `Die(AsyncFiberError)`;
  `decodeUnknownSync` raises the `AsyncFiberError`.
- A filter, a getter and a declaration that raise each give a Die with the
  error and a traceback; `decodeUnknownSync` raises the error again.
- Each runner of §89.4, decoding and encoding; the `decode*` and
  `decodeUnknown*` names are the same functions.
- `flip`, `toType` and `toEncoded` on `NumberFromString`, with the cases
  of §89.3.
- `is`, `asserts`, `make`, `makeOption` and `makeEffect`, which fails with
  the issue, not a `SchemaError`.
- `SchemaError`: the fields, `message` computed when read (a formatter
  that counts its calls sees none until then), `tostring`,
  `isSchemaError`, and the `Cause.pretty` text.

**The schemas** (§90): each case of §90, with Lua's paths.

**Checks** (§91)
- Each filter of §91.4 passing and failing, with its text, and with
  `reportInput`.
- Each result of `makeFilter` in §91.1; `abort`; groups and `and_` with
  their texts; a struct's check after its fields; `disableChecks`.
- `check` on a suspend raises. A length filter with an infinite bound
  raises.
- A length filter on `Unknown`: a list by its key-scan length, and a
  table with a hole, a record and a number fail it, the same on both
  runtimes.
- `isInt` on `2^53 - 1` and `2^53`, and on a Lua 5.4 float `2.0`.
- The number text at the extremes: `isGreaterThan(1e20)` gives
  `Expected a value greater than 1e+20` (v4: `100000000000000000000`).

**Transformations** (§92)
- Each getter kind, with `MISSING` seen as `none()` by the Optional
  kinds. Mutation target: `Transform` called with `MISSING`.
- Each getter built on them, and `Number()` on the strings of §92.4, plus
  `"-Infinity"`, `"  "` and `"1e500"`.
- `decodeTo` with a Transformation, a table of getters and nil; a chain of
  two links; `encodeTo`.
- The failing `transformEffect` cases, `forbidden` and
  `forbiddenEncoding`.
- `NumberFromString`, `FiniteFromString`, `Trimmed` and `Trim`, with the
  cases of §92.4.

**Issues** (§93)
- Each kind's constructor and fields; `isIssue`; `hasInput` with a nil
  input.
- Each rule of §93.3, with a path of keys and indexes. Mutation target:
  `, got` on a message from an annotation.
- Each case of §93.4.

**Below the cut line** (§94): each case of §94.

**Invariants:** 46 to 49 (§11). Invariant 49 is checked on several
schemas: `encodeUnknownExit(s)(x)` equals `decodeUnknownExit(flip(s))(x)`.

## 97. Implementation order for M11

1. `format.lua`: let the schema modules use its number text and its key
   order.
2. `leffect/schemaissue.lua`: the issue kinds, `isIssue` and `hasInput`
   (§93.1, §93.2).
3. `leffect/schemaast.lua`: the nodes, the key context, links, filters and
   groups, `annotate`, `optionalKey`, links added by `decodeTo`, `flip`,
   `toType` and `toEncoded`, the expected text, and the union candidates
   (§88.4, §89.3, §90.6, §91).
4. `leffect/schemagetter.lua`, then `leffect/schematransformation.lua`
   (§92.1, §92.2).
5. `leffect/schemaparser.lua`: the parser of §89.2 and each node's parser;
   the runners that fail with issues; `is`, `asserts` and the
   constructors.
6. The default formatter in `schemaissue.lua` (§93.3, §93.4).
7. `leffect/schema.lua`: the schemas, the combinators, the filters, the
   ready-made schemas, the runners and `SchemaError`.
8. `init.lua` exports `Schema`, `SchemaGetter`, `SchemaIssue` and
   `SchemaTransformation`; regenerate the rockspec's module list; update
   CLAUDE.md's Layout.
9. Below the cut line (§94): more checks, then defaults, tags, the rest
   forms, then `declareConstructor`, `Option` and `Result`.

Gates as in M10: both runtimes, luacheck, stylua and LuaLS clean, mutation
checks on the targets of §96, and the rock smoke test.

## 98. M11 decisions taken on the user's behalf (2026-12-02)

The user asked: "Design M11 Schema (unless it depends on one of the
remaining Later?)". These choices were made here. On 2026-12-02 the user
approved them, keeping the whole scope: "1. do all 2 & 3. approve Build".
Item 1 is decision 140; item 2 is decisions 144, 145 and 151. After the
build, the same day, the user accepted the change to decision 149 and
kept what the build added (§14, §91.2–§91.4, §92.1, §92.3): "1. ok.
2. keep."

139. **Schema needs no Later module** (§88.1). Its six v4 modules use
    nothing from Stream, STM or the platform modules. Only the leaf
    schemas of other modules do, and M11 leaves them out (§95). So M11
    is Schema.
140. **M11's scope.** Above the cut line are 110 names:
    - 23 schemas and constructors (§90);
    - 9 combinators (§88.3, §89.3, §92.3);
    - 15 checks (§91);
    - 7 ready-made schemas (§91.5, §92.4);
    - 12 runners (§89.4, §89.5);
    - 3 constructors on schemas (§89.5);
    - `SchemaError` and `isSchemaError` (§89.6);
    - 15 in SchemaIssue (§93);
    - 9 in SchemaTransformation (§92.2);
    - 15 in SchemaGetter (§92.1).

    Below it are 28 more (§94). M9 had about fifty items, and M10
    thirty-seven. About sixty of the 110 are one-line constructors:
    getters, transformations, issue kinds, filters and runner names. The
    work is in the parser, the union candidates, `flip` and the
    formatter. §95 lists what is left out, the class family and JSON
    Schema first. The user kept every item, those below the cut line
    included.
141. **Four public modules, two internal** (§88.2). `Schema`,
    `SchemaIssue`, `SchemaGetter` and `SchemaTransformation` are
    exported. `SchemaAST` and `SchemaParser` are files whose functions
    aren't a stable API yet.
142. **The API shape** (§88.3). Functions take the schema first, and the
    combinators are also methods, as Effect's are. The data-last forms are
    left out, as in decision 123. The runners keep v4's shape: a runner
    returns a function of the input.
    Methods are called with a colon, callbacks with a dot, and
    `filter.and` is `filter:and_`, as decision 128 does for `end`.
143. **One nil** (§88.5). `Null` and `Undefined` are one schema, whose
    expected text is `nil`. `NullOr`, `UndefinedOr` and `NullishOr` are
    one function, and so are the three `OptionFrom` names (§94.5). This
    follows decision 102. `optional` and `optionalKey`, and the two
    decoding defaults, keep v4's definitions: they accept the same tables
    and differ only in messages and at the top level.
144. **A nil field is missing** (§88.6). Inside a struct or a tuple, a nil
    field or element is `MISSING`, as v4's absent key is. A required
    field whose schema accepts nil therefore rejects `{}` with
    `Missing key`; `optional` makes it accept nil.
145. **Lists and records** (§88.5). A list is a table whose keys are
    exactly 1 to n, found by a key scan, never `#`. `Tuple` and `Array`
    accept lists. `Struct` and `Record` accept any table but a non-empty
    list, as v4's objects reject arrays. `{}` is both. So a union picks
    an array member for `{ 1, 2 }`, and `Record` rejects a table whose
    keys are 1 to n.
146. **Keys in sorted order** (§88.5). Struct fields, record keys and
    excess keys are visited in `leffect.format`'s key order, so the issue
    that `errors = "first"` reports is the same on both runtimes. v4
    uses declaration order.
147. **Paths count from 1** (§88.5), as Lua's lists do.
148. **Strings are bytes** (§88.5, §91.4, §92.1). Lengths are `#s`,
    whitespace is `%s`, case is `string.lower` and `string.upper`, and
    `isPattern` takes a Lua pattern. v4 counts UTF-16 code units and
    takes a RegExp.
149. **Numbers** (§88.5, §91.4, §92.1). `Number` accepts every number;
    `isInt` goes by value, up to `2^53 - 1`; `SchemaGetter.Number()`
    follows the grammar of JavaScript's `Number(s)`, with `%s` for
    whitespace; `SchemaGetter.String()` prints numbers as `leffect.format`
    does. The build replaced "`tonumber` plus JavaScript's rules":
    `tonumber` reads different numbers on the two runtimes. The user
    accepted the change.
150. **One parser, and Exits when synchronous** (§89.2). Leffect ports
    v4's interpreter, not its compiler registry or its JIT and AOT
    compilers. A parser returns an Exit unless an effect is needed, as
    v4's do. The `concurrency` option is left out: items are parsed in
    order.
151. **`SchemaError` is a tagged table** (§89.6). Its `message` is
    computed when read, and `tostring` gives `SchemaError(<message>)`.
    The Sync runners raise it, as v4 throws its `SchemaError`. `make` and
    `asserts` raise it too, where v4 throws
    `Error("Schema validation failed")` with the issue as its cause.
152. **Other causes raise as `runSync` does** (§89.4). Where v4 throws an
    adapter error (`Sync adapter can only throw schema errors`), Leffect
    raises `Cause.squash(cause)`: the defect, or the `AsyncFiberError`.
153. **A reported input is marked by `hasInput`** (§93.2), because a Lua
    table can't hold a nil input.
154. **No `readonly` in messages** (§90.6). Lua has no read-only tables.
155. **A Lua error in a callback is a defect** (§89.2), with its
    traceback, as in `Effect.sync`. v4 turns a throw into a defect too.
156. **The ground truth comes from v4 under Node** (§96), as in decisions
    97, 109, 124 and 137.
157. **The cut line** (§97): more checks, defaults, tags, the rest forms,
    then `declareConstructor`, `Option` and `Result` (§94).
