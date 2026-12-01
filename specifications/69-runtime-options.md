# Option and Result in the runtime

Part VIII (M8) of the [Leffect specifications](README.md).

## 69. The functions that waited

Since M1, each Part left out the v4 functions that take or return an Option
or a Result (§15). M8 adds them. Each follows 4.1.5, and each result below
was measured under Node (§71).

### 69.1 Effect

| Function | Result |
|---|---|
| `option(self)` | `some(a)` on success, `none()` on a recoverable error. Defects and interrupts pass through. |
| `result(self)` | `succeed(a)` or `fail(e)`, under the same rule. |
| `fromOption(opt, onNone?)` | `some(a)` succeeds with `a`. `none()` fails with `onNone()`, or without `onNone` with `Cause.NoSuchElementError("Effect.fromOption: Option.none")`, v4's message. |
| `fromResult(res)` | Succeeds with the success, or fails with the failure. |
| `asSome(self)` | `self`'s value in `some`. |
| `succeedSome(a)`, `succeedNone` | `succeed(some(a))`, and the effect `succeed(none())`. |
| `when(self, condition)` | `condition` is an effect of a boolean. On true, runs `self` and gives `some(a)`; on false, gives `none()` and doesn't run `self`. |
| `transposeOption(opt)` | `none()` succeeds with `none()`; `some(eff)` runs `eff` and gives `some(a)`. |
| `catchNoSuchElement(self)` | `some(a)`, or `none()` when `self` fails with a `NoSuchElementError`. Other errors pass through. |
| `findFirst(list, predicate)` | Runs `predicate(a, i)`, an effect of a boolean, in order, and stops at the first true: `some(a)`, or `none()`. `i` counts from 1 (§14). |
| `timeoutOption(self, duration)` | `some(a)` if `self` ends in time, `none()` if not, interrupting `self` as `timeout` does (§8). A failure passes through. |
| `serviceOption(key)` | `some(service)` from the fiber's context, or `none()`. For a Reference, `some` of its current value. |

**`all` with `mode = "result"`.** `Effect.all(list, { mode = "result" })`
runs every effect, never stops at a failure, and succeeds with the list of
Results, keeping `n`. A record gives a record. A defect or an interrupt still
ends `all`, as under Node. `mode = "default"` is the current behavior. Both
work with `concurrency` (§22). `forEach` gets no `mode`: v4's has none.

### 69.2 Context, Exit and Cause

- `Context.getOption(ctx, key)`: `some(service)` or `none()`. A Reference
  absent from the context gives `some` of its default, as
  `Context.get` gives the default (§26.3).
- `Context.addOrOmit(ctx, key, opt)`: `some(s)` adds `s`; `none()` removes
  the key.
- `Exit.getSuccess(exit)`, `Exit.getCause(exit)` and
  `Exit.findErrorOption(exit)` give Options.
- `Cause.findErrorOption(cause)` gives the first recoverable error as an
  Option.

`Cause.findError`, `findDefect` and `findRecoverableError` keep their two
return values, `found, value` (decision 106). v4 returns a Result there. The
pair carries the same information, allocates nothing on the run loop's catch
path, and is the Lua idiom `Ref.modify` already uses (§14).

### 69.3 The concurrency primitives (from M4)

| Function | Result |
|---|---|
| `Queue.poll(q)` | `some(a)` when a message is waiting, else `none()`, without waiting. A finished or failed queue with nothing left gives `none()`, as under Node; it doesn't fail. |
| `Deferred.poll(d)` | `none()` before completion, then `some(effect)`: the effect the Deferred holds (§35). After `succeed` or `done` that is an Exit. After `completeWith(d, eff)` it is `eff` itself, not yet run: under Node, running it twice runs `eff` twice. |
| `Ref.getAndUpdateSome(ref, f)`, `updateSome`, `updateSomeAndGet` | `f(a)` returns an Option. `some(b)` sets `b`; `none()` keeps `a`. |
| `Ref.modifySome(ref, f)` | `f(a)` returns two values, `b, opt` (§14's `Ref.modify` row). The effect succeeds with `b`, and `some(c)` sets `c`. |
| `SynchronizedRef`'s same four | As Ref's. |
| `SynchronizedRef`'s `*SomeEffect` four | `f` returns an effect of the Option (for `modifySomeEffect`, of the pair `{ b, opt }`, as `modifyEffect`'s pair, §34.1). Below the cut line. |
| `Semaphore.withPermitsIfAvailable(sem, n, eff)` | If `n` permits are free now, takes them, runs `eff`, releases, and gives `some(a)`. Otherwise `none()` without waiting, and `eff` doesn't run. |
| `PubSub.remainingUnsafe(sub)` | `some(count)`, or `none()` once the subscription is closed or the hub shut down. |

`Queue.takeUnsafe` keeps returning an Exit or nil (§37.5): it is the unsafe
form v4 also has.

## 70. Duration and Schedule

### 70.1 Duration

- `fromInput(input)` is `fromInputUnsafe` under `pcall`: an invalid input
  gives `none()`.
- `toNanos(d)`: `none()` for an infinity, else `some(toNanosUnsafe(d))`.
- `divide(d, by)` returns `none()` where `divideUnsafe` gives `zero` or an
  infinity from a 0: `by` non-finite, 0 or -0, or a `Nanos` value divided by
  a fraction. An infinity divided by a nonzero finite number gives `some`
  infinity, its sign following `by`. Otherwise it gives
  `some(divideUnsafe(d, by))`. Measured: `millis(1000)` by -3 is `Nanos`
  -333333333; `nanos(7)` by 2.5 is `none()`.

**Below the cut line: ISO 8601.**
- `fromIso(s)` parses v4's grammar by hand, since Lua patterns have no
  alternation or lookahead: an optional `+` or `-`; `P`; then optional
  `nW`, `nD`; then optionally `T` and `nH`, `nM`, `nS`. At least one
  component follows `P`, and at least one follows `T`. Only the last time
  component may have a fraction, of 1 to 9 digits after `.` or `,`. Years,
  months, fractional weeks or days, lowercase letters, spaces, and a sign
  after `P` give `none()`. A whole number of milliseconds gives `millis`,
  else `nanos`, as v4 does.
- `formatIso(d)`: `none()` for an infinity; else days, hours, minutes and
  seconds with up to nine fraction digits, trailing zeros dropped; `PT0S` for
  zero; a leading `-` for a negative value. A `Millis` value is split in
  whole milliseconds and a `Nanos` value in nanoseconds, so a large `Millis`
  value keeps every digit: `millis(9007199254740991)` gives
  `P104249991DT8H59M0.991S`, as v4's `bigint` does.
- Precision: v4 parses into a `bigint`. Leffect's nanoseconds are floats,
  exact to 2^53 (§58.1), so `PT9007199254740993S` gives the nearest float,
  not v4's exact count (§14).

### 70.2 Schedule

- **`concatResult(self, other)`, below the cut line:** runs `self` to its
  end, then `other`, as `concat` does (§61.3). Each output of `self` comes out
  as `fail(out)`, and each of `other` as `succeed(out)`. Measured under
  Node: `concatResult(spaced(10):upTo({ times = 2 }), spaced(20):upTo({ times
  = 1 }))` gives `failure(0)`, `failure(1)`, then `success(0)`, and the last
  output `success(1)`. `concat` keeps its M7 code, which gives the same
  outputs untagged.
- **`repeatOrElse`'s metadata becomes an Option** (decision 105). `orElse(err,
  opt)` gets `none()` when the first run failed, and `some(meta)` with the
  last step's metadata after that. Measured: a body that fails on its third
  run under `spaced(10)` gives `some` metadata with `attempt = 2`. This
  replaces M7's "metadata or nil" (§62.3), and is the one change to existing
  behavior in M8. `retryOrElse` already passes the schedule's output, as v4
  does, and doesn't change.
