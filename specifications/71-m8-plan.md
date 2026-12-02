# M8 specs, implementation order and decisions

Part VIII (M8) of the [Leffect specifications](README.md).

## 71. Specs for M8

Write these before the code, in new files `spec/option_spec.lua`,
`spec/result_spec.lua`, `spec/format_spec.lua` and
`spec/option_runtime_spec.lua` (§69's functions, from Effect to PubSub),
and in `spec/duration_spec.lua`, `spec/schedule_spec.lua` and
`spec/repeat_spec.lua`. One existing spec changes: `repeatOrElse`'s metadata in
`spec/repeat_spec.lua` (§70.2). Every other existing spec stays unchanged.

**Ground truth.** As in M7 (decision 97): run each case under Node against
`effect@4.1.5`, installed with `--ignore-scripts` outside the repository, and
write v4's results into the spec. The draft's numbers come from
`%TEMP%/v4scripts/opt.mjs`, `cr.mjs`, `pm.mjs` and `ref.mjs`. Where v4 and
this design disagree, v4 wins, and the design is corrected first.

**Option** (§66, §67)
- **Data, not effects:** `Effect.isEffect(some(1))` is false;
  `Effect.runSyncExit(some(1))` dies; `run(some(1))` inside `Effect.gen` dies;
  `Exit.isExit(Result.succeed(1))` is false (invariant 37).
- **Values:** `none() == none()` by reference; `some(nil)` is `Some` and
  `isSome`; `Option.void` is `some(nil)`.
- **Text,** each as in §66.4's table, plus `some(1.5)`, `some(true)`,
  nested Durations, `[Circular]`, and the same text on both runtimes.
- **Equality:** `some(1)` equals `some(1)`, not `some(2)`; `none()` equals
  `none()`; `some({ 1 })` equals `some({ 1 })` under M5's rules; `some(1)`
  never equals `Result.succeed(1)`; equal values hash alike (invariant 38).
- **nil:** `fromNullishOr(nil)` is `none()`; `fromNullishOr(0)` and
  `fromNullishOr(false)` are `Some`; `fromNullOr` and `fromUndefinedOr` are
  the same function; `getOrNull(none())` is nil.
- **Getters:** `getOrThrow(none())` raises exactly
  `"getOrThrow called on a None"`; `getOrThrowWith(none(), f)` raises `f()`
  unchanged, a table included.
- **Each function in §67,** with Node's results: `fromIterable({})` is
  `none()` and `fromIterable({ 3, 4 })` is `some(3)`;
  `liftThrowable(f)()` is `none()` when `f` raises; `filterMap` and
  `partitionMap` as §67 measured; `orElseResult(none(), g)` is
  `some(succeed(2))` and `orElseResult(some(1), g)` is `some(fail(1))`;
  `firstSomeOf({})` is `none()`; the four `andThen` forms; `all` on a list,
  a record with a `none()`, and `{}`; `product`, `productMany(some(1), {})`
  (`some({ 1 })`), `zipWith`, `contains`, `reduceCompact` (4 from `1, none,
  3`), `toArray(none())` (`{ n = 0 }`), `composeK`, `liftNullishOr`,
  `flatMapNullishOr`, `exists`, `filter`, `tap`, `orElse`, `match`,
  `zipLeft`, `as`.
- **Methods:** `some(1):map(f)` equals `Option.map(some(1), f)`.

**Result** (§68)
- Text, equality and hashing as Option's; `Result.void` and `failVoid`.
- `getOrThrow(fail("bad"))` raises the string `"bad"`; a table failure is
  raised as the same table.
- Each function in §68, with Node's results: `all` stops at the first
  failure (`fail("x")`); `flip`, `merge`, `mapBoth`, `orElse`,
  `filterOrFail`, `fromNullishOr` with nil and with 0, `fromOption`,
  `liftPredicate`, `transposeOption` both ways, `transposeMapOption`,
  `andThen`'s forms, `getSuccess(fail(1))`.

**Effect, Context, Exit and Cause** (§69.1, §69.2)
- `option` and `result` on a success, a failure, a defect (passes through)
  and an interrupt (passes through).
- `fromOption(none())` fails with a `NoSuchElementError` whose message is
  `"Effect.fromOption: Option.none"`; with `onNone`, it fails with its value.
- `fromResult`, `asSome`, `succeedSome`, `succeedNone`.
- `when` with true and false; with false, `self` never runs.
- `transposeOption`; `catchNoSuchElement` on a `NoSuchElementError` and on
  another error.
- `findFirst`: finds the second of three; none; stops calling `predicate`
  after the first true; `i` starts at 1.
- `timeoutOption`: a fast effect gives `some`; `never` gives `none()` after
  the virtual duration, and its finalizer runs; a failure passes through.
- `serviceOption`: absent, present, and a Reference (`some` of its default).
- `all({ fail(1), succeed(2) }, { mode = "result" })` gives
  `{ fail(1), succeed(2), n = 2 }`, also with `concurrency = 2` and on a
  record; a defect ends it.
- `Context.getOption` on a present key, an absent key and a Reference;
  `addOrOmit` with `some` and `none()`.
- `Exit.getSuccess`, `getCause`, `findErrorOption`;
  `Cause.findErrorOption` on a Die (`none()`) and a Fail.

**The primitives** (§69.3), in their existing spec files
- `Queue.poll`: `some` then `none()`; `none()` on a finished queue and on a
  failed one; it never waits.
- `Deferred.poll`: `none()`, then `some(exit)` after `succeed`; after
  `completeWith(d, Effect.sync(f))`, `some` of that same effect, and running
  it twice calls `f` twice.
- Ref: `updateSome` with `none()` keeps the value; `modifySome` returns `b`
  either way; `getAndUpdateSome` returns the old value;
  `updateSomeAndGet` with `none()` returns the unchanged value.
  `modifySome` with one return value is a defect, as `modify`'s is.
- SynchronizedRef: the same four; below the cut line, the four `*Effect`
  forms, including a failing effect that leaves the value unchanged.
- `Semaphore.withPermitsIfAvailable`: `some` when free, `none()` when not,
  and the effect doesn't run; the permits come back after a failure and after
  an interrupt.
- `PubSub.remainingUnsafe`: `some(1)`, then `none()` after shutdown.

**Duration** (§70.1), in `spec/duration_spec.lua`
- `fromInput("nope")` is `none()`; `fromInput("1 second")` is `some`.
- `toNanos(infinity)` is `none()`; `toNanos(millis(1))` is `some(1e6)`.
- `divide`: every row Node measured: 1000 by 0, -0, NaN, `math.huge` and 2;
  `nanos(7)` by 2 and by 2.5; infinity by -2 and by 0; zero by 0; 1000 by -3.
- Below the cut line, `fromIso` on Node's corpus of 32 strings and
  `formatIso` on its 14 Durations, `millis(9007199254740991)` included.
  Two rows differ from v4, because nanoseconds are floats (§14, §70.1):
  - `fromIso("PT9007199254740993S")` gives `Nanos` 9007199254740992e9, the
    float nearest the product, where v4's `bigint` gives 9007199254740993e9;
  - `formatIso(sum(days(1e6), nanos(1)))` gives `P1000000D`: the sum,
    8.64e19 ns, already lost the nanosecond. v4 gives
    `P1000000DT0.000000001S`.

**Schedule** (§70.2), in `spec/schedule_spec.lua` and `spec/repeat_spec.lua`
- `repeatOrElse`: `none()` when the first run fails; `some` metadata with
  `attempt = 2` when the third run fails.
- Below the cut line, `concatResult`'s outputs and last output as measured.

**Invariants:** 37 to 39 (§11).

## 72. Implementation order for M8

1. `leffect/format.lua` and its spec: the formatter of §66.4. Internal; not
   exported from `init.lua`.
2. `leffect/option.lua`: values, text, equality, hashing, then §67 above the
   cut line.
3. `leffect/result.lua`: the same for §68. Option and Result require each
   other lazily where they meet (`getSuccess`, `fromOption`,
   `transposeOption`).
4. Effect, Context, Exit and Cause (§69.1, §69.2), then `all`'s `mode`.
5. The primitives (§69.3).
6. Duration's `fromInput`, `toNanos` and `divide`, then `repeatOrElse`'s
   Option (§70).
7. `init.lua` exports `Option` and `Result`; regenerate the rockspec's
   module list; update CLAUDE.md's Layout.
8. Below the cut line: Do notation and `gen` for both, `Result.try`,
   `fromIso` and `formatIso`, `concatResult`, and SynchronizedRef's
   `*SomeEffect` forms.

Gates as in M7: both runtimes, luacheck, stylua and LuaLS clean, mutation
checks on the parsers and the overloads, and the rock smoke test.

## 73. M8 decisions taken on the user's behalf (2026-12-02)

The user chose M8: "Option and Result for M8. Also if Logging is small enough
include it else logging is M9." These choices were made here. On
2026-12-02 the user approved them: "Approved."

100. **Option and Result are data, not effects** (§66.1), as in 4.1.5. v3
    ran them; v4 doesn't, and dies on them, and so does Leffect.
101. **`none` stays a function returning one shared value** (§66.2). Every
    v4 caller writes `Option.none()`. `Schedule.identity` became a value
    because it is a schedule that no caller configures; `none()` is called
    at every use, so keeping the call keeps ported code unchanged.
102. **One nil** (§66.3). Every v4 name for `null`, `undefined` or nullish is
    provided, and treats nil as absent. `some(nil)` is valid.
103. **One internal formatter** (§66.4), `leffect.format`, for the text of
    Option and Result now and for M9's log messages later. It prints the same
    text on both runtimes.
104. **Option and Result have methods** (§66.6), as effects, Durations and
    schedules do (decision 92).
105. **`repeatOrElse` passes an Option** (§70.2), revising §62.3's "metadata
    or nil", as decision 90 revised M6's `timed`. This changes one shipped
    behavior: an `orElse` that tested `meta == nil` must test `isNone`.
106. **`Cause.findError`, `findDefect` and `findRecoverableError` keep their
    pair** (§69.2). v4 returns a Result. The pair holds the same facts, costs
    no allocation on the catch path, and has about twenty callers. v4's
    Option form, `findErrorOption`, is added. §14 gets a row.
107. **An empty table is an empty list** in `Option.all` and `Result.all`
    (§67). `{}` is both a list and a record in Lua; the list reading gives
    `some({ n = 0 })`, as `Effect.all({})` gives an empty list (§22.3).
108. **Left out of v4:**
    - `makeEquivalence`, `makeOrder`, `makeReducer`, `makeReducerFailFast`
      and `makeCombinerFailFast`, for both types: Leffect has no Order,
      Reducer or Combiner modules;
    - `toRefinement`, which exists for TypeScript's narrowing;
    - `Effect.findFirstFilter` and Exit's `filter*` functions, which take
      v4's `Filter` module;
    - Duration's `ReducerSum`, `CombinerMax` and `CombinerMin` stay out
      (decision 96).

    §15 listed `Effect.serviceOptional`; 4.1.5 has no such export, so it is
    dropped from the list.
109. **The ground truth comes from v4 under Node** (§71), as in decision 97.
110. **The cut line** (§72): Do notation and `gen` for both types,
    `Result.try`, `fromIso` and `formatIso`, `concatResult`, and
    SynchronizedRef's `*SomeEffect` forms come last.
111. **Logging is M9, not part of M8.** It isn't small. v4's `defaultLogger`
    and formatters need pieces Leffect doesn't have yet: a Console service, a
    pretty-printer for Cause, a JSON encoder for the structured and JSON
    loggers, local-time formatting for timestamps, the log-level,
    annotation and span References, and log-level fields on the fiber.
    v4's `Logger.js` alone is 943 lines. M8's formatter (decision 103) is
    the first piece M9 reuses. CLAUDE.md's milestone list gains M8 and M9.
