# M7 specs, implementation order and decisions

Part VII (M7) of the [Leffect specifications](README.md).

## 61. Specs for M7

Write these before the code, in new files `spec/schedule_spec.lua` and
`spec/repeat_spec.lua`. Every existing spec stays unchanged. All of them run
on the test scheduler, so time is virtual.

**Ground truth.** v4 runs under Node. Install `effect@4.1.5` with
`--ignore-scripts`, in its own empty directory outside the repository. Then
run each case below under v4's `TestClock`, and write v4's numbers into the
spec, as §55 did for ISAAC. This covers:
- the delays of `fixed`, `windowed`, `exponential`, `fibonacci` and
  `jittered` under `withSeed`;
- the outputs and run times of `repeat`, `retry` and `schedule`.

Where v4's numbers and this design disagree, v4 wins, and the design is
corrected first.

**The model** (§58)
- `isSchedule` is true for a schedule, and false for a table or an effect.
- **The step's pair:** `toStepWithSleep` gives the outputs. A schedule whose
  output is nil still continues: the pair is read by index.
- **`toStep` of a schedule whose `step` fails** gives a step function that
  fails with that cause.
- **Each run starts fresh:** running one `repeat_` effect twice gives the
  same attempts and outputs both times.
- **Done:**
  - a step that fails with `Cause.Done(x)` ends the schedule with `x`;
  - a Done beside an Interrupt is still done;
  - a Done beside another Fail or a Die is that failure, without the Done.
- **`CurrentMetadata`:**
  - inside `repeat_`, the effect sees `attempt` 0, then 1, 2, and so on, with
    `elapsed` growing by the delays;
  - outside, it is the default.
- **Counters per combinator:** a `map` over a `concat` counts 1, 2, 3, ...
  across both halves, while the second half's own counter starts again at 1.

**Constructors** (§59.1), each through `toStepWithSleep`, checking the
outputs, the delays (from the virtual clock) and where it ends:
- `forever`, `spaced(100)`, `recurs(3)`, `once`;
- `exponential(10)` gives 10, 20, 40, 80, and `exponential(10, 3)` gives 10,
  30, 90;
- `fibonacci(10)` gives 10, 10, 20, 30, 50;
- `duration(50)` continues once with 50, then ends with 0;
- `during(250)`, driven by `spaced(100)`, ends at the step where `elapsed`
  passes 250;
- `identity` emits its inputs;
- **`fixed(100)`:**
  - an effect that takes 30 ms runs at 0, 100, 200;
  - one that takes 250 ms runs again at once, because it is running behind;
  - `fixed(0)` has no delay;
- **`windowed(100)`:**
  - an effect that takes 30 ms waits 70;
  - one that ends exactly on the window waits the whole window;
  - `windowed(0)` has no delay;
- **a provided Clock that goes backwards** gives v4's delays in `fixed` and
  `windowed`, which checks `math.fmod`.

**Combinators** (§59.2)
- `map`:
  - with a value, and with an effect;
  - an Exit counts as an effect;
  - on done, `map` maps the last output.
- `passthrough` emits the inputs, also on done.
- `while_`:
  - with a boolean, and with an effect;
  - false ends the schedule with that step's output.
- `upTo`:
  - `{ times = 2 }`;
  - `{ duration = 150 }`, at exactly 150 (`<=`) and just past it.
- `addDelay` adds, and `modifyDelay` replaces.
- `jittered`:
  - with a scripted Random (§55), `r = 0` gives 80% and `r` near 1 gives 120%;
  - under `withSeed`, the delays are v4's.
- `tap` runs its effect each step, and a failure of that effect fails the
  step.
- A failure inside a user function fails the run with that error.
- The methods: `Schedule.exponential(10):jittered():upTo({ times = 2 })`
  works, and each method is the module function.

**Below the cut line** (§59.3)
- `concat(recurs(1), spaced(100))`:
  - its first step has no delay, and later ones have 100;
  - the outputs come from each side.
- `max({ spaced(100), recurs(2) })` delays 100 and ends after two steps.
- `min({ spaced(100), recurs(1) })` delays 0, then 100 once `recurs` is
  done, and continues. `min({ recurs(1), recurs(2) })` ends when both are
  done.
- `max({})` and `min({})` raise.

**`repeat_`** (§60.3)
- `repeat_(eff, Schedule.recurs(2))` runs `eff` three times, and succeeds
  with 2.
- `repeat_(eff, Schedule.spaced(100))`, limited with `upTo`, runs at 0, 100
  and 200.
- A failure of `eff` stops the loop, and fails with that error.
- **`repeatOrElse`:**
  - `orElse` gets the error and nil when the first run fails;
  - it gets the metadata when a later run fails;
  - its result is the result.
- A defect and an interrupt pass through `repeat_` unchanged.
- **Options:**
  - `{ times = 2 }` runs three times, and succeeds with the last value;
  - `{ while_ = f }` and `{ until_ = f }`, each with a boolean and with an
    effect;
  - `{ schedule = s }`.
- `eff:repeat_(s)` is `Effect.repeat_(eff, s)`.

**`retry`** (§60.4)
- `retry(eff, Schedule.recurs(2))`:
  - runs `eff` three times when it keeps failing, and fails with the last
    error;
  - succeeds as soon as `eff` does.
- `retry(eff, Schedule.exponential(10))` waits 10, 20, 40 between attempts.
- `retryOrElse` gets the last error and the schedule's output.
- **Options:** `{ times = 2 }`, `{ while_ = f }` and `{ until_ = f }` on the
  error; `{ schedule = s }`.
- **Not retried** (invariant 35):
  - a defect;
  - an interrupt.
- A non-table, non-schedule argument raises.

**`schedule` and `scheduleFrom`** (§60.5)
- `schedule(eff, Schedule.spaced(100):upTo({ times = 2 }))` runs `eff` at 100
  and 200, not at 0, and succeeds with the schedule's output.
- `scheduleFrom(eff, x, Schedule.identity:upTo({ times = 1 }))` gives the
  schedule `x` first.

**The stack** (invariant 33)
- `repeat_(eff, Schedule.recurs(10000))` succeeds. `fiber.top`, read through
  `withFiber`, is the same on the first and the last attempt.
- The same holds for `retry`.

This stays well under the test scheduler's `maxTasks` of 1e6, though each
step with no delay yields.

## 62. Implementation order for M7

The cut line is after step 4. Steps 1 to 4 give the whole of `repeat_` and
`retry`. Step 5 adds the schedules that combine others.

1. **Ground truth:** install v4 under Node, and record its numbers for §61's
   cases.
2. **The model** (§58): `ScheduleMT`, `fromStep`, `toStep`, the metadata
   counter, `fromStepWithMetadata`, `toStepWithMetadata`, `toStepWithSleep`,
   the Done helpers and `CurrentMetadata`.
3. **Constructors and combinators** (§59.1, §59.2), and the methods.
4. **`repeat_`, `retry` and `schedule`** (§60), with the options and the
   lazy require.
   --- cut line ---
5. **`concat`, `max` and `min`** (§59.3).

**Files**
- **New module:** `leffect.schedule`. `init.lua` exports it as `Schedule`, and
  the rockspec's `build.modules` lists it.
- **Changed module:** `leffect.effect`.

**Once M7 is built:**
- label §11's invariants and §14's rows "(M7)" instead of "(M7 design)";
- update CLAUDE.md's Layout and the README's status line.

## 63. M7 decisions taken on the user's behalf (2026-12-01)

On 2026-12-01 the user asked once more for the Later item with the fewest
dependencies: "pick one with fewest dependencies. Design M7." These choices
were made here, and wait for approval.

86. **Schedule comes next, as M7.** Decisions 65 and 75 ranked the Later
    items. Schedule needed a Clock and a Random, and M6 built both. The rest
    of what it needs was built in M2 to M4. Logging and tracing need a
    Logger service, log levels, annotations, spans and a way to render a
    Cause, none of which exist.
87. **Times are milliseconds** (§58.1). This closes §15's Duration question
    for now.
88. **Each combinator keeps its own counter per run** (§58.3), as v4's
    `metadataFn` does.
89. **Keywords get a trailing underscore** (§60.1): `Effect.repeat_`,
    `Schedule.while_`, and the options `while_` and `until_`. It is one rule
    for three keywords, and v4's own source writes `while_`.

    The other choices: a word for each, as `finish` replaced `end`; or the
    v4 names as string keys, `Effect["repeat"]` and `{ ["while"] = f }`,
    which are legal Lua but awkward to write.
90. **`leffect.effect` requires `leffect.schedule` on first use** (§60.2), as
    it does `leffect.layer`. So the methods exist on every effect, with no
    require cycle.
91. **Schedules have methods** (§58.6), as effects do. v4 uses `pipe`.
92. **Left out of v4:**
    - `concatResult`, which needs a Result type;
    - `cron`, which needs `Cron`, `DateTime` and time zones;
    - the builder-function form of `repeat` and `retry`, which exists for
      TypeScript;
    - `setInputType`, which only changes a TypeScript type.
93. **The ground truth comes from v4 under Node** (§61), as it did for ISAAC.
94. **The cut line** (§62): `concat`, `max` and `min` come last. `repeat_`
    and `retry` stand without them.
