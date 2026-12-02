# Tracing: the model

Part X (M10) of the [Leffect specifications](README.md).

## 81. Tracing: the model

M10 follows 4.1.5's `Tracer.ts`, the tracer References in `References.ts`,
the tracing part of `internal/effect.ts` (from `tracer` to
`currentParentSpan`, and `tracerLogger`), the span functions of `Layer.ts`,
and the span part of `Effect.fn`. The ground truth is v4 under Node
(`%TEMP%/v4scripts/trace.mjs`, output in `trace.out`).

A span is a named, timed piece of work. It has a parent, a trace id that it
shares with its parent, attributes, links, events, and an Exit when it ends.
A tracer makes spans. Leffect's native tracer keeps them in memory. A host
that exports traces, for example to OpenTelemetry, provides its own tracer.

### 81.1 Where the state lives

All tracing state is in the fiber's context (§26.3), as logging state is
(§74.1). M10 adds nothing to the fiber's fields or to the run loop.

| Key | Kind | Key string | Default |
|---|---|---|---|
| `Tracer.ParentSpan` | Service | `"effect/Tracer/ParentSpan"` | none |
| `Tracer.Tracer` | Reference | `"effect/Tracer"` | `Tracer.nativeTracer` |
| `Tracer.DisablePropagation` | Reference | `"effect/Tracer/DisablePropagation"` | `false` |
| `Tracer.CurrentTraceLevel` | Reference | `"effect/Tracer/CurrentTraceLevel"` | `"Info"` |
| `Tracer.MinimumTraceLevel` | Reference | `"effect/Tracer/MinimumTraceLevel"` | `"All"` |
| `References.TracerEnabled` | Reference | `"effect/References/TracerEnabled"` | `true` |
| `References.TracerTimingEnabled` | Reference | `"effect/References/TracerTimingEnabled"` | `true` |
| `References.TracerSpanAnnotations` | Reference | `"effect/References/TracerSpanAnnotations"` | `{}` |
| `References.TracerSpanLinks` | Reference | `"effect/References/TracerSpanLinks"` | `{}` |

This has the following results:
- The current span is the `ParentSpan` service. `withParentSpan` and
  `withSpan` are `provideService` calls, so the span ends its region with
  the region.
- A forked child starts with its parent's context (§18), so its spans are
  children of the parent's current span. Under Node, `currentSpan` in a
  child forked inside `withSpan("p")` gives `p`.
- v4 caches the tracer, `TracerEnabled` and the parent span on the fiber
  (`fiberCached`). Leffect reads them from the context at each call, as it
  reads the log levels (decision 116).
- `References` also holds `CurrentTraceLevel`, `MinimumTraceLevel` and
  `Tracer` (the Reference), the same keys as in `Tracer`, as v4's
  `References` does.
- `TracerSpanAnnotations` is a record from string keys to values.
  `TracerSpanLinks` is a list of links. No value is changed in place: each
  update makes a new table.

### 81.2 The Tracer module

`leffect.tracer` requires only Context and Option when it loads. It takes
the ISAAC generator from `leffect.random` on first use, because that module
requires `leffect.effect`, which requires `leffect.tracer`. It has these
values:
- `Tracer.make(tracer)` returns `tracer`, as v4's does. `tracer` must be a
  table whose field `span` is a function, or `make` raises at level 2.
- `Tracer.externalSpan(options)` returns
  `{ _tag = "ExternalSpan", spanId, traceId, sampled, annotations }`. A
  missing `sampled` is `true`, and missing `annotations` is
  `Context.empty()`. `spanId` and `traceId` must be strings, or it raises at
  level 2. An external span is a span that another process or library
  started. It can only be a parent.
- `Tracer.nativeTracer`, whose `span` is `Tracer.NativeSpan`.
- `Tracer.NativeSpan(options)`, the native span (§81.3).
- The keys of §81.1: `ParentSpan`, `Tracer`, `DisablePropagation`,
  `CurrentTraceLevel` and `MinimumTraceLevel`.

A tracer's `span` is called with a dot, `tracer.span(options)`, as the
Console's functions are (decision 118). `options` has these fields:

| Field | Value |
|---|---|
| `name` | the span's name, a string |
| `parent` | an Option of the parent span, native or external |
| `annotations` | a Context |
| `links` | a list of links, a new table that the tracer can keep |
| `startTime` | nanoseconds, a number (§81.5) |
| `kind` | `"internal"`, `"server"`, `"client"`, `"producer"` or `"consumer"` |
| `root` | a boolean |
| `sampled` | a boolean |

A link is a table `{ span = s, attributes = record }`. A span is any span,
native or external.

### 81.3 Spans

A span made by a tracer is a table with these fields and methods:

| Member | Value |
|---|---|
| `_tag` | `"Span"` |
| `name`, `spanId`, `traceId` | strings |
| `parent` | an Option of a span |
| `annotations` | a Context |
| `status` | `{ _tag = "Started", startTime }`, or `{ _tag = "Ended", startTime, endTime, exit }` |
| `attributes` | a record from keys to values |
| `links` | a list of links |
| `sampled` | a boolean |
| `kind` | the kind from `options` |
| `span:end_(endTime, exit)` | ends the span |
| `span:attribute(key, value)` | sets an attribute |
| `span:event(name, startTime, attributes)` | records an event |
| `span:addLinks(links)` | appends links |

The methods are called with a colon. `end` is a Lua keyword, so the method
is `end_`, as `repeat` is `repeat_` (decision 94). A custom tracer's spans
must have `end_` (decision 128).

`Tracer.NativeSpan(options)` makes a native span:
- It keeps `name`, `parent`, `annotations`, `links`, `kind` and `sampled`
  from `options`, and its status is `Started` at `options.startTime`.
- Its `traceId` is its parent's `traceId`, or else 32 random hex digits.
  Its `spanId` is 16 random hex digits (§81.4). Under Node, a child of
  `externalSpan({ spanId = "s1", traceId = "t1" })` has the trace id
  `"t1"`.
- `attributes` starts empty. `events` is a list of triples
  `{ name, startTime, attributes }`, and starts empty.
- `end_` sets the status to `Ended` with the end time and the exit. It
  replaces the status table, and doesn't change the old one.
- `attribute` sets the key. A nil value removes it, because a Lua table
  can't hold nil (as decision 122).
- `event` appends a triple. A missing `attributes` is `{}`.
- `addLinks` appends each link to `links`.
- When the status is `Ended`, the four methods do nothing. Under Node, an
  ended span keeps its attributes, events, links and end time.

### 81.4 Span and trace ids

The ids are lowercase hex: 16 digits for a span and 32 for a trace, as v4's
`Hex.random(16)` and `Hex.random(32)`. Leffect makes them when the span is
made. v4 makes them when they are first read. No program can see the
difference.

The digits come from a private ISAAC generator, `Random._isaac` (§54),
made on first use. It doesn't use the fiber's Random service, so a span
doesn't move the numbers of `Random.withSeed`. It doesn't use
`math.random`, because LuaJIT doesn't seed it, so two LuaJIT processes would
make the same ids. The seed is 16 bytes from `/dev/urandom` when that file
can be read. Else it is the text of `os.time()`, `os.clock()` and the
address of a new table (decision 127).

Each draw gives four hex digits, `string.format("%04x", floor(d * 65536))`,
so each value fits the integer range of both runtimes.

### 81.5 Time

Span times are nanoseconds from the fiber's Clock,
`clock:currentTimeNanosUnsafe()` (§51). They are floats, as all of
Leffect's nanoseconds are. Wall-clock nanoseconds hold to about 256 ns
(§14). On the test scheduler, a span started at 1000 ms has the start time
`1e9`.

When `TracerTimingEnabled` is false, the start and end times are 0 and the
clock is not read. `tracerLogger` reads the clock for its events in either
case, as v4's does (§84.1).

## 82. Making a span

v4 makes every span in one function, `makeSpanUnsafe(fiber, name,
options)`. Leffect has the same function, internal to `leffect.effect`.
Each Effect function of §83 calls it.

### 82.1 Options

A span's options are a table, or nil. Every field is optional:

| Field | Value |
|---|---|
| `attributes` | a record, set on the span after the annotations |
| `links` | a list of links, added after the links of the context |
| `parent` | a span. It is the parent, whatever the context holds |
| `root` | `true`: no parent, unless `parent` is given |
| `annotations` | a Context, given to the tracer |
| `kind` | the span kind. The default is `"internal"` |
| `sampled` | a boolean. It wins over the rules of §82.3 |
| `level` | a severity for sampling. The default is `CurrentTraceLevel` |

v4's `captureStackTrace` option is left out (§84.4). `name` must be a
string, or the Effect function raises at level 2 (decision 130). v4 doesn't
check it.

### 82.2 Steps

1. **Disabled?** Propagation is disabled when `TracerEnabled` is false, or
   when `options.annotations` holds `DisablePropagation` as true.
2. **The parent** is `options.parent` when it is given. Else it is none
   when `options.root` is true. Else it is the current `ParentSpan`,
   filtered: a span whose annotations hold `DisablePropagation` as true is
   skipped, and its own parent is tried. An external span with that
   annotation gives none.
3. **When disabled,** the result is a noop span (§82.4) with that parent.
   Its annotations are `options.annotations`, or an empty Context, with
   `DisablePropagation` set to true. No tracer is called and no clock is
   read.
4. **Else** the tracer is called with:
   - `startTime`: the clock's nanoseconds, or 0 when timing is off;
   - `links`: the links of `TracerSpanLinks`, then `options.links`, in a
     new list;
   - `kind`, `root` (false by default) and `annotations` (an empty Context
     by default) from `options`;
   - `sampled` from §82.3.
5. Then each pair of `TracerSpanAnnotations` is set with `span:attribute`,
   and then each pair of `options.attributes`. Under Node,
   `annotateSpans({ a = 1, c = 3 })` around
   `withSpan("s", { attributes = { b = 2, a = 9 } })` gives the attributes
   `{ a = 9, b = 2, c = 3 }`.

Steps 2 and 3 have these results. Under Node:
- With `withTracerEnabled(false)`, `withSpan("s")` gives a span whose ids
  are `"noop"`, whose status is `Ended` at time 0, and which isn't sampled.
- A grandchild inside a child whose annotations disable propagation has
  the grandparent as its parent. So does a grandchild made with tracing
  enabled again inside a child made with tracing disabled.

### 82.3 Sampling

`sampled` is decided in this order:
1. `options.sampled`, when it is given;
2. else false, when the parent is an unsampled span, native or external;
3. else true, unless `MinimumTraceLevel` is greater than the level
   (§74.2's ordinals). The level is `options.level`, or else
   `CurrentTraceLevel`.

Under Node:
- By default (minimum `"All"`, level `"Info"`), spans are sampled.
- A minimum of `"Warn"` makes a span unsampled. With the level `"Warn"` or
  `"Error"`, it is sampled. With `CurrentTraceLevel` `"Error"`, it is
  sampled.
- A child of an unsampled parent is unsampled, even at the level
  `"Fatal"`. `sampled = true` overrides that.

An unsampled span is still made, ended and given its events. The tracer
decides what to export.

Levels follow §74.2. An unknown `options.level` raises at level 2 when the
function is called, with `"LogLevel: unknown level "` and the value. An
unknown level that reaches a span through `CurrentTraceLevel` or
`MinimumTraceLevel` is checked when the span is made, and the effect dies,
as a log call does.

### 82.4 The noop span

A noop span has `_tag = "Span"`, `spanId` and `traceId` `"noop"`,
`sampled = false`, `kind = "internal"`, empty `attributes` and `links`, and
the status `{ _tag = "Ended", startTime = 0, endTime = 0, exit =
Exit.void }`. Its four methods do nothing. It has no `events`. Its `name`,
`parent` and `annotations` come from step 3.

Because it is `Ended`, `currentSpan` still gives it, but
`annotateCurrentSpan` and `tracerLogger` skip it.

### 82.5 Ending a span

`endSpan(span, exit, clock, timingEnabled)` is an effect. When the span's
status is `Ended`, it does nothing. Else it calls `span:end_(time, exit)`,
where the time is the clock's nanoseconds, or 0 when timing is off. The
clock and the timing flag are read when the span is made, as in v4.

A span made by `useSpan` and `withSpan` ends when its effect ends, with that
effect's Exit, through `runtime.onExitUnsafe` (§33.2). So it ends on
success, on failure, on a defect and on interruption, and the end runs
uninterruptibly. Under Node, `withSpan(fail("boom"), "f")` ends `f` with
that failure, and `withSpan(interrupt, "i")` ends `i` with an interrupt.
