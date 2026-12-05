# Deviations and open questions

Part I (the runtime, M1) of the [Leffect specifications](README.md).

## 14. Deviations from Effect v4, and why

| Topic | v4 | Leffect | Reason |
|-------|----|---------|--------|
| Wakeups | `resume` and interrupt call `fiber.evaluate` synchronously; a loop counter detects takeover by a re-entrant loop | Always `scheduler:schedule` | Simpler re-entrancy, deterministic tests, no C-stack growth through nested coroutine resumes. Costs about one tick of latency per async resume, and an interrupt that arrives in that tick wins. Revisit with a benchmark; a safe optimization is to evaluate immediately when no loop is on the stack. |
| Running-fiber interrupt | Restarts the loop through `evaluate` | `pendingInterrupt`, checked at each loop step | Follows from the row above. One boolean check per step. |
| Resume racing an interrupt | Can't happen: resume is synchronous | `s.completed` keeps the canceler from running on an operation that already completed | Follows from the first row. |
| Canceler type | `Effect` (or an `AbortSignal`) | Function, Effect, or nil | Lua has no AbortSignal; plain functions are the common case. |
| Invalid effect | The loop returns `Die` at once, skipping the remaining frames | The Die unwinds through the frames | Finalizers still run (an M0 decision). |
| Op dispatch | Symbol-keyed functions on each primitive | Private tables keyed by `_op`, and one shared metatable | Lua has no symbols; this keeps the protocol out of the user method namespace. |
| Children shutdown | An `interruptChildren` middleware wraps the exit | Same idea, run explicitly uninterruptibly, in fork order | Spelled out so an interrupt during shutdown can't strand children. |
| `runFork` start | Evaluates the fiber immediately | Starts it on the next tick | The wakeup rule, and deterministic tests. |
| Unfinished `runSync` | Returns `Die(AsyncFiberError)` and leaves the fiber running | Interrupts the fiber and flushes again first, then returns the same Die | A private sync scheduler never runs again, so the fiber's finalizers would never run. |
| `gen` (M2) | `yield*` inside a generator | `run(eff)` inside a coroutine; helpers call `Leffect.run` | Lua has no generators (§9). |
| `catchAll` name (M2) | Renamed `catch` | Keeps M0's `catchAll` | CLAUDE.md's M0 API. |
| Finalizer callbacks (M2) | `release` and `addFinalizer`'s function return an Effect | They may also return nil | Matches `onExit` (§7.5). |
| `forkIn` options (M2) | `startImmediately`, `uninterruptible` | None | Forks start on the next tick (first row); M1's `fork` takes no options either. |
| Indexes (M2) | `f(a, i)` with `i` from 0 | `i` from 1 | Lua convention. |
| Result lists (M2) | Arrays | Lists with a field `n`, like `table.pack` | Results can be nil, and `#` can't count past a hole. |
| `all` input (M2) | An iterable or a record, told apart by type; a record runs in insertion order | Told apart by keys; a record runs in sorted key order (§22.3) | A Lua table is both. `pairs` order is unspecified, and differs between runtimes. |
| `all` options (M2; M8) | `mode`, `"default"` or `"result"` | M2: no `mode`. M8: both modes, as in v4 | M8 adds Result (§69.1). |
| Concurrent `forEach` items that are Exits (M2) | Handled inline: a success costs no fork and no tick, and a failure stops the run before `f` is called on any later item | Every item gets a worker. With `concurrency = 3` and `f(1)` returning `Effect.fail(x)`, `f(2)` and `f(3)` are still called; their workers are interrupted before they start | One launch path, as §22.2 describes. The inline path is an optimization to add later (§15). |
| Scheduler and op budget (M3) | References in the fiber's context (`Scheduler.Scheduler`, `MaxOpsBeforeYield`), which `provideService` can change | The scheduler stays on the fiber, and the op budget on the scheduler, as in M1 | A program runs on one host loop. A fiber that switched schedulers could wake on a loop that isn't running (§28.1). |
| Default scheduler (M3) | Without a `scheduler` option, `runFork` uses a `MixedScheduler` on `setImmediate` | `scheduler` is required | Lua has no built-in event loop to fall back on (§28.1). |
| `RunOptions.signal` (M3) | An AbortSignal interrupts the fiber | No such option | Lua has no AbortSignal. `runCallback`'s interruptor does the job (§28.1). |
| Option accessors (M3; M8) | `Effect.serviceOption`, `Context.getOption` | M3: not provided. M8: provided, as in v4 | M8 adds Option (§69.2). |
| nil services (M3) | A service may be `undefined` | Providing nil raises, or dies inside an effect | A Lua table can't hold nil, and nil must keep meaning "absent" (§26.1). |
| `Context.Service`'s class form (M3) | `Context.Service<Self, Shape>()(id, { make })` | Only `Context.Service(id)` | The class form is TypeScript syntax (§26.2). |
| `Effect.scope` without a scope (M3) | `Effect.scope` is the Scope key, so it dies with "Service not found: effect/Scope" | `Effect.scope` keeps M2's message; `Scope.Scope` gives the generic one | M2's message names the fix (§26.4). |
| `provide`'s `local` option (M3) | `{ local: true }` | `{ fresh = true }` | `local` is a Lua keyword (§27.5). |
| `Layer.catch` (M3) | `Layer.catch` | `Layer.catchAll` | Matches `Effect.catchAll` (decision 25, §27.3). |
| Argument checks (M3) | TypeScript's types reject a non-key, a non-layer or a non-Context | Constructors and combinators raise; builds and `Effect.provide` die | Lua has no static types (§26.1, §27.1, §27.5). |
| `Effect.updateContext`'s result (M3) | Not checked | The effect dies when `f` returns something other than a Context | A non-Context would break every later lookup in the region (§26.4). |
| `updateServiceScoped` order (M3) | Changes the context, then looks up the scope, so a missing scope fails after the change | Looks up the key and the scope first, and changes nothing if either is missing | A failed call shouldn't leave the context changed (§26.4). |
| `end` (M4) | `Queue.end`, `PubSub.end` and `endUnsafe` | `finish` and `finishUnsafe` | `end` is a Lua keyword (§33.5, decision 56). |
| Waiters (M4) | Some wake passes run in a scheduled task. A woken Queue taker leaves the line, and takes inline | A wake pass runs in the step that changes the state. A woken waiter keeps its place until it takes, and takes when its wakeup runs | Leffect's resume is scheduled (first row), so a woken waiter can be overtaken or interrupted before it runs (§33.2). |
| Accepted offers (M4) | A waiting offer or publish whose message gets in resumes inline | It resumes on the next tick. If it is interrupted meanwhile, its message stays in, and the offer ends with the interrupt | Follows from the first row. No message is lost or duplicated (§33.2). |
| PubSub takers (M4) | A waiting subscriber gets its message through a Deferred | It takes the message when its wakeup runs. One exception: if the subscription closes after the wake, the closing step hands the taker its messages, as v4's Deferred would hold them | With a scheduled resume, an interrupt in the wake tick would lose a message that was handed over (§38.2). |
| PubSub buffers (M4) | Four buffers, one of which indexes with `&`. `make` accepts a custom buffer and strategy | One table, indexed by publish number. Buffers and strategies stay internal | The common subset has no bitwise operators, and one table behaves the same (§38.5). |
| Option functions (M4; M8) | `Queue.poll`, `Deferred.poll`, Ref's `*Some` functions, `withPermitsIfAvailable`, `PubSub.remainingUnsafe` | M4: not provided. M8: provided, as in v4. `Queue.takeUnsafe` still returns an Exit or nil | M8 adds Option (§69.3). |
| `Ref.modify` (M4) | `f` returns a tuple `[b, a]` | `f` returns two values, and fewer than two is a defect | Lua has multiple return values. The check keeps a forgotten second value from setting the Ref to nil (§34). |
| `SynchronizedRef.modifyEffect` (M4) | The effect succeeds with a tuple | The effect succeeds with a pair `{ result, newValue }` | An effect succeeds with one value (§34.1). |
| Data-last forms (M4) | `semaphore.withPermits(n)(effect)` | `sem:withPermits(n, effect)` | Leffect has no `pipe`, and its functions take the effect directly (§33.5). |
| Queue views (M4) | `asEnqueue`, `asDequeue`, `isEnqueue`, `isDequeue`, `flush`, `flushUnsafe` | Not provided | The first four concern TypeScript types. `flush` forces a deferred wake task, which Leffect doesn't have (§37.5). |
| Counts (M4) | Semaphore permits and Queue capacities aren't checked | They must be non-negative integers, or the call raises | Lua has no static types (§33.5). |
| Type guards (M4) | Only `Deferred.isDeferred`, `Queue.isQueue` and `PubSub.isPubSub` | Also `Ref.isRef`, `SynchronizedRef.isSynchronizedRef`, `Latch.isLatch`, `Semaphore.isSemaphore` and `PubSub.isSubscription` | Lua has no static types, so each primitive gets a type check, as Context's keys do (§26.1). |
| The protocol (M5) | `[Equal.symbol]` and `[Hash.symbol]` are properties, own or inherited | `__equals` and `__hash` are metatable fields, read with `rawget`. A plain table can't carry them | The Lua idiom, and the lookup runs no code (decision 67, §44.3). |
| Hash values (M5) | MurmurHash mixing on 32 bits; strings by UTF-16 code unit | Arithmetic mod 2^31 − 1; strings by byte; `Hash.random` counts | No bitwise operators in the common subset (decisions 69 and 70, §46.1). |
| Equal's API (M5) | `equals(that)` returns a predicate; `byReference`, `makeCompareSet`, `makeCompareMap`, `Hash.optimize` | Not provided | nil is a value, so arity can't select the curried form. Lua has no transparent proxy. v4 marks `makeCompareSet` and `makeCompareMap` internal, and its HashMap and HashSet don't use them. `optimize` serves V8's small integers (§45, §46). |
| `Cause.combine` (M5) | Calls user hash and equality methods unguarded | Guards them with `pcall`, and falls back to `==` | The runtime never throws (decision 72, §47.1). |
| Durations (M6; M7) | `Duration.Input`: milliseconds, strings such as `"5 seconds"`, pairs, objects, `bigint` nanoseconds, or Duration values | M6: milliseconds as numbers. M7: every input but `bigint`, decoded as in v4 | Lua has no `bigint`. A number still means milliseconds (decisions 87 and 90, §58.2). |
| The default Clock (M6) | `Date.now()`, `process.hrtime` and `setTimeout` | The fiber's scheduler: `now`, `after`, and two optional methods | Pure Lua has no millisecond wall clock and no timers. The test scheduler's virtual clock then drives the clock (decisions 76 and 78, §51.2). |
| Nanoseconds (M6; M7) | `bigint` | Floats. Wall-clock nanoseconds hold to about 256 ns. A Duration's nanoseconds are exact up to 2^53, about 104 days | Lua has no bigint (decisions 79 and 87, §51.1, §58.1). |
| `TestClock` (M6) | `TestClock` in `effect/testing` | Not provided | The test scheduler's virtual clock plays its role (decision 84, §51.2). |
| `Effect.timed` (M6; M7) | Succeeds with a tuple `[Duration, A]` | M6: a pair `{ ms, value }`. M7: a pair `{ Duration, value }` | An effect succeeds with one value (decisions 81 and 90, §59). |
| Duration inputs (M7) | A table of the wrong kind, such as an effect, decodes as an empty object: `zero` | It raises | §14's argument checks (decision 88, §58.2). |
| Duration's API (M7; M8) | `fromInput`, `toNanos`, `divide`, `fromIso` and `formatIso` return an `Option`; `ReducerSum`, `CombinerMax`, `CombinerMin`, `toJSON` | M8 adds the five Option functions. The rest stay out | No Reducer or Combiner yet, and no JSON (decisions 96 and 108, §70.1). |
| Duration arguments (M7) | `sum`, `min`, `max`, `clamp`, `times` and the others take a `Duration`; only the conversions take `Duration.Input` | Every duration argument takes any `Duration.Input` | Shorthand such as `sum(d, "500 millis")`; a Duration decodes to itself, so v4 code behaves the same (decision 99, §58.3). |
| Keyword names (M7) | `Effect.repeat`, `Schedule.while`, and the options `while` and `until` | `Effect.repeat_`, `Schedule.while_`, `while_` and `until_` | `repeat`, `while` and `until` are Lua keywords (decision 94, §62.1). |
| Schedule steps (M7) | A step succeeds with a tuple `[Output, Duration]` | A step succeeds with a pair `{ output, duration }` | An effect succeeds with one value (§60.2). |
| `repeatOrElse`'s metadata (M7; M8) | An `Option` | M7: the metadata, or nil before the first step. M8: an Option, as in v4 | Decision 105 (§70.2). |
| Schedule's API (M7; M8) | `concatResult`, `cron`, `setInputType`, and a builder function for `repeat` and `retry` | M8 adds `concatResult`. The rest stay out | No Cron or DateTime yet; the rest exist for TypeScript (decision 96, §70.2). |
| Option and Result as effects (M8) | Data, not effects; running one dies | The same | Listed because v3 ran them as effects (decision 100, §66.1). |
| Null and undefined (M8) | `fromNullOr`, `fromUndefinedOr`, `fromNullishOr`; `getOrNull`, `getOrUndefined` | Each group is one function, on nil | Lua has one nil (decision 102, §66.3). |
| `some(undefined)`'s text (M8) | `some(undefined)`, `failure(null)` | `some(nil)` | Lua's name for the value (§66.4). |
| `Cause.findError`, `findDefect`, `findRecoverableError` (M8) | Return a Result | Return two values, `found, value` | Same facts, no allocation on the catch path; `findErrorOption` is added (decision 106, §69.2). |
| Option and Result factories (M8) | `makeEquivalence`, `makeOrder`, `makeReducer`, `makeReducerFailFast`, `makeCombinerFailFast`, `toRefinement` | Not provided | No Order, Reducer or Combiner modules; `toRefinement` exists for TypeScript (decision 108). |
| `all` on a record (M8) | `Option.all` and `Result.all` read a record in insertion order | Sorted key order | As `Effect.all` (§22.3, §67). |
| ISO nanoseconds (M8) | `fromIso` and `formatIso` work in `bigint` nanoseconds | Floats, exact to 2^53 ns, about 104 days. `formatIso` splits a `Millis` value in whole milliseconds, so it stays exact there | Lua has no bigint (§70.1, §71). |
| `Schedule.identity` (M7) | A function that returns the schedule | The schedule itself | The function exists for TypeScript's types (§61.1). |
| Logger `date` (M9) | A `Date` | Milliseconds since the Unix epoch | Lua has no `Date` (decision 117). |
| Log levels on the fiber (M9) | Cached on the fiber (`fiberCached`) | Read from the context at each log call | One lookup; the fiber stays unchanged (decision 116). |
| Annotation order (M9) | Insertion order | Sorted key order; `formatJson`'s top level keeps v4's order | Lua tables have no order (§76.3, decision 119). |
| Span `end` (M10) | `span.end(endTime, exit)` | `span:end_(endTime, exit)`; a custom tracer's spans must have `end_` | `end` is a Lua keyword (decision 128, §81.3). |
| Span ids (M10) | Made by `Hex.random` when first read | Made with the span, from a private ISAAC generator | LuaJIT doesn't seed `math.random`; the fiber's Random would move seeded numbers (decision 127, §81.4). |
| Span times (M10) | `bigint` nanoseconds | Float nanoseconds; `0` for `0n` | Lua has no bigint (decision 131, §81.5). |
| Tracer state on the fiber (M10) | The tracer, `TracerEnabled` and the parent span are cached on the fiber | Read from the context at each call | As decision 116 (decision 129). |
| Span names (M10) | Not checked | Must be a string, or the call raises | §14's argument checks (decision 130, §82.1). |
| Stack frames (M10) | `captureStackTrace`, `CurrentStackFrame`, frames pushed by `withParentSpan` and `fn`; `Tracer.context` | Left out | They capture JavaScript stacks; `Tracer.context` needs a run-loop change (decision 134, §84.4). |
| `Effect.fn`'s body (M10) | A generator function, or a function that returns an effect; `{ self }` for `this` | A gen body, `body(run, ...)` | A Lua function can't show whether it is a generator (decision 135, §84.3). |
| tracerLogger's text (M10) | `toStringUnknown`: an Option or a Result prints the indented JSON of its `toJSON`; a missing value prints `undefined` | A table with `__tostring` gives the JSON string of its text, such as `"some(1)"`; nil gives `nil` | As decision 120 and the `some(undefined)` row (§84.1). |
| Null and undefined in Schema (M11) | `Null` and `Undefined` are two schemas, with the texts `null` and `undefined` | One schema, on nil, with the text `nil`; `NullOr`, `UndefinedOr` and `NullishOr` are one function | Lua has one nil (decision 143, §88.5). |
| Nil fields (M11) | A key can be present with the value `undefined` | A nil field is missing, so a required field whose schema accepts nil rejects `{}` | A Lua table can't hold nil (decision 144, §88.6). |
| Lists and objects (M11) | `Array.isArray`; object schemas reject arrays | A list is a table whose keys are exactly 1 to n; `Struct` and `Record` reject a non-empty list; `{}` is both | Lua has one kind of table (decision 145, §88.5). |
| Schema key order (M11) | Declaration and insertion order | Sorted key order | Lua tables have no order (decision 146, §88.5). |
| Schema paths (M11) | List indexes from 0 | From 1 | Lua's lists count from 1 (decision 147, §88.5). |
| Schema strings (M11) | UTF-16 lengths; Unicode whitespace; `isPattern` takes a RegExp | Byte lengths; `%s`; a Lua pattern, printed as `the pattern <p>` | Lua strings are bytes (decision 148, §91.4). |
| Number text (M11) | `String(n)` and `format(n)` write whole numbers below 1e21 in full, and `0.00001` and `1e-7` | `leffect.format`'s text (§66.4): `1e+20`, `1e-05`, `1e-07` | One number text for M8, M9 and M11, the same on both runtimes. Check messages and `NumberFromString` show it (§91.4). |
| `NumberFromString` (M11) | JavaScript's `Number(s)` trims Unicode whitespace | The same grammar, trimming `%s` only | Lua strings are bytes (decision 149, §92.1). |
| Record number keys (M11) | A `Number` key schema selects the string keys that read as numbers | It selects number keys | A Lua key can be a number (§90.5). |
| Schema compilers (M11) | A compiler registry with JIT and AOT compilers; the `concurrency` option | The interpreter only; items are parsed in order | Decision 150 (§89.2). |
| `make` and `asserts` (M11) | Throw `Error("Schema validation failed")` with the issue as its cause | Raise the `SchemaError` | Lua has no `Error` class (decision 151, §89.5). |
| Schema adapter errors (M11) | `Error("Sync adapter can only throw schema errors")` and its relatives | Raise `Cause.squash(cause)`, as `runSync` does | Decision 152 (§89.4). |
| Reported input (M11) | `"input" in issue` | `hasInput = true` | A Lua table can't hold a nil input (decision 153, §93.2). |
| Union texts (M11) | `{ readonly "_tag": "A", ... }` | `{ "_tag": "A", ... }` | Lua has no read-only tables (decision 154, §90.6). |
| `filter.and` (M11) | `filter.and(other)` | `filter:and_(other)` | `and` is a Lua keyword (decision 142). |
| Checks on other types (M11) | `Order.Number` puts a string above every number; `RegExp.test` reads a number as its text; `s.trim()` on a number throws | A check fails a value of a type it doesn't take: the comparisons and `isMultipleOf` a non-number, the string checks a non-string | Lua's comparisons raise on mixed types; a type error isn't a defect (§91.4). |
| Channel (M12) | A public module, under Stream and Sink | Internal; the functions that take or return a channel are left out | Its functions aren't a stable API yet (decision 160, §99.2). |
| Fibers in a stream (M12) | `callback`, `haltWhen` and `mapEffect` start fibers at once; capacity-0 queues, takes and exit observers resume waiters inline | Forks start on the next tick, and wakeups are scheduled | Invariant 1 and the `forkIn` row above. Values, per-source order, kept chunks, end and failure rules match; interleavings at one instant and lossy buffers fed by synchronous sources can differ (decision 163, §104.1). |
| `share`'s start (M12) | The source forks when the shared stream is acquired, and the first subscriber, resumed inline, subscribes before it runs | The source waits for the first subscription | Leffect's RcRef resumes its callers a tick later, so a source with elements ready at once would publish them to no one (decision 163, §107.6). |
| Empty chunks (M12) | `mapArray`, `mapArrayEffect` and `flattenArray` emit `[]` when given one | They skip it and pull again | Downstream operators read a chunk's first element (decision 165, §102.7). |
| Stream indexes and tuples (M12) | `f(a, i)` with `i` from 0; tuples are arrays | `i` from 1; tuples are lists read by position | As M2's indexes; a list can hold a nil value (decisions 166, 167). |
| `catch` (M12) | `Stream.catch`, `Sink.catch` | `catchAll` | As Effect's `catchAll` above (decision 169). |
| Iterables (M12) | Any iterable; `fromIteratorSucceed` takes an iterator | Lists; `fromIteratorSucceed` takes a generic-for triple | Lua has no iterable protocol (decision 170, §99.7). |
| Text and bytes (M12) | `decodeText`, `encodeText`, `mkUint8Array`, `mkArrayBuffer`, `limitBytes` | Left out | A Lua string is the bytes (decision 171, §108). |
| Keywords (M12) | `Stream.repeat`; `intersperseAffixes`' option `end` | `repeat_`; `end_` | Lua keywords (decision 173). |
| STM (M13) | No STM module: transactions are `Effect.tx`, `Effect.txRetry` and `Effect.Transaction`, with the Tx modules | The same | Listed because v3 had an `STM` type, `TRef` and `STM.commit` (decision 178, §112). |
| Transaction wakeups (M13) | A commit schedules each waiter's callback, which resumes the waiter inline | The commit calls each callback, and the resume is scheduled | The first row. Either way the waiter reruns on a later tick, in the same order; values, attempts and reasons match (decision 183, §113.4). |
| The same value (M13) | `Object.is` | `rawequal`, with NaN the same as NaN, and 0 unlike −0.0 | Lua has no `Object.is` (decision 184, §113.3). |
| TxChunk lists (M13) | Immutable Chunks, which share structure | Lists with `n`, copied in and out. Each change copies the list | Lua has no immutable list (decision 186, §116). |
| `TxChunk.slice` (M13) | `slice(c, start, end)`, from 0, `end` excluded | `slice(c, i, j)`, positions from 1, `j` included. v4's `slice(c, s, e)` is `slice(c, s + 1, e)` | Lua's positions, as `string.sub` takes them (decision 187). |
| Tx indexes (M13) | `TxChunk.map` and `filter`, and `TxPriorityQueue.retainIf`, pass `i` from 0 | From 1 | As M2's indexes (decision 166, §116). |
| Tx names and forms (M13) | `TxQueue.end`; `isTxEnqueue` and `isTxDequeue`; `withPermit(s)(effect)` and `TxPriorityQueue.make(order)(...)`; no `TxRef.isTxRef`; a public `capacity` field on TxSemaphore and TxPubSub | `TxQueue.finish`; left out; `withPermit(s, effect)` and `make(order, ...)`; `TxRef.isTxRef`; that field private | As the `end`, Queue views, data-last and type-guard rows of M4. The field would hide the function `capacity` (decisions 188, 191 and 201). |
| `modify`'s `f` (M13) | Returns a tuple, in TxRef, TxChunk and TxSubscriptionRef | Returns two values; fewer is a defect | As `Ref.modify` (decision 190). |
| Tx counts (M13) | Capacities aren't checked | TxQueue's and TxPubSub's must be non-negative integers or `math.huge`, or the call raises. TxSemaphore keeps v4's own checks, which die | As Queue's capacities (decision 189, §112.6). |
| TxPriorityQueue's order (M13) | An `Order` | An order function that returns a number. Sorts are stable | No Order module, and `table.sort` isn't stable (decision 192, §120.4). |
| HashMap order (M13) | The trie's order, on v4's 32-bit hashes | The same trie order, on Leffect's hashes. Strings and numbers visit in another order than v4's. Keys whose `__hash` returns the same number, below 2^31 − 1, visit in v4's order | Leffect's hashes aren't v4's (decisions 69 and 196, §118.1). |
| HashMap lists (M13) | `keys`, `values` and `entries` return iterators, and HashMap and HashSet are iterable | Lists with `n`. HashSet adds `toValues` | Lua has no iterable protocol, and a generic `for` stops at nil (decision 197, §118.3). |
| HashMap details (M13) | `getHash`, `hasHash` and `modifyHash` truncate the hash to 32 bits; `getUnsafe` prints `String(key)`; a map has a property `size` | The hash goes through `Hash.number`; a key that isn't a string prints through `leffect.format`; `size` is a function | As a `__hash` result (§46.2). `leffect.format` is the text of values (§66.4). A field can't share a method's name (decisions 200 and 203, §118). |
| Log values (M9) | `console.log` prints non-strings with `util.inspect` | `leffect.format` text | The same text on both runtimes (§76.2, decision 120). |
| `Cause.pretty` (M9) | A plain object is named `Error`; every JavaScript falsy value is an unknown error; the JavaScript stack | A tagged table is named by its `_tag`; only nil and false are unknown errors; the Lua traceback | Tagged tables play the role of `Data.TaggedError` (§77.1, decision 121). |
| Nil annotation (M9) | The key stays, with `undefined` | The key is removed | A Lua table can't hold nil (§75.2, decision 122). |
| Bytes (M14) | `Uint8Array` | Strings. A function that fills a buffer the caller owns, `File.read(buffer)`, is left out; `readAlloc` covers it | Lua strings are bytes, and immutable (decision 207, §125.4). |
| Text encodings (M14) | `TextDecoder` and `TextEncoder`: many labels, and bad UTF-8 becomes U+FFFD | UTF-8 labels only; the bytes pass through unchanged. Another label fails as an unknown label fails in v4 | A Lua string is already bytes (decision 207, §125.4). |
| Big integers (M14) | `bigint`: sizes, positions, inodes; ByteSize has no upper limit | Numbers, exact to 2^53. ByteSize holds 0 to 2^53 − 1, and fails past it with an error v4 doesn't have | LuaJIT and Lua 5.4 share only doubles (CLAUDE.md, decision 208, §126.3). |
| Dates (M14) | `Date` and `DateTime.Utc` | Whole milliseconds since the epoch, rounded from luv's nanoseconds as Node rounds them | Leffect has no DateTime (decisions 209 and 224, §125.4). |
| `utimes` (M14) | `Date`, or a number of seconds | A number of milliseconds | Dates are milliseconds (decision 216, §127.2). |
| Templates (M14) | Tagged templates: `` ChildProcess.make`ls ${dir}` `` | A list of text parts, then the values: `ChildProcess.make({ "ls ", "" }, dir)` | Lua has no tagged templates (decision 210, §125.4). |
| Template part numbers (M14) | `template part N` counts from 0 | From 1. `Argument N` keeps v4's argv numbering | Lua's lists count from 1, as Schema's paths (decision 221, §130.3). |
| `glob`'s walk (M14) | Up to 16 directories at once | One at a time. Results and their order are the same; only which error wins, when two fail, can differ | Simpler, with no shared slots (decision 217, §127.5). |
| `Path.layer`'s directory (M14) | `process.cwd()` | `PWD`, else `/`; the luv layers use `uv.cwd()` | The pure layer runs on no host (decision 218, §128.2). |
| Recursive watch on Linux (M14) | Node's own watcher, in JavaScript | One luv watcher per directory | libuv's recursive flag watches the top directory alone on Linux (decision 225, §137.2). |
| `Runtime` (M14) | `makeRunMain` is curried as well; `InterruptExitCode`; Node is kept alive with an interval | Not curried; `InterruptExitCode` left out; no timer | Data-last forms are left out (§33.5); Cause has no reason annotations; a luv loop runs while the fiber runs (§126.4). |
| Platform errors from luv (M14) | The cause is Node's error | The cause is `{ _tag = "LuvError", code, message }` | luv returns a message and a name (decision 213, §125.5). |
| TCP connects (M14) | Node 22 tries each address in turn (`autoSelectFamily`) | The first address `getaddrinfo` gives | As Node with `autoSelectFamily` off (decision 227, §137.7). |
| WebSocket frames (M14) | A string is a text frame and bytes a binary frame | The option `binary` picks one kind for every piece; text is the default | A Lua piece is a string either way (decision 226, §137.8). |
| Insertion order (M14) | Records and Maps keep the order their keys were added: Headers, `HostsTable`, `toRecord`, cookie headers, `toJSON` | Keys are visited in sorted order, and HTTP headers go on the wire sorted | Lua tables keep no order (decisions 233 and 255, §132.2, §137.11). |
| Domain names (M14) | A non-ASCII name goes through IDNA (UTS 46 and punycode) | ASCII names only; a non-ASCII name fails with `invalid domain name` | IDNA needs large Unicode tables (decision 234, §132.2). |
| Net inputs (M14) | `Uint8Array` bytes and tuples as inputs | A string is text; bytes come through the `*FromBytes` functions; a list of numbers is a tuple | A Lua string doesn't say whether it holds text or bytes (decision 235, §132.2). |
| DNS records (M14) | c-ares, which finds the system's name servers on every OS | A DNS client in Lua, which reads `/etc/resolv.conf`; on Windows `resolve` needs `nameServers` | luv has no record queries (decision 236, §137.10). |
| Named IPv6 zones (M14) | Node's interface list gives each interface's scope id | Linux reads `/sys/class/net`; elsewhere the name is matched through `if_indextoname`, which on Windows knows LUID names only | luv's interface list has no scope ids (decision 237, §137.10). |
| The Json module (M14) | JS's global `JSON`, whose `parse` and `stringify` throw; `stringify` returns `undefined` for a function | A `Json` module whose `parse` and `stringify` return Results; null reads as nil; on Lua 5.4 a whole number up to 2^53 reads as an integer; a function at the top level fails | Lua has no global `JSON`, and Leffect's data functions don't raise (decisions 256 and 257, §133.1). |
| JSON schemas (M14) | `Schema.toCodecJson`, `RecordFromUrlParams`, `JsonFromUrlParamsField` and `catchDecoding` | JSON is parsed by `Json.parse`, then decoded by the schema as it is | They stay left out (§95, decisions 238 and 245, §133.1). |
| Form data (M14) | The Web's `FormData`, `File` and `Blob` | A list of `{ name, value }` entries, each value a string or a file table | Lua has no Web types (decision 239, §133.8). |
| Cookie dates (M14) | `Expires` read by V8's lenient `Date` parser, in the host's zone when the text has none | IMF-fixdate, RFC 850, asctime and ISO 8601; a date without a zone is UTC | Lua has no date parser, and the host's zone made v4's answer differ by host (decision 240, §133.5). |
| Redacted names (M14) | Strings, or RegExps | Strings, or functions of the name | Lua has no RegExp (decision 248, §133.2). |
| Client aborts (M14) | An interrupt annotated with `ClientAbort` | A flag in the request's state, set before the interrupt | Leffect's interrupts carry no annotations (decision 243, §135.4). |
| The transport's abort (M14) | `HttpClient.make` passes an `AbortSignal` | A signal with `aborted` and `onAbort` | Lua has no `AbortSignal` (decision 249, §134.1). |
| Unread responses (M14) | Aborted when garbage collected, through `FinalizationRegistry`, or after 5 s where it is missing | Always after 5 s, unless a body is read | LuaJIT's tables have no finalizers (decision 250, §134.1). |
| Route constraints (M14) | JS regexes, whose extra groups shift the parameters; Unicode case folding | Lua patterns, whose captures assign nothing; ASCII case folding | Lua has no RegExp (decisions 230 and 231, §136.2). |
| Compression (M14) | `HttpPlatform.layer` compresses with gzip and deflate | No algorithms | luv has no zlib (decision 252, §135.7). |

Everything else follows 4.1.5:
- frames and `onPop`/`contAll`;
- the skip rule, including how it handles interrupts and Fails;
- restore frames and async cancel frames;
- abandoning generators;
- the flat Cause, its `combine` and defect election;
- finalizer and canceler failures combined into the cause (beta.98 replaced
  the cause; that was a deviation until the re-pin, §17);
- `onInterrupt`'s condition;
- `race` and `timeout`;
- the 2048-op budget;
- in M2: Scope's states and close order, `scoped`, `acquireRelease`,
  `acquireUseRelease`, `forkIn`, the typed catches, and how `forEach` handles
  failures;
- in M3: context lookups and References, the functions that provide
  services, the release context, layers and their MemoMap, and
  `runCallback`;
- in M4: the primitives' operations, results, states and service
  orders.

---

## 15. Open questions

- **Unhandled failures in daemon fibers:** closed by M9. v4
  4.1.5 doesn't log them, and Leffect stays silent too: the exit stays on the
  fiber (§76.6).
- **Ending on an interrupt cause:** should `runFork`'s top-level observer
  report a process exit whose cause is interrupts-only differently from other
  failures? Effect treats it as non-error in some runners.
- **Immediate start:** v4's `startImmediately` for forks, and its immediate
  `runFork`, save a tick. They are safe under invariant 1 only when no loop is
  running. Skip them until a benchmark asks for them. M12's streams fork
  on the next tick too, and pin only the orders that don't depend on it
  (§104.1).
- **Fiber-aware tracebacks:** closed by M10. M1 gives Lua
  tracebacks for defects only. v4 annotates causes with stack frames, which
  capture JavaScript stacks, and M10 leaves them out (decision 134).
- **Coroutine cleanup (M2):** whether to `coroutine.close` abandoned gen
  coroutines on 5.4. It isn't needed for correctness (no `<close>` variables in
  the common subset). Leave it out unless memory profiling says otherwise.
- **Option and Result:** the M8 (Part VIII) adds both, and every
  function that waited for them (§69, §70). `Effect.serviceOptional` was on
  this list, but 4.1.5 has no such export (decision 108).
- **Context overlays (M3):** v4 adds a service by linking an overlay instead
  of copying the map, and flattens the chain after enough reads. Leffect
  copies (§26.1). Switch only if a benchmark asks for it.
- **ManagedRuntime (M3):** build a layer once, then run many effects against
  it. The runners of §28.3 are the pieces; v4's `ManagedRuntime` packages
  them.
- **A main runner for luv (M3):** closed by M14, which builds
  `LuvRuntime.runMain` on luv's signal handles (§137.12).
- **A Neovim scheduler (M3):** a scheduler on `vim.schedule`, so that effects
  may call `vim.api` (§29.6).
- **A loop op for `forEach`:** v4 uses a `While` primitive. The `flatMap`
  chain of §22.2 is stack-safe, but allocates a frame and a closure per item.
  Add the op only if a benchmark asks for it.
- **Inline Exits in concurrent `forEach`:** v4 handles an item whose effect is
  already an Exit without forking it (§14). Adding that would save a fork and
  a tick per such item, and stop calling `f` after a failing one.
- **More concurrency modules (M4):** these v4 modules aren't in CLAUDE.md's
  list, and M4 leaves them out:
  - PartitionedSemaphore;
  - FiberHandle, FiberMap and FiberSet;
  - Pool, RcRef, RcMap, ScopedRef, Cache and LayerMap.

  M12 adds SubscriptionRef in a later batch (§107.9), with private
  versions of RcRef and RcMap for `share` and `groupBy` (§107.6). M13
  builds the Tx modules (§112).
- **Custom PubSub buffers and strategies (M4):** v4's `PubSub.make` accepts
  both. Leffect keeps them internal until someone needs one (§38.5).
- **The cost of a wake pass (M4):** each pass walks its line from the start.
  v4's Semaphore keeps a lower bound on the requests, so that a scan can stop
  early. Add that, or an index, if a benchmark asks for it.
- **Schema's left-out parts (M11):** the class family, the JSON
  codecs and JSON Schema, the derivations, Standard Schema, middleware,
  and the leaf schemas of other modules (§95). Each can come on its own
  when asked for.
- **Equivalence and Data (M5):** v4's `Equivalence` module (combinators
  for equivalence functions) and `Data` (structural classes and tagged
  errors) build on Equal. M5 leaves both out, and so `makeCompareSet` and
  `makeCompareMap` (§45).
- **A Duration module (M6):** closed by M7, which builds Duration (§58).
- **Wall time from the monotonic clock (M6):** v4 derives wall nanoseconds
  from the monotonic clock plus an origin, and re-anchors when they drift
  apart by more than a second. Leffect reads the two separately (§51.3).
- **Effect combinators (M12):** v4's Effect has `forever`, `whileLoop`,
  `tap`, `tapError`, `onError`, `matchCauseEffect`, `mapError`, `andThen`,
  `zip`, `ignoreCause`, `failSync`, `failCauseSync` and `flatten`, and
  more. M12 writes the ones Stream needs in an internal module (§99.1).
  Making them public, with specs, is its own piece of work.
- **A public Channel (M12):** v4's Channel (154 names) is the layer under
  Stream and Sink, and custom operators build on it. M12 keeps it internal
  (§99.2); the functions that take or return a channel come with it
  (§108).
- **Public RcRef and RcMap (M12):** the private versions under `share`
  and `groupBy` (decision 177) leave out `getOption`, `has` and `touch`.
  RcMap's `ExceededCapacityError` lives in `rcmap.lua`, not in Cause.
  Their finalizer errors are logged at Error, because Leffect has no
  `References.UnhandledLogLevel`. Making the modules public would close
  all three.
- **HashMap and HashSet (M13):** M13 builds both (§118, §119),
  and with them TxHashMap and TxHashSet (§120.5, §120.6). Schema's
  `HashMap` and `HashSet` leaves stay out (§95, §121).
- **Copying lists (M13):** TxChunk copies its list on each change, so a
  TxQueue offer or take costs O(n) in the queue's length (§116). v4's
  Chunk shares structure. A persistent list would remove the cost, if a
  benchmark asks for it.
- **TLS (M14):** luv has no TLS, so M14 has no `https:`, no `wss:` and
  no TLS sockets (decision 223). A binding, such as luasec or
  lua-openssl, would bring them.
- **zlib (M14):** the compression middleware, `compressBody` and the
  platform's compression wait for a zlib binding (decision 247).
- **Config (M14):** the `layerConfig` layers wait for Config and
  ConfigProvider (§138.4).
- **White space in Schema (M14):** M11's string checks read white space
  as Lua's `%s`, ASCII only. M14's modules read JS's `\s`, which holds
  Unicode spaces too (decision 229). Moving Schema to the same helper
  would make the two agree.
- **The platform on other hosts (Later):** OpenResty, LÖVE and Neovim
  would each need their own layers, as luv's are in §137.
