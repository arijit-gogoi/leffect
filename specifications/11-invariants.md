# Invariants

Part I (the runtime, M1) of the [Leffect specifications](README.md).

## 11. Invariants

Each of these becomes at least one spec.

1. **One loop at a time.** The runtime never starts a run loop while another
   is on the Lua stack. All wakeups go through `scheduler:schedule`. (User
   code that calls `runSync` inside a running effect gets a separate fiber on
   its own scheduler; that is allowed.)
2. **Resume is one-shot** per suspension. Interrupt and resume race through
   the same `s.resumed` flag.
3. **Delivery only while interruptible**, at the points in §7.2.
4. **The skip rule:** while interruptible and interrupted, recovery handlers
   never run, and the cause that unwinds carries the fiber's interrupts.
   Finalizers and cancelers always run, and always uninterruptibly.
5. **Finalizer and canceler failures add to the cause** and never replace it,
   even when a finalizer function throws. Defects are elected when the result
   holds both Fail and Die reasons. A Fail added during an interrupt is
   dropped if a recovery handler is skipped later (§5.3, decision 19).
6. **A canceler runs only if its operation never completed.**
7. **Children first:** a fiber's exit is published only after all its
   non-daemon children have exited.
8. **No throwing into user code.** Lua errors from user code become `Die`
   with a traceback. Effect failures and interrupts never surface as Lua
   errors in user code.
9. **Gen coroutines are never resumed after failure or interrupt** (M2).
10. **`interrupt()` waits:** it returns only after the target has exited,
    including its finalizers.
11. **Observers run exactly once**, with the final exit.
12. **Fairness:** no fiber runs more than `maxOpsBeforeYield` steps without
    yielding.
13. **Effects are values:** the loop never mutates an effect table.
14. **A cause with a Die is never recovered** by `catchAll`, nor by M2's typed
    catches (4.1.5).
15. **Context changes are undone on every exit path** (M2). `SetContext`
    frames restore the context in `onPop`, which runs even for skipped frames
    (§18). M3's `updateServiceScoped` is the one exception: it changes the
    context with no frame, and its scope's finalizer puts the original back
    (§26.4).
16. **A Scope runs each finalizer once** (M2): newest first, uninterruptibly,
    and a failing finalizer doesn't stop the rest (§19).
17. **`acquireRelease` registers the release exactly when acquire succeeds**
    (M2), before any interrupt can be delivered (§20).
18. **`forEach` keeps input order** (M2). It never runs more than
    `concurrency` items at once, and it returns only after every worker it
    started has exited (§22).
19. **A release runs in the context of its acquire** (M3):
    `acquireRelease` and `Effect.addFinalizer` capture the context, and the
    raw Scope functions don't (§26.5).
20. **A shared layer is built once per MemoMap, and released once** (M3),
    after the last scope that uses it closes (§27.4).
21. **A failed layer build releases what it acquired** (M3) before the
    failure comes out (§27.1, §27.5).
22. **The luv scheduler never runs a task in the batch that queued it**
    (M3), so I/O and timers get a turn between batches (§29.2).
23. **`Unsafe` functions never run fiber code** (M4).
    `Deferred.doneUnsafe`, `Latch.openUnsafe`, `Queue.offerUnsafe`,
    `PubSub.publishUnsafe` and the other `Unsafe` functions change state and
    schedule wakeups. So any callback may call them (§33.4).
24. **A waiter keeps its place until it leaves, and a woken waiter that
    leaves passes its turn on** (M4). Every wait that consumes permits
    or messages has an exit frame. The frame removes the waiter and runs the
    wake pass (§33.2).
25. **Permits are conserved** (M4). `withPermits` and `takeScoped`
    give back exactly the permits they took, on every exit path. An
    interrupted wait takes none (§36).
26. **A queue never loses or duplicates a message** (M4). Each
    accepted message is taken once, unless sliding, `clear` or `shutdown`
    drops it (§37).
27. **A subscription gets each message accepted while it is subscribed, once
    and in order** (M4), unless a sliding hub drops the message (§38).
28. **Equal values hash alike** (M5). For every pair of built-in
    values, `Equal.equals(a, b)` implies `Hash.hash(a) == Hash.hash(b)`, on
    both runtimes (§44).
29. **Equality and hashing end, and don't raise, on built-in values** (M5),
    cycles included. Only a user `__equals` or `__hash` can raise,
    and the next call starts clean (§44.5).
30. **With the default Clock, time is the scheduler's** (M6). `sleep`,
    `timeout` and the clock's times all read the fiber's scheduler. Under the
    test scheduler, nothing reads the host's clock (§51.2).
31. **The current fiber is the one whose loop runs** (M6). It is
    restored when a loop returns, nested loops included, and is nil outside
    every loop (§51.4).
32. **A seed repeats** (M6). `withSeed` draws the same numbers on
    every run and on both runtimes, and they are v4's numbers for the same
    seed (§54).
33. **Equal durations are equal in any form** (M7). `millis(1)` equals
    `nanos(1e6)` and hashes alike, and a Duration's text is the same on both
    runtimes (§58.4, §58.5).
34. **Repeating and retrying run in constant stack** (M7). Attempt
    1,000 runs at the same frame depth as attempt 1 (§62.7).
35. **A schedule's state belongs to one run** (M7). Running the same
    `repeat_` or `retry` effect again starts at attempt 1 (§60.2).
36. **`retry` retries only recoverable errors** (M7). Defects and
    interrupts end it at once, as they end `catchAll` (§62.4).
37. **An Option or a Result is never an effect** (M8).
    `Effect.isEffect` and `Exit.isExit` reject both, though Result's tags are
    Exit's, and running one dies (§66.1).
38. **Equal Options and Results hash alike** (M8), and an Option
    never equals a Result or an Exit (§66.5).
39. **An Option form agrees with its unsafe form** (M8). When
    `Duration.divide`, `toNanos` or `fromInput` gives `some(x)`, the unsafe
    form gives `x`; `Queue.poll` takes what `takeUnsafe` would (§69.3,
    §70.1).
40. **Logging never changes a result** (M9). A log effect
    succeeds with nil, or dies when a logger raises. Annotations, spans and
    loggers set for a region end with it (§74.3, §75).
41. **A message below the minimum costs nothing** (M9). No
    logger is called, and the clock is not read (§74.3).
42. **Log state follows the context** (M9). Levels,
    annotations, spans, loggers and the Console are References. A region
    changes them, and a forked child starts with its parent's (§74.1).
43. **Tracing never changes a result** (M10). `withSpan`,
    `withParentSpan`, `annotateSpans` and `linkSpans` give their effect's
    Exit, and `annotateCurrentSpan` succeeds with nil (§83).
44. **A span ends once, with its effect's Exit** (M10). It ends on
    success, failure, defect and interruption. Later ends change nothing
    (§81.3, §82.5).
45. **Disabled tracing costs nothing** (M10). With tracing
    disabled, no tracer is called and the clock is not read (§82.2).
46. **Decoding never changes its input** (M11). Structs, tuples,
    arrays and records decode into new tables. No table of the input is
    written to (§90.3, §90.4).
47. **A schema without effects decodes at once** (M11). Its parser
    returns an Exit, so every runner finishes without a fiber (§89.2).
48. **Decoding is the same on both runtimes** (M11). Keys are
    visited in sorted order, and lists are found by a key scan, never by
    `#` (§88.5).
49. **Encoding is decoding the flipped schema** (M11).
    `encodeUnknownExit(s)(x)` equals `decodeUnknownExit(flip(s))(x)`
    (§89.3).
50. **A chunk is never empty** (M12). Every chunk that a stream emits
    holds at least one element. The operators that could pass an empty
    list on skip it (§99.6, §102.7).
51. **A run releases everything before it returns** (M12). A runner
    closes the run's scope after its result is known and before its effect
    completes, so every finalizer of the run has run (§100.2).
52. **A finalizer of a stream runs once** (M12), with the exit of the
    scope it belongs to: a success at its part's end, a failure as the
    failure passes, or the enclosing scope's exit when the part was stopped
    early (§100.2).
53. **A source's order is kept** (M12). The values of one source that
    reach the output come in their order, through every operator,
    concurrent ones included, except those run with `unordered = true`
    (§104.1, §104.2).
54. **A stream's fibers end with it** (M12). Closing the scope of a
    stream interrupts every fiber that the stream forked, and waits for it
    (§104.1).
55. **A transaction commits all or nothing** (M13). Other fibers see
    none of a boundary's writes before its commit, and all of them after
    it. An attempt that fails, retries, conflicts or is interrupted
    leaves every TxRef as it was, at the same version (§113.2, §113.3).
56. **A commit is valid** (M13). A boundary commits only when every
    TxRef its attempt touched still has the version the attempt saw.
    Otherwise the attempt runs again, even after a failure (§113.2).
57. **A Tx module never changes a value in place** (M13). Each change
    makes a new list or table, so a journal entry can share its TxRef's
    value (§112.5).
58. **A retry waits only while nothing has changed** (M13). A waiting
    transaction runs again after a commit writes a TxRef of its journal,
    and at once if one changed before it began to wait. An interrupted
    wait leaves no waiter in any line (§113.4).
59. **Commits are the same on both runtimes** (M13). Journals and
    waiter lines keep insertion order, so a commit writes, and wakes its
    waiters, in the same order on LuaJIT and Lua 5.4 (§113.1, §113.4).
60. **A HashMap changes only in mutation mode** (M13). Outside it, each
    change returns a new map, or the map itself when nothing changed, and
    the old map keeps its entries. Equal maps hash alike. A map visits
    its entries in an order set by their keys' hashes and, for equal
    hashes, by arrival, the same on both runtimes (§118). HashSet
    follows (§119).
