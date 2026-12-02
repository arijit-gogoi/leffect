# Stream: time, and sinks

Part XII (M12) of the [Leffect specifications](README.md).

## 105. Time

These operators sleep, race a timer, or follow a schedule. They read the
fiber's Clock (§51), so the test scheduler's virtual clock drives them in
specs. The recorded times below come from v4 under TestClock
(`time-ops.out`, `time-throttle.out`, `time-group.out`). Below the cut
line here: `repeatElements` (group B), `fromEffectSchedule` (group A),
and all of §105.5 and §105.6 (group E). The test
scheduler wakes timers that are due at the same time in the order they
were set, as TestClock does (§10.2), so the same races resolve the same
way.

### 105.1 Repetition

| Function | Semantics |
|---|---|
| `Stream.repeat_(stream, schedule)` | Runs the stream, then again after each delay of the schedule, until the schedule ends. Each run builds the stream again in a new child scope, and closes that scope, with a success, before the delay. The schedule's input is the run's end value, nil for a stream. The delay counts from the end of the run. A failing run fails the whole stream (Stream.ts 3297, Channel.ts 3944). |
| `Stream.forever(stream)` | Runs the stream again each time it ends, with no delay and no yield between runs (Channel.ts 3975). An empty stream under `forever` loops without emitting; only the op budget (§10) lets other fibers run. |
| `Stream.repeatElements(stream, schedule)` | Emits each element at once, then again after each delay of a fresh schedule for that element; then pulls the next element, in the same pull. Singleton chunks (Stream.ts 3710). |

`repeat_` with `spaced(100)` and `upTo({ times = 2 })` on `[1,2],[3]`
emits `[1,2]`, `[3]` at 0, 100 and 200, then ends at 200.

### 105.2 Schedules and ticks

| Function | Semantics |
|---|---|
| `Stream.schedule(stream, schedule)` | Pulls an element, sleeps the schedule's next delay with the element as input, then emits it. So the first element waits too. When the schedule ends, the element just pulled is dropped, and the stream ends without pulling the rest. Singleton chunks (Stream.ts 3394). |
| `Stream.fromSchedule(schedule)` | Each pull sleeps the schedule's next delay, then emits its output. When the schedule ends, its last output is dropped and the stream ends (Stream.ts 1368). |
| `Stream.fromEffectSchedule(effect, schedule)` | Runs `effect` when the stream is built and emits its value at once. Each later pull steps the schedule with the previous value as input, sleeps, runs `effect` with the step's metadata as `Schedule.CurrentMetadata`, and emits the value (Stream.ts 498). |
| `Stream.tick(interval)` | Emits nil at once, then nil again each time a pull has slept `interval` from its own start: spacing, not a fixed rate (Stream.ts 538). |

`schedule` and `fromEffectSchedule` end with the schedule's last output
as the stream's end value, which the runners of §100.1 return. v4 does
the same.

Records: `schedule(spaced(100))` on `[1,2,3]` emits `[1]` at 100, `[2]` at
200 and `[3]` at 300. `tick(1000)` with a consumer that takes 500 ms per
element emits at 0, 1500, 3000, 4500.

### 105.3 Timeouts

`Stream.timeoutOrElse(stream, { duration = d, orElse = f })` (Stream.ts
3565) limits each pull, not the whole stream:
- A pull of the stream starts a deadline `d` away, and the deadline goes
  when the pull returns. Time spent by the consumer doesn't count.
- It is built on `merge` (§104.3) with `haltStrategy = "left"`. The stream
  runs on its own fiber and pulls one chunk ahead of the consumer.
- When a deadline passes, the stream's fiber is interrupted, its scope
  closes with the interrupt, and the output goes on with `f()`, a stream.
- A failure of the stream passes through.
- An infinite `d` returns the stream unchanged. A `d` of 0 returns `f()`
  and never starts the stream.

`Stream.timeout(stream, d)` is `timeoutOrElse` with `orElse` giving an
empty stream: the output ends when a pull times out. Record: elements at
0 and 500 and a gap until 2000, with `timeout(1000)`, end the stream at
1500.

### 105.4 Stopping on a signal

| Function | Semantics |
|---|---|
| `Stream.interruptWhen(stream, effect)` | Runs `effect` on its own fiber from the first pull. When it succeeds, the output ends at once, and a pull in flight is interrupted. When it fails, the output fails. Built on `merge` with `haltStrategy = "either"` (Stream.ts 17460). |
| `Stream.haltWhen(stream, effect)` | Forks `effect` when the stream is built, and looks at its exit only when a pull starts: a success ends the output, a failure fails it. A pull in flight finishes. The fiber is interrupted when the output ends (Stream.ts 17586). |

v4's `haltWhen` forks with `startImmediately`. In Leffect the fiber starts
on the next tick, so an effect that succeeds at once is seen only by the
pulls that start after the pulling fiber has first waited, not by the
first pull (decision 163).

### 105.5 Rate limits

**`Stream.debounce(stream, d)`** (Stream.ts 14116) emits the last element
of each quiet period:
- A fiber pulls the stream while the consumer waits for an element. Each
  chunk replaces the pending element with its last element, and moves the
  emit time to `d` after the chunk's arrival.
- When the emit time comes, the pending element is emitted, as a
  singleton, and the fiber stops pulling until the consumer pulls again.
- When the stream ends or fails, a pending element is emitted at once, at
  the end time, then the output ends or fails.
- A pending element that is already late when the consumer pulls again
  waits a whole `d` more, and a newer element can replace it.

Records: bursts `1@0 2@30 3@60 4@300 5@330`, end at 600, with `d = 100`,
emit `[3]` at 160 and `[5]` at 430, and end at 600. `make(1,2,3)` emits
`[3]` at 0.

**`Stream.throttle(stream, options)`** (Stream.ts 14526) is a token bucket
over chunks:
- `options`: `cost(chunk)`, a number per chunk; `units` and `duration`,
  the refill rate; `burst`, extra capacity, default 0; `strategy`,
  `"shape"` (the default) or `"enforce"`.
- The capacity is `units + burst`, or infinite when that is below 0. The
  bucket starts with `units` tokens, not the capacity. The first pull
  starts the clock.
- **Shape** delays: a chunk that costs more than the tokens waits until
  the tokens would cover it, and leaves the bucket in debt. It never
  drops. It reads `monotonicTimeNanosUnsafe`.
- **Enforce** drops: a chunk that costs more than the tokens is dropped,
  and the next one is pulled. It reads `currentTimeMillisUnsafe`.
- The time is read after `cost` runs.

`Stream.throttleEffect(stream, options)` takes a `cost` that returns an
effect. Records, with `units = 1`, `duration = 1000` and the cost the
chunk's length: shape on singles at 0, 100, ..., 400 emits at 0, 1000,
2000, 3000, 4000; enforce on the same emits `[1]` at 0 and drops the
rest.

### 105.6 Aggregation

**`Stream.aggregateWithin(stream, sink, schedule)`** (Stream.ts 15551)
runs the sink again and again, and emits each result as a singleton:
- A fiber pulls the stream, one chunk for each pull of the sink, into a
  queue of capacity 0.
- The schedule's timer starts at the first input of each aggregate. When
  it fires, the sink sees Done and ends with what it has.
- The schedule's clock counts only the time spent inside aggregates, and
  its input is `none` first, then `some` of the last result.
- The sink's leftover starts the next aggregate, and starts its timer.
- When the stream ends, the pending aggregate is emitted, then the output
  ends. With no input, nothing is emitted.
- When the stream fails, the pending aggregate is lost, and the output
  fails at once.
- When the schedule ends, the current aggregate is emitted and the output
  ends; the rest of the stream is never pulled.

**`Stream.groupedWithin(stream, n, d)`** is `aggregateWithin` with
`Sink.take(n)` (n at least 1) and `Schedule.spaced(d)` (Stream.ts 14777).
Records with `n = 3`, `d = 200`: singles every 100 ms from 0 to 600, end
at 700, give `[[1,2,3]]` at 200, `[[4,5,6]]` at 500 and `[[7]]` at 700.

**`Stream.aggregate(stream, sink)`** is `aggregateWithin` with
`Schedule.forever`. Its timer of 0 fires as soon as an aggregate gets
input, so each chunk of a timed stream becomes one aggregate. On a
synchronous stream it races the producer: v4, which resumes the sink
inline, gives `[3]`, `[3]`, `[9]` for `aggregate(Sink.sum)` on
`[1,2],[3],[4,5]`; Leffect, whose wakeups are scheduled, gives `[15]`
(decision 163).

**`Stream.transduce(stream, sink)`** (Stream.ts 15327) runs the sink
again and again, with no fiber, and emits each result:
- Each run first gets the previous run's leftover.
- When the stream ends, the sink runs once more and its result is
  emitted, even with no input: `transduce(Sink.take(2))` on `[1,2,3,4]`
  gives `[1,2]`, `[3,4]`, then `[]`; on an empty stream, `[]`.
- When the stream fails, the partial result is emitted, then the
  failure. A defect passes at once.

## 106. Sink

A sink consumes a stream. It pulls chunks, and ends with a value and,
maybe, a leftover. This section has the sinks above the cut line;
§107.8 has the rest. `Stream.run(stream, sink)` runs one (§100.3), and
`transduce`, `aggregate` and `peel` run one over a part of a stream
(§105.6, §107.1).

### 106.1 The model

A sink is a table with one function, `transform(upstream, scope)`, and a
shared metatable that gives it methods (Sink.ts 66). `upstream` is a pull
of chunks: it fails with Done at the end. Under `Stream.run`, a failure of
the stream reaches the sink as a defect, `Die` with `Cause.Done(cause)`
(§100.3). `transform` returns an effect that succeeds with an end
`{ value, leftover }` (§99.6).

A sink stops when its effect completes, which may be before the upstream
ends. The elements it pulled and didn't use make its leftover, for the
sinks that keep one; the rest drop them. A count argument goes through
v4's `Count.normalize`: a number above 0 rounds down, and anything else,
NaN included, is 0.

| Function | Semantics |
|---|---|
| `Sink.isSink(u)` | Whether `u` was made by this module. |
| `Sink.fromTransform(f)` | The sink whose transform is `f` (Sink.ts 313). Unlike a channel's, a failure of `f`'s effect fails the sink at once. |
| `Sink.suspend(f)` | Calls `f` at the start of each run, and runs the sink it returns. |
| `Sink.unwrap(effect)` | Runs `effect` at the start of each run, with the run's scope as `Scope`, and runs the sink it succeeds with. Its resources are released when the run's scope closes. |

### 106.2 Sinks that consume nothing

These never pull.

| Function | Semantics |
|---|---|
| `Sink.succeed(a, leftover)` | Ends with `a`, and the given leftover chunk, or nil. |
| `Sink.sync(f)` | Ends with `f()`, called on each run. |
| `Sink.fromEffect(effect)` | Ends with the effect's value, or fails with its error. |
| `Sink.fail(e)`, `Sink.failSync(f)` | Fails with `e`, or with `f()`. |
| `Sink.failCause(cause)`, `Sink.failCauseSync(f)` | Fails with the cause, or with `f()`. |
| `Sink.die(defect)` | Dies with the defect. |
| `Sink.never` | Never ends. Only an interrupt stops the run. |

### 106.3 Consuming sinks

`initial` is a function, called once per run, as in `runFold` (§100.1).
As in v4, `head`, `last` and `collect` are functions that take no
argument, and `drain`, `sum`, `count`, `never` and `timed` are values.

| Function | Ends with | Leftover | Stops |
|---|---|---|---|
| `Sink.drain` | nil | none | at the end |
| `Sink.forEach(f)` | nil, after `f(element)`, an effect, ran on each element in order | none | at the end; the first failure of `f` fails the sink |
| `Sink.forEachWhile(f)` | nil | none: the rest of the chunk is dropped | when `f`'s effect succeeds with `false` |
| `Sink.fold(initial, contFn, f)` | the state, folded with `f(state, element)`, an effect | the rest of the chunk | after the element that makes `contFn(state)` false. `contFn` isn't checked on the initial state, so with input the sink folds at least one element (Sink.ts 785). |
| `Sink.foldUntil(initial, max, f)` | the state after `max` elements, or fewer at the end | the rest of the chunk | after `max` elements; `max` of 0 ends at once |
| `Sink.reduce(initial, f)` | the state, folded with a plain `f` | none | at the end |
| `Sink.reduceEffect(initial, f)` | the same, with `f` returning an effect | none | at the end |
| `Sink.reduceWhile(initial, predicate, f)` | the state | the rest of the chunk | when `predicate(state)` is false. It is checked on the initial state first: false ends at once. |
| `Sink.reduceWhileEffect(initial, predicate, f)` | the same, with an effectful `f` | the rest of the chunk | as `reduceWhile` |
| `Sink.sum` | the sum, from 0, with `+` | none | at the end |
| `Sink.count` | the number of elements | none | at the end |
| `Sink.collect()` | a list of the elements, with `n` | none | at the end |
| `Sink.head()` | `some` of the first element, or `none` | the rest of the first chunk | after the first chunk |
| `Sink.last()` | `some` of the last element, or `none` | none | at the end |
| `Sink.find(predicate)` | `some` of the first element that matches, or `none` | the rest of the chunk | at the match |
| `Sink.take(n)` | a list of the first `n` elements | the rest of the chunk that reaches `n` | once it has `n`; it doesn't pull again when a chunk ends at `n` |
| `Sink.takeWhile(predicate)` | a list of the elements before the first that fails | the rest of the chunk after that element, which is dropped (Sink.ts 1981) | at that element |
| `Sink.takeUntil(predicate)` | a list of the elements up to and including the first match | the rest of the chunk | at the match |
| `Sink.every(predicate)` | `false` at the first element that fails, else `true` | the rest of the chunk | at the first `false` |
| `Sink.some(predicate)` | `true` at the first match, else `false` | the rest of the chunk | at the first match |

### 106.4 Transforming sinks

| Function | Semantics |
|---|---|
| `Sink.map(sink, f)`, `Sink.as(sink, value)` | Maps the value, or replaces it. The leftover stays. |
| `Sink.mapEffect(sink, f)` | Maps the value with an effect. Its failure fails the sink. |
| `Sink.mapError(sink, f)` | Maps the sink's own errors. A stream error isn't one (§100.3). |
| `Sink.mapInput(sink, f)` | Maps each element of each chunk before the sink sees it. `f` runs on the whole chunk, even when the sink stops inside it; the leftover holds mapped values. |
| `Sink.mapInputEffect(sink, f)` | The same with an effect, in order. The first failure fails the sink. |
| `Sink.ignoreLeftover(sink)` | The same sink, with no leftover. |
| `Sink.flatMap(sink, f)` | Runs `sink`, then `f(value)` on the same upstream. The second sink first gets the first one's leftover as one chunk. If the upstream ended during the first sink, the second gets Done (Sink.ts 1497). |
| `Sink.orElse(sink, f)` | When the sink fails with an error, runs `f(error)` on the rest of the upstream. Elements already pulled aren't replayed. |
| `Sink.catchAll(sink, f)` | When the sink fails with an error, ends with `f(error)`'s value. v4 names it `catch` (decision 169). |
| `Sink.catchCause(sink, f)` | When the sink fails with any cause, ends with `f(cause)`'s value. A cause that holds a stream error passes through (Sink.ts 2636). |
| `Sink.onExit(sink, f)` | Runs `f(exit)` when the sink ends, with its exit, value without the leftover. For a stream error, `f` gets an interrupt exit, as in v4 (Sink.ts 2746). |
| `Sink.ensuring(sink, effect)` | Runs `effect` when the sink ends. |

`orElse`, `catchAll` and `mapError` skip defects and interrupts.
`catchCause` catches both, except the defect that carries a stream error.

**When a sink's `onExit` runs.** It runs when the sink ends, before
`Stream.run` closes the stream's scope. So for a sink that stops early,
it runs before the stream's finalizers. For a sink that drains, the
stream ended first, and its finalizers ran then.
