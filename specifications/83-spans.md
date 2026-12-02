# Spans, tracerLogger, Layer and Effect.fn

Part X (M10) of the [Leffect specifications](README.md).

## 83. The Effect functions

These are the seventeen functions that decision 113 counted. Each takes its
effect first, as Leffect's functions do. v4's data-last forms are left out,
as in M9 (decision 123). The ones marked "method" are also methods on
effects, for example `eff:withSpan("name")`. Each gets a `@field` line in
`core.lua`.

### 83.1 The tracer

| Function | Result |
|---|---|
| `Effect.tracer` | an effect that succeeds with the fiber's Tracer |
| `Effect.withTracer(self, tracer)` (method) | `provideService(self, Tracer.Tracer, tracer)` |
| `Effect.withTracerEnabled(self, enabled)` (method) | `provideService(self, References.TracerEnabled, enabled)` |
| `Effect.withTracerTiming(self, enabled)` (method) | `provideService(self, References.TracerTimingEnabled, enabled)` |

`withTracer` checks that `tracer` is a table with a function `span`, and the
other two that `enabled` is a boolean. Each raises at level 2 otherwise.

### 83.2 Making spans

- **`Effect.makeSpan(name, options)`** succeeds with a new span (§82). It
  never ends the span. Under Node, the span is `Started`, and inside
  `withSpan("p")` its parent is `p`.
- **`Effect.makeSpanScoped(name, options)`** makes the span uninterruptibly
  and adds a finalizer to the current Scope that ends it with the scope's
  Exit (§82.5). Outside a scope it dies, as `addFinalizer` does (§19). Under
  Node, a span made in `scoped`, followed by `sleep(3)` and `fail("e")`,
  ends 3 ms after its start with `fail("e")`.
- **`Effect.useSpan(name, options, f)`**, or `useSpan(name, f)`, makes the
  span, arranges for it to end with the Exit of `f(span)` (§82.5), and
  runs `f(span)`. It doesn't make the span the current span. Under Node,
  `currentSpan` inside `useSpan`'s effect fails. `f` is called when the
  effect runs. A Lua error in `f` is a defect, and the span ends with it.
  The two forms differ by the type of the second argument: a function is
  `f`.
- **`Effect.withSpan(self, name, options)`** (method) is
  `useSpan(name, options, function(span) return withParentSpan(self, span)
  end)`. The span is the current span while `self` runs, and ends with
  `self`'s Exit. Under Node, `withSpan(andThen(currentSpan, sleep(5)),
  "a")` gives a span `a` with no parent, kind `"internal"`, sampled, that
  starts at `1e9` and ends at `1.005e9` with a success. A span inside it is
  its child, with the same trace id and another span id.
- **`Effect.withSpanScoped(self, name, options)`** (method) is
  `flatMap(makeSpanScoped(name, options), function(span) return
  withParentSpan(self, span) end)`. The span ends when the scope closes,
  not when `self` ends. Under Node, a span around `sleep(2)`, followed in
  the same scope by `sleep(4)`, is still `Started` after its body, and ends
  at 6 ms.
- **`Effect.withParentSpan(self, span)`** (method) runs `self` with `span`
  as the current span: `provideService(self, Tracer.ParentSpan, span)`.
  `span` can be native or external. It must be a table, or the function
  raises at level 2. v4 also pushes a stack frame for a native span.
  Leffect doesn't (§84.4).

`makeSpan`, `makeSpanScoped` and `useSpan` read the context when the effect
runs, not when it is made. `options` must be a table or nil, or the
function raises at level 2.

### 83.3 Reading spans

- **`Effect.currentSpan`** succeeds with the current span when it is a
  native span (`_tag == "Span"`), ended or not. Else it fails with
  `Cause.NoSuchElementError()`, whose message is empty. Under Node, it
  fails outside any span and under an external parent.
- **`Effect.currentParentSpan`** succeeds with the current `ParentSpan`,
  native or external. Else it fails with
  `NoSuchElementError("Effect.fromOption: Option.none")`, v4's message from
  `serviceOptional`.
- **`Effect.spanAnnotations`** succeeds with the record of
  `TracerSpanAnnotations`.
- **`Effect.spanLinks`** succeeds with the list of `TracerSpanLinks`.

### 83.4 Annotations and links

- **`Effect.annotateSpans(self, key, value)`** or
  **`annotateSpans(self, record)`** (method) runs `self` with the pairs
  added to `TracerSpanAnnotations`. Each span made in that region gets them
  as attributes (§82.2, step 5). It doesn't change a span that already
  exists. The rules are those of `annotateLogs` (§75.2): the inner value
  wins, a nil value removes the key, and a key that isn't a string raises
  at level 2.
- **`Effect.annotateCurrentSpan(key, value)`** or
  **`annotateCurrentSpan(record)`** sets attributes on the current span, now,
  and succeeds with nil. When there is no current native span, or it is
  ended, it does nothing. Under Node, `annotateCurrentSpan("x", 1)` and then
  `annotateCurrentSpan({ y = 2 })` give `{ x = 1, y = 2 }`. Outside a span,
  it succeeds.
- **`Effect.linkSpans(self, span, attributes)`** (method) runs `self` with
  links added at the end of `TracerSpanLinks`. `span` is a span, or a list
  of spans: a table with a `_tag` is one span. Anything but a table raises
  at level 2. Each span gets a link with `attributes`, or `{}`. Spans made in that region get the links (§82.2,
  step 4). Under Node, `linkSpans` with `[ext, ext]` around `linkSpans(ext,
  { a = 1 })` around a span with `links = { { span = ext, attributes = { o
  = 1 } } }` gives the links in that order: `{}`, `{}`, `{ a = 1 }`,
  `{ o = 1 }`.

## 84. tracerLogger, Layer and Effect.fn

### 84.1 `tracerLogger`

`Logger.tracerLogger` turns log calls into span events. For each log call,
it does this:
1. When the current `ParentSpan` is missing, is external, or is `Ended`, it
   does nothing.
2. It makes the attributes: each log annotation, then `"effect.fiberId"`
   (the fiber's id), `"effect.logLevel"` (the level in upper case), and
   `"effect.cause"` (`Cause.pretty` of the cause) when the cause isn't
   empty.
3. It calls `span:event(text, nanos, attributes)`, where `nanos` is the
   clock's `currentTimeNanosUnsafe()`, whatever `TracerTimingEnabled` says.

The text follows v4's `toStringUnknown` of the one message, or of the
message list when there are zero or several:
- a string is the text;
- a table is its JSON with a two-space indent, `format.json(value, 2)`
  (§84.5);
- any other value is its `leffect.format` text.

Two cases differ from v4, as decision 120 and §66.4 already make Leffect's
text differ. A table with `__tostring`, such as an Option, gives the JSON
string of its text, `"some(1)"`, where v4 gives the indented JSON of its
`toJSON`. A single nil message gives `nil`, where v4 gives `undefined`. §14
has a row.

Under Node, inside `withSpan("s")`:

| Log call | Event name | Extra attributes |
|---|---|---|
| `annotateLogs(log("hi"), { k = "v" })` | `hi` | `k = "v"`, level `INFO` |
| `logWarning("a", 1)` | `[\n  "a",\n  1\n]` | level `WARN` |
| `logError("c", Cause.fail("boom"))` | `c` | level `ERROR`, cause `Error: boom` |
| `log({ x = 1 })` | `{\n  "x": 1\n}` | level `INFO` |
| `log()` | `[]` | level `INFO` |

A message below the minimum level reaches no logger (§74.3), so it makes no
event. An unsampled span still gets events.

`Logger.CurrentLoggers` now defaults to `{ defaultLogger, tracerLogger }`,
as in v4 (decision 133). With no span, `tracerLogger` does nothing, so a
program without spans prints the same as in M9.

### 84.2 Layer (below the cut line)

- **`Layer.parentSpan(span)`** is a layer that provides `Tracer.ParentSpan`:
  `succeedContext(Context.make(Tracer.ParentSpan, span))`.
- **`Layer.span(name, options)`** is a layer that provides `ParentSpan`
  with a span made by `makeSpanScoped` in the layer's scope. The span ends
  when that scope closes. `options.onEnd`, when given, is a function
  `onEnd(span, exit)` that returns an effect. It is added as a finalizer
  after the span's, so it runs first. Under Node, the span is still
  `Started` when `onEnd` runs.
- **`Layer.withParentSpan(self, span)`** builds `self` with `span` as its
  parent: `Layer.provide(self, Layer.parentSpan(span))`.
- **`Layer.withSpan(self, name, options)`** builds `self` inside a new span:
  `Layer.unwrap` of `makeSpanScoped(name, options)` (with `onEnd` as in
  `Layer.span`) mapped to `withParentSpan(self, span)`. Under Node, a
  service built by `Layer.withSpan(svc, "LW")` sees `LW` as its current
  span, and `LW` ends when the layer's scope closes.

`Layer.withSpan` and `Layer.withParentSpan` are also methods on layers, as
Layer's other combinators are (§27). A name that isn't a string, options
that aren't a table, an `onEnd` that isn't a function, or a span that isn't
a table raises at level 2.

### 84.3 `Effect.fn` (below the cut line)

`Effect.fn` makes a function that returns an effect, from a gen body. The
named form adds a span:
- `Effect.fn(name, options)` returns `function(body, ...)`. Its result is
  a function. Each call `traced(...)` returns an effect that runs the body
  inside `useSpan(name, options, ...)`, as the current span.
- `Effect.fn(body, ...)`, with no name, makes the same function without a
  span.
- `Effect.fnUntraced(body, ...)` is the same as the unnamed form. In v4
  the two differ only in stack frames, which Leffect leaves out (§84.4).

The body is a gen body (§9) that also takes the call's arguments:
`body(run, ...)`. It is called when the effect runs, each time. The extra
functions after `body` are pipeables. Each is called as `p(effect, ...)`,
with the call's arguments, in order, when the function is called. The span
covers them too. When a pipeable returns something that isn't an effect,
the call returns it, and no span is made.

Under Node:
- `fn("myFn")(function*(a, b) { ...; return a + b })` called with `(1, 2)`
  succeeds with 3, inside a span `myFn` that ends with that success;
- `fn("myFn2", { attributes: { o: 1 } })` gives the span the attribute
  `o = 1`;
- an unnamed `fn` has no span: `currentSpan` inside it fails;
- with the pipeable `(eff, a) => map(eff, (x) => x * 10 + a)`, a body that
  returns `a`, called with 4, succeeds with 44.

In Lua:

```lua
local add = Effect.fn("add")(function(run, a, b)
  run(Effect.log("adding"))
  return a + b
end)
Effect.runSync(add(1, 2)) --> 3
```

`name` must be a string, and `body` and each pipeable functions, or `fn`
raises at level 2. v4's `fn` also takes a `{ self }` table for `this`.
Leffect leaves it out: Lua functions take `self` as an argument.

### 84.4 Left out

- **Stack frames.** v4's `captureStackTrace` option, `CurrentStackFrame`,
  and the stack frames that `withParentSpan`, `Layer.withParentSpan` and
  `fn` push all capture JavaScript stacks. Causes keep Lua tracebacks for
  defects (§2). This closes §15's "Fiber-aware tracebacks".
- **`Tracer.context`.** v4 lets a tracer wrap each primitive the run loop
  evaluates, for context propagation in JavaScript. It needs a change to
  the run loop, and Lua has no async context to propagate.
- **The data-last forms** and `withSpan`'s options function, which exist
  for `pipe` (decision 123).
- **`Tracer.SpanStatus`, `SpanKind` and the other types.** They exist for
  TypeScript. The LuaLS annotations describe the same shapes.

### 84.5 JSON with an indent

`format.json(value, space)` gains an optional `space`, a whole number. When
it is given and above 0, the text is laid out as `JSON.stringify(value,
null, space)` lays it out:
- each item of a non-empty list, and each pair of a non-empty object, is
  on its own line, indented `space` more spaces than its container;
- a pair is `"key": value`, with a space after the colon;
- the closing bracket is on its own line, at the container's indent;
- an empty list is `[]`, and an empty object is `{}`.

Every other rule of §77.3 is unchanged. Without `space`, the text is as in
M9.
