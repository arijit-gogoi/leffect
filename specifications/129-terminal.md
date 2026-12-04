# Terminal and Stdio

Part XIV (M14) of the [Leffect specifications](README.md).

## 129. Terminal and Stdio

### 129.1 Terminal

`leffect.terminal`, exported as `Terminal`, follows `Terminal.ts`. All
4 names are built: the key `Terminal`, `QuitError`, `isQuitError` and
`make`.

The service has six members (lines 33 to 63):

| Member | Behavior |
|---|---|
| `columns`, `rows` | Effects: the terminal's size, or 0 when the output isn't a terminal. |
| `size` | A scoped effect: a queue that holds the latest size, `{ columns, rows }`. It starts with the current size and ends when the scope closes. |
| `readInput` | A scoped effect: a queue of key presses, each `{ input, key }`. `input` is an Option of the text typed, and `key` is `{ name, ctrl, meta, shift }`. The queue ends when the input ends, or after a key that quits. |
| `readLine` | An effect: the next line typed, without its line break. It fails with a `QuitError` when the input ends. |
| `display(text)` | An effect: writes `text` to the output. It fails with a `PlatformError`. |

`Terminal.QuitError()` returns `{ _tag = "QuitError" }` with its TypeId
field, which `isQuitError(u)` tests (lines 147 to 177).
`Terminal.make(impl)` adds the TypeId field to `impl` (line 212).

The luv layer ports `NodeTerminal.ts` (§137.5). Node decodes key
presses with `readline.emitKeypressEvents`, so Leffect ports Node's key
decoder, `emitKeys` in `lib/internal/readline/utils.js`, with Node's
names for the keys and its 50 ms wait before a lone escape counts as
the escape key (decision 222).

### 129.2 Stdio

`leffect.stdio`, exported as `Stdio`, follows `Stdio.ts`. All 4 names
are built: the key `Stdio`, `TypeId`, `layerTest` and `make`.

The service has seven members (lines 67 to 95):

| Member | Behavior |
|---|---|
| `args` | An effect: the program's arguments, a list of strings. |
| `stdinIsTerminal`, `stdoutIsTerminal`, `stderrIsTerminal` | Effects: whether each stream is a terminal. |
| `stdout(options)`, `stderr(options)` | Sinks that write each chunk. With `options.endOnDone`, the stream closes when the sink is done. |
| `stdin` | A stream of the input's bytes. |

- `Stdio.make(options)` fills in the three `IsTerminal` members with
  effects that succeed with false, when `options` lacks them (lines 134
  to 144).
- `Stdio.layerTest(impl)` provides a service whose `args` is the empty
  list, whose sinks drain, and whose `stdin` is empty, with `impl`'s
  members winning (lines 166 to 176).

`LuvStdio.layer` reads Lua's `arg` list, from `arg[1]`, as v4 reads
`process.argv` from its third entry: the script's own name is
`arg[0]`. Without an `arg` table, the list is empty (§137.6).
