# M6 specs, implementation order and decisions

Part VI (M6) of the [Leffect specifications](README.md).

## 55. Specs for M6

Write these before the code, in new files `spec/clock_spec.lua` and
`spec/random_spec.lua`. `Fiber.getCurrent` goes in `spec/fiber_spec.lua`, and
the luv methods in `spec/luv_spec.lua`. Every existing spec stays unchanged,
the sleep and timeout specs included.

**Clock** (§51)
- On the test scheduler, `Clock.currentTimeMillis` is 0 at the start, and 250
  after `advance(250)`. `currentTimeNanos` and `monotonicTimeNanos` are 1e6
  times that.
- `currentTimeMillis` is a whole number when `now()` isn't, after
  `advance(0.5)` say.
- The unsafe methods, called inside `Effect.sync`, read the same scheduler.
- **A provided Clock is used** by `Clock.currentTimeMillis`, by
  `Effect.sleep`, and through it by `Effect.timeout`. For example, a clock
  whose `sleep` succeeds at once makes `timeout` of a never-ending effect fail
  with no timer set.
- `Effect.service(Clock.Clock)` returns the default clock, and its methods
  work.
- **Two schedulers:** a fiber on each reads its own virtual time.
- **Outside a fiber,** the default clock's unsafe methods return
  `os.time()`-based numbers, and the monotonic one never goes down.

**The current fiber** (§51.4)
- `Fiber.getCurrent()` inside `Effect.sync` is the running fiber, the one
  `withFiber` gives. In a forked fiber it is the child.
- It is nil outside any loop: before a run, after it, and in a scheduler
  task.
- **Nested loops:** an `Effect.runSync` inside an `Effect.sync` sees its own
  fiber. After it returns, the outer fiber is current again.
- After a defect inside `Effect.sync`, the current fiber is still restored.
- Inside `Effect.gen`, it is the fiber running the body.

**`sleep`, `delay` and `timed`** (§52)
- `sleep(0)`, `sleep(-5)` and `sleep(0 / 0)` set no timer, and finish after
  one yield.
- `sleep(math.huge)` never finishes, and sets no timer. Interrupting it works.
- `sleep("10")` dies, with a message that names `ms`.
- `delay(eff, 100)` runs `eff` at 100 ms of virtual time, and not before.
  `eff:delay(100)` is the same.
- `timed(eff)` with `eff = Effect.sleep(40)` succeeds with `{ 40, nil }`.
  A failure passes through with no pair.
- `Effect.clockWith` is `Clock.clockWith`.

**luv** (§51.3), in `spec/luv_spec.lua`, which skips without luv:
- `currentTimeMillis` is within a second of `os.time() * 1000`.
- `monotonicTimeNanos` grows within one tick across a busy loop, where
  `uv.now()` wouldn't.

**Random** (§53)
- **The default:** `next` is in `[0, 1)`, and `nextInt` is a whole number
  within the safe range, over 1,000 draws each.
- **A provided Random** that returns fixed doubles (below, a "scripted
  Random") pins each function:
  - `nextBoolean` is false at 0.5, and true above it;
  - `nextIntBetween(1, 6)` gives 1 for 0, and 6 for 0.999. With
    `{ halfOpen = true }` it gives 5 for 0.999. `nextIntBetween(1.5, 6.5)`
    uses 2 and 6;
  - `nextBetween(1, 2)` with `d = 1 - 2^-53` gives 2 − 2^-52, not 2 (§53.3).
- **The double below `max`** (§53.3), through the internal helper, since most
  cases are hard to reach through a draw:
  - below 2 is 2 − 2^-52, below 1 is 1 − 2^-53, and below 3 is 3 − 2^-51;
  - below 0 is −2^-1074, and below −1 is −1 − 2^-52;
  - below 2^-1022 is 2^-1022 − 2^-1074.
- **`shuffle`:**
  - its result is a new list with `n`, holding the same items;
  - a list with `n` and nil items keeps them;
  - with a scripted Random, the draws give v4's permutation;
  - it reads the list when it runs, not when it is called.
- **`choice`:**
  - an empty list fails with `NoSuchElementError`, whose message is v4's;
  - with a scripted Random, `d = 0` gives the first item, and `d` just below 1
    gives the last;
  - it reads the list when it is called.
- `Cause.NoSuchElementError()` has the tag `"NoSuchElementError"`, and
  `tostring` gives the tag alone.

**`withSeed`** (§54), below the cut line
- **Golden values.** Run v4's `ISAAC_CSPRNG` under Node, and write its output
  into the spec. For each seed, take the first five `nextDoubleUnsafe`s, then
  one `nextIntUnsafe`. The seeds:
  - `0`, `1`, `42`, `-1`, `2^32 + 5`, `0.5`, `0 / 0`;
  - `""`, `"hello"`, a UTF-8 string with multibyte characters;
  - a string of 1,100 bytes, which wraps around.
- 600 draws cross two refills, and match v4's 600th.
- `withSeed(Random.shuffle({ 1, ..., 10 }), 7)` gives v4's order.
- Two runs of one `withSeed` effect draw the same numbers.
- 10,000 doubles from one seed are all in `[0, 1)`.

## 56. Implementation order for M6

The cut line is after step 4. Steps 1 to 4 make Clock and Random usable.
Step 5 adds seeding.

1. **The current fiber** (§51.4): the global in `leffect.fiber`,
   `fiber:evaluate`'s save and restore, and `Fiber.getCurrent`.
2. **`leffect.clock`** (§51): the default clock, `Clock.Clock`,
   `clockWith` and the three effects. Then the luv scheduler's two optional
   methods.
3. **`sleep`, `delay` and `timed`** (§52), in `leffect.effect`. Run the M1
   sleep and timeout specs first, and after.
4. **`leffect.random`** (§53), with `Cause.NoSuchElementError`.
   --- cut line ---
5. **`withSeed`** (§54): generate the golden values under Node, then port
   ISAAC.

**Files**
- **New modules:** `leffect.clock` and `leffect.random`. `init.lua` exports
  them as `Clock` and `Random`. The rockspec's `build.modules` lists them.
- **Changed modules:** `leffect.fiber`, `leffect.effect`, `leffect.cause` and
  `leffect.scheduler.luv`.

**Once M6 is built:**
- label §11's invariants and §14's rows "(M6)" instead of "(M6 design)";
- update §10.1's interface and §29 with the two optional methods;
- update CLAUDE.md's Layout and the README's status line.

## 57. M6 decisions taken on the user's behalf (2026-12-01)

On 2026-12-01 the user asked again for the Later item with the fewest
dependencies: "pick one with fewest dependencies. Design M6." These choices
were made here. On 2026-12-01 the user approved them: "Approved."

75. **Clock and Random come next, as M6.** Decision 65 ranked the Later items
    by what they need:
    - Clock and Random need Part I's scheduler and Part III's
      `Context.Reference`, both built.
    - Schedule needs a Clock, and a Random for jitter.
    - Logging and tracing need a Clock and the fiber context.

    Clock and Random are one milestone because they share their shape: a
    Reference with a default, and functions that read the fiber's service.
76. **The default clock reads the fiber's scheduler** (§51.2), for time and
    for timers. Pure Lua has no millisecond wall clock and no timers. So the
    test scheduler's virtual clock drives every time the clock gives, and no
    `TestClock` is needed.

    The other choice: read `os.time()` and luv directly. It has whole seconds
    without luv, and tests would need a `TestClock`.
77. **The unsafe methods find the scheduler through the current fiber**
    (§51.4), a global saved and restored around each loop, as v4's
    `getCurrentFiber` is. This also gives v4's `Fiber.getCurrent`.

    The other choice: a clock per scheduler, put into each root fiber's
    context by `runFork`. But `provideContext(Context.empty())` would drop
    it, and `Effect.service(Clock.Clock)` would differ from program to
    program, where v4 has one default.
78. **Two optional scheduler methods** (§51.3): `currentTimeNanos` and
    `monotonicTimeNanos`. luv has both. The test scheduler has neither, so
    its time stays virtual.
79. **Times are numbers** (§51.1). Durations stay milliseconds, as since M1,
    and nanoseconds are floats. Leffect builds no Duration module (§15).

    Revised by decision 90 (M7 design): durations are v4's Duration. The
    Clock's times stay numbers.
80. **`sleep` follows v4's edge cases** (§52.1). `ms <= 0` and NaN yield,
    `math.huge` never ends, and a non-number dies.

    Revised by decision 90 (M7 design): `sleep` decodes a duration input,
    and the edge cases follow from `toMillis` (§59).
81. **`timed` succeeds with a pair `{ ms, value }`** (§52.3), as
    `modifyEffect` does (§34.1).

    Revised by decision 90 (M7 design): the pair is `{ Duration, value }`.
82. **`withSeed` ports v4's ISAAC exactly, with arithmetic** (§54.1). A seed
    gives the same numbers as in v4, checked against v4's own code. This
    follows the rule to track v4.

    The other choice: a simpler generator on Hash's `mulmod`. It is faster
    and shorter, but its numbers differ from v4's.
83. **The default Random uses `math.random`, unseeded** (§53.1), as v4 uses
    `Math.random`. Its numbers differ between LuaJIT and 5.4.
84. **Left out of v4:** `TestClock` (the test scheduler plays its role), the
    Duration module, re-anchoring the wall clock to the monotonic one
    (§51.3), and splitting sleeps longer than 2^31 − 1 ms (§52.1).
85. **The cut line** (§56): `withSeed` comes last. Clock and Random stand
    without it.
