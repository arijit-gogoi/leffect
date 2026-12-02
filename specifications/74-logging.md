# Logging

Part IX (M9) of the [Leffect specifications](README.md).

## 74. Logging: the model

M9 follows 4.1.5's `LogLevel.ts`, `Logger.ts`, `References.ts` and
`Console.ts`, and the logging part of `internal/effect.ts`: `logWithLevel`,
`defaultLogger`, `annotateLogsScoped`, `formatLogSpan` and `causePretty`.
Tracing is M10 (decision 113).

### 74.1 Where the state lives

All logging state is References in the fiber's context (§26.3). M9 adds
nothing to the fiber's fields or to the run loop.

| Reference | Key | Default |
|---|---|---|
| `References.MinimumLogLevel` | `"effect/References/MinimumLogLevel"` | `"Info"` |
| `References.CurrentLogLevel` | `"effect/References/CurrentLogLevel"` | `"Info"` |
| `References.CurrentLogAnnotations` | `"effect/References/CurrentLogAnnotations"` | `{}` |
| `References.CurrentLogSpans` | `"effect/References/CurrentLogSpans"` | `{}` |
| `Logger.CurrentLoggers` | `"effect/Logger/CurrentLoggers"` | `{ Logger.defaultLogger, Logger.tracerLogger }` (M10, §84.1) |
| `Logger.LogToStderr` | `"effect/Logger/LogToStderr"` | `false` |
| `Console.Console` | `"effect/Console"` | the default console (§77.2) |

This has the following results:
- `Effect.provideService` changes any of them for a region. `annotateLogs`,
  `withLogSpan` and `withLogger` are `updateService` calls.
- A forked child starts with its parent's context (§18), so it logs with
  the parent's annotations, spans, levels and loggers. Under Node, a child
  forked inside `annotateLogs("k", "v")` and `withLogSpan("sp")` prints both.
- v4 caches the two levels on the fiber (`fiberCached`). Leffect reads them
  from the context at each log call (decision 116).
- No value is changed in place. Each update makes a new table, so a value
  that a logger has read never changes under it.

`CurrentLogAnnotations` is a record from string keys to values.
`CurrentLogSpans` is a list of pairs `{ label, startMillis }`, the newest
first, as v4's `[label, timestamp]` tuples. `CurrentLoggers` is a list of
loggers with no duplicates, in the order they were added, as v4's `Set`.

### 74.2 Levels

A level is one of v4's strings: `"All"`, `"Fatal"`, `"Error"`, `"Warn"`,
`"Info"`, `"Debug"`, `"Trace"` and `"None"`. The six from `"Fatal"` to
`"Trace"` are severities, the levels a message can have. Their ordinals are
v4's:

| Level | Ordinal |
|---|---|
| `"All"` | -9007199254740991 |
| `"Trace"` | 0 |
| `"Debug"` | 10000 |
| `"Info"` | 20000 |
| `"Warn"` | 30000 |
| `"Error"` | 40000 |
| `"Fatal"` | 50000 |
| `"None"` | 9007199254740991 |

A message at level `L` is logged unless `MinimumLogLevel`'s ordinal is
greater than `L`'s. So a minimum of `"All"` logs every message, and `"None"`
logs none, `"Fatal"` included (both measured under Node).

A function that takes a level raises at level 2 on any other value, with
`"LogLevel: unknown level "` and the value. A level that reaches a log call
through `provideService` is checked when the call runs, and the call dies.
Loggers print a level in capitals: `"INFO"`, `"WARN"`.

### 74.3 One log call

`Effect.log(...)` and its relatives (§75.1) follow v4's `logWithLevel`.

**When the effect is made:**
1. The arguments are packed into a list with a field `n`, so a nil argument
   counts: `log("a", nil)` has two messages.
2. Each argument that is a Cause (`Cause.isCause`) is taken out of the list.
   The causes taken out are combined in order (`Cause.combine`) into the
   call's cause. With none, the cause is `Cause.empty`. Under Node,
   `log("msg", fail("a"), "mid", die(d))` has the messages `"msg"` and
   `"mid"`, and a cause with two reasons.

**When it runs:**
1. The level is the one given, or else `CurrentLogLevel`.
2. If the message is below `MinimumLogLevel` (§74.2), the effect succeeds
   with nil. No logger is called, and the clock is not read.
3. The Clock's `currentTimeMillisUnsafe()` is read once. That number is the
   call's `date`.
4. Each logger in `CurrentLoggers` is called in order, as
   `logger.log(options)`, each with a new options table.
5. The effect succeeds with nil. The loggers' results are dropped.

A logger that raises makes the log effect die with that error, and the
loggers after it are not called. Under Node the exit is a `Die`.

**The options table** has v4's five fields:
- `message`: the list of messages, with `n`. It is a list for one message
  too: under Node, `log("x")` gives `["x"]`.
- `logLevel`: the level, a severity.
- `cause`: the call's cause, maybe `Cause.empty`.
- `fiber`: the fiber that logs. Loggers read its `id` and its References
  through `fiber:getRef` (§74.4).
- `date`: milliseconds since the Unix epoch, from the Clock. v4 passes a
  `Date`; Lua has none (decision 117). Under the test scheduler the clock
  starts at 0, so `date` is 0 at the start of a test.

### 74.4 `fiber:getRef`

v4's loggers read References through `fiber.getRef(reference)`. Leffect adds
the method to fibers: `fiber:getRef(key)` is
`Context.get(fiber.context, key)`. It gives the context's value, or a
Reference's default, and raises for a missing Service as `Context.get` does.

## 75. The Effect functions and LogLevel

### 75.1 Logging

- `Effect.log(...)` logs at `CurrentLogLevel`.
- `Effect.logTrace`, `logDebug`, `logInfo`, `logWarning`, `logError` and
  `logFatal` log at `"Trace"`, `"Debug"`, `"Info"`, `"Warn"`, `"Error"` and
  `"Fatal"`.
- `Effect.logWithLevel(level)` returns a function of the messages that makes
  the effect. `logWithLevel()` uses `CurrentLogLevel`, as v4's does.

Each makes an effect that succeeds with nil (§74.3).

### 75.2 Annotations

- `Effect.annotateLogs(self, key, value)` runs `self` with a copy of
  `CurrentLogAnnotations` in which `key` is `value`.
  `Effect.annotateLogs(self, record)` sets each pair of `record`. The second
  argument tells the forms apart: a string is a key, and a table is a
  record. Anything else raises at level 2. It is also a method:
  `eff:annotateLogs("k", "v")`.
- The inner value wins. Under Node, `annotateLogs("k", "inner")` inside
  `annotateLogs("k", "outer")` logs `k` as `"inner"`.
- Keys are strings. A record with another key raises at level 2.
- A nil value removes the key. v4 keeps the key with `undefined`; a Lua table
  can't hold nil (decision 122).
- `Effect.annotateLogsScoped(key, value)` and `annotateLogsScoped(record)`
  set the annotations on the fiber's own context for the rest of the current
  scope, through `Effect.updateServiceScoped` (§26.4). They die outside a
  scope. When the scope closes, each key whose value is still the one set
  goes back to its earlier value, or is removed if it had none. A key set to
  something else since then stays as it is, as v4's finalizer does. Under
  Node, `annotateLogsScoped({ a = 1, b = 2 })` then `annotateLogsScoped("a",
  3)` logs `{ b = 2, a = 3 }`. Inside `annotateLogs("a", 0)`, the
  annotations are `{ a = 0 }` again once a scope that set `a = 1` closes.

### 75.3 Log spans

`Effect.withLogSpan(self, label)` reads the Clock's milliseconds when it
runs. It then runs `self` with `{ label, now }` at the front of
`CurrentLogSpans`. Loggers print each span as `label=<date - start>ms`, the
newest first. Under Node, `withLogSpan("outer label")` around 3 ms of sleep,
then `withLogSpan("inner")` around 5 more, prints
`inner=5ms outer_label=8ms`. `label` must be a string, or the call raises at
level 2. It is also a method.

### 75.4 Loggers for a region

`Effect.withLogger(self, logger)` runs `self` with `logger` added after the
loggers already in `CurrentLoggers`. A logger already in the list is not
added again: under Node, `withLogger(cap)` twice inside `Logger.layer({ cap
})` calls `cap` once per message. It is also a method. `Logger.layer`
(§76.5) sets the list for a layer's scope.

### 75.5 LogLevel

- `LogLevel.values`: the eight levels, in v4's order `"All"`, `"Fatal"`,
  `"Error"`, `"Warn"`, `"Info"`, `"Debug"`, `"Trace"`, `"None"`.
- `LogLevel.getOrdinal(level)`: §74.2's table.
- `LogLevel.isGreaterThan(self, that)`, `isGreaterThanOrEqualTo`,
  `isLessThan` and `isLessThanOrEqualTo` compare ordinals. Only the
  two-argument form is provided; v4's data-last form is left out, as in M4
  (§33.5).
- `LogLevel.isEnabled(level)` is an effect. It succeeds with true when a
  message at `level` would be logged under the current `MinimumLogLevel`.
  Under Node's default, `"Debug"` gives false, and `"Info"` and `"Fatal"` give
  true.

v4's `LogLevel.Order` and `Equivalence` are left out: Leffect has no Order
or Equivalence module (decision 108).
