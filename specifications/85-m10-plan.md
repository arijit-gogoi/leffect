# M10 specs, implementation order and decisions

Part X (M10) of the [Leffect specifications](README.md).

## 85. Specs for M10

Write these before the code. They go in new files `spec/tracer_spec.lua`
(§81), `spec/span_spec.lua` (§82, §83), `spec/tracer_logger_spec.lua`
(§84.1) and `spec/fn_spec.lua` (§84.3), in `spec/layer_spec.lua` (§84.2),
and in `spec/format_spec.lua` (§84.5). Every existing spec stays unchanged.
No existing spec reads the default list of `CurrentLoggers`.

**Ground truth.** As in M7 to M9 (decisions 97, 109 and 124): run each case
under Node against `effect@4.1.5`, and write v4's results into the spec.
The draft's results come from `%TEMP%/v4scripts/trace.mjs` (output in
`trace.out`). Where v4 and this design disagree, v4 wins, and the design is
corrected first.

**Stable values.** Ids are random, so specs check their form: 16 or 32
characters from `0-9a-f`, on both runtimes. Specs run on the test
scheduler, whose clock starts at 0, and advance it to 1000 ms first, so a
start time is `1e9` as in `trace.out`. Fiber ids come from the fiber.

**Tracer and spans** (§81)
- `make` returns its argument and raises without a function `span`.
- `externalSpan`: the defaults (`sampled` true, an empty Context), and the
  checks on the ids.
- `NativeSpan`: the fields from `options`, the `Started` status, the trace
  id from a parent (native and external) or new, and the id forms.
- `end_`, `attribute` (a nil value removes the key), `event` (default
  attributes `{}`), `addLinks`. After `end_`, each of the four does
  nothing, and a second `end_` keeps the first end time and exit.
- Ids differ between two spans. Making spans doesn't move the numbers of
  `Random.withSeed`.
- The defaults of the References of §81.1 (`"Info"`, `"All"`, `true`,
  `true`), and `References`' copies are the same keys as `Tracer`'s.

**Making spans** (§82)
- The parent rules: the current span, `parent`, `root`, and `root` with
  `parent`.
- Disabled propagation: `withTracerEnabled(false)` gives the noop span of
  §82.4. The grandchild cases of §82.2 have `p` as their parent. A
  `DisablePropagation` annotation on the span itself gives a noop span.
- A noop span reads no clock: a Clock that counts its calls sees none. The
  same holds when timing is off, which gives the times 0.
- Sampling: each case of §82.3, in the order of its rules. Mutation
  target: each of the three rules.
- An unknown `options.level` raises at level 2. An unknown level provided
  through `CurrentTraceLevel` or `MinimumTraceLevel` makes the effect die.
- Attributes: the `a = 9` case. Specs compare attributes as records.
- Links: the order case of §83.4. Mutation target: the order.
- A custom tracer through `withTracer` gets the fields of §81.2. Under Node,
  `withSpan("p", { root = true })` around `withSpan("c")` calls it with
  `("p", root true, sampled true, start 1e9, 0 links, "internal")`, then
  `("c", root false, ...)`.
- A name that isn't a string, and options that aren't a table, raise.

**The Effect functions** (§83)
- `withSpan`: the `basic` case (times, kind, sampled, exit); the nested
  case (parent, the same trace id, another span id); a failure, a defect,
  an interrupt, each as the span's exit. As a method too.
- A forked child sees the parent's span.
- `useSpan` in both forms: the span ends with `f`'s exit, 1 ms later after
  `sleep(1)`. `currentSpan` inside it fails. A Lua error in `f` ends the
  span with that defect. Mutation target: that `useSpan` doesn't set the
  parent.
- `makeSpan`: `Started`, never ended; its parent inside `withSpan`.
- `makeSpanScoped`: ends with the scope's exit, at the scope's close time;
  dies outside a scope.
- `withSpanScoped`: `Started` after its body, ended at the scope's close.
- `withParentSpan` with a native span and with an external one.
- `currentSpan`: a span; failure outside a span and under an external
  span, with an empty message. `currentParentSpan`: a native span, an
  external span, and v4's message outside.
- `annotateSpans` in both forms, as a method too: a later span gets them,
  an existing one doesn't, the inner value wins, a nil value removes the
  key, a key that isn't a string raises.
- `annotateCurrentSpan` in both forms; nothing outside a span; nothing on
  an ended span.
- `spanAnnotations` and `spanLinks`.
- `tracer` gives `nativeTracer` by default, and the provided one under
  `withTracer`.

**tracerLogger** (§84.1)
- Each row of §84.1's table, with the fiber id read from the fiber.
- No event outside a span, under an external span, or on an ended span.
- An event on an unsampled span. No event for a message below the minimum.
- The event time is the clock's, also when timing is off.
- The default `CurrentLoggers` is `{ defaultLogger, tracerLogger }`, and
  `defaultLogger` still prints one line inside a span.

**Layer** (§84.2, below the cut line)
- `Layer.parentSpan` provides the span. `Layer.span` provides a `Started`
  span that ends when the scope closes; `onEnd` runs first, while the span
  is `Started`. `Layer.withSpan`: the service sees the span as current.
  `Layer.withParentSpan`: the service sees the given span as its parent.

**Effect.fn** (§84.3, below the cut line)
- Each case of §84.3: the named span and its exit, options, no span for
  the unnamed form and `fnUntraced`, pipeables with the call's arguments,
  a pipeable that returns a non-effect, and the body called again on each
  run. The argument checks.

**JSON with an indent** (§84.5)
- Node's texts for a list, an object, nested containers, an empty list and
  an empty object, with `space` 2. Without `space`, M9's text.

**Invariants:** 43 to 45 (§11).

## 86. Implementation order for M10

1. `format.json`'s `space` (§84.5) and its spec.
2. `leffect/tracer.lua`: the keys, `make`, `externalSpan`, `NativeSpan`,
   the ids, `nativeTracer` (§81).
3. `references.lua`: the four tracer References, and the three copies
   from `Tracer` (§81.1).
4. In `effect.lua`: `makeSpanUnsafe`, the noop span and `endSpan` (§82).
5. The seventeen Effect functions (§83), with methods for `withTracer`,
   `withTracerEnabled`, `withTracerTiming`, `withSpan`, `withSpanScoped`,
   `withParentSpan`, `annotateSpans` and `linkSpans`, and their `@field`
   lines in `core.lua`.
6. `Logger.tracerLogger`, and the new default of `CurrentLoggers` (§84.1).
   Update M9's text to match: the table in §74.1, the bullet in §76.6,
   and §14's "Default loggers (M9)" row, which goes.
7. `init.lua` exports `Tracer`; regenerate the rockspec's module list;
   update CLAUDE.md's Layout.
8. Below the cut line: the four `Layer` functions (§84.2), then
   `Effect.fn` and `fnUntraced` (§84.3).

Gates as in M9: both runtimes, luacheck, stylua and LuaLS clean, mutation
checks on the targets of §85, and the rock smoke test.

## 87. M10 decisions taken on the user's behalf (2026-12-02)

The user asked: "Design M10". These choices were made here. On 2026-12-02
the user approved them, keeping the six additions of decision 136: "1. keep
them 2. approve 3. approve build M10". Item 2 is decision 133, and item 3
is decision 132.

126. **M10 follows v4's tracing.** It has these parts:
    - the `Tracer` module: `make`, `externalSpan`, `nativeTracer`,
      `NativeSpan`, and the keys `ParentSpan`, `Tracer`,
      `DisablePropagation`, `CurrentTraceLevel` and `MinimumTraceLevel`;
    - four References: `TracerEnabled`, `TracerTimingEnabled`,
      `TracerSpanAnnotations` and `TracerSpanLinks`;
    - the seventeen Effect functions of §83;
    - `Logger.tracerLogger`.

    That is the thirty-one items that decision 113 counted as "about
    thirty". Like logging, all of it is state in the context. It needs no
    change to the run loop.
127. **Span ids come from a private ISAAC generator** (§81.4), seeded from
    `/dev/urandom`, or else from the time and a table address. It is not
    the Random service, so spans don't move a seeded program's numbers. It
    is not `math.random`, which LuaJIT doesn't seed. The ids are made with
    the span, not when first read.
128. **The span method `end` is `end_`** (§81.3), as `repeat_` (decision
    94). A custom tracer's spans must have `end_`. A tracer's `span` is
    called with a dot, as the Console's functions are. §14 gets a row.
129. **No tracer state on the fiber.** v4 caches the tracer,
    `TracerEnabled` and the parent span on the fiber. Leffect reads them
    from the context at each call, as decision 116 does for log levels.
130. **A span name must be a string** (§82.1), or the function raises at
    level 2, as `annotateLogs` checks its keys. v4 doesn't check.
131. **Times are float nanoseconds** (§81.5), as all of Leffect's
    nanoseconds are (§14). `0` stands for v4's `0n`.
132. **tracerLogger's text matches v4's** (§84.1): a table is JSON with a
    two-space indent, as `toStringUnknown` gives it. For that,
    `format.json` gains an indent (§84.5). Tables keep §77.3's key order.
    Two cases differ: a table with `__tostring` gives the JSON string of its
    text, and a single nil gives `nil` (§84.1).
133. **`CurrentLoggers` defaults to `{ defaultLogger, tracerLogger }`**, as
    in v4. This changes M9: the default in `logger.lua`, the table in
    §74.1, the bullet in §76.6, and §14's "Default loggers (M9)" row, which
    is removed. Output without spans is unchanged.
134. **Left out of v4** (§84.4): stack frames and `captureStackTrace`;
    `Tracer.context`; the data-last forms and `withSpan`'s options
    function; `fn`'s `{ self }` form; the TypeScript types. §15's
    "Fiber-aware tracebacks" is closed: causes keep Lua tracebacks for
    defects, and nothing more is planned.
135. **`Effect.fn`'s body is a gen body** `body(run, ...)` (§84.3). A Lua
    function can't show whether it is a generator, so `fn` treats every
    body as one. Without stack frames, the unnamed `fn` and `fnUntraced`
    are the same function.
136. **Six additions past decision 113:** `Effect.fn`, `Effect.fnUntraced`,
    `Layer.span`, `Layer.parentSpan`, `Layer.withSpan` and
    `Layer.withParentSpan`. Decision 113 didn't count them. The named
    `fn` is v4's usual way to make spans, and the four Layer functions
    are how a layer gets one. They are below the cut line. The user kept
    them. With them, M10 has thirty-seven items, against about fifty for
    M9.
137. **The ground truth comes from v4 under Node** (§85), as in decisions
    97, 109 and 124.
138. **The cut line** (§86): the four `Layer` functions, then `Effect.fn`
    and `fnUntraced`, come last.
