# TxRef, TxDeferred and TxSemaphore

Part XIII (M13) of the [Leffect specifications](README.md).

## 114. TxRef

A TxRef is a transactional reference: a table with the three fields of
§112.3, and a private metatable that gives it methods (TxRef.ts). It
isn't an effect. It may hold nil. Each function is its own transaction
outside a boundary, and joins the transaction inside one (§113.6).

| Function | Semantics |
|---|---|
| `TxRef.make(value)` | An effect that succeeds with a new TxRef holding `value`, at version 0 (TxRef.ts 105). |
| `TxRef.makeUnsafe(value)` | The new TxRef itself, outside an effect (TxRef.ts 133). |
| `TxRef.get(ref)` | The attempt's value for `ref` (TxRef.ts 388). |
| `TxRef.set(ref, value)` | Writes `value` (TxRef.ts 424). |
| `TxRef.update(ref, f)` | Writes `f(value)` (TxRef.ts 290). |
| `TxRef.modify(ref, f)` | `f(value)` returns a result and a new value. Writes the new value, and succeeds with the result (TxRef.ts 182). If `f` returns fewer than two values, the effect dies, as `Ref.modify`'s does (§34). |
| `TxRef.isTxRef(value)` | Whether `value` is a TxRef. Not in v4 (decision 191). |

Methods: `ref:get()`, `ref:set(value)`, `ref:update(f)` and
`ref:modify(f)`.

`f` runs inside one step, as `Ref.update`'s does (§33.1), so it must not
yield. If it raises, the effect dies and the transaction rolls back, so
the TxRef keeps its value and its version (`m13-tx.out`, "modify that
throws").

Outside a boundary, `update(r, f)` on a TxRef holding 1 gives 2 at
version 1. Then `modify(r, function(n) return n * 10, n + 1 end)`
succeeds with 20, and leaves 3 at version 2 (`m13-tx.out`, "TxRef
functions outside a transaction").

4.1.5's TxRef has only these six functions, with no `getAndSet`,
`updateAndGet` or `modifySome`. Leffect adds none of them.

## 115. TxDeferred and TxSemaphore

### 115.1 TxDeferred

A TxDeferred holds a TxRef whose value is an Option of a Result: none
until the TxDeferred is done, then some of the Result (TxDeferred.ts).

| Function | Semantics |
|---|---|
| `TxDeferred.make()` | A new TxDeferred, not done (TxDeferred.ts 115). |
| `TxDeferred.await(d)` | Succeeds with the value, or fails with the error, once `d` is done. Until then, it retries (TxDeferred.ts 139). |
| `TxDeferred.poll(d)` | none, or some of the Result (TxDeferred.ts 198). |
| `TxDeferred.done(d, result)` | Makes `d` done with `result`, and succeeds with true. If `d` was already done, it changes nothing and succeeds with false (TxDeferred.ts 227). |
| `TxDeferred.succeed(d, value)` | `done(d, Result.succeed(value))` (TxDeferred.ts 322). |
| `TxDeferred.fail(d, error)` | `done(d, Result.fail(error))` (TxDeferred.ts 412). |
| `TxDeferred.isTxDeferred(value)` | Whether `value` is a TxDeferred (TxDeferred.ts 500). |

`succeed(d, 1)` gives true; then `succeed(d, 2)` and `fail(d, "e")` give
false, and `poll` gives some of `success(1)` (`m13-prims.out`). Inside a
larger transaction, `await` makes the whole transaction wait for `d`,
with its other TxRefs ("TxDeferred: await in a larger transaction").

### 115.2 TxSemaphore

A TxSemaphore holds its permits in a TxRef, and keeps its capacity, the
number of permits it was made with (TxSemaphore.ts).

| Function | Semantics |
|---|---|
| `make(permits)` | A new TxSemaphore with `permits` permits (TxSemaphore.ts 131). A negative number dies with "Permits must be non-negative". 0 is allowed. |
| `available(s)` | The permits left (TxSemaphore.ts 177). |
| `capacity(s)` | Succeeds with the capacity (TxSemaphore.ts 211). |
| `acquire(s)` | Takes one permit. Retries while none is left (TxSemaphore.ts 248). |
| `acquireN(s, n)` | Takes `n` permits at once. Retries while fewer are left (TxSemaphore.ts 299). |
| `tryAcquire(s)`, `tryAcquireN(s, n)` | Takes the permits if they are there, and succeeds with true. Otherwise takes nothing, and succeeds with false. Never waits (TxSemaphore.ts 434, 478). |
| `release(s)`, `releaseN(s, n)` | Gives permits back, up to the capacity. Permits released past the capacity are lost (TxSemaphore.ts 606, 652). |
| `withPermit(s, effect)`, `withPermits(s, n, effect)` | Acquires, interruptibly, then runs `effect`, and releases however `effect` ends (`withAcquired`, TxSemaphore.ts 756). |
| `withPermitScoped(s)` | Acquires one permit, interruptibly, and releases it when the scope closes. Needs a Scope (TxSemaphore.ts 1150). |
| `isTxSemaphore(value)` | Whether `value` is a TxSemaphore (TxSemaphore.ts 1193). |

`acquireN`, `tryAcquireN` and `releaseN` die with "Number of permits must
be positive" when `n` isn't positive. These checks, and their messages,
are v4's. v4 checks nothing else, and neither does Leffect, beyond
raising on a count that isn't a number (§112.6). So `make(1.5)` makes a
semaphore with 1.5 permits, and one `acquire` leaves 0.5
(`m13-prims.out`, "TxSemaphore: argument checks").

When permits come back, the waiting acquirers rerun in the order they
began to wait, and the first that can take its permits does
(`m13-prims.out`, "TxSemaphore: acquire waits"). A waiting `withPermits`
that is interrupted leaves no waiter, and a failing transaction that
acquired permits gives them back ("TxSemaphore: withPermit interrupted",
"permits in a failing transaction").
