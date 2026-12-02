# Stream: below the cut line, and left out

Part XII (M12) of the [Leffect specifications](README.md).

## 107. Below the cut line

M12 counts v4's names in three tiers (decision 159):
- **Above the cut line:** 203 names. They are Stream's 146, Sink's 46,
  Pull's 9, `Take.toPull`, and `Cause.done`.
- **Below the cut line:** 120 names in nine groups, A to I. The user kept
  all nine. The build does them after the core, in this order (§110).
- **Left out:** 23 names (§108).

The semantics follow v4. Each row cites its line, and the ground truth
covers each group (§109).

### 107.1 Group A: more sources and runners (6)

| Function | Semantics |
|---|---|
| `Stream.fromIterableEffectRepeat(effect)` | Runs the effect, emits its list as `fromIterable` does, and runs it again, forever. An effect that fails with Done ends the stream (Stream.ts 1075). |
| `Stream.fromEffectSchedule(effect, schedule)` | §105.2. |
| `Stream.toPubSubTake(stream, options)` | An effect that needs a Scope. It makes a PubSub of takes (§99.4), and forks a fiber that publishes each chunk as one take, then ends the PubSub with the stream's exit, which later takes and late subscribers see. `capacity` is required (Stream.ts 21029). |
| `Stream.fromPubSubTake(pubsub)` | Subscribes at the first pull and emits the takes: a chunk is emitted, a success ends the stream, a failure fails it. A PubSub that shuts down interrupts the stream (Stream.ts 1259). |
| `Stream.flattenTake(stream)` | Reads a stream of takes the same way (Stream.ts 3913). |
| `Stream.peel(stream, sink)` | An effect that needs a Scope. It runs the sink on the start of the stream and succeeds with `{ value, rest }`: the sink's value, and a stream that goes on from the same pull, after the sink's leftover. If the stream ended during the sink, `rest` is only the leftover (Stream.ts 7266). |

### 107.2 Group B: more operators (17)

| Function | Semantics |
|---|---|
| `Stream.tapSink(stream, sink)` | Hands each chunk to the sink, which runs on a fiber, and emits the chunk once the sink took it. At the end, waits for the sink. The sink's failure fails the stream (Stream.ts 2717). |
| `Stream.drainFork(stream, that)` | Emits `stream`, while `that` runs on a fiber and its elements are dropped. A failure of `that` fails the output; the end of `stream` interrupts it (Stream.ts 3206). |
| `Stream.pipeThrough(stream, sink)` | Runs the sink on the stream and emits only its leftover, as one chunk (Stream.ts 16521). |
| `Stream.intersperse(stream, separator)` | Puts `separator` between adjacent elements, across chunks too. |
| `Stream.intersperseAffixes(stream, { start = a, middle = b, end_ = c })` | Emits `a`, the elements with `b` between them, then `c`. A failure skips `c`. v4's option `end` is a keyword (§99.7). |
| `Stream.takeWhileFilter(stream, filter)` | Emits the success values of `filter(a)` until the first failure. |
| `Stream.dropWhileFilter(stream, filter)` | Drops elements while `filter(a)` succeeds, then emits the rest unchanged. |
| `Stream.mapAccumArray(stream, initial, f, options)` | `mapAccum` on whole chunks. |
| `Stream.mapAccumArrayEffect(stream, initial, f, options)` | The same with an effect. |
| `Stream.collect(stream)` | Runs the stream to its end and emits one element, the list of all its elements; `[]` for an empty stream. |
| `Stream.accumulate(stream)` | For each chunk, emits a new list of every element so far. |
| `Stream.sliding(stream, n)` | Emits windows of `n` adjacent elements, moving by one. A stream shorter than `n` emits one partial window at the end. |
| `Stream.slidingSize(stream, size, step)` | Windows of `size` elements whose starts are `step` apart. A last partial window is emitted only if no window was, or if more than `size - step` elements remain (Stream.ts 12735). |
| `Stream.split(stream, predicate)` | Splits into non-empty lists at the elements that match, which are dropped. |
| `Stream.groupAdjacentBy(stream, f)` | Emits `{ key, list }` for each run of adjacent elements whose keys `f(a)` are `Equal.equals`. |
| `Stream.changesWithEffect(stream, f)` | `changesWith` with an effectful `f`. |
| `Stream.repeatElements(stream, schedule)` | §105.1. |

`takeRight`, `split`, `mapAccum*`, `sliding`, `slidingSize` and
`groupAdjacentBy` emit what they hold when the stream fails, then fail,
as v4's `onHalt` does.

### 107.3 Group C: more error handling (8)

| Function | Semantics |
|---|---|
| `Stream.catchFilter(stream, filter, f, orElse)` | When `filter(e)` succeeds, the stream `f(value)`; else `orElse` of the filter's failure value, or the same failure. |
| `Stream.catchCauseIf(stream, predicate, f)` | `catchCause` when `predicate(cause)` is true. |
| `Stream.catchCauseFilter(stream, filter, f)` | `catchCause` when `filter(cause)` succeeds: `f(value, cause)`. |
| `Stream.tapErrorTag(stream, tag, f)` | `tapError` for errors whose `_tag` is `tag`, or one of a list. |
| `Stream.tapDefect(stream, f)` | On a cause with a defect, runs `f(defect)`, then fails again. |
| `Stream.catchReason(stream, errorTag, reasonTag, f, orElse)` | For an error tagged `errorTag` whose field `reason` is tagged `reasonTag`, the stream `f(reason, error)`. |
| `Stream.catchReasons(stream, errorTag, cases, orElse)` | The same with a table from reason tags to handlers. |
| `Stream.unwrapReason(stream, errorTag)` | Replaces an error tagged `errorTag` with its `reason`. |

### 107.4 Group D: merging, zipping and racing (20)

| Function | Semantics |
|---|---|
| `Stream.mergeEffect(stream, effect)` | `merge` with `fromEffectDrain(effect)` and `haltStrategy = "left"`. |
| `Stream.mergeResult(stream, that)` | `merge` of `stream`'s elements as `Result.succeed` and `that`'s as `Result.fail`. |
| `Stream.interleave(stream, that)` | Alternates one element of each, starting with `stream`, then the rest of the longer. No fibers. |
| `Stream.interleaveWith(stream, that, decider)` | Each element of `decider`, a boolean, picks the side of the next element. Ends when both sides end, or when `decider` does. |
| `Stream.combine(stream, that, s, f)` | Each pull runs `f(state, pullLeft, pullRight)`, an effect of `{ value, state2 }`, with element pulls. It ends when `f` fails with Done (Stream.ts 13043). |
| `Stream.combineArray(stream, that, s, f)` | The same with chunk pulls. |
| `Stream.cross(stream, that)`, `crossWith(stream, that, f)` | The Cartesian product, `stream`-major: `that` runs again for each element of `stream`. |
| `Stream.zipWithArray(stream, that, f)` | `f(leftChunk, rightChunk)` returns `{ output, leftoverLeft, leftoverRight }` (Stream.ts 5175). |
| `Stream.zipLeft`, `zipRight`, `zipFlatten` | `zipWith` that keeps the left, keeps the right, or appends the right to a list. |
| `Stream.zipWithNext(stream)` | `{ a, next }`, with `next` an Option; the last pair is emitted on any end, before a failure. |
| `Stream.zipWithPrevious(stream)` | `{ previous, a }`, with `previous` an Option. |
| `Stream.zipWithPreviousAndNext(stream)` | `{ previous, a, next }`. |
| `Stream.zipLatestAll(...)`, `zipLatest(stream, that)`, `zipLatestWith(stream, that, f)` | Runs the streams at once, and once each has a value, emits the latest values each time one emits. A stream that ends empty ends the output at once (Stream.ts 5875). |
| `Stream.raceAll(...)`, `race(stream, that)` | Runs the streams at once; the first to emit a chunk wins, and the others are interrupted. A stream that fails or ends before emitting can't win (Stream.ts 6190). |

### 107.5 Group E: rate limits and aggregation (7)

`debounce`, `throttle`, `throttleEffect`, `groupedWithin`,
`aggregateWithin`, `aggregate` and `transduce`, in §105.5 and §105.6.

### 107.6 Group F: broadcasting, grouping and partitioning (8)

| Function | Semantics |
|---|---|
| `Stream.broadcastN(stream, options)` | An effect that needs a Scope. It starts the stream at once into a PubSub of takes and succeeds with a list of `options.n` streams, each subscribed from the start, so each sees every chunk. `capacity` counts chunks (Stream.ts 15763). |
| `Stream.broadcast(stream, options)` | The same with one stream, which subscribes when it runs: a run that starts late misses the chunks before it, unless `replay` is set (Stream.ts 15962). |
| `Stream.share(stream, options)` | An effect that needs a Scope, and succeeds with a stream that starts `stream` at its first subscriber and shares it while any subscriber runs. When the last one ends, the source stops; a later subscriber starts it again. `idleTimeToLive` delays the stop (Stream.ts 16114). |
| `Stream.groupBy(stream, f, options)` | `f(a)` is an effect of `{ key, value }`. Emits `{ key, stream }` for each new key; the values go to that key's stream. A fiber pulls the stream eagerly into a queue per group, of `bufferSize` (4096), so one full group holds back all. When the stream fails, the groups end, and only the outer stream fails. `idleTimeToLive` closes idle groups (Stream.ts 14883). |
| `Stream.groupByKey(stream, f, options)` | `groupBy` with a plain key function, per chunk. |
| `Stream.partition(stream, filter, options)` | An effect that needs a Scope, and succeeds with `{ passes, fails }`: two streams of the success and failure values of `filter(a)`, through queues of `capacity`, 16 by default. Both must be read, or the producer waits. A failure of the stream fails both (Stream.ts 7043). |
| `Stream.partitionEffect(stream, filter, options)` | The same with an effectful filter; `capacity` defaults to 4096. |
| `Stream.partitionQueue(stream, filter, options)` | Returns the two queues instead of streams. |

Keys are compared with `Equal.equals` and hashed with `Hash.hash`, as
v4's `MutableHashMap` does (§44, §46). `share` and `groupBy` use v4's
`RcRef` and `RcMap` for their time to live; Leffect has a private version
of each, not the modules (§15).

`share`'s source starts once its first subscriber has subscribed, so
that subscriber sees it from the start. v4 forks the source at once, and
the subscriber still comes first because v4 resumes it inline when the
acquisition ends. Leffect's RcRef resumes its callers a tick later
(decision 163), so the source behind `share` waits for the first
subscription. Otherwise a source with elements ready at once would
publish them to no one.

### 107.7 Group G: Do notation (5)

| Function | Semantics |
|---|---|
| `Stream.Do` | A stream of one empty table. A value. |
| `Stream.bind(stream, name, f, options)` | For each table `t`, runs the stream `f(t)` and emits a copy of `t` with `name` set to each of its elements. `options.concurrency` as `flatMap`. |
| `Stream.bindEffect(stream, name, f, options)` | The same with an effect, with `mapEffect`'s options. |
| `Stream.bindTo(stream, name)` | Emits `{ [name] = a }`. |
| `Stream.let(stream, name, f)` | Emits a copy of each table with `name` set to `f(t)`. |

The copies are shallow, as v4's spread is. As in M8's Do notation for
Option (§67), a field set to nil is absent from the table (§66.2).

### 107.8 Group H: Sink extras (25)

| Function | Semantics |
|---|---|
| `Sink.foldArray(initial, contFn, f)` | `fold` on whole chunks; the chunk that stops it is used whole. |
| `Sink.reduceArray(initial, f)` | `reduce` on whole chunks. |
| `Sink.reduceWhileArray(initial, predicate, f)`, `reduceWhileArrayEffect` | `reduceWhile` on whole chunks. |
| `Sink.findEffect(predicate)` | `find` with an effectful predicate. |
| `Sink.takeWhileFilter(filter)`, `takeWhileFilterEffect(filter)` | `takeWhile` that keeps the filter's success values. |
| `Sink.takeWhileEffect(predicate)`, `takeUntilEffect(predicate)` | `takeWhile` and `takeUntil` with effectful predicates. |
| `Sink.forEachArray(f)`, `forEachWhileArray(f)` | `forEach` and `forEachWhile` on whole chunks. |
| `Sink.mapInputArray(sink, f)`, `mapInputArrayEffect(sink, f)` | Map each chunk before the sink sees it. |
| `Sink.mapEnd(sink, f)`, `mapEffectEnd(sink, f)` | Map the whole end `{ value, leftover }`. |
| `Sink.mapLeftover(sink, f)` | Maps each element of the leftover. |
| `Sink.summarized(sink, summary, f)` | Runs `summary`, an effect, before and after the sink, and ends with `{ value, f(before, after) }`. |
| `Sink.withDuration(sink)` | Ends with `{ value, duration }`: the time from before the first pull to the end, from the monotonic clock. |
| `Sink.timed` | Drains, and ends with the time it took. |
| `Sink.fromQueue(queue)` | Offers each chunk to the queue, and finishes the queue at the end. A failure of the stream leaves it open. |
| `Sink.fromPubSub(pubsub)` | Publishes each chunk's elements; the PubSub stays open. |
| `Sink.fromEffectEnd(effect)` | Ends with the end the effect succeeds with, without pulling. |
| `Sink.make(f)` | `f(stream)` returns an effect: the sink runs it on its upstream as a stream, and ends with its value. The unused rest of a chunk is lost, as in v4 (Sink.ts 366). |
| `Sink.provideContext(sink, context)`, `provideService(sink, key, service)` | Provide to the sink's effect, and so to the stream it pulls under `Stream.run`, as in v4. |

The ground truth (`m12-sinkmore.mjs`) pins more than the rows say:

- `Sink.make` takes one function. v4's `Sink.make<In>()(f1, ..., fn)`
  pipes the stream through several; in Lua, compose them in `f`. The
  effect gets the run's scope, so its finalizers run when `Stream.run`
  ends. Under `Stream.run`, a stream failure reaches the effect as
  `Die(Done(cause))`; an effect that catches that defect swallows the
  failure, and the run succeeds, as in v4. When `f` returns no effect,
  the sink dies, as `Sink.unwrap` does.
- `summarized` keeps the sink's leftover. A failing sink skips the second
  summary, and a failure of either summary fails the sink.
- `fromQueue` on a finished queue, and `fromPubSub` on a PubSub that is
  shut down, drop the chunks and still drain the stream to its end.
- `mapInputArray` and `mapInputArrayEffect` pass `f`'s chunk on as it is,
  even when it is empty, as v4 does.

### 107.9 Group I: SubscriptionRef (24)

A SubscriptionRef is a Ref whose changes are a stream (SubscriptionRef.ts;
§15 noted that it waited for Stream). It holds a value, a one-permit
semaphore, and an unbounded PubSub with `replay = 1`. `make(value)`
publishes the first value. Each change takes the permit, sets the value
and publishes it. So `SubscriptionRef.changes(ref)`, a `fromPubSub`
stream, emits the current value first, then each later one.

Its functions are SynchronizedRef's, with the same names and semantics
(§34.1): `isSubscriptionRef`, `make`, `changes`, `getUnsafe`, `get`,
`getAndSet`, `getAndUpdate`, `getAndUpdateEffect`, `getAndUpdateSome`,
`getAndUpdateSomeEffect`, `modify`, `modifyEffect`, `modifySome`,
`modifySomeEffect`, `set`, `setAndGet`, `update`, `updateEffect`,
`updateAndGet`, `updateAndGetEffect`, `updateSome`, `updateSomeEffect`,
`updateSomeAndGet` and `updateSomeAndGetEffect`. The `*Some` forms take
functions that return an Option, as M8 gave SynchronizedRef (§69.3).

Three points follow from the PubSub, and the ground truth
(`m12-subref.mjs`) pins them:

- A `*Some` form whose Option is `none` sets nothing and publishes
  nothing. An update whose effect fails or is interrupted also publishes
  nothing.
- Setting the value it already holds publishes it again; nothing is
  deduplicated.
- The replay holds only the latest value, so a subscriber that starts late
  gets the current value first, and none of the earlier ones.

## 108. Left out

| Names | Why |
|---|---|
| Stream's `fromChannel`, `toChannel`, `pipeThroughChannel`, `pipeThroughChannelOrFail`; Sink's `fromChannel`, `toChannel` | Channel is internal in M12 (§99.2). They come with a public Channel. |
| `fromReadableStream`, `toReadableStream`, `toReadableStreamWith`, `toReadableStreamEffect`, `fromAsyncIterable`, `toAsyncIterable`, `toAsyncIterableWith`, `toAsyncIterableEffect`, `fromEventListener`; Sink's `fromWritableStream` | Web and Node APIs, which Lua doesn't have. A host's own sources come with the platform modules. |
| `mkUint8Array`, `mkArrayBuffer`, `limitBytes` | Byte arrays. A Lua string is the bytes; `mkString` joins strings. |
| `decodeText`, `encodeText` | A Lua string is already bytes (§99.7). |
| `withExecutionPlan` | Needs v4's ExecutionPlan module. |
| `TypeId` | Leffect tells streams apart by metatable: `isStream`. |

v4's `Channel` module (154 names) and `ChannelSchema` stay internal or
out (§99.2, §15).
