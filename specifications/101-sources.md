# Stream: sources, and transforming a stream

Part XII (M12) of the [Leffect specifications](README.md).

## 101. Sources

A source builds the first pull of a stream. Unless a row says otherwise,
it does its work at the first pull of each run, not when the stream value
is made, and a failure fails the stream at that pull. Counts go through
v4's `Count` rules: `normalize(n)` is `math.floor(n)` for a number above
0, and 0 for anything else, NaN included; `normalizeNonEmpty(n)` is at
least 1 (internal/count.ts). `Stream.DefaultChunkSize` is 4096, the
default chunk size of `range` and `fromIteratorSucceed` (Channel.ts 473).

### 101.1 Values

| Function | Semantics | Chunks |
|---|---|---|
| `Stream.make(...)` | Emits the arguments, nil ones included, then ends (Stream.ts 784). `make()` is empty. | one chunk |
| `Stream.succeed(a)` | Emits `a`, then ends. | one chunk |
| `Stream.sync(f)` | Emits `f()`, called at the first pull of each run. | one chunk |
| `Stream.empty` | Ends at the first pull. A value, as in v4. | none |
| `Stream.never` | Never emits and never ends. A value. | none |
| `Stream.fail(e)`, `Stream.failSync(f)` | Fails with `e`, or with `f()`. | none |
| `Stream.failCause(cause)`, `Stream.failCauseSync(f)` | Fails with the cause, which may hold any reasons. | none |
| `Stream.die(defect)` | Dies with the defect. | none |
| `Stream.suspend(f)` | Calls `f` when the stream is built, on each run, and runs the stream it returns. | as that stream |
| `Stream.fromIterable(list, options)` | Emits the list's elements. Its length is `n`, or `#`. Without `options.chunkSize`, the whole list is one chunk, as v4's array case is; with it, chunks of `normalizeNonEmpty(chunkSize)` elements (Stream.ts 999). | see the semantics |
| `Stream.fromArray(list)` | One chunk of the whole list; an empty list gives the empty stream (Stream.ts 1100). | one chunk |
| `Stream.fromArrays(...)` | Each non-empty list argument is a chunk; empty ones are skipped (Stream.ts 1154). | one per list |
| `Stream.fromIteratorSucceed(f, s, var, maxChunkSize)` | Reads the generic-for iterator `f, s, var` (§99.7), up to `maxChunkSize` values per pull, default 4096, until `f` returns nil. All runs of the stream share the iterator, as v4's share its iterator: a second run goes on where the first stopped (Stream.ts 967). | up to `maxChunkSize` |
| `Stream.range(min, max, chunkSize)` | Emits `min`, `min + 1`, ..., up to `max`, inclusive. `min > max` is empty. `chunkSize` defaults to 4096 (Stream.ts 1647). | chunks of `chunkSize` |
| `Stream.iterate(a, next)` | Emits `a`, `next(a)`, `next(next(a))`, ... forever. `next(a)` runs before `a` is emitted, as in v4. | singletons |
| `Stream.unfold(s, f)` | Each pull runs `f(s)`, an effect. A success with a list `{ a, s2 }` emits `a` and goes on from `s2`; a success with nil ends the stream (Stream.ts 1527). | singletons |
| `Stream.paginate(s, f)` | Each pull runs `f(s)`, an effect that succeeds with `{ values, next }`: a list of values and an Option of the next state. A non-empty list is emitted; an empty one is skipped. `none` ends the stream after its page (Stream.ts 1573). | one per page |

`range(1, 10, 3)` emits `[1,2,3]`, `[4,5,6]`, `[7,8,9]`, `[10]`. Non-whole
bounds count from `min`: `range(1.5, 3)` is `[1.5, 2.5]`. A NaN bound
emits `min` once, as in v4.

### 101.2 Effects

| Function | Semantics |
|---|---|
| `Stream.fromEffect(effect)` | Emits the effect's value, as a singleton, then ends. |
| `Stream.fromEffectDrain(effect)` | Runs the effect and ends without emitting. |
| `Stream.fromEffectRepeat(effect)` | Runs the effect at each pull and emits its value, as a singleton, forever. An effect that fails with Done ends the stream. |
| `Stream.fromIterableEffect(effect)` | Runs the effect and emits the list it succeeds with, as `fromIterable` does. |
| `Stream.fromArrayEffect(effect)` | Runs the effect and emits its list as one chunk. An empty list, or a failure with Done, ends the stream. |
| `Stream.unwrap(effect)` | Runs the effect at the first pull, with the run's scope as `Scope`, and goes on with the stream it succeeds with. Its resources are released when the enclosing scope closes (§100.2). |
| `Stream.scoped(stream)` | Gives the stream a scope of its own, closed as soon as the stream ends or fails. Resources that its effects acquire are released then, not with the enclosing scope (Stream.ts 1749). |
| `Stream.service(key)` | Emits the service under `key`, as `Effect.service` reads it. A missing service is a defect. |
| `Stream.serviceOption(key)` | Emits `some` of the service, or `none`. |
| `Stream.when(stream, test)` | Runs `test`, an effect of a boolean, at the first pull, and runs the stream if it is true, else ends. |

### 101.3 Pulls

| Function | Semantics |
|---|---|
| `Stream.fromPull(effect)` | The effect runs when the stream is built, on each run, and succeeds with a pull of chunks (Stream.ts 581). The pull's chunks must be non-empty; Leffect doesn't check (§102.7). |
| `Stream.transformPull(stream, f)` | Builds the stream's pull in the run's scope, then `f(pull, scope)`, an effect, builds the new pull (Stream.ts 604). |
| `Stream.transformPullBracket(stream, f)` | The same, with `f(pull, scope, forkedScope)`. `forkedScope` is closed as soon as the new pull ends or fails (Stream.ts 651). |

### 101.4 Callbacks, queues and pubsubs

**`Stream.callback(f, options)`** (Stream.ts 725) connects a callback API.
At the first pull it makes a queue, `Queue.make(options)` with
`options.bufferSize` as its capacity, unbounded by default, and
`options.strategy`, `"suspend"` by default. It forks `f(queue)`, an
effect, on a fiber in the stream's scope, with that scope as `Scope`. Then:
- each pull takes everything in the queue, waiting for at least one
  element, and emits it as one chunk (`Queue.takeAll`);
- `Queue.finish(queue)` ends the stream after the buffered elements;
  `Queue.fail(queue, e)` fails it after them;
- a failure of `f` fails the queue with its cause;
- `f` returning doesn't end the stream;
- when the stream's scope closes, the queue is shut down and `f`'s fiber
  is interrupted, which releases what `f` acquired in its scope.

v4 starts `f` immediately. Leffect starts it on the next tick (decision
163). Values and their order are the same, since the consumer waits
on the queue; so are the chunks, unless `f` offers across ticks.

`f`'s `Scope` is a child of the stream's scope, added before `f`'s fiber.
So when the stream's scope closes, `f`'s fiber is interrupted first, and
what `f` acquired is released after. v4 gives `f` the stream's scope
itself; it gets the same order for what `f` acquires before its first
wait, since its fiber starts at once.

| Function | Semantics |
|---|---|
| `Stream.fromQueue(queue)` | Each pull takes everything in the queue, waiting for at least one. The queue's end ends the stream, and its failure fails it. A queue that is shut down interrupts the stream. The stream doesn't end or shut down the queue (Stream.ts 1190). |
| `Stream.fromPubSub(pubsub)` | Subscribes at the first pull, in the stream's scope, and emits what is published from then on. Each pull takes everything waiting. When the PubSub shuts down, the stream ends. |
| `Stream.fromSubscription(subscription)` | The same, on a subscription that the caller owns. |

## 102. Transforming a stream

These operators work in the fiber that pulls; none of them forks.
`map`'s index, `filterEffect`'s and the predicates' count elements across
chunks, from 1, and start again on each run.

### 102.1 Mapping

| Function | Semantics | Chunks |
|---|---|---|
| `Stream.map(stream, f)` | Emits `f(a, i)`. A whole chunk is mapped before it is emitted, so a raise in `f` loses that chunk. | kept |
| `Stream.as(stream, value)` | Emits `value` for each element. | kept |
| `Stream.mapBoth(stream, { onElement = f, onError = g })` | `map` with `f`, and `mapError` with `g` (§103.3). | kept |
| `Stream.mapArray(stream, f)` | Emits `f(chunk, i)` for each chunk, `i` counting chunks. | one per chunk |
| `Stream.mapArrayEffect(stream, f)` | The same with an effect. | one per chunk |
| `Stream.mapEffect(stream, f, options)` | Emits the value of `f(a, i)`, an effect. One at a time by default; `options.concurrency` and `options.unordered` are §104.1's. | singletons |
| `Stream.flattenEffect(stream, options)` | Runs each element, an effect, and emits its value, with `mapEffect`'s options. | singletons |
| `Stream.tap(stream, f, options)` | Runs `f(a)`, an effect, and emits `a`. `options.concurrency` as `mapEffect`. | singletons |
| `Stream.tapBoth(stream, { onElement = f, onError = g, concurrency = n })` | `tap` with `f`; on an error, runs `g(e)` and fails with the error, or with `g`'s failure. | singletons |
| `Stream.drain(stream)` | Emits nothing, and ends or fails when the stream does. | none |
| `Stream.result(stream)` | Emits `Result.succeed(a)` for each element. An error, where `catchAll` would catch it (§103.3), becomes a last element `Result.fail(e)`, and the stream ends. | kept; the last is a singleton |

`tap` and `mapEffect` emit one element per chunk, as v4 does, so chunk
boundaries upstream of them don't show downstream (`ctl-hooks.out`).

### 102.2 Filtering

| Function | Semantics |
|---|---|
| `Stream.filter(stream, predicate)` | Keeps the elements for which `predicate(a)` is true, in their order. A chunk with none left is dropped. |
| `Stream.filterMap(stream, filter)` | Emits the success values of `filter(a)`, a Result (§99.7); failures are dropped. |
| `Stream.filterEffect(stream, predicate)` | Keeps the elements whose `predicate(a, i)`, an effect, succeeds with true. Its failure fails the stream. |
| `Stream.filterMapEffect(stream, filter)` | `filterMap` with a filter that returns an effect of a Result. |

### 102.3 Taking and dropping

| Function | Semantics |
|---|---|
| `Stream.take(stream, n)` | Emits the first `normalize(n)` elements, then ends without pulling again. `take(2)` of `[1,2,3]` emits `[1,2]`. With 0 the stream never starts (Stream.ts 10881). |
| `Stream.takeRight(stream, n)` | Keeps the last `n` elements and emits them as one chunk at the end. On a failure, it emits them, then fails. |
| `Stream.takeUntil(stream, predicate, options)` | Emits up to and including the first element for which `predicate(a, i)` is true, then ends. With `options.excludeLast`, without that element. |
| `Stream.takeUntilEffect(stream, predicate, options)` | The same, with a predicate that returns an effect. |
| `Stream.takeWhile(stream, predicate)` | Emits elements while `predicate(a, i)` is true, and ends at the first false. |
| `Stream.takeWhileEffect(stream, predicate)` | The same with an effect. |
| `Stream.drop(stream, n)` | Drops the first `normalize(n)` elements. |
| `Stream.dropRight(stream, n)` | Holds back the last `n` elements, emitting the older ones as later ones arrive; the held ones are dropped at the end. |
| `Stream.dropUntil(stream, predicate)` | Drops elements up to and including the first for which `predicate(a, i)` is true. |
| `Stream.dropUntilEffect(stream, predicate)` | The same with an effect. |
| `Stream.dropWhile(stream, predicate)` | Drops elements while `predicate(a, i)` is true, then emits the rest without calling it again. |
| `Stream.dropWhileEffect(stream, predicate)` | The same with an effect. |

**Taking ends early.** `take` and its relatives stop pulling the stream
above them. That stream doesn't see a Done, so its finalizers run when the
enclosing scope closes, with that scope's exit (§100.2). Operators below
`take` see its end at once.

### 102.4 State

| Function | Semantics |
|---|---|
| `Stream.scan(stream, initial, f)` | Emits `initial()`, then the state after each element: `f(state, a)`. With an empty stream, only `initial()`. |
| `Stream.scanEffect(stream, initial, f)` | The same with an effectful `f`. Singleton chunks. |
| `Stream.mapAccum(stream, initial, f, options)` | `f(state, a)` returns `{ state2, values }`, and the values, a list, are emitted. `options.onHalt(state)` returns a list that is emitted when the stream ends or fails, before the failure (Stream.ts 13348). |
| `Stream.mapAccumEffect(stream, initial, f, options)` | The same with an effectful `f`; `onHalt` stays plain. |
| `Stream.changes(stream)` | Drops each element that `Equal.equals` the last element emitted. The first is always emitted. |
| `Stream.changesWith(stream, f)` | The same with `f(next, last)`: true drops `next`. |
| `Stream.zipWithIndex(stream)` | Emits `{ a, i }`, with `i` from 1. |

`initial` is a function, called once per run (§100.1). The pair that
`mapAccum`'s `f` returns is a list with the state first, as v4's tuple is.

### 102.5 Chunks

| Function | Semantics |
|---|---|
| `Stream.chunks(stream)` | Emits each chunk as an element. |
| `Stream.rechunk(stream, size)` | Regroups the elements into chunks of `normalizeNonEmpty(size)`. It pulls only when the buffer can't fill a chunk. At the end, or before a failure, it emits the partial chunk. |
| `Stream.grouped(stream, n)` | `chunks(rechunk(stream, n))`: emits lists of `n` elements; the last may be shorter. |

### 102.6 Text

**`Stream.splitLines(stream)`** (Stream.ts 16995) splits strings into
lines. It removes `"\n"`, `"\r\n"` and a lone `"\r"`, and carries a
partial line across elements and chunks, including a `"\r"` at the end of
one element and a `"\n"` at the start of the next. An empty line is
emitted as `""`. A final terminator adds no empty line. When the stream
fails, the partial line is dropped.

`mkString` joins strings (§100.1).

### 102.7 Empty chunks

v4 doesn't check three places where an empty chunk can arise:
`mapArray` and `mapArrayEffect` when `f` returns an empty list, and
`flattenArray` on an empty list (`[[1,2],[],[3]]` stays
`[[1,2],[],[3]]`). A pull from `fromPull` can return one too. Downstream
operators assume a chunk has a first element, so in v4 `runHead` of such a
stream gives `some(undefined)`. Leffect skips an empty chunk in the three
operators and pulls again, so invariant 50 holds (decision 165). A
`fromPull` that returns an empty chunk breaks the contract; Leffect
doesn't check it.
