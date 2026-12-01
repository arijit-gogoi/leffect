# Duration

Part VII (M7) of the [Leffect specifications](README.md).

## 58. Duration

M7 builds Duration first, then Schedule on it (§60). Duration follows 4.1.5's
`Duration.ts`. It is a pure module, like Hash: it imports nothing from the
runtime. §59 moves the runtime's durations onto it, which revises M6's
decisions 79 to 81 (decision 90).

### 58.1 Values

A Duration is a table with the metatable `DurationMT`, holding one field
`value`, as v4's does:

```lua
{ _tag = "Millis", millis = 100 }  -- a whole number of milliseconds
{ _tag = "Nanos", nanos = 1500000 } -- a whole number of nanoseconds
{ _tag = "Infinity" }
{ _tag = "NegativeInfinity" }
```

As in v4's `make`:
- **From milliseconds** (a number): NaN, 0 and -0 give `zero`, which is
  `Millis` 0. ±infinity gives the infinities. A whole number gives `Millis`.
  A fraction gives `Nanos`, rounding `ms * 1e6` with ties away from zero.
  That can be `Nanos` 0: v4 gives it for `millis(1e-7)`, and so does Leffect.
- **From nanoseconds:** 0 gives `zero`, and anything else gives `Nanos`.

**Nanoseconds are floats** (decision 87). v4 holds them as `bigint`, and Lua
has none. A float holds a whole number exactly up to 2^53 ns, about 104 days.
Where v4 turns a double into a `bigint`, the `bigint` holds that double's
exact value, so the two agree. They can differ only where v4 computes in
`bigint` and the result passes 2^53 ns:
- sums, differences and products of `Nanos` values;
- `millis * 1e6`, when comparing a `Millis` with a `Nanos`;
- parsing a string with more digits than a double holds.

Most durations are `Millis`, which hold milliseconds exactly up to 2^53, so
none of this touches them.

**Rounding** ties away from zero, as v4's `roundTiesAwayFromZero` does. With
`a = |x|`, take `r = floor(a)`, and add 1 if `a - r >= 0.5`. The subtraction
is exact. `floor(a + 0.5)` is wrong: it rounds 0.49999999999999994 up.

### 58.2 Input

Every function that takes a duration takes v4's `Duration.Input`, decoded by
`fromInputUnsafe` (decision 88):

| Input | Duration |
|---|---|
| a Duration | itself |
| a number | that many milliseconds |
| `"Infinity"`, `"-Infinity"` | the infinities |
| `"<n> <unit>"` | `n` units. `n` is an optional `-`, digits, and an optional `.` with digits. One or more spaces follow. The unit is `nano`, `micro`, `milli`, `second`, `minute`, `hour`, `day` or `week`, each with an optional `s`. |
| a pair `{ seconds, nanos }` | `seconds * 1e9 + nanos` nanoseconds, by v4's tuple rules (below) |
| a plain table with any of `weeks`, `days`, `hours`, `minutes`, `seconds`, `milliseconds`, `microseconds`, `nanoseconds` | their sum, by v4's object rules (below) |

Anything else raises `Invalid Input: <value>`, as v4 does.

**Telling tables apart.** v4 sorts inputs by `typeof`. A Lua table could be
any of three kinds, and an effect passed by mistake is a table too. So
`fromInputUnsafe` checks in this order:
1. A table with `DurationMT` is a Duration.
2. A table with any other metatable raises. An effect or a schedule is such a
   table.
3. A table with `[1]` set is a pair. It must hold exactly two numbers, at
   `[1]` and `[2]`, or it raises.
4. Any other table is a duration object. Each field it uses must be a number
   or nil, or it raises. An empty table is `zero`, as `{}` is in v4.

v4 would decode an effect as an empty duration object, giving `zero`. §14's
argument-check rows already record that Leffect raises where TypeScript's
types reject.

**v4's exact rules,** which the port follows:
- **Strings** in `nano`/`micro` units parse to whole nanoseconds. In the other
  units, they become milliseconds, kept as `Millis` only when that is exact,
  as v4's `fromMillisString` does.
- **Pairs:** NaN in either place gives `zero`. -infinity in either place gives
  `negativeInfinity`, and +infinity gives `infinity`. Whole numbers give exact
  nanoseconds. Otherwise the sum is rounded.
- **Objects** sum their fields as milliseconds, plus microseconds and
  nanoseconds. They keep `Millis` when the total is whole and exact, as v4's
  `sumObjectNanos` decides.

v4 also accepts a `bigint` as nanoseconds. Lua has none: `Duration.nanos(n)`
takes a number.

### 58.3 The module

`leffect.duration` is new, and `init.lua` exports it as `Duration`. These are
v4's functions, with Lua's types:

| Group | Functions |
|---|---|
| Constants | `zero`, `infinity`, `negativeInfinity` |
| Constructors | `nanos(n)`, `micros(n)`, `millis(n)`, `seconds(n)`, `minutes(n)`, `hours(n)`, `days(n)`, `weeks(n)`, `fromInputUnsafe(input)` |
| Checks | `isDuration`, `isFinite`, `isZero`, `isNegative`, `isPositive` |
| Conversion | `toNanosUnsafe` (raises for an infinity), `toMicros`, `toMillis`, `toSeconds`, `toMinutes`, `toHours`, `toDays`, `toWeeks`, `toHrTime` (a pair `{ seconds, nanos }`). Each takes any input. |
| Matching | `match(self, cases)`, `matchPair(self, that, cases)`. `cases` holds `onMillis`, `onNanos`, `onInfinity` and an optional `onNegativeInfinity`. |
| Order | `Order(a, b)` gives -1, 0 or 1. `Equivalence(a, b)`, `equals`, `isLessThan`, `isLessThanOrEqualTo`, `isGreaterThan`, `isGreaterThanOrEqualTo`, `between(self, { minimum, maximum })`, `min`, `max`, `clamp(self, { minimum, maximum })` |
| Arithmetic | `sum`, `subtract`, `times(self, n)`, `divideUnsafe(self, n)`, `abs`, `negate` |
| Text | `parts(self)` (a table with `days`, `hours`, `minutes`, `seconds`, `millis` and `nanos`), `format(self)` (`"1d 2h 3m 4s 5ms 6ns"`) |

`toNanosUnsafe` returns a number. `nanos`, `micros` and `toNanosUnsafe` use
numbers where v4 uses `bigint`. A fractional nanosecond count rounds, with
ties away from zero, as v4 does for a pair.

**Every argument that is a duration takes any input.** v4's conversions take
`Duration.Input`, but its other functions take a `Duration`. Leffect decodes
every such argument with `fromInputUnsafe`, so `sum(d, "500 millis")` works.
A Duration decodes to itself, so this only adds to v4's API (decision 99).

Each follows v4's function term for term, its edge cases included. For
example, `sum(infinity, negativeInfinity)` is `zero`, and `divideUnsafe`
follows v4's two forms:
- **`Millis`** divides as a float: by 0 it gives an infinity whose sign
  follows IEEE 754, and `0 / 0` gives `zero`.
- **`Nanos`** divides as v4's `bigint` does. By a whole number it truncates
  toward zero, so `nanos(7)` by 2 is `nanos(3)`. By a fraction it gives
  `zero`, because v4's `BigInt(2.5)` throws and the function catches it. By
  0 it gives an infinity whose sign follows IEEE 754.

By a non-finite number, both give `zero`. On a tie, `min` and `max` give
their first argument, and `clamp` gives the bound, as v4's `Order` helpers
do.

**Left out** (decisions 89 and 96):
- `fromInput`, `toNanos` and `divide` return an `Option`. M4 left out such
  functions until Leffect has an Option type (§15). Their unsafe forms are
  here.
- `fromIso` and `formatIso` return an `Option` too, and have no unsafe form.
  They wait for Option.
- `ReducerSum`, `CombinerMax` and `CombinerMin` need v4's `Reducer` and
  `Combiner` modules, which Leffect doesn't have.
- `toJSON` and Node's inspect hook have no Lua counterpart.

**Methods.** Every function whose first argument is a Duration is also a
method, as with effects and schedules (decision 92):

```lua
Duration.seconds(1):sum("500 millis"):format() --> "1s 500ms"
```

### 58.4 Text, the same on both runtimes

`tostring(d)` is v4's `toString`: `"100 millis"`, `"1500000 nanos"`,
`"Infinity"` or `"-Infinity"`. `format` writes whole numbers too. Lua 5.4
prints a whole float as `100.0`, and LuaJIT prints `100`. So one helper
writes every whole number with `string.format("%.0f", n)`, which matches
JavaScript below 1e21. Specs pin the strings, and busted runs them on both
runtimes.

### 58.5 Equality

`DurationMT` has `__equals` and `__hash` (§44.3):
- `__equals` is `Equivalence`. So `Duration.millis(1)` equals
  `Duration.nanos(1e6)`, though their tags differ.
- `__hash` hashes the nanoseconds of a finite duration with `Hash.number`, as
  v4 hashes the canonical `bigint`. An infinity hashes its `value` table with
  `Hash.structure`, as v4 does. So equal durations hash alike (invariant 28).

There is no `__eq`, and no `__lt` or `__le`. v4 has none of them, and M5
promises that Equal never calls `__eq`.

## 59. Durations in the runtime

Wherever v4's runtime takes a duration, Leffect now takes any duration input
(decision 90). A number still means milliseconds, so existing code keeps
working.

| Function | v4 | Leffect before M7 | Leffect in M7 |
|---|---|---|---|
| `Effect.sleep(d)` | `Duration.Input` | ms | `Duration.Input` |
| `Effect.delay(self, d)` | `Duration.Input` | ms | `Duration.Input` |
| `Effect.timeout(self, d)`, `timeoutOrElse(self, d, orElse)` | `Duration.Input` | ms | `Duration.Input` |
| a Clock's `sleep(d)` | a `Duration` | ms | a `Duration` |
| `Effect.timed` | `[Duration, A]` | `{ ms, value }` | `{ Duration, value }` |

**`Effect.sleep(d)`** is
`clockWith(function(c) return c:sleep(Duration.fromInputUnsafe(d)) end)`, as
in v4. The decoding runs inside `clockWith`'s function, so an invalid input
makes the effect die with `Invalid Input: <value>`. In M6 it died with a
message naming `ms`.

**The default clock's `sleep(d)`** follows v4's `sleepMillis`, on
`toMillis(d)`:
- **0 or less:** `Effect.yieldNow`. NaN can't occur: a Duration made from NaN
  is `zero`.
- **Not finite:** `Effect.never`.
- **Otherwise:** `scheduler:after(ms, ...)`, as before.

**`Effect.timed`** succeeds with `{ Duration.nanos(end - start), value }`.
The difference comes from the Clock's monotonic nanoseconds. A spec compares
it with `Duration.equals` or `toMillis`: it holds `Nanos`, so `assert.are.same`
against `Duration.millis(40)` would fail though the two are equal.

**What stays in milliseconds** (decision 91):
- **The scheduler interface** (§10.1): `after(ms, task)` and `now()`. It is
  the boundary with the host loop, as `setTimeout`'s number is in v4.
- **The test scheduler's `advance(ms)`.** It is Leffect's own API, not v4's.
- **The Clock's times.** `currentTimeMillis` and the nanosecond times are
  numbers, as in v4.

**Specs that change.** M7 rewrites three M6 specs in `spec/clock_spec.lua`:
- the provided clock's `sleep` log holds Durations;
- `timed` succeeds with a Duration;
- `sleep("10")` dies with `Invalid Input: 10`.
