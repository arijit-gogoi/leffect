# M7 specs, implementation order and decisions

Part VII (M7) of the [Leffect specifications](README.md).

## 63. Specs for M7

Write these before the code, in new files `spec/duration_spec.lua`,
`spec/schedule_spec.lua` and `spec/repeat_spec.lua`. Three M6 specs in
`spec/clock_spec.lua` change with §59 (below). Every other existing spec stays
unchanged. The Schedule specs run on the test scheduler, so time is virtual.
Delays below are written in milliseconds, and the specs compare Durations
with `Duration.equals` or `toMillis`, never with `assert.are.same`.

**Ground truth.** v4 runs under Node. Install `effect@4.1.5` with
`--ignore-scripts`, in its own empty directory outside the repository. Then
run each case below, Schedule's under v4's `TestClock`, and write v4's
results into the spec, as §55 did for ISAAC (decision 97). This covers:
- **Duration:** `fromInputUnsafe` on the corpus below, recording `value._tag`
  and its number; `format`, `parts`, `toHrTime` and `tostring`; `times` with a
  fraction; `divideUnsafe` by 0 and by -0;
- **Schedule:** the delays of `fixed`, `windowed`, `exponential`, `fibonacci`
  and `jittered` under `withSeed`, and the outputs and run times of `repeat`,
  `retry` and `schedule`.

Where v4's results and this design disagree, v4 wins, and the design is
corrected first.

**Duration** (§58)
- **Making values:** `millis(100)` is `Millis`; `millis(1.5)` is `Nanos`
  1500000; `millis(0 / 0)`, `millis(-0.0)` and `nanos(0)` are `zero`;
  `millis(math.huge)` is `infinity`. Rounding ties away from zero:
  `nanos(2.5)` is 3, `nanos(-2.5)` is -3, and `nanos(0.49999999999999994)`
  is 0.
- **Input,** each with v4's tag and number:
  - numbers: `100`, `1.5`, `-1`;
  - strings: `"1 second"`, `"1.5 seconds"`, `"-0.5 millis"`, `"3 nanos"`,
    `"2 micros"`, every unit in the singular and the plural, `"Infinity"`,
    `"-Infinity"`, and two spaces before the unit;
  - pairs: `{ 1, 500 }`, `{ 1.5, 0 }`, `{ 0 / 0, 1 }`, `{ math.huge, 0 }`,
    `{ -math.huge, 1 }`;
  - objects: `{ seconds = 1, milliseconds = 500 }`, `{ microseconds = 1 }`,
    `{ days = 0.5 }`, `{}`;
  - a Duration decodes to itself.
- **Invalid input raises** `Invalid Input: ...`: `"1 fortnight"`, `"1.second"`,
  `"1."`, `true`, nil, a pair of three numbers, an object with a string field,
  an effect, and a schedule.
- **Conversion:** each `to*` on `Millis`, `Nanos` and the infinities.
  `toNanosUnsafe(infinity)` raises. `toHrTime(millis(1500))` is `{ 1, 5e8 }`.
- **Order and equality:**
  - `millis(1)` equals `nanos(1e6)`, and they hash alike;
  - `Order` on finite values and both infinities;
  - `between`, `min`, `max` and `clamp`.
- **Arithmetic:** `sum` and `subtract`, with the infinities (`infinity` plus
  `negativeInfinity` is `zero`); `times` by a whole number and by a fraction;
  `divideUnsafe` by 2, by 0, by -0 and by NaN; `abs` and `negate`.
- **Text:**
  - `tostring` gives `"100 millis"`, `"1500000 nanos"`, `"Infinity"` and
    `"-Infinity"` on both runtimes, never `"100.0 millis"`;
  - `format` of the sum of `days(1)`, `hours(2)`, `minutes(3)` and
    `nanos(4)` gives `"1d 2h 3m 4ns"`;
  - `format(zero)` is `"0"`, and a negative duration starts with `-`;
  - `parts` of the same values.
- **Methods:** `Duration.seconds(1):sum("500 millis"):format()` is
  `"1s 500ms"`, and each method is the module function.

**Durations in the runtime** (§59)
- `Effect.sleep("1 second")`, `Effect.sleep({ seconds = 1 })` and
  `Effect.sleep(Duration.seconds(1))` each end at 1000 ms of virtual time.
  `Effect.sleep(1000)` does too, as before.
- `delay`, `timeout` and `timeoutOrElse` accept the same inputs.
- `Effect.sleep("infinity")` dies with `Invalid Input: infinity`.
  `Effect.sleep("Infinity")` never ends and sets no timer.
- **Changed M6 specs:**
  - a provided Clock's `sleep` receives Durations;
  - `timed(Effect.sleep(40))` succeeds with a Duration equal to
    `millis(40)`;
  - `Effect.sleep("10")` dies with `Invalid Input: 10`.

**The model** (§60)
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

**Constructors** (§61.1), each through `toStepWithSleep`, checking the
outputs, the delays (from the virtual clock) and where it ends:
- `forever`, `spaced(100)`, `recurs(3)`, `once`;
- `exponential(10)` gives 10, 20, 40, 80, and `exponential(10, 3)` gives 10,
  30, 90;
- `fibonacci(10)` gives 10, 10, 20, 30, 50;
- `spaced("1 second")` and `spaced(Duration.seconds(1))` delay 1000;
- `duration(50)` continues once with 50, then ends with `zero`;
- `during(250)`, driven by `spaced(100)`, ends at the step where `elapsed`
  passes 250;
- `identity` emits its inputs;
- **`fixed(100)`,** repeating an effect, under `upTo({ times = 3 })`:
  - an effect that takes 30 ms runs at 0, 130, 230 and 330. The first step
    always waits the whole window, and the grid starts there, as in v4;
  - one that takes 250 ms runs at 0, 350, 600 and 850: after the first
    step it is running behind, so it runs again at once;
  - `fixed(0)` has no delay;
- **`windowed(100)`,** in the same way:
  - an effect that takes 30 ms waits 100, then 70;
  - one that ends exactly on the window waits the whole window;
  - one that takes 250 ms waits 100, then 50;
  - `windowed(0)` has no delay;
- **a provided Clock that goes backwards** gives v4's delays in `fixed` and
  `windowed`, which checks `math.fmod`.

**Combinators** (§61.2)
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
  - `{ duration = 150 }`, over `spaced(50)`: it continues at 150 (`<=`),
    and ends at 200;
  - `{ duration = "150 millis" }` is the same.
- `addDelay` adds, and `modifyDelay` replaces.
- `jittered`:
  - with a scripted Random (§55), `r = 0` gives 80%, `r = 0.5` gives 100%,
    and `r = 1 - 2^-53` gives 120%;
  - under `withSeed`, the delays are v4's.
- `tap` runs its effect each step, and a failure of that effect fails the
  step.
- A failure inside a user function fails the run with that error.
- The methods: `Schedule.exponential(10):jittered():upTo({ times = 2 })`
  works, and each method is the module function.

**Below the cut line** (§61.3)
- `concat(recurs(1), spaced(100))`:
  - its first step has no delay, and later ones have 100;
  - the outputs come from each side.
- `max({ spaced(100), recurs(2) })` delays 100 and ends after two steps.
- `min({ spaced(100), recurs(1) })` delays 0, then 100 once `recurs` is
  done, and continues. `min({ recurs(1), recurs(2) })` ends when both are
  done.
- `max({})` and `min({})` raise.

**`repeat_`** (§62.3)
- `repeat_(eff, Schedule.recurs(2))` runs `eff` three times, and succeeds
  with 2.
- `repeat_(eff, Schedule.spaced(100))`, limited with `upTo({ times = 2 })`,
  runs at 0, 100 and 200.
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

**`retry`** (§62.4)
- `retry(eff, Schedule.recurs(2))`:
  - runs `eff` three times when it keeps failing, and fails with the last
    error;
  - succeeds as soon as `eff` does.
- `retry(eff, Schedule.exponential(10))` waits 10, 20, 40 between attempts.
- `retryOrElse` gets the last error and the schedule's output.
- **Options:** `{ times = 2 }`, `{ while_ = f }` and `{ until_ = f }` on the
  error; `{ schedule = s }`.
- **Not retried** (invariant 36):
  - a defect;
  - an interrupt.
- A non-table, non-schedule argument raises.

**`schedule` and `scheduleFrom`** (§62.5)
- `schedule(eff, Schedule.spaced(100):upTo({ times = 2 }))` runs `eff` at 100
  and 200, not at 0, and succeeds with the schedule's output.
- `scheduleFrom(eff, x, ...)` gives the schedule `x` first, then each value
  of `eff`.

**The stack** (invariant 34)
- `repeat_(eff, Schedule.recurs(10000))` succeeds. `fiber.top`, read through
  `withFiber`, is the same on the first and the last attempt.
- The same holds for `retry`.

This stays well under the test scheduler's `maxTasks` of 1e6, though each
step with no delay yields.

## 64. Implementation order for M7

The cut line is after step 6. Steps 1 to 6 give Duration throughout the
runtime, and the whole of `repeat_` and `retry`. Step 7 adds the schedules
that combine others.

1. **Ground truth:** install v4 under Node, and record its results for §63's
   cases.
2. **`leffect.duration`** (§58): values, input, the functions, text,
   equality and the methods.
3. **Durations in the runtime** (§59): `Effect.sleep`, `delay`, `timeout`,
   `timeoutOrElse`, the default clock's `sleep`, and `timed`. Change the
   three M6 specs, then run the whole suite.
4. **The Schedule model** (§60): `ScheduleMT`, `fromStep`, `toStep`, the
   metadata counter, `fromStepWithMetadata`, `toStepWithMetadata`,
   `toStepWithSleep`, the Done helpers and `CurrentMetadata`.
5. **Constructors and combinators** (§61.1, §61.2), and the methods.
6. **`repeat_`, `retry` and `schedule`** (§62), with the options and the
   lazy require.
   --- cut line ---
7. **`concat`, `max` and `min`** (§61.3).

**Files**
- **New modules:** `leffect.duration` and `leffect.schedule`. `init.lua`
  exports them as `Duration` and `Schedule`, and the rockspec's
  `build.modules` lists them.
- **Changed modules:** `leffect.effect` and `leffect.clock`.

**Once M7 is built:**
- label §11's invariants and §14's rows "(M7)" instead of "(M7 design)";
- update CLAUDE.md's Layout and the README's status line.

## 65. M7 decisions taken on the user's behalf (2026-12-01)

On 2026-12-01 the user asked once more for the Later item with the fewest
dependencies: "pick one with fewest dependencies. Design M7." The first draft
kept milliseconds. The user then asked for Duration: "Add Duration to M7 and
revise the design. We should be consistent and use Duration in line with v4.
So Decision 79, `Effect.sleep(ms)` and `timeout` should also use Duration
unless you have a reason not to." These choices were made here. On
2026-12-01 the user approved them: "Approved. Build M7."

86. **M7 is Duration and Schedule.** Decisions 65 and 75 ranked the Later
    items. Schedule needed a Clock and a Random, and M6 built both. The rest
    of what it needs was built in M2 to M4. Logging and tracing need a
    Logger service, log levels, annotations, spans and a way to render a
    Cause, none of which exist. Duration comes first, at the user's request,
    because Schedule's delays and outputs are Durations in v4.
87. **Duration follows v4, with float nanoseconds** (§58.1). Lua has no
    `bigint`. Results can differ from v4's only where v4 computes in `bigint`
    past 2^53 ns, about 104 days.

    The other choice: an exact integer in two numbers, such as seconds and
    nanoseconds. It is exact much further, but every operation gets harder.
88. **Inputs are told apart by metatable, then by shape** (§58.2). A table
    with another metatable raises, where v4 would decode it as `zero`.
89. **Functions that return an Option are left out** (§58.3): `fromInput`,
    `toNanos`, `divide`, `fromIso` and `formatIso`. This follows M4's rule.
    They join §15's Option list. M8 added them (§70.1).

    The other choice: return nil for none. It is natural in Lua, but adding
    an Option type later would change their results.
90. **The runtime takes durations where v4 does** (§59): `Effect.sleep`,
    `delay`, `timeout` and `timeoutOrElse` take any input, a Clock's `sleep`
    takes a Duration, and `Effect.timed` succeeds with `{ Duration, value }`.
    This supersedes M6's decision 79 for durations, and decisions 80 and 81.
    A number still means milliseconds, so the only breaks are:
    - `timed`'s result;
    - what a custom Clock's `sleep` receives;
    - the message for an invalid `sleep` input.
91. **Milliseconds stay at the host boundary** (§59). The scheduler's
    `after(ms)` and `now()`, the test scheduler's `advance(ms)`, and the
    Clock's times stay numbers, as `setTimeout` and v4's Clock times are.
92. **Durations and schedules have methods** (§58.3, §60.6), as effects do.
    v4 uses `pipe`, which Leffect doesn't have.
93. **Each combinator keeps its own counter per run** (§60.3), as v4's
    `metadataFn` does.
94. **Keywords get a trailing underscore** (§62.1): `Effect.repeat_`,
    `Schedule.while_`, and the options `while_` and `until_`. It is one rule
    for three keywords, and v4's own source writes `while_`.

    The other choices: a word for each, as `finish` replaced `end`; or the
    v4 names as string keys, `Effect["repeat"]` and `{ ["while"] = f }`,
    which are legal Lua but awkward to write.
95. **`leffect.effect` requires `leffect.schedule` on first use** (§62.2), as
    it does `leffect.layer`. So the methods exist on every effect, with no
    require cycle.
96. **Left out of v4:**
    - Duration's `ReducerSum`, `CombinerMax` and `CombinerMin`, which need
      `Reducer` and `Combiner`;
    - `concatResult`, which needs a Result type;
    - `cron`, which needs `Cron`, `DateTime` and time zones;
    - the builder-function form of `repeat` and `retry`, and `setInputType`,
      which exist for TypeScript.
97. **The ground truth comes from v4 under Node** (§63), as it did for ISAAC.
98. **The cut line** (§64): `concat`, `max` and `min` come last. Duration,
    `repeat_` and `retry` stand without them.
99. **Every duration argument takes any input** (§58.3). Added during the
    build, beyond v4, and kept by the user on 2026-12-01: "keep shorthand".
    v4 takes `Duration.Input` only in its conversions.
