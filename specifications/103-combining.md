# Stream: sequencing, errors and resources, and concurrency

Part XII (M12) of the [Leffect specifications](README.md).

## 103. Sequencing, errors and resources

### 103.1 Sequencing

| Function | Semantics |
|---|---|
| `Stream.flatMap(stream, f, options)` | For each element `a`, runs the stream `f(a)` and emits its chunks. Without `options.concurrency`, the inner streams run one after another, in order (Stream.ts 2879). With it, §104.2. |
| `Stream.flatten(stream, options)` | `flatMap` with each element as the inner stream. |
| `Stream.flattenArray(stream)` | Emits each element, a list, as a chunk; empty lists are skipped (§102.7). |
| `Stream.flattenIterable(stream)` | Emits each element, a list, as one chunk, and skips empty ones. With lists for iterables, it is `flattenArray` (decision 170). |
| `Stream.concat(stream, that)` | Emits `stream`, then `that`. |
| `Stream.prepend(stream, list)` | Emits the list's values, as one chunk, then the stream. |
| `Stream.onStart(stream, effect)` | Runs `effect` at the first pull, before the stream is built. |
| `Stream.onFirst(stream, f)` | Runs `f(a)`, an effect, on the first element, after its chunk is pulled and before it is emitted. |
| `Stream.onEnd(stream, effect)` | Runs `effect` when the stream ends without failing, before downstream sees the end. A stream stopped early, under `take`, never runs it. |

**Each inner stream runs in a child scope.** `flatMap` and `concat` run
their parts in child scopes of the run's scope, and close each child
scope, with a success, when its part ends, before the next part starts
(Channel.ts 2989, 3221). So the finalizers of `stream` run before `that`
starts, even when `take` stopped `stream` early. An `onStart`, `onFirst`
or `onEnd` effect that fails fails the stream with its error.

### 103.2 Resources and hooks

| Function | Semantics |
|---|---|
| `Stream.ensuring(stream, effect)` | Runs `effect` once, when the stream ends, fails or is stopped. |
| `Stream.onExit(stream, f)` | Runs `f(exit)` once, with the exit of the stream's own scope: a success with nil at its end, a failure as it fails, or the enclosing scope's exit when it was stopped early (§100.2). |
| `Stream.onError(stream, f)` | Runs `f(cause)` when that exit is a failure, an interrupt included. |

All three are built on `fromTransformBracket` (§99.5). Nested
`ensuring(A)` inside `ensuring(B)` runs A, then B, when the stream ends;
with `take` between them, B runs at take's end and A when the run ends
(`ctl-hooks.out` 3a, 3b). `Stream.scoped` (§101.2) closes a scope at the
same moments.

### 103.3 Errors

The handlers catch failures of the stream above them, not of the stream
below (§100.3). The output already emitted stays emitted. When a pull
fails, its whole chunk is lost, so a raise in `map`'s `f` loses the
chunk it was mapping.

`catchCause` (Channel.ts 5528) runs the failing stream in a child scope.
On a failure that isn't a Done, it calls the handler, closes the child
scope with the failure, and goes on with the handler's stream in a new
child scope. The handler's stream isn't guarded: its failure fails the
output. A Done passes through. When the fiber that pulls is interrupted
from outside, no handler runs; an interrupt that the stream itself
produces is a cause like any other.

| Function | Catches | Then |
|---|---|---|
| `Stream.catchCause(stream, f)` | any cause, defects and interrupts included | the stream `f(cause)` |
| `Stream.catchAll(stream, f)` | the first error, when the cause has no defect (`Cause.findRecoverableError`) | the stream `f(e)`. v4's `catch` (decision 169). |
| `Stream.catchIf(stream, predicate, f, orElse)` | an error for which `predicate(e)` is true | `f(e)`; other errors go to `orElse(e)` when given, or fail again |
| `Stream.catchTag(stream, tag, f, orElse)` | an error whose `_tag` is `tag`, or one of a list of tags | `f(e)`, as `catchIf` |
| `Stream.catchTags(stream, cases, orElse)` | an error whose `_tag` is a key of `cases` | `cases[tag](e)`, as `catchIf` |
| `Stream.catchDefect(stream, f)` | the first defect | the stream `f(defect)` |
| `Stream.orElseIfEmpty(stream, f)` | an end with no element emitted | the stream `f()`, after the source's scope closes with a success |
| `Stream.orElseSucceed(stream, f)` | an error, as `catchAll` | a last element `f(e)`, then the end |
| `Stream.ignore(stream)` | an error, as `catchAll` | the end |
| `Stream.ignoreCause(stream)` | any cause | the end |

| Function | Semantics |
|---|---|
| `Stream.mapError(stream, f)` | Maps each error of the cause with `f`. Defects and interrupts stay. |
| `Stream.orDie(stream)` | Turns each error into a defect with the same value. |
| `Stream.tapCause(stream, f)` | On a failure, runs `f(cause)`, an effect, then fails with the same cause. |
| `Stream.tapError(stream, f)` | On a failure with an error, runs `f(e)`, then fails again. The failing stream's finalizers run first. |

A miss of `catchIf`, `catchTag` or `catchTags` still closes the failing
child scope first, then fails again with the same cause.

### 103.4 `retry`

`Stream.retry(stream, policy)` (Stream.ts 10454) runs the stream again
after an error, following a schedule. `policy` is a schedule, or a
function that returns one, as in v4, where the function only helps the
types.
- Each attempt builds the stream again, in a new child scope. When an
  attempt fails, its scope closes with the failure, before the delay.
- The schedule's input is the error. Its delay is slept, then the next
  attempt starts.
- **The schedule starts again whenever an attempt emits its first
  element.** So a stream that always emits and then fails is retried
  forever at the first delay.
- When the schedule ends, the stream fails with the last error.
- A cause with a defect, and an interrupt alone, are never retried.
- `Schedule.CurrentMetadata` holds the step's metadata inside the stream,
  as `Effect.retry` gives it (§60.4).

Records with `exponential(100)` and `upTo({ times = 3 })`, on a stream
that always fails before emitting: attempts at 0, 100, 300 and 700, then
the failure at 700 (`ctl-catch.out` r1).

### 103.5 Services and spans

| Function | Semantics |
|---|---|
| `Stream.provide(stream, layerOrContext)` | Builds the layer in the stream's scope when the stream is built, and provides its services to the build and every pull. A Context is provided as `provideContext`. |
| `Stream.provideContext(stream, context)` | Merges the context over the current one, for the build and every pull. |
| `Stream.provideService(stream, key, service)` | Provides one service. |
| `Stream.provideServiceEffect(stream, key, effect)` | Runs `effect` once per run, when the stream is built, and provides its value. |
| `Stream.updateContext(stream, f)` | Provides `f(context)`, computed once when the stream is built. |
| `Stream.updateService(stream, key, f)` | Provides `f(service)` under `key`, computed once when the stream is built. |
| `Stream.withSpan(stream, name, options)` | Makes a span when the stream is built, with M10's options (§83). It is the parent span of the build and of every pull, and ends with the stream's exit. |

## 104. Concurrency

### 104.1 Fibers in a stream

Some operators run part of a stream on fibers of their own: `mapEffect`
and `tap` with a concurrency above 1, `flatMap` with a concurrency,
`mergeAll`, `switchMap`, `merge` and the operators built on it
(`timeoutOrElse`, `interruptWhen`), `buffer`, `zip`, `callback`,
`debounce`, `haltWhen`, `aggregateWithin`, and the runners of §104.7. Each
forks its fibers into a scope of the stream: the scope of its
`fromTransformBracket`, or the run's scope. So when the stream ends,
fails or is stopped, closing that scope interrupts the fibers and waits
for them (`forkIn`, §20).

**Two runtime rules differ from v4** (decision 163):
- **Forks start on the next tick** (§14). v4 starts some fibers at once:
  `callback`'s, `haltWhen`'s, and the fibers that `mapEffect` runs its
  effects on.
- **Wakeups are scheduled** (invariant 1). v4 resumes a waiting fiber
  inline in a few places: an offer to a queue of capacity 0, a take that
  frees room for a waiting offer, and a fiber's exit observers. It also
  batches tasks per fiber, where Leffect has one queue.

So the specs pin only what doesn't depend on these rules (the contract,
`concurrency.md`, section 5.2 of the ground truth):
- the values, and their order within each source;
- the chunk boundaries that an operator keeps: `merge`, `mergeAll`,
  `flatMap` and `switchMap` keep the inner chunks, `bufferArray` keeps
  the chunks, `zip` aligns them (§104.6), and `mapEffect` and `tap` emit
  singletons;
- when the output ends and when it fails, and which exit each part's
  finalizers see, where §104.2 to §104.7 call it a rule;
- the records with timed sources under the test clock.

They don't pin the interleaving of different sources at one instant, the
chunks of the operators that batch what is available (`buffer`,
`callback`, `fromQueue`, `fromPubSub`), what a dropping or sliding buffer
keeps when its producer is synchronous, or the exit kinds that v4 itself
races on (`concurrency.md`, section 5.3).

**Yield points follow v4,** so that synchronous sources interleave as in
v4 where they can (`concurrency.md`, section 1.5): `merge`'s sides yield after
each offer, `mergeAll`'s workers yield before each offer, and `buffer`'s
producer, `mapEffect`'s loops and the runners never yield. The internal
`forever` has v4's `disableYield` option for this.

**The test scheduler** fires the timers due at one time in the order they
were set, and runs everything they wake before it fires the next (§10.2),
as v4's `TestClock.adjust` does. Timed records then match v4's.

### 104.2 `mapEffect` with concurrency

`Stream.mapEffect(stream, f, { concurrency = n, unordered = u })`
(Channel.ts 2465). A `concurrency` of nil, or a number up to 1, runs one
at a time, with no fiber. Above that, each `f(a, i)` runs on its own
fiber, at most `n` at once (`"unbounded"`: no limit), and the output is a
queue of capacity 0. The output chunks are singletons either way.
- **Ordered** (the default): results are emitted in input order. A new
  effect starts only when a result has been taken, so at most `n` are in
  flight. A failure of an effect fails the output at once: the earlier
  elements still running are dropped and interrupted. An end or failure
  of the stream comes after every earlier element.
- **Unordered** (`unordered = true`): results are emitted as they finish.
  A fiber keeps its slot until the consumer has taken its result. The
  stream's end or failure comes after every effect in flight.

Records, concurrency 3, durations of 300, 100, 200, 50, 100 and 10 ms for
elements 1 to 6: ordered emits `[1]`, `[2]`, `[3]` at 300, `[4]` at 350,
then `[5]`, `[6]` at 400; unordered emits 2, 4, 3, 6, 5, 1 at 100, 150,
200, 210, 250, 300 (`conc-mapeffect.out`).

`flattenEffect` and `tap` take the same options.

### 104.3 `merge`

`Stream.merge(stream, that, { haltStrategy = s })` (Channel.ts 8816) runs
both streams at once, each on a fiber, and emits their chunks as they
arrive, through a queue of capacity 0. Chunks keep their boundaries.
- `haltStrategy` decides which end ends the output: `"both"` (the
  default) when both have ended, `"left"` or `"right"` when that side
  ends, `"either"` when either does. The other side is then interrupted,
  and its finalizers see the interrupt.
- A failure of either side fails the output at once; the other side is
  interrupted.
- A side whose finalizer fails after its normal end fails the output.
- When the output is stopped early, both sides are interrupted, the
  right one first, and their finalizers see the interrupt. A finalizer
  failure of a side is then lost, as in v4.

| Function | Semantics |
|---|---|
| `Stream.mergeLeft(left, right)` | Emits `left`'s elements, while `right` runs and its elements are dropped. The output ends with `left`. |
| `Stream.mergeRight(left, right)` | The same with the roles swapped. |

Records, left every 100 ms and right every 150 ms: `[1]` at 100, `[10]`
at 150, `[2]` at 200, `[20]` and `[3]` at 300 (`conc-merge.out`).

### 104.4 `flatMap` with concurrency, `mergeAll` and `switchMap`

`Stream.flatMap(stream, f, { concurrency = n, bufferSize = b })`, with
`n` above 1 or `"unbounded"`, runs the inner streams at once (Channel.ts
8538, `mergeAll`):
- Each element of the stream starts one inner stream, even when several
  arrive in one chunk. At most `n` run at once.
- A loop pulls the stream. While every slot is busy, it pulls one element
  ahead, and races that pull against a free slot.
- Each inner stream runs on a fiber, in a child scope, and offers its
  chunks, which keep their boundaries, to a queue of `bufferSize` chunks,
  16 by default.
- The output ends after the stream and every inner stream have ended.
- A failure of the stream or of an inner stream fails the output at once.
  The inner streams still running then see the failure as their scope's
  exit, newest first, before their fibers are interrupted.
- When the output is stopped early, the running inner streams see a
  success.
- An inner stream whose finalizer fails, after its normal end or on an
  early stop, fails the output.

| Function | Semantics |
|---|---|
| `Stream.mergeAll(streams, { concurrency = n, bufferSize = b })` | `flatten(fromIterable(streams), options)`: the streams of a list, `n` at once. `concurrency` is required, as in v4. |
| `Stream.flatten(stream, options)` | `flatMap` with each element as the inner stream (§103.1). |
| `Stream.switchMap(stream, f, { concurrency = n, bufferSize = b })` | `flatMap` that keeps only the newest `n` inner streams, 1 by default: when another one would start, the oldest is interrupted, after the new one is built. Its finalizers see the interrupt, and a failure of them is dropped. The output ends after the last inner stream. |

Records: with concurrency 2, inner streams that emit every 100 ms, and
an outer `[1,2],[3]`, inner 3 starts at 200 when inner 1 ends; with
`switchMap` on `make(1,2,3)`, only inner 3 runs (`conc-flatmap.out`).

### 104.5 `buffer` and `bufferArray`

Both run the stream ahead of its consumer on a fiber, into a queue, and
deliver what the queue holds before a failure. Their names are swapped
between v4's Stream and Channel, and Leffect keeps the Stream ones
(Stream.ts 7384, 7499):
- **`Stream.buffer(stream, { capacity = c, strategy = s })`** queues
  elements: the capacity counts elements, and each pull takes everything
  queued, as one chunk.
- **`Stream.bufferArray(stream, options)`** queues chunks: the capacity
  counts chunks, and their boundaries stay.

`capacity` is a number or `"unbounded"`. `strategy` is `"suspend"` (the
default), `"dropping"` or `"sliding"`, as for `Queue.make` (§37.2), and is
ignored when unbounded. Records with a source that emits every 30 ms,
capacity 2 and a consumer that takes 100 ms per chunk: `buffer` with
`"sliding"` emits `[1,2]` at 30, `[6,7]` at 130 and `[8,9]` at 230
(`conc-buffer.out`).

### 104.6 `zip` and `zipWith`

`Stream.zipWith(stream, that, f)` (Stream.ts 5062) pairs the elements of
two streams by position and emits `f(a, b)`. `Stream.zip(stream, that)`
emits the pairs as lists `{ a, b }`.
- A pull that has no element left on either side pulls both, each on a
  fiber, and joins them. Otherwise it pulls only the side that is empty,
  on the pulling fiber.
- Each output chunk holds as many pairs as both current chunks can give:
  zipping `[1,2,3],[4,5]` with `[a],[b,c,d],[e]` emits `[(1,a)]`,
  `[(2,b),(3,c)]`, `[(4,d)]`, `[(5,e)]`.
- The output ends when a side it needs ends; the rest of the other side
  is dropped. A failure of either side fails it.

### 104.7 Queues and pubsubs

| Function | Semantics |
|---|---|
| `Stream.toQueue(stream, { capacity = c, strategy = s })` | An effect that needs a Scope. It makes a queue, forks a fiber in the scope that runs the stream into it (`runIntoQueue`), and succeeds with the queue. The scope's close shuts the queue down. `capacity` is required, a number or `"unbounded"` (Stream.ts 21158). |
| `Stream.runIntoQueue(stream, queue)` | Offers each chunk with `Queue.offerAll`. At the end it finishes the queue (`Queue.finish`); on a failure or an interrupt it fails the queue with the cause. The effect itself never fails. |
| `Stream.toPubSub(stream, options)` | An effect that needs a Scope. It makes a PubSub with `options.capacity`, required, a number or `"unbounded"`, and `strategy` and `replay`, as `PubSub.bounded` takes them (§38). It forks a fiber in the scope that publishes each chunk's elements, and succeeds with the PubSub. With `shutdownOnEnd`, true by default, the PubSub is shut down when the stream ends, fails or is stopped, and a failure of the stream reaches no one, as in v4. |
| `Stream.runIntoPubSub(stream, pubsub, options)` | Publishes each chunk's elements with `PubSub.publishAll`. With `options.shutdownOnEnd = true` it shuts the PubSub down at the end; the default is false. Its failure is the effect's failure. |
