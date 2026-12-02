# Stream: the model, and running a stream

Part XII (M12) of the [Leffect specifications](README.md).

## 99. Stream: the model

M12 follows 4.1.5's `Stream.ts`, `Sink.ts`, `Pull.ts` and `Take.ts`, the
parts of `Channel.ts` under them, and `SubscriptionRef.ts` below the cut
line. The ground truth is v4 under Node: the scripts in
`%TEMP%/v4gt/agents/` (`conc-*.mjs`, `time-*.mjs`, `ctl-*.mjs` and the
`m12-*.mjs` of §109), each with its output in a `.out` file.

A stream describes values that arrive over time: zero or more values,
then an end or a failure. Like an effect, a stream is data, and nothing
runs until a runner runs it. A runner opens a scope, builds a pull from
the stream, and runs the pull until the stream ends or fails, or until
the runner has what it needs. Then it closes the scope, which releases
what the stream acquired. Values travel in chunks, lists of one or more
values, so that the cost of an effect is paid per chunk, not per value.

### 99.1 What Stream needs

Stream needs nothing from STM or the platform modules. Its core uses
these modules, and Leffect has all of them: Effect, Exit, Cause and its
Done (§37.1), Scope, Fiber, Queue, PubSub, Latch, Semaphore, Deferred,
Schedule, Clock, Duration, Option, Result, Equal, Context, Layer and
Tracer.

M12 adds three small pieces under them:
- **`Cause.done(value)`**, an effect that fails with `Cause.Done(value)`
  (Cause.ts 1530). Without a value it returns one shared effect, as v4
  does. A pull fails with it to say that nothing is left.
- **The Done filters move to Pull** (§99.3). Queue's private helper that
  follows v4's `filterDone` (§37.1) becomes `Pull.filterDone`, and Queue
  calls it, so that the two can't drift apart.
- **An internal module of Effect combinators**, `leffect.effectextra`. It
  holds the combinators that Channel, Stream and Sink share and that
  Effect doesn't export: `forever`, `whileLoop`, `tap`, `tapError`,
  `onError`, `matchCauseEffect`, `mapError`, `andThen`, `zip`,
  `ignoreCause`, `failSync`, `failCauseSync` and `flatten`. Effect's
  public API doesn't grow in M12. §15 lists these as an open question.

v4's `startImmediately` for forks is not added. Forks still start on the
next tick (§14, §15). A few v4 operators start fibers at once:
`callback`, `haltWhen`, and `mapEffect` with a concurrency. In Leffect
those fibers start one tick later. A source's values, and their order,
don't change. How the values of different fibers interleave can
(§104.1).

### 99.2 The modules

| Module | File | Public | Holds |
|---|---|---|---|
| `Stream` | `stream.lua` | yes | streams: the constructors, the operators and the runners |
| `Sink` | `sink.lua` | yes | sinks, the consumers that a stream runs into (§106) |
| `Pull` | `pull.lua` | yes | the Done helpers for pulls (§99.3) |
| `Take` | `take.lua` | yes | `Take.toPull` (§99.4) |
| `SubscriptionRef` | `subscriptionref.lua` | yes, below the cut line | a Ref whose changes are a stream (§107.9) |
| `Channel` | `channel.lua` | no | channels, the machinery under Stream and Sink (§99.5) |
| `EffectExtra` | `effectextra.lua` | no | the Effect combinators of §99.1 |

`leffect` exports the public modules. v4 also exports Channel. In M12 it
is internal, as SchemaAST was in M11: its functions aren't a stable API
yet. So the Stream and Sink functions that take or return a channel are
left out until Channel is public (§108).

### 99.3 Pulls and Done

A pull is an effect that, each time it runs, succeeds with the next value,
fails with an error, or fails with `Cause.Done(leftover)` once nothing is
left. v4's type is `Pull<A, E, Done>`, an `Effect<A, E | Cause.Done<Done>>`
(Pull.ts 42). A stream's pull succeeds with a chunk, and its end value is
nil, except for the streams that end with a schedule's output (§100.1).

The Pull module has v4's nine functions:

| Function | Semantics |
|---|---|
| `Pull.catchDone(effect, f)` | Recovers from a Done with `f(leftover)`. Other failures pass through (Pull.ts 165). |
| `Pull.isDoneCause(cause)` | Whether a reason of `cause` is a Fail whose error is a Done (Pull.ts 247). |
| `Pull.isDoneFailure(reason)` | Whether `reason` is a Fail whose error is a Done (Pull.ts 265). |
| `Pull.filterDone(cause)` | A Result (Pull.ts 290). It succeeds with the first Done when `cause` has one and no reason other than Done and Interrupt. It fails with `cause` when there is no Done. With a Done and another reason, it fails with `cause` minus its Done reasons. |
| `Pull.filterDoneVoid(cause)` | The same function as `filterDone`. |
| `Pull.filterNoDone(cause)` | Succeeds with `cause` when no reason is a Done, else fails with it (Pull.ts 355). |
| `Pull.filterDoneLeftover(cause)` | `filterDone`, but succeeds with the Done's value (Pull.ts 376). |
| `Pull.doneExitFromCause(cause)` | An Exit: a success with the Done's value when `filterDone` succeeds, else a failure with the cause it failed with (Pull.ts 406). |
| `Pull.matchEffect(pull, { onSuccess = f, onFailure = g, onDone = h })` | Runs `pull`. A success goes to `f`, a Done to `h` with its value, and any other cause to `g` (Pull.ts 438). |

v4 calls these functions filters: they return a Result, whose success
means the input passed (Filter.ts 46). Stream's own filter arguments work
the same way (§99.7).

### 99.4 Take

A take is one step of a stream, kept as a value: a chunk, or an Exit that
ends the stream (Take.ts 31). An Exit's success holds the end value, and
its failure the cause. `Take.toPull(take)` turns it back into a pull step
(Take.ts 46): a chunk succeeds with the chunk, a success fails with
`Cause.Done(value)`, and a failure is returned as it is. A chunk and an
Exit are told apart with `Exit.isExit`.

### 99.5 Channels

A channel is a table with one function, `transform(upstream, scope)`, and
a private metatable (Channel.ts 146). `transform` gets the pull of its
input and the scope of the run, and returns an effect that succeeds with
the pull of its output. A stream's channel ignores its input: a runner
passes `Cause.done()` as the upstream.

The machinery every operator is built from:
- **`fromTransform(f)`** (Channel.ts 294) makes a channel whose build
  can't fail. If `f`'s effect fails, the build succeeds with a pull that
  fails with that cause. So a channel fails on its first pull, not when it
  is built.
- **`toTransform(channel)`** returns `transform`.
- **`transformPull(channel, f)`** (Channel.ts 339) builds the channel's
  pull, then builds a new pull from it with `f(pull, scope)`.
- **`fromPull(effect)`** (Channel.ts 392) builds its pull with `effect`,
  ignoring the upstream.
- **`fromTransformBracket(f)`** (Channel.ts 413) forks a child scope of the
  run's scope and passes it to `f`. When the build fails, or a pull fails,
  Done included, it closes the child scope with
  `Pull.doneExitFromCause(cause)`. Operators that acquire resources or fork
  fibers use it. They release them as soon as their output ends, not when
  the run ends.
- **`runWith(channel, f, onHalt)`** (Channel.ts 10533) runs a channel. It
  makes a new scope, builds the pull with the upstream `Cause.done()`, and
  runs `f(pull)`. It catches the Done with `onHalt(leftover)`, or succeeds
  with the leftover when there is no `onHalt`. Then it closes the scope
  with the exit of the whole run. Every runner goes through it (§100).
- **`toPull(channel)`** (Channel.ts 11882) builds the pull in the scope of
  the current context and returns it, with the caller's context provided
  and a one-permit semaphore around it. So two fibers that share the pull
  take turns.

### 99.6 Streams, chunks and sinks

**A stream** is a table with one field, `channel`, and a shared metatable
that gives it methods (internal/stream.ts). Its channel's pull succeeds
with chunks. A stream is never changed: each operator returns a new one.

**A chunk** is a list with a field `n`, at least 1, as M4's lists of
messages are (§33.5). Its elements may be nil. Every chunk that a stream
emits holds at least one element (invariant 50). A function that takes a
list from the caller, such as `fromIterable` or `fromArray`, reads `n`,
and falls back to `#`. A list that a runner returns, such as the result of
`runCollect`, has `n`.

**A sink** is a table with one function, `transform(upstream, scope)`, and
a shared metatable (Sink.ts 66). Its upstream is a pull of chunks. Its
`transform` returns an effect that succeeds with an end: a list
`{ value, leftover }`, where `value` is the sink's result and `leftover`
is a chunk of the elements it pulled and didn't use, or nil (Sink.ts 90).
§106 describes the sinks.

### 99.7 Lua values

JavaScript and Lua differ, so M12 makes these rules. Most are decisions
of §111 and rows of §14.

**One nil.** Any element may be nil, as any value may be `undefined` in
v4 (§33.5). Chunks count their elements with `n`, never with `#`.

**Indexes.** An index that an operator passes to a function counts from
1, as `Effect.forEach`'s does (§22.1). `map`'s `f(a, i)` gets 1 for the
first element, and `zipWithIndex` pairs the first element with 1. v4
counts from 0.

**Tuples.** A v4 tuple is a list, read by position, so any of its values
may be nil: `zip` emits `{ a, b }`, `unfold`'s function returns
`{ a, s }`, and a sink ends with `{ value, leftover }`.

**Methods.** Each operator and runner is also a method, with the stream
first: `stream:map(f)` is `Stream.map(stream, f)`. Sinks have methods the
same way. v4's data-last forms for `pipe` are left out (decision 123).

**Keywords.** `repeat` is a Lua keyword, so the operator is
`Stream.repeat_`, as M7's `Effect.repeat_` is. The option `end` of
`intersperseAffixes` is `end_`, as M7's options `while_` and `until_`
are. No other name of M12 is a keyword.

**Options** are tables, with v4's names and defaults. `concurrency` takes
what `Effect.forEach` takes (§22.1): nil or 1 for one at a time, a
number, or `"unbounded"`.

**Durations.** Each duration argument takes any duration input, as M7's
do (§58.2, §59).

**Filters.** Where v4 takes a Filter, Leffect takes a function that
returns a Result: a success passes, with the value to keep, and a failure
rejects, with the value to report (Filter.ts 46).

**Strings are bytes.** A Lua string is already bytes, so v4's text
decoding and encoding are left out (§108). `splitLines` splits strings,
and `mkString` joins them.

**Lua iterators.** v4's iterables are lists in Leffect. A Lua iterator is
a generic-for triple: `fromIteratorSucceed(f, s, var)` calls `f(s, var)`,
emits its first result and makes it the next `var`, until that result is
nil, as a generic `for` does.

**Checks.** Constructors and operators raise at level 2, with the
function's name, when an argument has the wrong kind, as in M3 and M11:
a stream that isn't a stream, a function that isn't a function, a count
that isn't a number.

## 100. Running a stream

The runners turn a stream into an effect. Each run builds the stream
again, so a stream can run many times, and each run gets fresh state,
except the iterator of `fromIteratorSucceed` (§101.1).

### 100.1 The runners

| Runner | Semantics |
|---|---|
| `Stream.run(stream, sink)` | Runs the stream into the sink and succeeds with the sink's value. The sink decides when to stop pulling, and its leftover is dropped (Stream.ts 19343, §100.3). |
| `Stream.runCollect(stream)` | A list of every element, in order, with `n`. `n = 0` for an empty stream. |
| `Stream.runCount(stream)` | The number of elements. |
| `Stream.runSum(stream)` | The sum of the elements, from 0, with `+`. An element that isn't a number is a defect, as `+` raises. |
| `Stream.runFold(stream, initial, f)` | Folds the elements with `f(state, element)`, from `initial()`. `initial` is a function, called once per run, as v4's `LazyArg` is. |
| `Stream.runFoldEffect(stream, initial, f)` | The same, with `f` returning an effect. The first failure of `f` stops the run and fails it. |
| `Stream.runHead(stream)` | An Option: `some` of the first element, or `none` for an empty stream. It pulls one chunk and stops. |
| `Stream.runLast(stream)` | An Option: `some` of the last element, or `none`. It pulls to the end. |
| `Stream.runForEach(stream, f)` | Runs `f(element)`, an effect, on each element in order. Its results are dropped. A failure stops the run. |
| `Stream.runForEachArray(stream, f)` | Runs `f(chunk)` on each chunk in order. |
| `Stream.runForEachWhile(stream, f)` | Runs `f(element)` until its effect succeeds with `false`. Then it stops: the rest of that chunk is skipped, and nothing more is pulled. |
| `Stream.runDrain(stream)` | Runs the stream for its effects, and drops the elements. |
| `Stream.mkString(stream)` | Joins the elements, strings or numbers, with `table.concat`. Anything else is a defect. `""` for an empty stream. |
| `Stream.toPull(stream)` | An effect that builds the stream in the current scope and succeeds with its pull (§100.4). |

The runners that don't fold succeed with the stream's end value, which is
nil for every stream except the ones that end with a schedule's value
(`schedule`, `fromEffectSchedule`; §105.1). v4 does the same, though its
types say `void`.

The runners that queue or publish a stream (`toQueue`, `runIntoQueue`,
`toPubSub`, `runIntoPubSub`) fork a fiber, so §104.7 describes them.

### 100.2 The scope of a run

Every runner goes through Channel's `runWith` (§99.5). It makes a scope
that no outer scope owns, builds the stream's pull in it, and loops on the
pull. When the loop ends, it closes the scope with the exit of the whole
run, after the result is known and before the runner returns it. So every
finalizer of a run has run when the runner's effect completes.

The exit a finalizer sees depends on how its part of the stream ended
(`ctl-hooks.out`):
- **The stream reached its end.** Its finalizers run at the Done, before
  the runner returns, with `Exit.succeed(nil)`.
- **The stream was stopped early,** by `take` below it, by `runHead`, by
  `runForEachWhile`, or by a sink that stopped pulling. Its finalizers
  run when the enclosing scope closes. That is the run's scope, or the
  nearest operator that runs its input in a child scope (`concat`,
  `flatMap`, `catchCause`; §103). They see the exit of that scope. For
  the run's scope, that is the runner's own result at the channel level:

  | Runner | The exit a finalizer sees |
  |---|---|
  | `runCollect`, `runFold`, ... | a success with the folded state: for `runCollect`, the list of every element |
  | `runHead` | a success with `some` of the whole first chunk |
  | `run(sink)` | a success with the sink's value |
  | `runForEach`, `runDrain`, `runForEachArray`, `runForEachWhile` | a success with nil |
- **The stream failed.** Each finalizer between the failing source and
  the runner runs as the failure passes through it, inner ones first, and
  sees a failure with the cause.
- **The consumer failed** (`f` of `runForEach`, say). The stream's
  finalizers see the consumer's failure.
- **The run was interrupted.** The finalizers see the interrupt.

The scope closes its finalizers in reverse order: the ones added last run
first (§19).

### 100.3 Running into a sink

`run(stream, sink)` (Stream.ts 19343) builds the stream's pull in a new
scope (`Effect.scopedWith`) and calls `sink.transform(upstream, scope)`.
The scope closes with the exit of the run, so a sink that stops early
leaves the stream's finalizers to that close, with the sink's value.

A sink must not catch the stream's errors as its own. So `run` wraps the
pull it hands the sink (`upstreamFailureToDefect`, Channel.ts 9495): a
failure of the stream that isn't a Done becomes a defect, `Die` with
`Cause.Done(cause)` as its value. The sink's typed handlers (`Sink.catch`,
`Sink.orElse`, `Sink.mapError`) skip a defect. After the sink ends,
`restoreUpstreamFailure` (Channel.ts 9517) turns such a defect back into
the stream's own cause. `Sink.catchCause` gets the defect in its cause,
but passes such a cause through, and `Sink.onExit` sees an interrupt,
as v4's do (§106.4, `m12-sink.out`).

### 100.4 `toPull`

`Stream.toPull(stream)` (Stream.ts 20090) builds the stream in the scope
of the current context, so it needs one: `Effect.scoped(...)` around it,
or `Scope.provide`. The pull it returns:
- succeeds with the next chunk, fails with the stream's error, or fails
  with `Cause.Done()` once the stream has ended;
- runs with the context that `toPull` saw, wherever it is run;
- lets one fiber in at a time, through a one-permit semaphore.

A failure to build the stream is the first pull's failure. The stream's
resources live until it ends, or until that scope closes.

**Pulling after the end** isn't blocked: a pull after a Done runs the
source again, and the built-in sources fail with Done again
(`ctl-hooks.out` 7a).
