# M9 specs, implementation order and decisions

Part IX (M9) of the [Leffect specifications](README.md).

## 78. Specs for M9

Write these before the code. They go in new files `spec/log_spec.lua`
(§74, §75), `spec/logger_spec.lua` (§76), `spec/console_spec.lua` (§77.2)
and `spec/cause_pretty_spec.lua` (§77.1), and in `spec/format_spec.lua`
(§77.3). Every existing spec stays unchanged.

**Ground truth.** As in M7 and M8 (decisions 97 and 109): run each case under
Node against `effect@4.1.5`, and write v4's results into the spec. The
draft's results come from `%TEMP%/v4scripts/log.mjs` (output in `log.out`),
`lg2.mjs`, `tag.mjs`, `tag2.mjs` and `unh.mjs`. Where v4 and this design disagree, v4
wins, and the design is corrected first.

**Stable text.** Fiber ids come from a global counter, so specs read the id
from the fiber (`Fiber.getCurrent()` inside the effect) and never write
`#N`. Specs run on the test scheduler, whose clock starts at 0. They compute
the local time of `defaultLogger`'s header with `os.date`, so they pass in
any time zone. They capture output with a provided Console.

**Log calls** (§74, §75)
- `log("hello")` reaches each logger once, with `message` `{ "hello", n = 1
  }`, `logLevel` `"Info"`, an empty cause, the running fiber and `date` 0.
- Nil messages count: `log("a", nil)` has `n = 2`.
- Causes are taken out and combined: `log("msg", Cause.fail("a"), "mid",
  Cause.die("d"))` gives the messages `"msg"` and `"mid"`, and a cause with
  two reasons in that order.
- Levels: under the default minimum, `logTrace` and `logDebug` reach no
  logger, and the other four do, each with its level. A minimum of `"Debug"`
  lets `logDebug` through; `"All"` lets `logTrace` through; `"None"` stops
  `logFatal`. `CurrentLogLevel` `"Warn"` makes `log` log at `"Warn"`, and
  `"Debug"` makes it log nothing.
- A message below the minimum doesn't read the clock: a Clock that counts its
  calls sees none.
- `logWithLevel("Warn")("w")` logs at `"Warn"`; `logWithLevel()("x")` at the
  current level. An unknown level raises at level 2; one provided through
  `References.MinimumLogLevel` makes the log call die.
- A logger that raises makes the log effect die with that error, and the
  next logger isn't called.
- `annotateLogs` in both forms, as a method too; the inner value wins; a nil
  value removes the key; a key that isn't a string raises.
- `annotateLogsScoped`: the nested case and the restore case of §75.2, and
  death outside a scope.
- `withLogSpan`: the `inner=5ms outer_label=8ms` case, with sleeps on the
  test clock.
- `withLogger`: adds after the current loggers; a logger added twice is
  called once.
- A forked child logs with its parent's annotations and spans.
- `fiber:getRef` gives a provided value, and a Reference's default.
- `LogLevel`: `values`, each ordinal, the four comparisons on Node's cases
  (`isGreaterThan("Info", "Debug")` true, the reverse false), and
  `isEnabled` false for `"Debug"` and true for `"Info"` and `"Fatal"`.
- The log effect succeeds with nil, and doesn't change the effect it is
  chained with.

**Loggers** (§76)
- `make`, `isLogger` (`{ log = f }` is not one), `map`.
- `defaultLogger`: the header with level, fiber id and spans; messages as
  they are; the cause text; the annotations last; `log()` alone; and
  `console.error` under `LogToStderr`.
- `formatSimple` and `formatLogFmt`: Node's lines from `log.out` for the
  plain case, the cause case and the escape case, with the annotations in
  sorted order. Mutation targets: the label rule, the bare-value rule, the
  empty value, and each quoting rule.
- `withConsoleLog`, `withConsoleError`, `withLeveledConsole` (each level to
  its console function), `consoleLogFmt`.
- `Logger.layer`: replacing, merging, an empty list, and an item that is an
  effect.
- Below the cut line: `formatStructured` (one message, several, a function),
  `formatJson` (Node's lines, key order, `cause` left out, empty objects),
  `consoleStructured`, `consoleJson`; and `batched`, which flushes once per
  window, skips an empty window, and flushes the rest when its scope closes.

**Cause.pretty** (§77.1)
- Each of Node's cases from `log.out` and `tag.mjs`: a string, a number, nil,
  false, a tagged table with and without a message, a plain table, a table
  with `name`, interrupts alone with and without a fiber id, a Fail with an
  Interrupt, two Fails, a Die and a Fail, a nested `cause`, and a table with
  `__tostring`. Also `0`, which gives `Error: 0` (decision 121).
- Data values keep the name `Error`: `fail(Option.some(1))` gives
  `Error: some(1)`, and `fail(Result.fail("e"))` gives `Error: failure("e")`,
  as under Node (`tag2.mjs`).
- A Die with a trace: the first line, then the trace.
- Leffect's `NoSuchElementError` prints as `NoSuchElementError: ...`.

**Console** (§77.2)
- The default console joins with spaces, prints non-strings through the
  formatter, counts nil arguments, and writes to stdout or stderr per
  function. The spec swaps `io.stdout` and `io.stderr` for capture tables
  around the call.
- The six effects call the provided console; `consoleWith` passes it.

**JSON** (§77.3, below the cut line)
- Each rule of §77.3, including NaN, a list with `n` and a nil hole, an
  empty table,
  a dropped function, a circular table, and a key that isn't a string.

**Invariants:** 40 to 42 (§11).

## 79. Implementation order for M9

1. `Cause.pretty` and its spec (§77.1).
2. `leffect/console.lua`: the Console Reference, the default console, the
   effects (§77.2).
3. `leffect/references.lua` (the four log References) and
   `leffect/loglevel.lua` (§74.2, §75.5); `fiber:getRef` (§74.4).
4. `leffect/logger.lua`: the value, `defaultLogger`, `CurrentLoggers` and
   `LogToStderr` (§76.1, §76.2).
5. The Effect functions (§75.1 to §75.4), with methods for `annotateLogs`,
   `withLogSpan` and `withLogger`, and their `@field` lines in `core.lua`.
6. `formatSimple`, `formatLogFmt`, the console loggers and `Logger.layer`
   (§76.3, §76.5).
7. `init.lua` exports `Console`, `Logger`, `LogLevel` and `References`;
   regenerate the rockspec's module list; update CLAUDE.md's Layout.
8. Below the cut line: `format.json`, `formatStructured`, `formatJson`,
   `consoleStructured`, `consoleJson`, then `Logger.batched`.

Gates as in M8: both runtimes, luacheck, stylua and LuaLS clean, mutation
checks on the format rules and on `Cause.pretty`, and the rock smoke test.

## 80. M9 decisions taken on the user's behalf (2026-12-02)

The user asked: "Design M9 (logging). Include tracing if it does not make M9
big." These choices were made here. On 2026-12-02 the user approved
them: "approved. build M9".

112. **M9 follows v4's logging.** It has these parts:
    - `LogLevel`;
    - the log functions on Effect, annotations and log spans;
    - `Logger`, with `defaultLogger`, the text, structured and JSON formats,
      the console loggers, `layer` and `batched`;
    - the References, `Cause.pretty`, and a small `Console`.

    Each piece that decision 111 named is covered: the Console service
    (§77.2), the Cause printer (§77.1), the JSON encoder (§77.3), local time
    (§76.2), and the References (§74.1). The fiber's level fields are dropped
    (decision 116).
113. **Tracing is M10, not part of M9.** Measured against the code, it
    needs no change to the run loop:
    - the parent span can be a Service in the fiber's context, which forks
      inherit;
    - the Clock has nanoseconds since M6;
    - `onExit` can end a span with the Exit.

    But it would make M9 about 60% bigger. Logging is about fifty functions.
    Tracing adds about thirty more:
    - v4's `Tracer` module: `make`, `externalSpan`, `ParentSpan`,
      `DisablePropagation`, `CurrentTraceLevel`, `MinimumTraceLevel`, the
      `Tracer` Reference, `nativeTracer` and `NativeSpan`, with span and
      trace ids;
    - seventeen Effect functions, from `withSpan`, `useSpan` and `makeSpan`
      to `linkSpans` and `withTracerTiming`;
    - four References;
    - `tracerLogger`.

    It also needs its own rules for sampling by trace level and for a span's
    lifecycle. Only `tracerLogger` touches logging. v4's stack frames
    (`CurrentStackFrame`) capture JavaScript stacks and stay out. CLAUDE.md
    gains M10.
114. **The log References live in a `References` module**, under v4's names
    and keys (§74.1). M10 adds the tracer References to it.
    `CurrentLoggers` and `LogToStderr` are in `Logger`, as in v4.
115. **Fibers gain `getRef`** (§74.4), so that loggers read References as
    v4's do.
116. **No log-level fields on the fiber.** v4 caches the two levels on the
    fiber (`fiberCached`). Leffect reads them from the context at each log
    call. It is one lookup, and it keeps the fiber unchanged.
117. **`date` is milliseconds since the epoch** (§74.3). Lua has no `Date`.
    The formats derive their local and UTC text from the number with
    `os.date`.
118. **A small Console** (§77.2): the Reference, a default on `io.stdout`
    and `io.stderr`, and six effects. Its functions are called with a dot, as
    v4's are. It is also the place where a host such as OpenResty or LÖVE
    sends log output.
119. **Annotations print in sorted key order** (§76.3), as `leffect.format`
    and `Effect.all` read records. v4 keeps insertion order, which Lua
    tables don't have. `formatJson`'s top-level keys keep v4's fixed order.
    §14 gets a row.
120. **Non-string log values print through `leffect.format`** (§76.2), as
    decision 103 planned. Node's `util.inspect` text is not reproduced.
121. **`Cause.pretty` reads Lua values the Lua way** (§77.1):
    - a tagged table is named by its `_tag`, as v4's `Data.TaggedError` is,
      unless it prints with `__tostring` and has no `message`, as Option
      and Result do;
    - only nil and false are "unknown errors";
    - a Die's traceback is printed where v4 prints the stack.
122. **A nil annotation removes the key** (§75.2). A Lua table can't hold
    nil.
123. **Left out of v4:**
    - `consolePretty` and its two forms;
    - `toFile`;
    - `tracerLogger` (M10);
    - `Effect.ignore`'s `log` option and `UnhandledLogLevel`;
    - most of Console (§77.2);
    - `LogLevel.Order` and `Equivalence`;
    - the data-last forms.

    §76.6 gives the reasons. §14 gets rows for the default loggers and
    `date`.
124. **The ground truth comes from v4 under Node** (§78), as in decisions
    97 and 109.
125. **The cut line** (§79): `format.json`, `formatStructured`,
    `formatJson`, `consoleStructured`, `consoleJson` and `Logger.batched`
    come last.
