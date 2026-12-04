# process: ChildProcess, ChildProcessSpawner and CommandLine

Part XIV (M14) of the [Leffect specifications](README.md).

## 130. process

`leffect.process` follows `effect/process`. Its three modules have 20
names, and all are built. The luv spawner ports
`NodeChildProcessSpawner.ts` (§137.4).

### 130.1 Commands

`leffect.process.childprocess`, exported as `ChildProcess`, follows
`process/ChildProcess.ts`. A command describes a process to run, and
runs nothing until it is run:
- `{ _tag = "StandardCommand", command, args, options }`, where `args`
  is a list of words, each a string or a Redacted string (§126.2);
- `{ _tag = "PipedCommand", left, right, options }`, where `options`
  is `{ from, to }`: `from` is `"stdout"` (the default), `"stderr"`,
  `"all"` or `"fdN"`, and `to` is `"stdin"` (the default) or `"fdN"`
  (lines 37 to 154).

**A command is an effect** (decision 220). v4 builds commands on
`Effectable`, so `yield* command` spawns it through the
`ChildProcessSpawner` in the context, in the current scope (lines 619
to 627). In Leffect a command is an effect value: it carries the shared
effect metatable and the `WithFiber` op, whose function reads the
spawner from the fiber's context and calls its `spawn`. Running a
command needs a `ChildProcessSpawner` and a Scope, as in v4. Since its
metatable is the effect metatable, a command has Effect's methods and
no methods of its own; its functions are module functions.

The command options (lines 258 to 613) are `cwd`; `env`, a table of
strings, Redacted strings, or nothing to remove a name; `extendEnv`
(default false: a given `env` replaces the inherited one); `shell`
(true, or a shell's path); `detached` (default true, except on
Windows); `windowsHide`; `stdin`, `stdout` and `stderr`; `additionalFds`;
and the kill options `killSignal` (default `"SIGTERM"`) and
`forceKillAfter`, a duration.
- `stdin` is `"pipe"` (the default), `"inherit"`, `"ignore"`,
  `"overlapped"`, a Stream of bytes to feed the process, or
  `{ stream, endOnDone, encoding }`. `endOnDone` defaults to true.
  Chunks are bytes, so `encoding` changes nothing (§125.4).
- `stdout` and `stderr` are `"pipe"` (the default), `"inherit"`,
  `"ignore"`, `"overlapped"`, a Sink that transduces the output, or
  `{ stream }`.
- `additionalFds` maps names `"fd3"`, `"fd4"`... to `{ type = "input",
  stream }`, `{ type = "output", sink }` or `{ type = "duplex", stream,
  sink }`.

| Name | Lua form | Behavior |
|---|---|---|
| `make` | `make(command, options)`, `make(command, args, options)`, `make(parts, ...)`, `make(options)(parts, ...)` | A StandardCommand (lines 731 to 986). The string form runs `command` itself, with no parsing. The template form (§125.4) parses its parts with `CommandLine.template`, and its first word is the program; a Redacted program raises `CommandLineError` `InvalidArgument`, `The program name of a command cannot be Redacted`. With `options.shell` set, the template is the whole script, and a value in it raises `UnsupportedSyntax`, `A shell template cannot interpolate values; build the script with CommandLine.quote`. |
| `pipeTo` | `pipeTo(left, right, options)` | A PipedCommand (line 1024). |
| `prefix` | `prefix(command, program, args)`, `prefix(command, parts, ...)` | Puts `program` and `args` before the command's own program; for a pipeline, before its first command (lines 1131 to 1257). |
| `setCwd` | `setCwd(command, cwd)` | Sets `cwd`, in each command of a pipeline (line 1281). |
| `setEnv` | `setEnv(command, env)` | Merges `env` into each command's `env` (line 1365). |
| `isCommand`, `isStandardCommand`, `isPipedCommand` | guards | Test the TypeId field, then the tag. |
| `parseFdName` | `parseFdName(name)` | `"fd3"` gives 3. A name that isn't `fd` and digits, or a number below 3, gives nil (line 1446). |
| `fdName` | `fdName(fd)` | `"fd" .. fd` (line 1460). |

### 130.2 The spawner and its handles

`leffect.process.childprocessspawner`, exported as
`ChildProcessSpawner`, follows `process/ChildProcessSpawner.ts`.

The key `ChildProcessSpawner` holds a service with six members (lines
276 to 350). `ChildProcessSpawner.make(spawn)` builds them from `spawn`
(lines 237 to 267):
- `spawn(command)`: a scoped effect that starts the process and returns
  its handle. The scope's end stops the process (§137.4).
- `exitCode(command)`: spawns in its own scope, drains `all` so the
  process can't block on a full pipe, and returns the exit code.
- `streamString(command, options)`: the output as a stream of text.
  With `options.includeStderr`, it is `all`; otherwise `stdout`, with
  `stderr` drained beside it (`Stream.drainFork`). Text is bytes, so
  v4's `decodeText` has nothing to do.
- `streamLines(command, options)`: `streamString` split into lines
  (`Stream.splitLines`).
- `lines(command, options)`: the lines, collected in a list.
- `string(command, options)`: the whole output (`Stream.mkString`).

A handle (lines 86 to 209) has these fields:

| Field | Value |
|---|---|
| `pid` | The process id. |
| `exitCode` | An effect: waits for the exit, and returns the code. A process ended by a signal fails with a `PlatformError`, tag `Unknown`, description `Process interrupted due to receipt of signal: 'SIGTERM'`. A failed input stream fails it with that stream's error. |
| `isRunning` | An effect: whether the process hasn't exited. |
| `kill(options)` | An effect: sends `killSignal`, waits for the exit, and after `forceKillAfter` sends `SIGKILL` (§137.4). |
| `stdin` | A Sink that writes to the process's input. |
| `stdout`, `stderr` | Streams of the process's output. |
| `all` | Both, merged as they come. |
| `getInputFd(fd)`, `getOutputFd(fd)` | The Sink or Stream of an additional descriptor; a drain or an empty stream for one not configured. |
| `unref` | An effect: lets the loop end while the process runs, and returns the effect that undoes it. |

`ChildProcessSpawner.makeHandle(fields)` adds the handle's TypeId field;
its JSON is `{ "_id": "ChildProcessHandle", "pid": pid }` (lines 211 to
227). `ExitCode(n)` and `ProcessId(n)` return `n`: v4's brands are
only types (lines 31 to 59).

### 130.3 CommandLine

`leffect.process.commandline`, exported as `CommandLine`, follows
`process/CommandLine.ts`. It quotes words for a shell, and parses
templates into words. Its three formats are `"posix"` (the default),
`"powershell"` and `"windows"`.

| Name | Behavior |
|---|---|
| `CommandLineError` | `CommandLineError{ reason, message }`, `_tag` `"CommandLineError"`. The reasons are `NulCharacter`, `InvalidArgument`, `InvalidEscape`, `UnterminatedQuote` and `UnsupportedSyntax` (lines 108 to 111). |
| `quote(word, options)` | A Result: the word quoted for the format. A NUL fails with `NulCharacter`, `The argument contains a NUL character` (lines 161 to 168). |
| `join(words, options)` | A Result: the words quoted and joined with spaces; PowerShell's starts with `& `. A NUL fails with `Argument i contains a NUL character`. PowerShell refuses a later `--%`, and Windows a program name with `"`, each with v4's message (lines 223 to 254). |
| `display(words, options)` | The words quoted for reading: a Redacted word shows as `<redacted>`, and control characters are escaped (`\n`, `\r`, `\t`, else `\uXXXX`) (lines 296 to 306). |
| `template(parts, ...)` | A Result: the words of a template (lines 367 to 630). |

The quoting rules are v4's (lines 432 to 492):
- **POSIX.** A word of the characters `A-Za-z0-9_@+:,./-` stays as it
  is. Any other is put in single quotes, where each `'` and `\` becomes
  `'\X'`. A program name that is a shell reserved word, such as `if` or
  `done`, is quoted.
- **PowerShell.** Every word is in single quotes, with `'` and the
  quotes U+2018 to U+201B doubled.
- **Windows.** An argument without blanks or `"` stays as it is; else
  it is quoted by the rules of the C runtime for backslashes before
  quotes. A program name is quoted only when it holds a blank or a tab.

A template splits its text parts with POSIX quote removal, and each
value is one word, or part of one (lines 498 to 630). It refuses what
needs a shell: operators, substitutions, expansions, globs, comments, a
leading `~`, brace expansion, and variable assignments, each with v4's
message followed by ` in template part i`. A list value must stand
alone, as several words. A Redacted value keeps the word it is in
redacted.

Text is UTF-8 bytes. The quotes U+2018 to U+201B, the C1 controls and
U+2028 and U+2029 are matched as their UTF-8 sequences.

**Numbers in messages** (decision 221):
- `Argument N` counts as argv does, in v4 and in Leffect: the program
  is `Argument 0`, and the first argument after it is `Argument 1`. So
  `join`'s messages, PowerShell's `--%` message and the spawner's NUL
  check (§137.4) agree with v4's text, and with one another.
- `template part N` names a text part by its place in the Lua list of
  parts, so the first is `template part 1`, where v4 counts from 0. It
  is a list index, and Lua's lists count from 1, as Schema's paths do
  (decision 147). So are `Template part N contains an invalid escape
  sequence`, and every other message that names a part.

A Lua string always has a value, so v4's `InvalidEscape` for an
undefined template part can't occur.
