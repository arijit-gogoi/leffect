# Platform: the model, and the modules it needs

Part XIV (M14) of the [Leffect specifications](README.md).

## 125. Platform: the model

M14 follows 4.1.5's platform modules. In the `effect` package they are
`FileSystem.ts`, `Path.ts`, `Terminal.ts`, `Stdio.ts` and
`PlatformError.ts` at the root, and the subpaths `effect/process`,
`effect/socket`, `effect/net` and `effect/http`. v4 implements them for
Node in `@effect/platform-node` 4.1.5 and
`@effect/platform-node-shared` 4.1.5. Leffect implements them on luv,
in `leffect.luv` (§137). The ground truth is v4 under Node: the
`m14-*.mjs` scripts in `%TEMP%/v4gt/agents/`, each with its output in a
`.out` file (§139).

The user set the scope on 2026-12-04: "FileSystem, Path, Terminal,
Stdio, PlatformError, process, socket, net, HTTP. HTTP is part of M14",
and "luv is th first implementation target". M14 builds every module
named there. It has no optional part. The build goes in batches (§140),
and the names that M14 doesn't build are left out, each with a reason
(§138). The modules that the named ones need are part of M14 too
(§125.6, decision 204).

### 125.1 Services and hosts

v4's platform modules are services. Each capability is a
`Context.Service` key with an interface: `FileSystem`, `Path`,
`Terminal`, `Stdio`, `ChildProcessSpawner`, `Socket`, `SocketServer`,
`DatagramSocket`, `Dns`, `AddressResolver`, `HttpClient`, `HttpServer`,
`HttpPlatform`, `HttpRouter` and `Etag.Generator`. A program asks for a
service, and a layer provides it. Leffect keeps this split
(decision 205):
- The modules in `leffect`, `leffect.process`, `leffect.socket`,
  `leffect.net` and `leffect.http` don't depend on a host. They hold the
  keys, the data, the pure functions, the `make` constructors, and v4's
  layers that need no host, such as `FileSystem.layerNoop`,
  `Stdio.layerTest`, `Dns.layerStatic` and `HttpServer.layerTestClient`.
  They never require luv.
- `leffect.luv` builds the services on luv, as `@effect/platform-node`
  builds them on Node (§137). `require("leffect")` doesn't load it, so
  luv stays optional (CLAUDE.md, "Hosts").

A luv layer reads the luv module from the scheduler of the fiber that
builds it (`fiber.scheduler.uv`, §29). So a program, its layers and its
callbacks share one loop, and Neovim's `vim.uv` works. Under any other
scheduler, a luv layer dies with the message `leffect.luv needs the
luv scheduler` (decision 206). The pure modules and the layers that
need no host run on the test scheduler, as every earlier milestone's
specs do. M14 adds no scheduler.

### 125.2 The modules

| Module | File | v4 source | Section |
|---|---|---|---|
| `PlatformError` | `platformerror.lua` | `PlatformError.ts` | §126.1 |
| `Redacted` | `redacted.lua` | `Redacted.ts` | §126.2 |
| `ByteSize` | `bytesize.lua` | `ByteSize.ts` | §126.3 |
| `Runtime` | `runmain.lua` | `Runtime.ts` | §126.4 |
| `FileSystem` | `filesystem.lua` | `FileSystem.ts`, `internal/glob.ts` | §127 |
| `Path` | `path.lua` | `Path.ts` | §128 |
| `Terminal` | `terminal.lua` | `Terminal.ts` | §129.1 |
| `Stdio` | `stdio.lua` | `Stdio.ts` | §129.2 |
| `leffect.process` | `process.lua`, `process/*.lua` | `process/` | §130 |
| `leffect.socket` | `socket.lua`, `socket/*.lua` | `socket/` | §131 |
| `leffect.net` | `net.lua`, `net/*.lua` | `net/` | §132 |
| `leffect.http` | `http.lua`, `http/*.lua` | `http/` | §133 to §136 |
| `leffect.luv` | `luv.lua`, `luv/*.lua` | `@effect/platform-node(-shared)` | §137 |

The first eight are exported from `leffect`, as v4 exports them from
`effect`. The subpaths are index modules, as v4's `index.ts` files are:
`require("leffect.http").HttpClient` is
`require("leffect.http.httpclient")` (decision 212). Each file under a
subpath holds one v4 module, named in lower case, as M13's files are.
The run loop is already `runtime.lua`, so v4's `Runtime` module lives
in `runmain.lua` (decision 214).

### 125.3 Names

v4 has 749 names in the modules the user named (`m14-exports.out`), and
12 in the two modules M14 adds for them, Redacted and Runtime
(`m14-exports2.out`). ByteSize's 50 are among the 749. A name is a key
of the module object, as in §112.2. The members of a service's
interface aren't counted as names, but they hold most of the behavior,
so each section designs them as well: FileSystem's 32 members, File's
9, and so on. `@effect/platform-node` has 123 names more. Leffect
doesn't port them one for one: §137 maps each to a luv layer, or leaves
it out. §138 lists every name left out, with its reason.

M14 builds 708 of the 749 names, and 11 of the 12. It leaves out 4
of ByteSize, 7 of Socket and 30 of HTTP, and Runtime's
`InterruptExitCode`. 43 of the 123 Node names get a luv counterpart
(§138).

### 125.4 Lua values

The rules of §99.7 and §112.6 hold, with these points:
- **Bytes are strings** (decision 207). Every `Uint8Array` in v4 is a
  Lua string in Leffect: file contents, socket chunks, process output,
  HTTP bodies, datagram payloads. So v4's functions that fill a buffer
  the caller owns, such as `File.read(buffer)`, have no Lua form, and
  the function that returns a new buffer covers them (`readAlloc`).
- **Text is UTF-8 bytes.** v4 decodes with `TextDecoder`, which knows
  many labels and replaces bad UTF-8 with U+FFFD, and encodes with
  `TextEncoder`. A Lua string is already bytes. So where v4 takes an
  encoding label, Leffect accepts the UTF-8 labels only (`"utf-8"`,
  `"utf8"`, in any case) and passes the bytes through unchanged. Any
  other label fails as v4 fails on a label it doesn't know. Bad UTF-8
  isn't replaced (decision 207).
- **No bigint** (decision 208). v4's bigints are Lua numbers: sizes,
  positions, inode and device numbers, block counts. A Lua number is
  exact up to 2^53, on LuaJIT and on Lua 5.4 alike (CLAUDE.md forbids
  integer-only APIs), so a file position past 8 PiB is out of reach.
  ByteSize holds whole numbers from 0 to 2^53 - 1 (§126.3). The net
  modules need no bigint: v4 holds an IPv6 address in four unsigned
  32-bit words, which numbers hold exactly, and its one bigint,
  `IpNetwork.addressCount`, is a power of two, which a number holds
  exactly too (§132).
- **Dates are milliseconds** (decision 209). Leffect has no DateTime
  module. Where v4 has a `Date` or a `DateTime.Utc`, Leffect has the
  milliseconds since the Unix epoch, UTC, as a number, as
  `Clock.currentTimeMillis` gives (§51). It is a whole number, as a JS
  `Date` is. luv's file times have nanoseconds, and Leffect rounds them
  to the nearest millisecond, as Node does when it makes a `Stats`
  date (Node 26 on Windows rounded every fractional time it was given).
- **Errors are tagged tables** with a `message` field, as
  `Cause.TimeoutError` is (§2). v4's error classes are constructors
  that take v4's fields. Each guard, such as `isPlatformError`, tests the
  TypeId field that v4's tests.
- **Subject first.** v4's dual functions take their subject first, and
  the data-last forms are left out, as since M4 (§33.5). HTTP clients,
  client requests and server responses get methods through a shared
  metatable, as effects and streams do:
  `HttpClientRequest.get(url):setHeader("Accept", "text/plain")`.
  Client responses and server requests are incoming messages, with v4's
  members only (decision 251). Headers and URL parameters stay plain
  data, as in v4, with module functions only, so no header name can hide
  a method. A command is an effect, so it has Effect's methods only
  (§130.1).
- **Templates are lists** (decision 210). A JS tagged template, as in
  `ChildProcess.make` and `CommandLine.template`, receives the text
  parts and the values between them. In Lua, the text parts are a list,
  and the values follow it: `ChildProcess.make({ "ls ", "" }, dir)`. A
  list of strings whose first key is 1 is a template, and an options
  table has string keys, so the forms don't collide.
- **JS's white space.** v4 trims and splits text with JS's `\s` and
  `trim`, whose set is fixed: tab, line feed, vertical tab, form feed,
  carriage return, space, U+00A0, U+1680, U+2000 to U+200A, U+2028,
  U+2029, U+202F, U+205F, U+3000 and U+FEFF. A private helper,
  `leffect.jstext`, matches that set in UTF-8, so ByteSize, Host and
  HTTP's parsers trim and split as v4's do. It also counts lengths in
  UTF-16 units and holds the URI codings, as JS has them (decision
  229).
- **Indexes count from 1**, as in §112.6.

### 125.5 Errors from luv

A luv call that fails returns `nil, message, name`, for example
`nil, "ENOENT: no such file or directory: /x", "ENOENT"`. Its callback
form receives the message alone, and the name is the text before the
first colon. The luv layers turn each failure into a `PlatformError`
with v4's table for Node's error codes (§126.1). The error's `syscall`
is libuv's name for the request (`open`, `stat`, `scandir`), which is
also the name Node reports. Its `cause` is
`{ _tag = "LuvError", code = name, message = message }` (decision 213).

Every luv operation that waits is an `Effect.async` whose canceler
cancels the request or closes the handle (§6). A handle that an effect
opens belongs to a scope, and the scope's finalizer closes it, as v4's
`acquireRelease` closes Node's.

### 125.6 What the modules need

The named modules import modules that Leffect lacks. M14 settles each
(decision 204):
- **Redacted** hides secrets: header values, URL parameters, basic-auth
  passwords, child-process environment values, command-line words. M14
  adds it (§126.2).
- **ByteSize** gives FileSystem its sizes and offsets. M14 adds it
  (§126.3), as M7 added Duration for Schedule (§58).
- **Runtime** gives `runMain` its teardown and exit codes. M14 adds it
  (§126.4).
- **DateTime** is replaced by milliseconds (§125.4).
- **JSON parsing.** HTTP reads JSON bodies, and Leffect can write JSON
  (`leffect.format`, §77) but not read it (§95). M14 adds a public
  module, `Json`, with `parse` and `stringify`, which Schema uses too
  (§133.1, decision 256).
- **Bytes, Base64, Hex and SHA-1** are private helpers, in
  `leffect.bytes`: Base64 for basic auth and WebSocket keys, Hex for DNS
  names and Etags, SHA-1 for the WebSocket handshake. They use no
  bitwise operators (CLAUDE.md).
- **A URL parser.** v4's HTTP modules lean on the WHATWG `URL` class.
  M14 writes the part they use (§133.3).
- **Redactable**, v4's protocol by which a value redacts itself when it
  is logged, becomes the private metamethod `__redact`, which
  `leffect.format` honors (§133.2).
- **Channel** stays internal, as M12 decided (§99). The v4 names that
  return a Channel are left out (§138), and their Stream and Sink
  counterparts are built.
- **Effect's private combinators.** The modules use `orDie`, `ignore`,
  `tapCause`, `matchEffect` and `try`, which Effect doesn't export. They
  stay private in `leffect.effectextra`, as decision 161 kept Stream's
  (decision 211).
- **Not added:** Config, ConfigProvider, ErrorReporter, Metric, the
  persistence modules (CircuitBreaker, RateLimiter), crypto, TLS and
  zlib. The names that need Config, TLS or zlib are left out (§138).
  HttpClient's rate limiter and circuit breaker take any table with
  v4's methods (§134.1), and v4's `ErrorReporter.ignore` marks are
  dropped, since Leffect has no reporters (§138.1).

## 126. PlatformError, Redacted, ByteSize and Runtime

### 126.1 PlatformError

`leffect.platformerror`, exported as `PlatformError`, follows
`PlatformError.ts`. All 6 names are built.

| Name | Lua form | Behavior |
|---|---|---|
| `BadArgument` | `BadArgument(fields)` | `{ _tag = "BadArgument", module, method, description, cause }`. Its `message` is `module.method`, then `: description` when there is one (lines 39 to 57). |
| `SystemError` | `SystemError(fields)` | Fields `_tag` (a tag below), `module`, `method`, `description`, `syscall`, `pathOrDescriptor`, `cause`. Its `message` is `tag: module.method`, then ` (pathOrDescriptor)` when there is one, then `: description` when there is one (lines 114 to 137). |
| `PlatformError` | `PlatformError(reason)` | `{ _tag = "PlatformError", reason }`, with `reason`'s `cause` and `message` copied, and the TypeId field (lines 163 to 188). |
| `isPlatformError` | `isPlatformError(u)` | Tests the TypeId field (line 216). |
| `systemError` | `systemError(fields)` | `PlatformError(SystemError(fields))` (line 230). |
| `badArgument` | `badArgument(fields)` | `PlatformError(BadArgument(fields))` (line 252). |

The system error tags are `AlreadyExists`, `BadResource`, `Busy`,
`InvalidData`, `NotFound`, `PermissionDenied`, `TimedOut`,
`UnexpectedEof`, `Unknown`, `WouldBlock` and `WriteZero` (lines 79 to
90). A `PlatformError` is caught with `Effect.catchTag(e,
"PlatformError", f)`, and `f` reads `err.reason._tag`, as in v4.

Node's error codes map to tags in `handleErrnoException`
(`platform-node-shared/src/internal/utils.ts`, lines 6 to 52), and the
luv layers use the same table on luv's names:

| Codes | Tag |
|---|---|
| `ENOENT` | `NotFound` |
| `EACCES`, `EPERM` | `PermissionDenied` |
| `EEXIST` | `AlreadyExists` |
| `EISDIR`, `ENOTDIR`, `ELOOP` | `BadResource` |
| `EBUSY` | `Busy` |
| any other | `Unknown` |

The error's `pathOrDescriptor` is the path, or the descriptor, of the
call's first argument, as in v4.

### 126.2 Redacted

`leffect.redacted`, exported as `Redacted`, follows `Redacted.ts` and
`internal/redacted.ts`. All 5 names are built.

- `Redacted.make(value, options)` returns a redacted value. A truthy
  `options.label` becomes its `label` field (lines 192 to 201). The
  value is kept in a private table with weak keys, never in the
  redacted value itself, as v4 keeps it in a `WeakMap`.
- Its text, from `tostring`, `leffect.format` and the JSON writer, is
  `<redacted>`, or `<redacted:label>` (lines 209 to 214). So a log line
  never shows the value.
- Two redacted values are equal when their values are, by
  `Equal.equals`, and a redacted value's hash is its value's hash
  (lines 215 to 226): `__equals` and `__hash` (§44).
- `Redacted.value(r)` returns the value. After `wipeUnsafe`, it raises
  `Unable to get redacted value`, followed by ` with label: "label"`
  when there is a label. Inside an effect, the error is a defect.
- `Redacted.wipeUnsafe(r)` forgets the value, and returns whether it
  was there (line 290).
- `Redacted.isRedacted(u)` tests the TypeId field (line 163).
- `Redacted.makeEquivalence(eq)` returns `function(x, y)` that compares
  the values with `eq` (line 321).

### 126.3 ByteSize

`leffect.bytesize`, exported as `ByteSize`, follows `ByteSize.ts`. It
builds 46 of the 50 names. `CombinerMax`, `CombinerMin` and
`ReducerSum` need v4's Combiner and Reducer modules, and `toBigInt`
promises a bigint (§138).

A ByteSize is a number: a whole number of bytes from 0 to 2^53 - 1.
v4's is a bigint with no upper limit (decision 208). Every
constructor that would pass 2^53 - 1 fails instead, with
`Invalid ByteSize: ... exceeds 9007199254740991 bytes`, and v4 has no
such error.

- **Constructors.** `bytes(n)` takes a non-negative safe integer, and
  fails with `Invalid ByteSize: expected a non-negative safe integer,
  received n` otherwise (lines 199 to 204). The unit constructors are
  `kilobytes` to `quettabytes` (powers of 1000) and `kibibytes` to
  `yobibytes` (powers of 1024).
  - A binary unit multiplies as numbers do, and the product must be a
    safe integer (lines 225 to 228).
  - A decimal unit scales the quantity's decimal text exactly, so
    `kilobytes(1.5)` is 1500 and `kilobytes(0.0005)` fails
    (`scaleDecimal`, lines 209 to 218). The text is JS's `String(n)`,
    which `leffect.format` writes (§77). The failure is `Invalid
    ByteSize: expected an exact non-negative safe-integer byte result,
    received q unit`.
  - v4's bigint quantities have no Lua form.
- **Parsing.** `fromStringUnsafe(text)` reads a number, optional
  blanks, and a unit, which is a symbol (`"KiB"`, `"kB"`) or a long name
  (`"kibibyte"`, `"kilobytes"`), with case kept (lines 252 to 260). It
  fails with `unsupported syntax "text"`, `unsupported unit "unit"`, or
  `"text" does not represent an integral number of bytes`, each after
  `Invalid ByteSize: `. A blank is any character of JS's `\s`, which
  holds Unicode spaces too (§125.4). `fromString` returns an Option.
  `fromInputUnsafe` takes a number or a text, and fails with `Invalid
  ByteSize: unsupported input x` on anything else. `fromInput` returns
  an Option.
- **Reading.** `isByteSize(u)` tests for a whole number from 0 to
  2^53 - 1: Leffect can't brand a number. `isZero`, `toNumber` (always
  `Some`, since every ByteSize is safe), `toNumberUnsafe`, and
  `toUnit(size, unit)`, which divides as numbers do (line 535).
- **Order.** `Order(a, b)` returns -1, 0 or 1. `Equivalence(a, b)`,
  `equals`, `between(size, { minimum, maximum })`, `min`, `max`,
  `clamp(size, { minimum, maximum })`, `isLessThan`,
  `isLessThanOrEqualTo`, `isGreaterThan`, `isGreaterThanOrEqualTo`.
- **Arithmetic.** `sum(a, b)` raises when the sum passes 2^53 - 1.
  `subtract` returns `None` when `b > a`, and `subtractUnsafe` raises
  `ByteSize subtraction underflow: a - b` (line 869). `times(size, k)`
  needs a non-negative safe integer `k`, and `divide(size, k)` a
  positive one, else `None` (lines 873 to 934). `times` is also `None`
  past 2^53 - 1. `divide` floors exactly.
- **Text.** `format(size, options)` writes `"1.5 KiB"`. `precision`
  defaults to 2 and must be an integer from 0 to 20, else it raises
  `ByteSize format precision must be an integer from 0 to 20, received
  p`. `trailingZeros` defaults to false. `system` defaults to binary,
  and `unit` forces a unit. Zero is `"0 B"`. It rounds half up, as v4's
  bigint arithmetic does (lines 943 to 977): `size * 10^precision * 2`
  can pass 2^53, so a private helper does exact integer arithmetic on
  digit strings (decision 215).

### 126.4 Runtime

`leffect.runmain`, exported as `Runtime`, follows `Runtime.ts`. It
builds 6 of its 7 names. `InterruptExitCode` is read from the
annotations of a Cause's reasons, which Leffect's Cause doesn't have
(§138).

- `Runtime.defaultTeardown(exit, onExit)` calls `onExit(0)` for a
  success, `onExit(130)` for a cause with interruptions only, and
  otherwise `onExit(getErrorExitCode(Cause.squash(cause)))` (lines 183
  to 198).
- `Runtime.makeRunMain(f)` returns `runMain(effect, options)`, as v4's
  does, without the curried form (lines 265 to 309):
  - Unless `options.disableErrorReporting` is true, the main effect logs
    its cause with `Effect.logError` when it fails, unless the cause
    holds interruptions only, or `getErrorReported` of the squashed
    error is false.
  - It forks the main effect on `options.scheduler`, as `runFork` does
    (§28), and calls `f({ fiber = fiber, teardown = teardown })` before
    the main effect starts. `teardown` is `options.teardown`, or
    `defaultTeardown`.
  - v4 keeps Node's loop alive with an interval. A luv loop runs while
    the fiber runs (§137.12), so there is no such timer.
- `Runtime.errorExitCode` is the key `"~effect/Runtime/errorExitCode"`.
  An error table may hold a number under it. `getErrorExitCode(u)`
  returns that number, or 1 (lines 399 to 407).
- `Runtime.errorReported` is the key `"~effect/Runtime/errorReported"`.
  `getErrorReported(u)` returns the boolean under it, or true (lines 490
  to 498).
