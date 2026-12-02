# Loggers, Cause.pretty and Console

Part IX (M9) of the [Leffect specifications](README.md).

## 76. Logger

### 76.1 The value

- `Logger.make(log)` returns a logger: a table `{ log = log }` with the
  module's metatable. A logger is called as `logger.log(options)`, with a
  dot, as in v4. `log` must be a function, or `make` raises at level 2.
- `Logger.isLogger(v)` checks the metatable. Under Node, `{ log() {} }` is
  not a logger, and in Leffect `{ log = f }` is not one either.
- `Logger.map(self, f)` is `make(function(o) return f(self.log(o)) end)`.

Loggers have no methods besides `log`.

### 76.2 `defaultLogger`

v4's default logger writes one line with `console.log`, or with
`console.error` when `LogToStderr` is true. The Console is
`fiber:getRef(Console.Console)`. It passes these arguments, in order:
1. the header: `[<time>] <LEVEL> (#<fiber id>)<spans>:`. `<time>` is
   `date` in local time as `HH:MM:SS.mmm`, from `os.date("%H:%M:%S", s)`
   with `s = floor(date / 1000)`, plus `date % 1000` in three digits. On Lua
   5.4, `os.date` raises on a number with a fraction, so `s` must be whole.
   `<spans>` is ` <label>=<N>ms` for each span (§75.3), with the label
   cleaned as §76.3 says;
2. each message, unchanged;
3. `Cause.pretty(cause)` when the cause has a reason (§77.1);
4. the annotations table when it has a key.

The default console prints strings as they are, and other values through
`leffect.format`, with one space between them (§77.2). So under the test
clock at 0, `log("a", 1, { b = 2 })` inside `annotateLogs("k", "v")` prints
`[<time>] INFO (#<id>): a 1 {"b":2} {"k":"v"}`. Node prints non-strings with
`util.inspect` (`{ b: 2 }`). Leffect prints them with its formatter
(decision 120). `log()` prints the header alone, as under Node.

### 76.3 The text formats

`Logger.formatSimple` and `Logger.formatLogFmt` give a string. Both are
v4's `format`, with two rules for quoting. The fields are separated by one
space, in this order:
1. `timestamp=<ISO>`: `date` in UTC as `YYYY-MM-DDTHH:MM:SS.mmmZ`, from
   `os.date("!%Y-%m-%dT%H:%M:%S", s)`, as JavaScript's `toISOString`.
2. `level=<LEVEL>`.
3. `fiber=#<id>`.
4. `message=<value>` for each message.
5. `cause=<value>`, the text of `Cause.pretty`, when the cause has a reason.
6. `<label>=<N>ms` for each span, the newest first. This field bypasses the
   value rules below.
7. `<label>=<value>` for each annotation, in sorted key order. v4 prints them
   in the order they were added; a Lua table has no such order
   (decision 119).

**Labels.** Each whitespace character, `=` and `"` becomes `_`, as v4's
`formatLabel` does: `user id` gives `user_id`.

**Values.** A string is its own text. Any other value goes through
`leffect.format`: `1`, `nil`, `{"a":"b c"}`. A text with no whitespace, no
`"` and no `=` prints bare, the empty text included (`message=`). Any other
text is quoted:
- **`formatSimple`** wraps it in `"`. Each `"` becomes `\"`. A backslash and
  the character after it are kept as they are, so `\"` in the text stays
  `\"`, and a final lone backslash stays.
- **`formatLogFmt`** uses the JSON string of the text, from
  `leffect.format`'s string rule, as v4 uses `JSON.stringify`. A backslash
  becomes `\\`, and a tab becomes `\t`.

Under Node, with `withLogSpan("my span")` and the annotations
`{ ["user id"] = 7, s = "two words", t = "plain", obj = { x = { 1, "y" } } }`,
`log("hello world", 1, { a = "b c" }, 'q"x', "ok")` gives this line from
`formatSimple`. The annotations are in Node's order here:

```
timestamp=2023-11-14T22:13:20.123Z level=INFO fiber=#20 message="hello world" message=1 message="{\"a\":\"b c\"}" message="q\"x" message=ok my_span=0ms user_id=7 s="two words" t=plain obj="{\"x\":[1,\"y\"]}"
```

Leffect prints the same, with the annotations sorted: `obj`, `s`, `t`,
`user_id`. For the text `a\b "c" d=e`, `formatSimple` prints
`"a\b \"c\" d=e"` and `formatLogFmt` prints `"a\\b \"c\" d=e"`.

### 76.4 Structured and JSON (below the cut line)

`Logger.formatStructured` gives a table:
- `message`: the one message, made structured; or a list with `n` of them
  when there are several or none;
- `level`: the level in capitals;
- `timestamp`: the ISO text of §76.3;
- `cause`: the text of `Cause.pretty`, or nil when the cause has no reason;
- `annotations`: a copy of the annotations, each value made structured;
- `spans`: a record from each label to its elapsed milliseconds;
- `fiberId`: `"#"` and the fiber's id.

Making a value structured changes a function, thread or userdata into its
`leffect.format` text (`[function]`), and leaves any other value unchanged.
v4 gives a function's source text instead.

`Logger.formatJson` is `formatStructured` encoded as JSON (§77.3). Its
top-level keys are in v4's order: `message`, `level`, `timestamp`, `cause`
(left out when nil), `annotations`, `spans`, `fiberId`. `annotations` and
`spans` are always objects, `{}` when empty. Under Node:

```
{"message":"m","level":"INFO","timestamp":"2023-11-14T22:13:20.123Z","cause":"Error: bad","annotations":{},"spans":{},"fiberId":"#27"}
```

### 76.5 Console loggers and layers

- `Logger.withConsoleLog(self)` and `withConsoleError(self)` return loggers
  that call the Console's `log` or `error` with `self`'s output.
- `Logger.withLeveledConsole(self)` calls `debug` for `"Debug"`, `info` for
  `"Info"`, `trace` for `"Trace"`, `warn` for `"Warn"`, and `error` for
  `"Error"` and `"Fatal"`, as under Node.
- `Logger.consoleLogFmt` is `withConsoleLog(formatLogFmt)`. Below the cut
  line, `consoleStructured` and `consoleJson` are the same for
  `formatStructured` and `formatJson`.
- `Logger.layer(loggers, options)` is a Layer that sets `CurrentLoggers`.
  `loggers` is a list. Each item is a logger, or an effect that gives one;
  the effects run in order while the layer is built. With
  `options.mergeWithExisting` true, the loggers go after the current ones.
  Otherwise they replace them, so `Logger.layer({})` silences every log, as
  under Node. It is `Layer.effect(Logger.CurrentLoggers, ...)`.

**`Logger.batched(self, options)`** (below the cut line) is an effect that
needs a Scope. It gives a logger that appends `self`'s output to a buffer.
`options.window` is a duration input, and `options.flush` a function from a
list of outputs, with `n`, to an effect. These steps follow v4:
1. A daemon fiber sleeps for `window`, then flushes, and repeats until it is
   interrupted. It runs with the region's interruptibility restored.
2. A flush is uninterruptible. With an empty buffer it does nothing.
   Otherwise it swaps in a new buffer and runs `flush` on the old one.
3. When the scope closes, a finalizer interrupts the fiber, which waits for
   a flush in progress, then flushes what is left.

### 76.6 Left out

- **`consolePretty`, `consolePrettyTty` and `consolePrettyBrowser`.** They
  need `console.group`, a TTY check and ANSI colors, which depend on the
  host. They belong with the platform modules (Later).
- **`toFile`.** It needs FileSystem (Later).
- **`tracerLogger`.** It comes with tracing in M10. In v4, `CurrentLoggers`
  defaults to `defaultLogger` and `tracerLogger`. In Leffect it is
  `defaultLogger` alone until M10. With no span, v4's `tracerLogger` does
  nothing, so output is the same. §14 gets a row.
- **`Effect.ignore`'s `log` option and `References.UnhandledLogLevel`.**
  Leffect has no `Effect.ignore` yet.
- **Logging unhandled failures.** v4 doesn't log them: under Node,
  `runFork(fail("x"))` and a detached fiber that dies print nothing.
  Leffect doesn't log them either. That answers §15's question.

## 77. Cause.pretty, Console and JSON

### 77.1 `Cause.pretty`

`Cause.pretty(cause)` gives v4's text for a cause:
- The empty cause gives `""`.
- Each Fail and Die reason, in order, gives one block. The blocks are joined
  with `"\n"`. Interrupts are skipped when a Fail or Die is present: under
  Node, a Fail with an Interrupt gives `Error: x`.
- A cause of interrupts alone gives v4's block, with one `at fiber` line per
  interrupt, and `unknown` for an interrupt with no fiber id:

  ```
  InterruptError: All fibers interrupted without error {
    [cause]: InterruptCause: The fiber was interrupted by:
        at fiber (#1)
        at fiber (unknown)
  }
  ```

A block starts with `<name>: <message>`:
- nil gives `Error: Unknown error: nil`, and false gives
  `Error: Unknown error: false`. v4 does this for every falsy value, 0 and
  `""` included. In Lua only nil and false are falsy, so `0` gives
  `Error: 0` (decision 121).
- A string gives `Error: <string>`. A number or true gives `Error:` and its
  `leffect.format` text.
- A table's name is its `name` field if that is a string. Else it is its
  `_tag` field, when that is a string and the table has a string `message`
  or no `__tostring`. Else it is `Error`. Its message is its `message`
  field if that is a string. Else, if its metatable has `__tostring`, the
  message is `tostring(v)`; if that raises, the next rule applies. Else it is
  the table's `leffect.format` text. So `{ _tag = "NotFound", message = "no
  user" }` gives `NotFound: no user`, and `{ _tag = "NotFound" }` gives
  `NotFound: {"_tag":"NotFound"}`. `{ a = 1 }` gives `Error: {"a":1}`, and
  `{ name = "MyErr", message = "m" }` gives `MyErr: m`, as under Node.
- So Leffect's data values keep the name `Error`. They have a `_tag` but no
  `message`, and they print with `__tostring`: under Node,
  `fail(Option.some(1))` gives `Error: some(1)`, and `fail(Result.fail("e"))`
  gives `Error: failure("e")`.
- A function, thread or userdata gives `Error:` and its format text.

v4 names a block by `_tag` only for its `Data.TaggedError` class (Node:
`NotFound: gone`). A plain object prints `Error: {"_tag":"NotFound"}`.
Leffect's tagged tables play the role of tagged errors, so they take the
tag as name (decision 121).

After the first line:
- A Die whose reason has a `trace` adds `"\n"` and the trace, as v4 adds the
  stack.
- A table with a `cause` field that isn't nil, and isn't a table already
  printed in this block, adds ` {`, then the nested block, then `\n}`. The
  nested block's first line starts with `  [cause]: `, and its other lines
  with two spaces. Each further level adds two more spaces, as v4's
  `renderErrorCause`. Under Node, `fail({ message = "outer", cause = {
  message = "inner" } })` gives `Error: outer {\n  [cause]: Error: inner\n}`.

Leffect's own errors are tagged tables with a message, so they print as
v4's do: `NoSuchElementError: ...`, `TimeoutError: ...`.

### 77.2 Console

`Console.Console` is a Reference with the key `"effect/Console"`. Its value
is a table of six functions, called with a dot and no self: `log`, `error`,
`warn`, `info`, `debug` and `trace`. Each takes any arguments. A provided
console needs only the functions that its loggers call.

**The default console** writes one line per call. It joins the arguments
with one space. Strings print as they are, and other values through
`leffect.format`. Nil arguments count, through `select("#", ...)`. It writes
the line and `"\n"` to `io.stdout` for `log`, `info` and `debug`, and to
`io.stderr` for `error`, `warn` and `trace`, as Node does. It reads
`io.stdout` and `io.stderr` at each call, not once when the module loads,
so a program or a spec that replaces them is followed.

A host without useful standard streams provides its own console:
`Effect.provideService(eff, Console.Console, myConsole)`, or
`Layer.succeed(Console.Console, myConsole)`. Specs capture output this way.

**Effects:**
- `Console.consoleWith(f)` runs `f(console)`, which returns an effect.
- `Console.log(...)`, `error`, `warn`, `info`, `debug` and `trace` call the
  current console's function and succeed with nil.

The rest of v4's Console is left out: `assert`, `clear`, `count`,
`countReset`, `dir`, `dirxml`, `group`, `groupEnd`, `table`, `time`,
`timeLog`, `withGroup` and `withTime`. They exist for Node's console, and no
M9 logger calls them.

### 77.3 JSON (below the cut line)

`leffect.format` gains `json(value)`, an internal function that
`formatJson` uses. It follows `JSON.stringify`:
- nil gives `null`; booleans give `true` and `false`;
- a finite number gives `leffect.format`'s number text; NaN and the two
  infinities give `null`;
- a string gives its JSON string;
- a table whose metatable has `__tostring` gives the JSON string of its
  text;
- a list gives `[...]`. A list is a table with a field `n` whose other
  keys are whole numbers from 1 to `n`, holes allowed, as log messages are;
  or else a table that `leffect.format`'s list rule reads as one. An item
  that is nil, a function, a thread, a userdata or a table already being
  printed gives `null`. An empty table gives `[]`;
- any other table gives `{"k":v}`, in `leffect.format`'s key order. A key
  that isn't a string is printed as the string of its format text. A pair
  whose value is a function, thread or userdata, or a table already being
  printed, is left out.

`formatJson` writes its top level itself (§76.4), so `annotations` and
`spans` are objects even when empty.
