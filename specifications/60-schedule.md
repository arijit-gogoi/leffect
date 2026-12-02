# Schedule

Part VII (M7) of the [Leffect specifications](README.md).

## 60. Schedule: the model

M7 builds Schedule, from CLAUDE.md's Later list, on the Duration of §58. Of
the Later items, Schedule depends on the fewest Parts (decision 86), and
every one of them is built:
- **Part I:** frames and the run loop.
- **Part II:** `Cause.findRecoverableError` (§21).
- **Part III:** `Context.Reference` (§26), for `CurrentMetadata`.
- **Part IV:** `Cause.Done` (§37.1), which ends a schedule.
- **Part VI:** the Clock (§51), which a schedule reads and sleeps on, and
  Random (§53), for `jittered`.

Logging and tracing need a Logger service, log levels, annotations, spans
and a way to render a Cause. None of these exist yet.

M7 follows 4.1.5's `Schedule.ts`, with `repeat`, `retry` and `schedule` from
`internal/schedule.ts`, and the Done helpers from `Pull.ts`. §61 lists the
constructors and combinators, and §62 the Effect functions that run a
schedule. `concat`, `max` and `min` are below the cut line (§64).

### 60.1 Durations and times

As in v4:
- **Delays are Durations.** So are `Metadata.duration`, and the outputs of
  `exponential`, `fibonacci`, `duration` and `during`.
- **Every function that takes a duration takes any duration input** (§58.2).
  A number means milliseconds.
- **Times are numbers of milliseconds:** `now`, `start`, `elapsed` and
  `elapsedSincePrevious`, which v4's `InputMetadata` holds as numbers too.

### 60.2 What a schedule is

A schedule is a table with the metatable `ScheduleMT`, and one field:

```lua
---@class leffect.Schedule
---@field step leffect.Effect -- succeeds with a function step(now, input)
```

As in v4, `step` is an effect that succeeds with a step function. Running
the effect gives fresh state, so one schedule can drive many runs, and each
run starts at attempt 1 (invariant 35).

`step(now, input)` returns an effect, which v4 calls a Pull. It either:
- succeeds with a pair `{ output, duration }`: the schedule continues,
  emitting `output`, after a delay of `duration`, a Duration;
- fails with `Cause.Done(output)`: the schedule is done, and `output` is its
  last output;
- or fails some other way: an error of the schedule, from a user function.

`now` is the Clock's `currentTimeMillisUnsafe()`.

The pair is v4's tuple `[Output, Duration]`, in v4's order. That is the
reverse of `Effect.timed`'s `{ duration, value }`, which follows v4's
`[Duration, A]`. `output` may be nil, so code reads the pair as `[1]` and
`[2]`, and never with `#`.

`isSchedule(value)` checks the metatable.

### 60.3 Metadata

Each step that continues gives metadata, a table with these fields:

| Field | Meaning |
|---|---|
| `input` | The input of this step. |
| `attempt` | 1 on the first step, then 2, 3, ... |
| `start` | `now` at the first step, in ms. |
| `now` | `now` at this step, in ms. |
| `elapsed` | `now - start`, in ms. |
| `elapsedSincePrevious` | `now` minus the previous step's `now`, or 0 at the first step. |
| `output` | The output of this step. |
| `duration` | The delay of this step, a Duration. |

The first six are v4's `InputMetadata`. All eight are v4's `Metadata`.

**Each combinator counts on its own** (decision 93). `map`, `while_`, `tap`,
`modifyDelay` and `upTo` each create their own counter when the schedule
runs, as v4's `metadataFn` does. They see the steps that reach them, so two
levels can count differently. For example, a `map` over a `concat` counts
1, 2, 3, ... across both halves, while the second half's own counter starts
again at 1.

### 60.4 `CurrentMetadata`

`Schedule.CurrentMetadata` is a Reference, as in v4:
`Context.Reference("effect/Schedule/CurrentMetadata", ...)`. Its default has
`attempt = 0`, 0 for `start`, `now`, `elapsed` and `elapsedSincePrevious`,
and `Duration.zero` for `duration`. `input` and `output` are nil.

`repeat_`, `retry` and `schedule` provide it to the effect they run, so the
effect can read which attempt it is on (§62).

### 60.5 Steps, and the Done helpers

These are public, as in v4:

| Function | Behavior |
|---|---|
| `fromStep(step)` | A schedule with this `step` effect. |
| `fromStepWithMetadata(step)` | `step` succeeds with a function `f(meta)`, where `meta` is the input metadata (§60.3). Its counter is per run. |
| `toStep(schedule)` | The `step` effect. A failure of the effect becomes a step function that fails with that cause, as in v4. |
| `toStepWithMetadata(schedule)` | An effect that succeeds with `next(input)`. Each call reads the Clock, steps, sleeps for the delay, and succeeds with the full metadata. A done schedule fails with `Cause.Done(output)`. |
| `toStepWithSleep(schedule)` | The same, succeeding with `output` instead of the metadata. |

The sleep is `Effect.sleep(duration)`, so it goes through the Clock (§59). A
delay of 0 or less only yields.

Leffect has no `Pull` module. `leffect.schedule` holds v4's Pull helpers
internally:
- **`filterDone(cause)`** looks for Fail reasons whose error is a
  `Cause.Done`:
  - **None:** the cause is a failure.
  - **A Done, and besides it only Interrupt reasons:** the schedule is done,
    with the first Done's value.
  - **A Done, and another Fail or a Die:** a failure, whose cause is the
    original without the Done reasons.

  `leffect.queue`'s `isDoneCause` decides done in the same way, but doesn't
  need the value or the reduced cause.
- **`matchPull(effect, onSuccess, onFailure, onDone)`** is v4's
  `Pull.matchEffect`: `onDone(value)` for done, `onFailure(cause)` for a
  failure.
- **`catchDone(effect, f)`** is v4's `Pull.catchDone`: on done, it continues
  with `f(value)`. A failure passes through.

As in v4, a user effect that fails with `Cause.Done` looks like the end of
the schedule.

### 60.6 Methods

Every function whose first argument is a schedule is also a method, as
Effect's are (decision 92):

```lua
Schedule.exponential("10 millis"):jittered():upTo({ times = 5 })
```

The methods are `addDelay`, `concat`, `jittered`, `map`, `modifyDelay`,
`passthrough`, `tap`, `upTo` and `while_`. v4 uses `pipe` instead, and
Leffect has no `pipe`.

## 61. Constructors and combinators

Each is v4's, term for term. Arguments named `d` take any duration input.
"Output" is what each step emits.

### 61.1 Constructors

| Function | Output | Delay | Ends |
|---|---|---|---|
| `forever` | `attempt - 1`: 0, 1, 2, ... | `zero` | never |
| `spaced(d)` | `attempt - 1` | `d` | never |
| `recurs(n)` | `attempt - 1` | `zero` | after `n` steps: `while_(forever, attempt <= n)` |
| `once` | nil | `zero` | after 1 step: `map(recurs(1), nil)` |
| `exponential(base, factor)` | the delay | `millis(toMillis(base) * factor^(attempt - 1))`. `factor` defaults to 2 | never |
| `fibonacci(one)` | the delay | `one`, `one`, `2 * one`, `3 * one`, `5 * one`, ..., in ms | never |
| `fixed(d)` | `attempt - 1` | to the next multiple of `d` since the start (below) | never |
| `windowed(d)` | `attempt - 1` | `w - elapsed % w`, or `w` when that is 0, where `w` is `d` in ms. With `w = 0`, the delay is `zero` | never |
| `duration(d)` | `d` | `d` | after 1 step, with output `zero` |
| `during(d)` | `millis(elapsed)` | `zero` | once `elapsed > toMillis(d)`, with output `millis(elapsed)` |
| `identity` | the input | `zero` | never |

v4's `identity` is a function that returns one constant schedule, for
TypeScript's types. Leffect's `Schedule.identity` is that schedule.

**`fixed(d)`** keeps runs on a grid of `w`, which is `d` in milliseconds,
from the first step. With `w = 0`, every delay is `zero`. Otherwise, at
attempt 1 the delay is `w`, and the grid starts at `now`. At later attempts:
- **Running behind** (`now > lastRun + w`): the delay is `zero`.
- **Otherwise:** the delay is `w - (now - start) % w`, or `w` when that is
  0.

`lastRun` is `now` plus the delay. These are v4's rules, term for term.

**Remainders use `math.fmod`,** in `fixed` and `windowed`. JavaScript's `%`
takes the sign of the dividend, and so does `fmod`. Lua's `%` takes the sign
of the divisor, which differs when a provided Clock goes backwards.

### 61.2 Combinators

| Function | Behavior |
|---|---|
| `map(self, f)` | `f(meta)` becomes the output. `f` returns a value or an effect. On done, `f` also maps the last output, with `duration = zero`. |
| `passthrough(self)` | The input becomes the output, also on done. The delays are `self`'s. |
| `while_(self, predicate)` | `predicate(meta)` returns a boolean or an effect of one. True keeps the step. False ends the schedule, with this step's output. |
| `upTo(self, options)` | `while_` with `attempt <= options.times` when `times` is given, and `millis(elapsed) <= options.duration` when `duration` is given. `options.duration` is any duration input. |
| `addDelay(self, f)` | `f(meta)` returns an effect of a duration input, which is added to the delay with `Duration.sum`. |
| `modifyDelay(self, f)` | `f(meta)` returns an effect of a duration input, which replaces the delay. |
| `jittered(self)` | With `ms = toMillis(delay)`, each delay becomes `millis(ms * 0.8 * (1 - r) + ms * 1.2 * r)`, with `r` from `Random.next` (§53). So it is between 80% and 120%. |
| `tap(self, f)` | Runs the effect `f(meta)` at each step that continues, and keeps the step. |

`upTo` compares with `<=`, and `during` with `>`, as in v4.

`jittered`'s formula is v4's, term for term, so `withSeed` gives v4's delays
(§54).

**`while_`** is v4's `while`, which is a Lua keyword (decision 94).

**`map`'s result** is an effect when `core.isEffect` is true. An Exit is an
effect, so a map that returns `Exit.succeed(x)` emits `x`, as in v4.

### 61.3 Combining schedules, below the cut line

| Function | Behavior |
|---|---|
| `concat(self, other)` | Runs `self` until it is done, then `other`, at the same step. Outputs come from whichever side ran. |
| `max(schedules)` | Steps every schedule. Ends when any ends. Otherwise the delay is the largest, by `Duration.max`, and the output is that delay. |
| `min(schedules)` | Steps every schedule. Ends when all end. Otherwise the delay is the smallest of those that continue, by `Duration.min`, and the output is that delay. |

**`concat`.** When `self` is done, `other` starts at the same `now` and input.
v4 builds `concat` from `concatResult`, which tags each output with the side
it came from, then merges the tags away. M7 had no Result type, so `concat`
emits the outputs directly. M8 adds `concatResult` on top of `concat`
(§70.2).

**`max` and `min`.** `schedules` is a list. An empty list raises, where v4's
types forbid it (§14's argument checks). A failure of any step fails the
combined step. As in v4, both step every schedule at each step, with
`Effect.forEach`, in order.
