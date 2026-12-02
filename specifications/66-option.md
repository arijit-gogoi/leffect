# Option

Part VIII (M8) of the [Leffect specifications](README.md).

## 66. Option and Result: the shared model

Option and Result are v4's two data types for "a value or not" and "a value
or an error". M8 follows 4.1.5's `Option.ts`, `Result.ts`,
`internal/option.ts` and `internal/result.ts`. Both are pure: neither imports
the runtime, and the runtime imports them.

### 66.1 Data, not effects

In 4.1.5 an Option or a Result is not an effect. v3 ran them as effects;
v4 doesn't. Under Node, `Effect.runSyncExit(Option.some(1))` and
`yield* Option.some(1)` inside `Effect.gen` both die with
`Fiber.runLoop: Not a valid effect: some(1)`. Leffect matches:
- `Effect.isEffect(Option.some(1))` is false;
- running one, or passing one to `run` in `Effect.gen`, dies as any non-effect
  does (§5);
- `Effect.fromOption` and `Effect.fromResult` (§69.1) turn one into an
  effect.

They carry no `_op` field. Their tags are v4's, so Result's `Success` and
`Failure` are the same strings as Exit's. The metatable tells them apart:
`Exit.isExit` and `core.isEffect` check the metatable, not the tag, and must
reject a Result (invariant 37). One site in `src/` reads an Exit's tag
directly: `matchPull` in `schedule.lua`, on the result of `core.exit`, which
is always an Exit. No other code tells an Exit by its tag.

### 66.2 Values

| Value | Fields | Metatable |
|---|---|---|
| `Option.some(v)` | `_tag = "Some"`, `value = v` | `OptionMT` |
| `Option.none()` | `_tag = "None"` | `OptionMT` |
| `Result.succeed(v)` | `_tag = "Success"`, `success = v` | `ResultMT` |
| `Result.fail(e)` | `_tag = "Failure"`, `failure = e` | `ResultMT` |

- **`none` is one value.** `Option.none()` returns the same table every
  time, as v4's does (`none() === none()` is true under Node). It stays a
  function, as in v4, so ported code reads the same. `Schedule.identity`
  became a value (§61.1) because no v4 caller calls it with arguments; every
  v4 caller writes `Option.none()` (decision 101).
- **nil is a value.** `some(nil)`, `succeed(nil)` and `fail(nil)` are valid,
  as `some(undefined)` is in v4. The field is then absent from the table, and
  the tag still says which case it is.
- **Constants:** `Option.void` is `some(nil)`; `Result.void` is
  `succeed(nil)`; `Result.failVoid` is `fail(nil)`; `Result.succeedNone` is
  `succeed(none())`. v4's `succeedSome` is a function, and so is Leffect's.
- Values are never changed after they are made.

### 66.3 One nil

JavaScript has `null` and `undefined`; Lua has nil. Every v4 function whose
name says `Null`, `Undefined` or `Nullish` treats nil as its absent value, and
all of them are provided under v4's names (decision 102):
- `Option.fromNullOr`, `fromUndefinedOr` and `fromNullishOr` are the same
  function: nil gives `none()`, anything else `some(v)`. `false` and 0 are
  values: `fromNullishOr(0)` is `some(0)`.
- `getOrNull` and `getOrUndefined` are the same function: `Some`'s value, or
  nil.
- `liftNullishOr` and `flatMapNullishOr` treat a nil result as `none()`.
- `Result.fromNullishOr(v, onNullish)` fails with `onNullish(v)` on nil.

### 66.4 Text

`tostring` gives v4's `toString`:

| Value | Text |
|---|---|
| `some(1)` | `some(1)` |
| `some("a")` | `some("a")` |
| `some(some(1))` | `some(some(1))` |
| `none()` | `none()` |
| `some(nil)` | `some(nil)` (v4: `some(undefined)`) |
| `some({ 1, 2 })` | `some([1,2])` |
| `some({ a = 1 })` | `some({"a":1})` |
| `succeed(none())` | `success(none())` |
| `fail("e")` | `failure("e")` |

The payload goes through one internal formatter, `leffect.format`, so M9's
logging can reuse it (decision 103):
- nil prints `nil`; booleans `true` and `false`;
- numbers print the same on both runtimes: a whole number below 2^53 without
  a decimal point, `NaN`, `Infinity` and `-Infinity` as JavaScript prints
  them, and other numbers with the shortest of `%.15g`, `%.16g` and `%.17g`
  that reads back exactly;
- strings print in double quotes, with JSON escapes;
- a table whose metatable has `__tostring` prints with it, so Durations,
  Options and Results nest;
- a plain table with keys `1..n` and nothing else prints as `[a,b]`, and so
  does one that also has a field `n` equal to that count, as `table.pack` and
  `Option.all` make; any other plain table prints as `{"k":v}`, string keys
  first in sorted order, then other keys printed as `[k]`;
- a table already being printed prints as `[Circular]`; functions, threads
  and userdata print as `[function]`, `[thread]` and `[userdata]`.

### 66.5 Equality and hashing

Through M5's protocol (§44.3), `__equals` and `__hash` on each metatable:
- two Options are equal when both are `None`, or both are `Some` and
  `Equal.equals(a.value, b.value)`;
- two Results are equal when their tags match and their payloads are
  `Equal.equals`;
- an Option never equals a Result, and a Result never equals an Exit, even
  with the same tag and payload (v4: `equals(succeed(1), Exit.succeed(1))` is
  false);
- the hash is `Hash.combine(Hash.string(tag), Hash.hash(payload))`, so equal
  values hash alike (invariant 38).

### 66.6 Methods

As Duration's (§58.3), each module's functions that take the value first are
also methods, through a curated `__index`: `opt:map(f)`,
`res:getOrElse(f)`. Constructors, guards and functions that take a list are
not methods.

## 67. Option

Each function follows v4's term for term. The list below is 4.1.5's, less the
functions §73 leaves out. `f` arguments are plain Lua functions.

**Constructors and guards**
- `none()`, `some(v)`, `fromNullOr`, `fromUndefinedOr`, `fromNullishOr`
  (§66.3).
- `fromIterable(list)`: `some(list[1])`, or `none()` when the list is empty.
  The length is `list.n` when present, else `#list`, so `{ nil, n = 1 }` gives
  `some(nil)`.
- `getSuccess(result)` and `getFailure(result)`: the Result's success or
  failure as an Option.
- `liftPredicate(predicate)` returns `function(a)` giving `some(a)` or
  `none()`. `liftPredicate(a, predicate)` applies it at once.
- `liftThrowable(f)` returns a function that calls `f` under `pcall`: an error
  gives `none()`.
- `liftNullishOr(f)`, `lift2(f)` (two Options into one) and
  `composeK(f, g)`.
- `isOption(v)`, `isSome(opt)`, `isNone(opt)`.

**Getting the value out**
- `match(opt, { onNone = f, onSome = g })`.
- `getOrElse(opt, f)`, `getOrNull`, `getOrUndefined`.
- `getOrThrow(opt)` raises `"getOrThrow called on a None"`, v4's message, at
  level 0. `getOrThrowWith(opt, f)` raises `f()` as is, at level 0, so a table
  stays a table.
- `toArray(opt)`: `{ v, n = 1 }`, or `{ n = 0 }`.

**Transforming**
- `map`, `as`, `asVoid`, `flatMap`, `flatten`, `flatMapNullishOr`, `filter`,
  `filterMap`, `tap`, `exists`, `contains(opt, v)` (with `Equal.equals`),
  `containsWith(equivalence)`.
- `filterMap(opt, f)`: `f` returns a Result, as v4's `Filter` does. A
  `Success` with `b` gives `some(b)`. Anything else gives `none()`, an Option
  included: under Node, `filterMap(some(2), n => some(n))` is `none()`.
- `partitionMap(opt, f)`: `f` returns a Result, and the answer is a pair.
  Measured under Node: a `Success` with `b` gives `{ some(b), none() }`, a
  `Failure` with `e` gives `{ none(), some(e) }`, and `none()` gives
  `{ none(), none() }`.
- `andThen(opt, x)` is v4's overload:
  - `x` a function: call it with the value; an Option result is the answer,
    and any other result `r` gives `some(r)`;
  - `x` an Option: the answer is `x`;
  - anything else: `some(x)`.
- `orElse(opt, f)`, `orElseSome(opt, f)`, `orElseResult(opt, f)` (gives
  `some(fail(a))` from the first or `some(succeed(b))` from the second, as
  v4's does), and `firstSomeOf(list)`.

**Combining**
- `zipWith(a, b, f)`, `zipLeft`, `zipRight`, `product(a, b)` (a pair),
  `productMany(a, list)`.
- `all(list)` gives `some(list of values)`, with `n`, or the first `none()`.
  `all(record)` gives `some(record)` or `none()`. A record is read in sorted
  key order, as `Effect.all` reads one (§22.3). `all({})` and `all({ n = 0 })`
  are `some({ n = 0 })` (decision 107).
- `reduceCompact(list, initial, f)` folds the `Some` values.

**Below the cut line**
- Do notation: `Do`, `bind(name, f)`, `bindTo(name)`, `let(name, f)`. `let`
  is no Lua keyword, so it keeps its name.
- `Option.gen(function(run) ... end)` runs the body on a coroutine. `run(opt)`
  returns `Some`'s value, or stops the body, which then gives `none()`. The
  coroutine is abandoned as `Effect.gen` abandons one (§9).
