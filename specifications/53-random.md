# Random

Part VI (M6) of the [Leffect specifications](README.md).

## 53. Random

### 53.1 The service

A Random is a table with two methods:

```lua
---@class leffect.Random
---@field nextDoubleUnsafe fun(self): number -- in [0, 1)
---@field nextIntUnsafe fun(self): integer   -- from -(2^53 - 1) to 2^53 - 1
```

`Random.Random` is a Reference, as v4's is:
`Context.Reference("effect/Random", { defaultValue = ... })`.

**The default** uses `math.random`, as v4's uses `Math.random` (decision 83):
- `nextDoubleUnsafe` is `math.random()`;
- `nextIntUnsafe` is `floor(math.random() * 2^54) - (2^53 - 1)`.

  v4 writes `Number.MAX_SAFE_INTEGER - Number.MIN_SAFE_INTEGER + 1`, which is
  2^54 − 1, and rounds to 2^54 as a double. Leffect writes 2^54 as a float,
  so that 5.4's exact integers give the same result as JavaScript.

`math.random`'s stream differs between LuaJIT and 5.4, and Leffect never
seeds it. A spec that needs fixed numbers provides its own Random, or uses
`withSeed` (§54).

### 53.2 Functions

`leffect.random` is new, and `init.lua` exports it as `Random`. Each function
reads the fiber's Random when it runs, as v4's `randomWith` does:
`Effect.withFiber`, then `Effect.succeed` of a call on that Random.

| Function | Succeeds with |
|---|---|
| `Random.next` | `r:nextDoubleUnsafe()` |
| `Random.nextBoolean` | `r:nextDoubleUnsafe() > 0.5` |
| `Random.nextInt` | `r:nextIntUnsafe()` |
| `Random.nextBetween(min, max)` | a float in `[min, max)` (§53.3) |
| `Random.nextIntBetween(min, max, options)` | `floor(d * (floor(max) - ceil(min) + extra)) + ceil(min)`, with `d = r:nextDoubleUnsafe()`. `extra` is 1, or 0 when `options.halfOpen` is true. So the range includes `max` by default |
| `Random.shuffle(list)` | a new list holding `list`'s items in a random order (below) |
| `Random.choice(list)` | one of `list`'s items (below) |
| `Random.withSeed(self, seed)` | what `self` does, with a seeded Random (§54) |

Those without arguments are effects, not functions, as in v4:
`Random.next`, `nextBoolean` and `nextInt`.

**`shuffle(list)`** reads `list` when the effect runs, as v4's
`Array.from(elements)` runs inside `randomWith`.
- `list` is a list, with `n` or `#` giving its length (§14's result lists).
  The result is a new list with `n`.
- The order of draws is v4's Fisher–Yates: for `i` from the length down to 2,
  swap item `i` with item `min(i - 1, floor(d * i)) + 1`. This is v4's loop
  with indexes from 1. So a seeded Random gives the same order as in v4.

**`choice(list)`** reads `list` when it is called, as v4 does.
- An empty list gives `Effect.fail(Cause.NoSuchElementError("Cannot select a
  random element from an empty array"))`.
- Otherwise it succeeds with item `min(len, floor(d * len) + 1)`.

**`Cause.NoSuchElementError(message)`** is new, as in v4. It is built like
`Cause.TimeoutError` (§2.1), with `_tag = "NoSuchElementError"`. Its message
is optional: v4's defaults to empty. With no message, `tostring` gives the
tag alone.

### 53.3 `nextBetween`'s endpoint

`nextBetween(min, max)` returns `d * (max - min) + min`. Rounding can make
that equal `max` even though `d < 1`. For example, with `min = 1`,
`max = 2` and `d = 1 - 2^-53`, the sum is 2 − 2^-53, which rounds to 2.

When the value equals `max`, and `min < max`, and `max` is finite, v4 returns
the double just below `max`, which is at least `min`. v4 finds it by stepping
the bits through a DataView.

The common subset has no bit casts, and 5.4 has no `math.frexp`. So Leffect
finds the double below `max` with arithmetic on powers of two:
- **`max == 0`:** the answer is `-2^-1074`, the negative of the smallest
  subnormal, as v4's `-Number.MIN_VALUE` is.
- **Otherwise,** find `e` with `2^e <= |max| < 2^(e+1)`. Start from
  `floor(log(|max|, 2))`, and correct by one when `math.log` misses at a
  power of two. The spacing of doubles there is `2^max(e - 52, -1074)`.
- **`max > 0`:** subtract that spacing. If `max` is exactly `2^e`, and `e` is
  above -1022, the doubles below it are twice as close, so subtract half the
  spacing.
- **`max < 0`:** subtract the spacing at `|max|`. This moves away from 0.

A spec pins the example above: the result is 2 − 2^-52.

## 54. `withSeed`

`Random.withSeed(self, seed)` runs `self` with a seeded Random. `seed` is a
string or a number. As in v4, it is
`Effect.suspend(function() return Effect.provideService(self, Random.Random,
isaac(seed)) end)`, so each run starts a fresh generator. Two runs of the
same effect draw the same numbers.

### 54.1 ISAAC, with arithmetic

v4's seeded generator is `ISAAC_CSPRNG`, at the end of `Random.ts`. Leffect
ports it exactly, so a seed gives the same numbers as in v4 (decision 82).

ISAAC works on 32-bit words with `^`, `<<`, `>>>` and `&`. The common subset
has none of them, so the port does them with arithmetic:
- **Words are unsigned,** from 0 to 2^32 − 1. v4 holds some as signed 32-bit
  integers, but every operation it applies works modulo 2^32, so the bits
  agree.
- **`add32`** is `(x + y) % 2^32`, with `math.fmod`.
- **`x << k`** is `(x * 2^k) % 2^32`, and **`x >>> k`** is
  `floor(x / 2^k)`.
- **`& 0xff`, `& 0xffff`, `& 0x1FFFFF`** are `% 2^8`, `% 2^16` and `% 2^21`.
- **`^`** has no arithmetic shortcut. Do it a byte at a time, with a
  256 × 256 table built on first use, or a nibble at a time, with a 16 × 16
  table. Choose whichever is faster on both runtimes, and measure it.

Every intermediate value stays below 2^53, so both runtimes agree.

**Seeds.** v4 adds the seed into a word, then reads it through `& 0xffff`
and `>>> 16`. That is JavaScript's ToUint32 conversion:
- NaN and ±infinity become 0;
- other numbers truncate toward zero, then wrap modulo 2^32, so `-1` becomes
  2^32 − 1 and `0.5` becomes 0.

A string seed is its bytes, taken four at a time, little-endian, as v4's
`toIntArray` takes the bytes of `TextEncoder`. A Lua string is already bytes,
so a UTF-8 string gives the same words as in v4. A seed longer than 1,024
bytes wraps around, adding into the 256 words again.

**Follow v4's code, not its comments.** For example, `nextDoubleUnsafe`
draws two words: `hi` then `lo`. It returns
`((hi % 2^21) * 2^32 + lo) / 2^53`. v4's comment says "take top 21 bits",
but `& 0x1FFFFF` takes the low 21 bits. `nextIntUnsafe` scales that double,
as §53.1's default does.

**Golden values.** Before porting, run v4's `ISAAC_CSPRNG` under Node, and
write its output into the spec (§55).

### 54.2 Cost

One refill of 256 words costs 256 arithmetic `^`s, and seeding costs about
550. Each double uses two words. The port only needs to be correct and repeatable. A spec draws
10,000 doubles, so a slow port shows up in the spec run.
