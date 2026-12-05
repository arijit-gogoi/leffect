
# Leffect

An Effect-TS (v4)-style effect system for Lua: lazy effects, a fiber runtime,
typed errors, structured concurrency, interruption, resource safety, and
services/layers. Effect TS's behavior is the reference: when in doubt, match it.

## Decisions (settled)

- **Targets:** LuaJIT 2.1 and Lua 5.4, both tested in CI. Write in the common
  subset: Lua 5.1 syntax plus yieldable `pcall`. No `//`, no bitwise operators,
  no `<close>`, no integer-only APIs. Plain Lua 5.1 is unsupported (it can't
  yield across `pcall`).
- **Hosts:** the runtime is host-agnostic behind a scheduler interface:
  `scheduler:schedule(fn)` (next tick), `scheduler:after(ms, fn)` returning a
  cancel function, and `scheduler:now()`. Build adapters in this order: test
  scheduler (pure Lua, virtual clock) → luv → OpenResty → LÖVE/Defold tick.
- **Async primitive:** `Effect.async(function(resume) ... return canceler end)`.
  Every async operation returns a canceler (a function, an Effect, or nil).
  `resume` is one-shot: ignore every call after the first. Wakeups always go
  through `scheduler:schedule`, so run loops never nest.
- **Interruption:**
  - It's cooperative and checked between instructions and at async suspension.
  - `fiber:interrupt()` waits for the target's finalizers to finish;
    `interruptFork` doesn't wait.
  - Interruption is a Cause, not a failure: `catchAll` must not catch it.
  - Finalizers always run uninterruptibly, and their errors are added to the
    Cause. One exception, as in Effect 4.1.5: when an interrupt skips a
    recovery handler, the Fail reasons are dropped, and only the Die and
    Interrupt reasons stay (`specifications/03-run-loop.md` §5.3).
  - The runtime never throws into user code. On failure or interrupt, abandon
    the suspended gen coroutine.
- **Errors:** expected failures are tagged tables (`{ _tag = "NotFound", ... }`).
  Defects are caught with `xpcall` plus a traceback. Exit is
  Success | Failure(Cause), and exits are themselves effects. Cause is a flat
  list of reasons (Fail | Die | Interrupt), as in Effect v4.
- **API style:** methods via a shared metatable (`eff:map(f)`, `eff:flatMap(f)`)
  plus module functions (`Effect.succeed`, `Effect.all`).
- **Types:** plain Lua with LuaLS `---@` annotations from day one. Teal, Luau
  and Nebra definition files may come later.

## Layout

```
src/leffect/
  init.lua          -- public entry: Cause, Clock, Console, Context, Deferred,
                    -- Duration, Effect, Equal, Exit, Fiber, Hash, HashMap,
                    -- HashSet, Latch, Layer, LogLevel, Logger, Option, PubSub,
                    -- Pull, Queue, Random, Ref, References, Result, Schedule,
                    -- Schema, SchemaGetter, SchemaIssue, SchemaTransformation,
                    -- Scope, Semaphore, Sink, Stream, SubscriptionRef,
                    -- SynchronizedRef, Take, Tracer, TxChunk, TxDeferred,
                    -- TxHashMap, TxHashSet, TxPriorityQueue, TxPubSub,
                    -- TxQueue, TxReentrantLock, TxRef, TxSemaphore,
                    -- TxSubscriptionRef, run
  core.lua          -- effect representation: shared metatable, op names, primitives
  effect.lua        -- public API: constructors, combinators, runners, and
                    -- the transactions: tx, txRetry, Transaction
  exit.lua
  cause.lua         -- Cause, plus Cause.Done
  runtime.lua       -- fiber run loop, frames, gen, onExitUnsafe
  fiber.lua
  context.lua       -- Context: services, Service and Reference keys
  layer.lua         -- Layer: building services, shared through a MemoMap
  scope.lua         -- Scope
  waitlist.lua      -- internal: the ordered line of waiters
  ref.lua, synchronizedref.lua
  deferred.lua, latch.lua, semaphore.lua
  queue.lua, pubsub.lua
  equal.lua, hash.lua -- structural equality and hashing
  clock.lua, random.lua -- the Clock and Random services
  duration.lua      -- Duration: spans of time, decoded from any duration input
  schedule.lua      -- Schedule, and repeat_, retry and schedule for Effect
  option.lua, result.lua -- Option and Result: data, not effects
  format.lua        -- internal: the text of values, and JSON, for Option,
                    -- Result and the loggers
  loglevel.lua, logger.lua -- LogLevel and Logger: levels, loggers, formats
  references.lua    -- References: the log and tracer keys
  console.lua       -- Console: where loggers write
  tracer.lua        -- Tracer: spans, the native tracer, the tracing keys
  schema.lua        -- Schema: schemas, checks, runners, SchemaError
  schemaissue.lua   -- SchemaIssue: issues and the default formatter
  schemagetter.lua, schematransformation.lua -- getters and transformations
  schemaast.lua     -- internal: nodes, flip, toType, union candidates
  schemaparser.lua  -- internal: the parser, and runners that fail with issues
  stream.lua        -- Stream: sources, operators, runners
  sink.lua          -- Sink: the consumers a stream runs into
  pull.lua, take.lua -- Pull's Done helpers, and Take
  channel.lua       -- internal: channels, the machinery under Stream and Sink
  effectextra.lua   -- internal: Effect combinators the stream modules share
  subscriptionref.lua -- SubscriptionRef: a Ref whose changes are a stream
  rcref.lua, rcmap.lua -- internal: resources shared by reference counting,
                    -- under Stream.share and Stream.groupBy
  hashmap.lua, hashset.lua -- HashMap and HashSet: immutable, on a hash trie
  txref.lua         -- TxRef: the reference a transaction reads and writes
  txdeferred.lua, txsemaphore.lua
  txchunk.lua, txqueue.lua
  txpubsub.lua, txsubscriptionref.lua
  txreentrantlock.lua, txpriorityqueue.lua
  txhashmap.lua, txhashset.lua -- a HashMap or a HashSet in a TxRef
  scheduler/test.lua
  scheduler/luv.lua -- luv adapter; luv is optional
spec/               -- busted specs
specifications/     -- the runtime design, one file per topic
```

## Tooling

- Tests: `busted` · Format: `stylua` · Lint: `luacheck` (or `selene`)
- Package: LuaRocks rockspec
- CI: GitHub Actions matrix (LuaJIT 2.1, Lua 5.4) via `leafo/gh-actions-lua` and
  `leafo/gh-actions-luarocks`

## Runtime rules

- Effects are data: tables with an `_op` field. Nothing runs until a runtime
  runs it.
- The run loop is a `while` loop over an explicit stack of frames (the frame
  protocol in `specifications/03-run-loop.md` §3). Use it from M0 on. The loop
  must never recurse, so a million chained `flatMap`s must not overflow.
- Before implementing any feature, write busted specs describing Effect TS's
  behavior in its edge cases (for example, interrupt during acquire, or failure
  inside a finalizer). Then make them pass.

## Milestones

- **M0, effects as data:** `succeed`, `fail`, `die`, `sync`, `map`, `flatMap`,
  `catchAll`, Exit, Cause, `runSync`.
  Done when: 1e6 flatMaps don't overflow, `fail` short-circuits, a throw inside
  `sync` becomes a defect with a traceback.
- **M1, fibers:** test scheduler, `async` with cancelers, fibers,
  `fork`/`join`, `interrupt`, finalizer stack, `ensuring`,
  `uninterruptibleMask`, `sleep`, `race`, `timeout`.
  Done when: the virtual clock drives `sleep`, a timeout interrupts the loser,
  finalizers run on interrupt, a late callback is ignored.
- **M2, ergonomics:** `gen` on coroutines, `catchTag`, `Scope`,
  `acquireRelease`, `all`/`race`/`forEach` with concurrency limits.
- **M3, real world:** luv adapter, `runCallback`, Context (`Context.Service`,
  `Context.Reference`), Layer.
- **M4, concurrency primitives:** Ref, Deferred, Latch, Semaphore, Queue,
  PubSub.
- **M5, equality:** Equal and Hash, and equality for Cause,
  Exit, `Cause.Done` and Context.
- **M6, Clock and Random:** the Clock service on the fiber's scheduler, `sleep`
  through it, `delay`, `timed`, `Fiber.getCurrent`, the Random service, and
  `Random.withSeed`.
- **M7, Duration and Schedule:** Duration, and durations in `sleep`,
  `delay`, `timeout` and `timed`; the Schedule model, constructors and
  combinators; `Effect.repeat_`, `retry`, `schedule` and their `OrElse` forms;
  and `concat`, `max` and `min`.
- **M8, Option and Result:** both modules, as data; the functions earlier
  milestones left out for want of them (`Effect.option`, `result`,
  `timeoutOption`, `serviceOption`, `all`'s `mode`, `Queue.poll`, Ref's
  `*Some`, Duration's `divide`, and the rest); `repeatOrElse` passes an
  Option; Do notation and `gen`, `Result.try`, ISO 8601 durations, and
  `concatResult`.
- **M9, logging:** `LogLevel`; `Effect.log` and its levels,
  `annotateLogs`, `withLogSpan` and `withLogger`; `Logger` with
  `defaultLogger`, the text formats, the console loggers and `layer`; the log
  References; `Cause.pretty`; a small `Console`; the structured and
  JSON formats, and `Logger.batched`.
- **M10, tracing:** `Tracer` and its spans; `withSpan` and its
  relatives on Effect; the tracer References; `tracerLogger`, which joins
  the default loggers; the `Layer` span functions and `Effect.fn`.
- **M11, Schema:** schemas and their AST; decoding and encoding, with the
  runners and `SchemaError`; the primitive, literal, struct, tuple, array,
  record and union schemas; checks; transformations with `SchemaGetter` and
  `SchemaTransformation`; `SchemaIssue` and its default formatter;
  more checks, defaults, tagged structs, the rest forms, and
  the Option and Result schemas.
- **M12, Stream:** streams on pulls and chunks, with Pull, Take and
  Sink, and an internal Channel; the sources, the operators, the runners;
  errors, resources and retry; concurrency (`mapEffect`, `merge`,
  `flatMap`, `switchMap`, `buffer`, `zip`) and time;
  more sources, operators and error handling, merging, zipping and
  racing, rate limits and aggregation, broadcasting and grouping, Do
  notation, more sinks, and SubscriptionRef.
- **M13, STM:** v4's transactions, `Effect.tx`, `Effect.txRetry` and
  `Effect.Transaction`, with TxRef, TxDeferred, TxSemaphore, TxChunk and
  TxQueue; HashMap and HashSet; TxPubSub and
  TxSubscriptionRef, TxReentrantLock, TxPriorityQueue, and TxHashMap
  and TxHashSet.
- **M14, platform:** FileSystem, Path, Terminal, Stdio and PlatformError,
  with ByteSize, Redacted and Runtime; a public JSON parser, `Json`, and
  Schema's JSON names; child processes and command lines;
  TCP, UDP and WebSocket sockets; addresses and DNS; HTTP's client,
  server, router and multipart; and the luv layers for all of them, in
  `leffect.luv`, with HTTP/1.1 and WebSockets written in Lua.
- **Later:** the platform on the other hosts.

## Reference

- `specifications/`: the runtime design, one file per topic. Its `README.md`
  holds the status, the reference and the section map.
  - Part I (files `00`–`16`) covers frames, the run loop, async, interruption
    delivery, structured concurrency, gen, the scheduler, the invariants and
    the M1 spec list.
  - Part II (files `18`–`23`) covers M2: the fiber context, Scope, resources,
    typed catches, `forEach`/`all`, and the M2 spec list.
  - Part III (files `26`–`30`) covers M3: services (Context, keys,
    references), layers, `runCallback`, the luv scheduler, and the M3 spec
    list. The user approved it on 2026-11-26.
  - Part IV (files `33`–`39`) covers M4: the shared rules for waiting and
    waking, Ref, Deferred, Latch, Semaphore, Queue, PubSub, and the M4 spec
    list. The user approved it on 2026-11-26.
  - Part V (files `44`–`48`) covers M5: Equal, Hash, equality for the
    runtime's values, and the M5 spec list. The user approved it on
    2026-12-01.
  - Part VI (files `51`–`55`) covers M6: Clock, `sleep`, `delay` and
    `timed`, Random, `withSeed`, and the M6 spec list. The user approved it
    on 2026-12-01.
  - Part VII (files `58`–`63`) covers M7: Duration, durations in the
    runtime, Schedule, `repeat_`, `retry` and `schedule`, and the M7 spec
    list. The user approved it on 2026-12-01.
  - Part VIII (files `66`–`71`) covers M8: Option, Result, and the
    functions that waited for them, and the M8 spec list. The user
    approved it on 2026-12-02.
  - Part IX (files `74`–`78`) covers M9: logging, `Cause.pretty`, the
    Console, and the M9 spec list. The user approved it on
    2026-12-02.
  - Part X (files `81`–`85`) covers M10: tracing, spans,
    `tracerLogger`, and the M10 spec list. The user approved it on
    2026-12-02.
  - Part XI (files `88`–`96`) covers M11: Schema, its checks,
    transformations and issues, and the M11 spec list. The user approved
    it on 2026-12-02.
  - Part XII (files `99`–`109`) covers M12: Stream, Sink, Pull and Take,
    concurrency and time, the later batches, and the M12 spec list.
    The user approved it on 2026-12-02.
  - Part XIII (files `112`–`122`) covers M13: transactions, TxRef and
    the Tx modules, HashMap and HashSet, the later batches, and the M13
    spec list. The user approved it on 2026-12-04.
  - Part XIV (files `125`–`139`) covers M14: the platform model,
    PlatformError, Redacted, ByteSize and Runtime, FileSystem and Path,
    Terminal and Stdio, process, socket, net, HTTP's data, client,
    server, router and multipart, the luv layers, the names left out,
    and the M14 spec list, with the `Json` module in §133.1. The user
    approved it on 2026-12-05.

  Follow it. Propose changes to the specifications before deviating in code.
- Effect v4's source, pinned to Effect 4.1.5: the `effect@4.1.5` tag of
  `Effect-TS/effect` (commit `e3aca1f`). Read
  `packages/effect/src/internal/effect.ts` and `internal/core.ts` for the run
  loop's structure and for the behavior to match. M1 was first written against
  `Effect-TS/effect-smol` @ `3a1128c` (4.0.0-beta.98), which is now frozen.
