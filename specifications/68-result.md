# Result

Part VIII (M8) of the [Leffect specifications](README.md).

## 68. Result

A Result is `Success` with a value or `Failure` with an error (§66.2). It
shares Option's model: data, not an effect; `__tostring`, `__equals` and
`__hash`; methods through a curated `__index`. Each function follows 4.1.5's
term for term, less the functions §73 leaves out.

**Constructors and guards**
- `succeed(v)`, `fail(e)`, `void`, `failVoid`, `succeedNone`,
  `succeedSome(v)` (§66.2).
- `fromNullishOr(v, onNullish)`: nil gives `fail(onNullish(v))`, anything
  else `succeed(v)`. 0 and `false` are values.
- `fromOption(opt, onNone)`: `None` gives `fail(onNone())`.
- `liftPredicate(predicate, orFailWith)` returns a function;
  `liftPredicate(a, predicate, orFailWith)` applies it at once. A failing
  value gives `fail(orFailWith(a))`.
- `isResult(v)`, `isSuccess(res)`, `isFailure(res)`.

**Getting the value out**
- `match(res, { onFailure = f, onSuccess = g })`, `merge(res)` (the value
  from either side).
- `getOrElse(res, f)` calls `f(e)` on a failure. `getOrNull` and
  `getOrUndefined` are one function (§66.3).
- `getSuccess(res)` and `getFailure(res)` give Options.
- `getOrThrow(res)` raises the failure as is, at level 0: v4 throws the
  failure itself, so a string stays a string and a table stays a table.
  `getOrThrowWith(res, f)` raises `f(e)`.

**Transforming**
- `map`, `mapError`, `mapBoth(res, { onFailure = f, onSuccess = g })`,
  `flatMap`, `flip` (swaps the sides), `tap`, `orElse(res, f)` (`f(e)` gives
  the next Result), `filterOrFail(res, predicate, orFailWith)`.
- `andThen(res, x)`, v4's overload: a function is called with the value, and
  a Result result is the answer while any other result `r` gives
  `succeed(r)`; a Result `x` is the answer; anything else gives `succeed(x)`.
- `transposeOption(opt)`: `none()` gives `succeed(none())`, and `some(res)`
  moves the Option inside. `transposeMapOption(opt, f)` maps first.

**Combining**
- `all(list)` gives `succeed(list of values)`, with `n`, or the first
  failure, in order: `all({ succeed(1), fail("x"), fail("y") })` is
  `fail("x")`, as under Node. `all(record)` reads keys in sorted order, as
  `Option.all` does (§67).

**Below the cut line**
- `Result.try(f)` calls `f` under `pcall`: an error `e` gives `fail(e)`.
  `Result.try({ try = f, catch = g })` gives `fail(g(e))`. `try` is no Lua
  keyword, so the name stays.
- Do notation (`Do`, `bind`, `bindTo`, `let`) and `Result.gen`, as
  Option's (§67). `run(res)` returns the success, or stops the body with the
  failure.
