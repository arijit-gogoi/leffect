# Clock

Part VI (M6) of the [Leffect specifications](README.md).

## 51. Clock

M6 builds the Clock and Random services, from CLAUDE.md's Later list. Of the
Later items, they depend on the fewest Parts (decision 75):
- **Part I:** the scheduler (§10), which owns time and timers.
- **Part III:** `Context.Reference` (§26), which gives each service a default.

Schedule needs a Clock, and a Random for jitter. Logging needs a Clock and the
fiber context. So M6 comes before both.

It follows 4.1.5's `Clock.ts` and `Random.ts`, with the Clock code in
`internal/effect.ts` (lines 6407–6502) and `internal/random.ts`. §52 routes
`Effect.sleep` through the Clock, as §6.4 planned. §53 designs Random, and §54
its seeded generator, which is below the cut line (§56).

### 51.1 The service

A Clock is a table with these fields. Methods use `:`, as Lua's do.

```lua
---@class leffect.Clock
---@field currentTimeMillisUnsafe fun(self): number -- wall clock, whole milliseconds
---@field currentTimeMillis leffect.Effect           -- succeeds with the same
---@field currentTimeNanosUnsafe fun(self): number  -- wall clock, nanoseconds
---@field currentTimeNanos leffect.Effect
---@field monotonicTimeNanosUnsafe fun(self): number -- from an arbitrary start
---@field monotonicTimeNanos leffect.Effect
---@field sleep fun(self, ms: number): leffect.Effect -- a Duration from M7 (§59)
```

`Clock.Clock` is a Reference, as v4's `Clock` is:

```lua
Clock.Clock = Context.Reference("effect/Clock", {
  defaultValue = function() return defaultClock end,
})
```

A user replaces the Clock with `Effect.provideService(eff, Clock.Clock, myClock)`
or a layer. Leffect has no constructor for clocks, and v4 has none either. A
custom clock is a table with the fields above.

**Times are numbers.** v4 returns nanoseconds as `bigint`, and Lua has none.
Wall-clock nanoseconds since 1970 are near 1.8e18, above 2^53, so a float
holds them to about 256 ns. Monotonic nanoseconds start near 0 and stay exact
for about 104 days. `currentTimeMillisUnsafe` is a whole number, as
`Date.now()` is (decision 79).

### 51.2 The default clock reads the fiber's scheduler

v4's default clock reads `Date.now()` and `process.hrtime`, and sleeps with
`setTimeout`. Pure Lua has no millisecond wall clock and no timers. The host
loop owns both, behind the scheduler (§10). So Leffect's default clock reads
the scheduler of the fiber that calls it (decision 76):

| Field | With a scheduler that has the method | Otherwise |
|---|---|---|
| `currentTimeNanosUnsafe` | `scheduler:currentTimeNanos()` | `scheduler:now() * 1e6` |
| `currentTimeMillisUnsafe` | `floor(currentTimeNanosUnsafe() / 1e6)` | the same |
| `monotonicTimeNanosUnsafe` | `scheduler:monotonicTimeNanos()` | `scheduler:now() * 1e6` |
| `sleep(ms)` | §52.1, on `scheduler:after` | the same |

Each effect field is `Effect.sync` over its unsafe method, as in v4's
`ClockImpl`.

So under the test scheduler, every time the clock gives is virtual. It starts
at 0, as v4's `TestClock` does, and moves only with `advance` and `runAll`.
Leffect has no `TestClock`: the test scheduler plays its role (§10.2,
decision 84).

### 51.3 Two optional scheduler methods

§10.1's interface gets two optional methods (decision 78):

```lua
---@field currentTimeNanos (fun(self): number)?   -- wall clock since 1970
---@field monotonicTimeNanos (fun(self): number)? -- from an arbitrary start
```

- **The test scheduler** has neither, so both times are its virtual clock.
- **The luv scheduler** (§29) has both:
  - `currentTimeNanos` is `sec * 1e9 + usec * 1e3`, from `uv.gettimeofday()`.
    The scheduler leaves the method out when `uv.gettimeofday` is missing.
  - `monotonicTimeNanos` is `uv.hrtime()`. Unlike `uv.now()`, it isn't cached
    per loop iteration, so `Effect.timed` can measure work within one tick.

v4 derives wall nanoseconds from the monotonic clock plus an origin, and
re-anchors the origin when the two drift apart by more than a second.
Leffect reads the two separately (§15).

### 51.4 The current fiber

The unsafe methods take no fiber, so the default clock finds the scheduler
through the fiber whose loop is running. v4 keeps that fiber in a global,
read with `getCurrentFiber` and exported as `Fiber.getCurrent` (decision 77).
Leffect does the same:
- `fiber:evaluate` (in `leffect.fiber`) saves the current fiber, sets it to
  itself, calls `runLoop`, and restores the saved one. `runLoop` never raises,
  because it catches with `xpcall`, so the restore runs on every path.
- A nested loop restores its caller's fiber. An example is `Effect.runSync`
  called from inside an `Effect.sync`, which runs a loop on a private
  scheduler.
- **`Fiber.getCurrent()`** returns that fiber, or nil outside any loop. A gen
  body runs inside its fiber's loop, so it sees its own fiber.

**Outside a fiber,** the default clock falls back to `os.time()`, which has
whole seconds:
- the wall clock is `os.time() * 1e9` nanoseconds;
- the monotonic clock is the same value, kept from going down, as v4's
  fallback when it lacks `hrtime` keeps `Date.now()`;
- `sleep` needs no fallback, because it returns an effect.

### 51.5 The Clock module

`leffect.clock` is new, and `init.lua` exports it as `Clock`:

| Function | Behavior |
|---|---|
| `Clock.Clock` | The Reference (§51.1). |
| `Clock.clockWith(f)` | `Effect.withFiber`, then `f(clock)` with the fiber's Clock. `f` returns an effect. |
| `Clock.currentTimeMillis` | `clockWith(function(c) return c.currentTimeMillis end)` |
| `Clock.currentTimeNanos` | the same, with `currentTimeNanos` |
| `Clock.monotonicTimeNanos` | the same, with `monotonicTimeNanos` |

`Effect.clockWith` is the same function, as in v4.

## 52. `sleep`, `delay` and `timed`

M7 moves these onto Duration (§59, decision 90). They take any duration
input, a Clock's `sleep` takes a Duration, and `timed` succeeds with
`{ Duration, value }`. The text below is M6's design, in milliseconds.

### 52.1 `sleep`

`Effect.sleep(ms)` becomes `clockWith(function(c) return c:sleep(ms) end)`,
as in v4. So a provided Clock also changes `timeout` and `timeoutOrElse`,
which sleep.

The default clock's `sleep(ms)` follows v4's `sleepMillis` (decision 80):
- **`ms` isn't a number:** it raises. Inside `Effect.sleep`, the raise happens
  in `clockWith`'s function, so the effect dies, as v4's
  `Duration.fromInputUnsafe` throws there.
- **`ms <= 0`, or NaN:** `Effect.yieldNow`. v4's Duration turns NaN into zero.
- **`ms == math.huge`:** `Effect.never`.
- **Otherwise:** `Effect.async`, with `fiber.scheduler:after(ms, ...)` as in
  M1 (§6.4). Its cancel function is the canceler.

v4 splits a sleep longer than 2^31 − 1 ms into several timers, because
`setTimeout` caps there. luv and the test scheduler have no such cap, so the
default clock passes `ms` whole.

Before M6, `Effect.sleep(0)` set a 0 ms timer. Now it yields. No existing spec
sleeps for 0 or less.

### 52.2 `delay`

`Effect.delay(self, ms)`, and the method `eff:delay(ms)`: sleeps, then runs
`self`. It is `Effect.sleep(ms):flatMap(function() return self end)`, as in
v4.

### 52.3 `timed`

`Effect.timed(self)`, and the method `eff:timed()`, reads the Clock's
monotonic time before and after `self`. It succeeds with a pair
`{ ms, value }`, where `ms` is the elapsed time in milliseconds, as a float.

```lua
Effect.timed(eff) -- succeeds with { 12.5, value }
```

v4 succeeds with a tuple `[Duration, A]`. An effect succeeds with one value,
and Leffect has no Duration, so this is a pair, as `modifyEffect`'s is
(§34.1, decision 81). As in v4, only a success is timed: a failure passes
through unchanged.

Its structure is v4's:

```lua
Clock.clockWith(function(clock)
  local start = clock:monotonicTimeNanosUnsafe()
  return self:map(function(a)
    return { (clock:monotonicTimeNanosUnsafe() - start) / 1e6, a }
  end)
end)
```
