# Leffect specifications

The design of Leffect's runtime, one file per topic. Until 2026-11-25 this was
a single file, `FIBER-DESIGN.md`. Older commits and notes cite it by section
number, and the numbers have not changed.

Status: settled for Milestone M1 on 2026-11-25, and re-pinned the same day.
The M2 design (Part II, §18–§25) was drafted and approved on 2026-11-25,
and M2 was built the same day, the items below the cut line included. The M3
design (Part III, §26–§32) was drafted and approved on 2026-11-26, and M3 was
built the same day, the items below the cut line included. The M4 design
(Part IV, §33–§41) was drafted and approved on 2026-11-26, and M4 was
built the same day, the items below the cut line included. The M5 design
(Part V, §44–§50) was drafted on 2026-11-26 and approved on 2026-12-01,
with decisions 66 and 68 changed to follow v4. M5 was built the same day,
the items below the cut line included. The M6 design (Part VI, §51–§57)
was drafted and approved on 2026-12-01, and M6 was built the same day,
the items below the cut line included. The M7 design (Part VII, §58–§65)
was drafted and approved on 2026-12-01, and M7 was built the same day,
the items below the cut line included. The M8 design (Part VIII, §66–§73)
was drafted and approved on 2026-12-02, and M8 was built the same day,
the items below the cut line included. The M9 design (Part IX, §74–§80)
was drafted and approved on 2026-12-02, and M9 was built the same day,
the items below the cut line included. The M10 design (Part X, §81–§87)
was drafted and approved on 2026-12-02, and M10 was built the same day,
the items below the cut line included. The M11 design (Part XI, §88–§98)
was drafted and approved on 2026-12-02, and M11 was built the same day,
the items below the cut line included. The M12 design (Part XII,
§99–§111) was drafted and approved on 2026-12-02, and M12 was built the
same day, the items below the cut line included. The M13 design (Part
XIII, §112–§124) was drafted on 2026-12-04, revised the same day to add
HashMap and HashSet, and approved the same day, and M13 was built the
same day, the items below the cut line included.

**Reference:** Effect 4.1.5, which is the `effect@4.1.5` tag of
`Effect-TS/effect` (commit `e3aca1f`). The files are
`packages/effect/src/internal/effect.ts` and `internal/core.ts`, notably
`FiberImpl`, `exitFailCause`, `callbackOptions`, `setInterruptible`,
`OnExitImpl`, `forkUnsafe`, `raceAll`, `raceFirst` and `runSyncExitWith`.

**History:** M1 was first designed against `effect-smol` @ `3a1128c`
(4.0.0-beta.98), then adapted to Lua.
- §16 lists what the review of that draft changed.
- §17 lists what the re-pin to 4.1.5 changed.

Both list the decisions taken on the user's behalf.

## Sections

Section numbers are global and stable, and cross-references use them (§5.3,
§19). Each file is named after the first section it holds, so §N is in the file
with the largest prefix not above N.

### Part I: the runtime (M1)

| File | Sections |
|---|---|
| [00-overview.md](00-overview.md) | §0 Summary, §1 Goals and non-goals |
| [02-data-model.md](02-data-model.md) | §2 Cause, Exit, and the primitive ops |
| [03-run-loop.md](03-run-loop.md) | §3 The frame protocol, §4 The fiber, §5 The run loop and the skip rule |
| [06-async.md](06-async.md) | §6 Async and cancelers |
| [07-interruption.md](07-interruption.md) | §7 Interruption, masks and finalizers |
| [08-structured-concurrency.md](08-structured-concurrency.md) | §8 Children, `race`/`timeout`, running effects |
| [09-gen.md](09-gen.md) | §9 `gen` on coroutines (built in M2) |
| [10-scheduler.md](10-scheduler.md) | §10 The scheduler interface and the test scheduler |
| [11-invariants.md](11-invariants.md) | §11 Invariants |
| [12-m1-plan.md](12-m1-plan.md) | §12 Specs for M1, §13 Implementation order within M1 |
| [14-deviations.md](14-deviations.md) | §14 Deviations from Effect v4, §15 Open questions |
| [16-history.md](16-history.md) | §16 What the review changed, §17 What the re-pin to 4.1.5 changed |

### Part II: M2

Part II designs M2 on top of Part I's frames and fibers. It follows 4.1.5. §14
lists the deviations, and §25 the decisions taken on the user's behalf.

| File | Sections |
|---|---|
| [18-context.md](18-context.md) | §18 Fiber context |
| [19-scope.md](19-scope.md) | §19 Scope |
| [20-resources.md](20-resources.md) | §20 `acquireRelease`, `acquireUseRelease`, `forkIn`, `forkScoped` |
| [21-typed-errors.md](21-typed-errors.md) | §21 Typed error recovery and `Effect.exit` |
| [22-foreach.md](22-foreach.md) | §22 `forEach` and `all` |
| [23-m2-plan.md](23-m2-plan.md) | §23 Specs for M2, §24 Implementation order, §25 Decisions |

### Part III: M3

Part III designs M3: services, layers, running effects with callbacks, and the
luv scheduler. It follows 4.1.5, whose service keys are `Context.Service` and
`Context.Reference` (§26). On top of the files above, it reads `Context.ts`,
`Layer.ts`, `internal/layer.ts` and `Scheduler.ts`. §14 lists the deviations, and §32 the decisions taken on
the user's behalf.

| File | Sections |
|---|---|
| [26-services.md](26-services.md) | §26 Services: Context, keys and references |
| [27-layers.md](27-layers.md) | §27 Layers |
| [28-running.md](28-running.md) | §28 Run options, `runCallback`, and runners with a context |
| [29-luv.md](29-luv.md) | §29 The luv scheduler |
| [30-m3-plan.md](30-m3-plan.md) | §30 Specs for M3, §31 Implementation order, §32 Decisions |

### Part IV: M4

Part IV designs M4: the concurrency primitives. They are Ref, Deferred, Latch,
Semaphore, Queue and PubSub, with SynchronizedRef below the cut line. It
follows 4.1.5's modules:
- `Ref.ts`, `SynchronizedRef.ts`, `Deferred.ts` and `Latch.ts`;
- `Latch` in `internal/effect.ts` (line 5943);
- `Semaphore.ts`, `Queue.ts` and `PubSub.ts`.

Leffect's wakeups are always scheduled, so §33 adapts how waiters wait and
wake. §14 lists the deviations, and §41 the decisions taken on the user's
behalf.

| File | Sections |
|---|---|
| [33-primitives.md](33-primitives.md) | §33 Concurrency primitives: the shared rules |
| [34-ref.md](34-ref.md) | §34 Ref and SynchronizedRef |
| [35-deferred.md](35-deferred.md) | §35 Deferred and Latch |
| [36-semaphore.md](36-semaphore.md) | §36 Semaphore |
| [37-queue.md](37-queue.md) | §37 Queue |
| [38-pubsub.md](38-pubsub.md) | §38 PubSub |
| [39-m4-plan.md](39-m4-plan.md) | §39 Specs for M4, §40 Implementation order, §41 Decisions |

### Part V: M5

Part V designs M5: structural equality and hashing. It follows 4.1.5's
`Equal.ts` and `Hash.ts`, with `internal/equal.ts` and `internal/hash.ts`.
Neither imports anything from the runtime, so M5 depends on no earlier Part.
Below the cut line, Cause, Exit, `Cause.Done` and Context get their own
equality. §14 lists the deviations, and §50 the decisions taken on the user's
behalf.

| File | Sections |
|---|---|
| [44-equality.md](44-equality.md) | §44 Equal and Hash: the shared model, §45 Equal |
| [46-hash.md](46-hash.md) | §46 Hash |
| [47-runtime-values.md](47-runtime-values.md) | §47 Cause, Exit, Done and Context |
| [48-m5-plan.md](48-m5-plan.md) | §48 Specs for M5, §49 Implementation order, §50 Decisions |

### Part VI: M6

Part VI designs M6: the Clock and Random services. It follows 4.1.5's
`Clock.ts` and `Random.ts`, with the Clock code in `internal/effect.ts` and
`internal/random.ts`. It needs Part I's scheduler and Part III's
`Context.Reference`. The default clock reads the fiber's scheduler, so the
test scheduler's virtual clock drives it. Below the cut line, `withSeed`
ports v4's ISAAC generator. §14 lists the deviations, and §57 the decisions
taken on the user's behalf.

| File | Sections |
|---|---|
| [51-clock.md](51-clock.md) | §51 Clock, §52 `sleep`, `delay` and `timed` |
| [53-random.md](53-random.md) | §53 Random, §54 `withSeed` |
| [55-m6-plan.md](55-m6-plan.md) | §55 Specs for M6, §56 Implementation order, §57 Decisions |

### Part VII: M7

Part VII designs M7: Duration, then Schedule and the Effect functions that
run one. It follows 4.1.5's `Duration.ts`, `Schedule.ts`,
`internal/schedule.ts` and the Done helpers of `Pull.ts`. Duration is pure.
Schedule needs the Clock and Random of Part VI, `Cause.Done` from Part IV and
a Reference from Part III. The runtime's `sleep`, `delay`, `timeout` and
`timed` move onto Duration, revising M6's decisions 79 to 81. `repeat`,
`while` and `until` are Lua keywords, so they become `repeat_`, `while_` and
`until_`. Below the cut line are `concat`, `max` and `min`. §14 lists the
deviations, and §65 the decisions taken on the user's behalf.

| File | Sections |
|---|---|
| [58-duration.md](58-duration.md) | §58 Duration, §59 Durations in the runtime |
| [60-schedule.md](60-schedule.md) | §60 Schedule: the model, §61 Constructors and combinators |
| [62-repetition.md](62-repetition.md) | §62 `repeat_`, `retry` and `schedule` |
| [63-m7-plan.md](63-m7-plan.md) | §63 Specs for M7, §64 Implementation order, §65 Decisions |

### Part VIII: M8

Part VIII designs M8: Option and Result, and the functions every earlier
Part left out for want of them. It follows 4.1.5's `Option.ts`, `Result.ts`,
`internal/option.ts` and `internal/result.ts`, and for the added functions
their modules: `Effect.ts`, `Context.ts`, `Exit.ts`, `Cause.ts`, the M4
primitives, `Duration.ts` and `Schedule.ts`. In 4.1.5, Option and Result are
data, not effects. One shipped behavior changes: `repeatOrElse` passes an
Option. Below the cut line are Do notation and `gen`, `Result.try`, ISO 8601
durations, `concatResult` and SynchronizedRef's `*SomeEffect` forms. Logging
is M9 (decision 111). §14 lists the deviations, and §73 the decisions taken
on the user's behalf.

| File | Sections |
|---|---|
| [66-option.md](66-option.md) | §66 Option and Result: the shared model, §67 Option |
| [68-result.md](68-result.md) | §68 Result |
| [69-runtime-options.md](69-runtime-options.md) | §69 The functions that waited, §70 Duration and Schedule |
| [71-m8-plan.md](71-m8-plan.md) | §71 Specs for M8, §72 Implementation order, §73 Decisions |

### Part IX: M9

Part IX designs M9: logging. It follows 4.1.5's `LogLevel.ts`, `Logger.ts`,
`References.ts` and `Console.ts`, and the logging part of
`internal/effect.ts`. All logging state is References in the fiber's
context. M9 adds `Cause.pretty`, a small Console, and `fiber:getRef`. Below
the cut line are the structured and JSON formats and `Logger.batched`.
Tracing is M10 (decision 113). §14 lists the deviations, and §80 the
decisions taken on the user's behalf.

| File | Sections |
|---|---|
| [74-logging.md](74-logging.md) | §74 Logging: the model, §75 The Effect functions and LogLevel |
| [76-loggers.md](76-loggers.md) | §76 Logger, §77 Cause.pretty, Console and JSON |
| [78-m9-plan.md](78-m9-plan.md) | §78 Specs for M9, §79 Implementation order, §80 Decisions |

### Part X: M10

Part X designs M10: tracing. It follows 4.1.5's `Tracer.ts`, the tracer
References, the tracing part of `internal/effect.ts`, and `tracerLogger`.
All tracing state is in the fiber's context, as logging state is. Spans end
with their effect's Exit. `CurrentLoggers` gains `tracerLogger`. Below the
cut line are the `Layer` span functions and `Effect.fn`. §14 lists the
deviations, and §87 the decisions taken on the user's behalf.

| File | Sections |
|---|---|
| [81-tracing.md](81-tracing.md) | §81 Tracing: the model, §82 Making a span |
| [83-spans.md](83-spans.md) | §83 The Effect functions, §84 tracerLogger, Layer and Effect.fn |
| [85-m10-plan.md](85-m10-plan.md) | §85 Specs for M10, §86 Implementation order, §87 Decisions |

### Part XI: M11

Part XI designs M11: Schema. It follows 4.1.5's `Schema.ts`,
`SchemaAST.ts`, `SchemaParser.ts`, `SchemaIssue.ts`, `SchemaGetter.ts` and
`SchemaTransformation.ts`, and the parser in
`internal/schema/interpreter.ts`. Schema needs no Later module. A schema
decodes a value, encodes it back through its transformations, and reports
issues with v4's messages. Lua's one nil, its one kind of table and its
byte strings set rules of their own (§88.5). Below the cut line are more
checks, defaults, tagged structs, the rest forms, and the Option and
Result schemas. §95 lists what is left out, §14 the deviations, and §98
the decisions taken on the user's behalf.

| File | Sections |
|---|---|
| [88-schema.md](88-schema.md) | §88 Schema: the model, §89 Decoding and encoding |
| [90-schemas.md](90-schemas.md) | §90 The schemas, §91 Checks |
| [92-transformations.md](92-transformations.md) | §92 Transformations, §93 Issues and messages |
| [94-more-schemas.md](94-more-schemas.md) | §94 Below the cut line, §95 Left out |
| [96-m11-plan.md](96-m11-plan.md) | §96 Specs for M11, §97 Implementation order, §98 Decisions |

### Part XII: M12

Part XII designs M12: Stream. It follows 4.1.5's `Stream.ts`, `Sink.ts`,
`Pull.ts` and `Take.ts`, the parts of `Channel.ts` under them, and
`SubscriptionRef.ts`. Stream needs no other Later module. A stream is
pulled one chunk at a time; a run builds it in a scope and closes the
scope when it ends, so its resources and fibers end with it. Channel stays
internal. Leffect's fibers start on the next tick and its wakeups are
scheduled, so concurrent operators keep v4's values, orders per source,
chunks and end rules, but not every interleaving (§104.1). Below the cut
line are nine groups, SubscriptionRef among them. §108 lists what is left
out, §14 the deviations, and §111 the decisions taken on the user's
behalf. Files with three-digit numbers sort before `11-` in a listing;
the rule above still finds each section.

| File | Sections |
|---|---|
| [99-stream.md](99-stream.md) | §99 Stream: the model, §100 Running a stream |
| [101-sources.md](101-sources.md) | §101 Sources, §102 Transforming a stream |
| [103-combining.md](103-combining.md) | §103 Sequencing, errors and resources, §104 Concurrency |
| [105-time.md](105-time.md) | §105 Time, §106 Sink |
| [107-more-streams.md](107-more-streams.md) | §107 Below the cut line, §108 Left out |
| [109-m12-plan.md](109-m12-plan.md) | §109 Specs for M12, §110 Implementation order, §111 Decisions |

### Part XIII: M13

Part XIII designs M13: STM. 4.1.5 has no STM module: its transactions
are `Effect.tx`, `Effect.txRetry` and `Effect.Transaction`, with the Tx
modules. Part XIII follows the Transactions part of 4.1.5's `Effect.ts`,
`TxRef.ts`, `TxDeferred.ts`, `TxSemaphore.ts`, `TxChunk.ts`,
`TxQueue.ts`, `HashMap.ts` and `HashSet.ts`, and below the cut line
`TxPubSub.ts`, `TxSubscriptionRef.ts`, `TxReentrantLock.ts`,
`TxPriorityQueue.ts`, `TxHashMap.ts` and `TxHashSet.ts`. A transaction
reads and writes TxRefs through a journal. It commits at once when
nothing it used has changed, and runs again otherwise. `txRetry` waits
for a commit. M13 adds no op and no frame kind. HashMap and HashSet are
v4's immutable hash trie, written without bitwise operators. Below the
cut line are four groups. §121 lists what is left out, §14 the
deviations, and §124 the decisions taken on the user's behalf.

| File | Sections |
|---|---|
| [112-stm.md](112-stm.md) | §112 STM: the model, §113 Transactions |
| [114-txref.md](114-txref.md) | §114 TxRef, §115 TxDeferred and TxSemaphore |
| [116-txqueue.md](116-txqueue.md) | §116 TxChunk, §117 TxQueue |
| [118-hashmap.md](118-hashmap.md) | §118 HashMap, §119 HashSet |
| [120-more-tx.md](120-more-tx.md) | §120 Below the cut line, §121 Left out |
| [122-m13-plan.md](122-m13-plan.md) | §122 Specs for M13, §123 Implementation order, §124 Decisions |
