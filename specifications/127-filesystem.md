# FileSystem and Path

Part XIV (M14) of the [Leffect specifications](README.md).

## 127. FileSystem

`leffect.filesystem`, exported as `FileSystem`, follows `FileSystem.ts`
and its glob, `internal/glob.ts`. The luv implementation follows
`NodeFileSystem.ts` (§137.2). All 7 names are built: the key
`FileSystem`, `FileTypeId`, `WatchBackend`, `isFile`, `layerNoop`,
`make` and `makeNoop`.

### 127.1 The service

The service is a table of 32 members, the functions of the interface
(lines 81 to 438). Each returns an effect that fails with a
`PlatformError` (§126.1), except `sink`, a Sink, and `stream` and
`watch`, Streams. Paths are strings. Options tables may be nil.

`FileSystem.make(impl)` builds the service from 26 of the members, and
adds the other six, as v4's `make` does (lines 567 to 648):
- `exists(path)`: `access(path)`, then true. A `NotFound` gives false,
  and any other error fails.
- `readFileString(path, encoding)`: `readFile`, then the encoding rule
  of §125.4. A label other than UTF-8 fails with
  `badArgument{ module = "FileSystem", method = "readFileString",
  description = "invalid encoding" }`.
- `writeFileString(path, data, options)`: `writeFile` of the string.
  v4's encoder can fail; a Lua string is already bytes, so this can't.
- `stream(path, options)`: opens the file with flag `"r"`, seeks to
  `offset` when it is given, and reads chunks of `chunkSize` bytes,
  default 65536, until the end, or until `bytesToRead` bytes. The last
  read asks only for what is left. `offset` and `bytesToRead` take any
  ByteSize input (§126.3). The file closes when the stream ends.
- `sink(path, options)`: opens the file with `options.flag`, default
  `"w"`, and writes each chunk with `writeAll`.
- `glob(pattern, options)`: §127.5.

`FileSystem.FileSystem` is the key, `Context.Service("effect/FileSystem")`
(line 526).

### 127.2 The members

| Member | Behavior |
|---|---|
| `access(path, options)` | Checks the path exists, and with `readable` or `writable` that it is readable or writable. `ok` is accepted and changes nothing, as in Node's version. |
| `copy(from, to, options)` | Copies a file, a link or a whole directory tree. `overwrite` (default false) replaces existing files; without it, an existing file at the target is skipped, with no error, as Node's `fs.cp` with `force: false` skips it. `preserveTimestamps` (default false) copies the access and change times. A link is copied as a link, and a relative target becomes absolute, as in `fs.cp` without `verbatimSymlinks`. Copying a directory into itself, or a path onto itself, fails with `Unknown`. |
| `copyFile(from, to)` | Copies one file, replacing the target. |
| `chmod(path, mode)`, `chown(path, uid, gid)` | As the system calls. |
| `glob(pattern, options)` | §127.5. |
| `exists(path)` | §127.1. |
| `link(from, to)` | A hard link. |
| `lstat(path)`, `stat(path)` | The `File.Info` of §127.3; `lstat` doesn't follow a final link. |
| `makeDirectory(path, options)` | `mode` defaults to `0x1ff` (octal 777). With `recursive`, it makes each missing parent, and an existing directory isn't an error, as in Node. |
| `makeTempDirectory(options)` | Makes a new directory whose name is `prefix` (default empty) and six random characters, in `directory`, or the system's temporary directory. It returns the path. |
| `makeTempDirectoryScoped(options)` | The same, and removes the directory, recursively and with `force`, when the scope closes. A failure to remove it is a defect (lines 196 to 204). |
| `makeTempFile(options)` | Makes a temporary directory as above, then an empty file in it named by 12 random hex digits and `suffix` (lines 486 to 495). It returns the file's path. |
| `makeTempFileScoped(options)` | The same, and removes the file's directory when the scope closes. |
| `open(path, options)` | Opens a `File` (§127.4) in the current scope, which closes it. `flag` is one of `r`, `r+`, `w`, `wx`, `w+`, `wx+`, `a`, `ax`, `a+`, `ax+` (default `r`). `mode` applies when the file is made. `noFollow` refuses a final link; where the platform has no such flag, it fails with `badArgument`, description `noFollow is not supported on this platform` (lines 235 to 246). |
| `readDirectory(path, options)` | The names in the directory, in the order the system lists them. With `recursive`, it lists every level breadth first, as Node's `readdir` does: the directory's names, then the names in each subdirectory in the order the subdirectories were found. Each name is relative to `path`, joined with the platform's separator. |
| `readDirectoryEntries(path)` | `{ name, type }` for each entry, `type` as in §127.3. |
| `readFile(path)` | The file's bytes. Interrupting it cancels the read. |
| `readFileString(path, encoding)` | §127.1. |
| `readLink(path)`, `realPath(path)` | As the system calls. |
| `remove(path, options)` | Removes a file or a link. A directory needs `recursive`, which removes its whole tree; without it, the error is `Unknown`, as v4 maps Node's `ERR_FS_EISDIR`. `force` ignores a missing path. |
| `rename(old, new)` | As the system call. |
| `sink(path, options)` | §127.1. |
| `stream(path, options)` | §127.1. |
| `symlink(target, path)` | Makes `path` a link to `target`. |
| `truncate(path, length)` | Cuts or extends the file to `length` bytes, default 0. |
| `utimes(path, atime, mtime)` | Sets the times. They are dates, so milliseconds (§125.4), and v4's numbers are seconds (decision 216). Its errors name the method `utime`, as v4's do (line 658). |
| `watch(path, options)` | §127.6. |
| `writeFile(path, data, options)` | Writes the bytes. `flag` defaults to `w`, and `mode` to `0x1b6` (octal 666). |
| `writeFileString(path, data, options)` | §127.1. |

Each error names `module = "FileSystem"` and the member as `method`,
and its `pathOrDescriptor` is the member's first path.

### 127.3 File.Info

`stat`, `lstat` and `File.stat` return a table (lines 1091 to 1106):

| Field | Value |
|---|---|
| `type` | `"File"`, `"Directory"`, `"SymbolicLink"`, `"BlockDevice"`, `"CharacterDevice"`, `"FIFO"`, `"Socket"` or `"Unknown"` |
| `mtime`, `atime`, `birthtime` | Options of dates, in milliseconds |
| `dev` | a number |
| `ino`, `nlink`, `rdev`, `blocks` | Options of numbers |
| `mode` | a number |
| `uid`, `gid` | Options of numbers |
| `size` | a ByteSize |
| `blksize` | an Option of a ByteSize |

v4's bigints are numbers here (§125.4).

### 127.4 File

`open` returns a File, a table with the `FileTypeId` field, which
`FileSystem.isFile(u)` tests (line 890), and the descriptor `fd`. It
keeps a position, from 0, as `NodeFileSystem.ts`'s `FileImpl` does
(lines 319 to 482). A file opened with an `a` flag appends: its writes
go to the end, and they don't move the position.

| Member | Behavior |
|---|---|
| `stat` | An effect: the file's `File.Info`. |
| `seek(offset, from)` | Moves the position to `offset` from `"start"`, or from `"current"`, and returns it. Before 0, it fails with `badArgument`, method `seek`, description `Cannot seek before the start of the file`. |
| `sync` | An effect: flushes the file to the disk. |
| `readAlloc(size, options)` | Reads up to `size` bytes and returns `Some(bytes)`, or `None` at the end. `size` must be a non-negative integer, else `badArgument`, method `readAlloc`, description `size must be a non-negative integer`. With `options.position`, it reads there and leaves the position; a negative one fails with description `Cannot read before the start of the file`. Without it, it reads at the position and advances it. |
| `truncate(length)` | Cuts or extends the file. The position moves back to `length` when it was past it, unless the file appends. |
| `write(bytes)` | Writes at the position, advances it, and returns the count written. |
| `writeAll(bytes)` | Writes until every byte is written. A write of 0 bytes fails with `systemError`, tag `WriteZero`, method `writeAll`, description `write returned 0 bytes written`, and the descriptor. |

v4's `read(buffer, options)` fills a buffer the caller owns, which Lua
strings can't be, so it is left out (§138), and `readAlloc` covers it.

### 127.5 glob

`fs.glob(pattern, options)` returns the paths that match `pattern`,
from `options.root`, default the current directory (lines 720 to 952):
- **Patterns.** `*` matches within a name, `?` one character, `[...]` a
  class, with ranges, `!` or `^` to negate, and POSIX classes such as
  `[:alpha:]`; `**` alone as a segment matches any number of
  directories; `{a,b}` expands, nested up to 64 deep and up to 10000
  patterns; `\` escapes. Characters are Unicode code points, read from
  UTF-8. A pattern that ends in `/` matches directories only. A name
  that starts with `.` matches only a pattern that names the dot,
  unless `options.dot` is true.
- **Results.** Each directory's entries are sorted by name. A matched
  entry comes before the matches inside it. Paths are relative to the
  root, joined with `/`, or absolute when the pattern is.
- **Excludes.** `options.exclude` is a list of patterns, matched with
  dots allowed. An excluded path is neither returned nor entered.
- **Links.** `**` doesn't descend through a link to a directory; a
  literal segment does.
- **Errors** (lines 707 to 798). A missing path, a `NotFound` or a
  `BadResource`, gives no matches. A `PermissionDenied` gives no
  matches below the first directory the glob lists. Before that, on
  the root, on the literal segments before the first wildcard, and in
  the first listing, it fails the glob. When the glob stats an entry to
  learn whether it is a directory, any of these three errors makes the
  entry count as a file. Other errors fail the glob.

v4 keeps small state sets in bit masks. The bits change no result, so
Leffect keeps sets in tables. v4 walks up to 16 directories at once,
and its results come out in the same order whatever the timing, so
Leffect walks one directory at a time (decision 217). Only which error
wins, when two fail, can differ.

### 127.6 watch

`fs.watch(path, options)` returns a stream of events (lines 1138 to
1275):
- It stats the path first, and fails as `stat` fails.
- When the context holds a `FileSystem.WatchBackend`, or the layer was
  built with one, and its `register(path, info, options)` returns
  `Some(stream)`, that stream is the result.
- Otherwise the host watches the path (§137.2). An event's `path` is
  the name the host reports, relative to the watched directory, or to
  the watched file's directory. An event without a name is dropped. A
  rename event stats that name: when it exists the event is
  `{ _tag = "Create", path }`, else `{ _tag = "Remove", path }`. A
  change event is `{ _tag = "Update", path }` (`NodeFileSystem.ts`,
  lines 666 to 710).
- A host error fails the stream with `systemError`, tag `Unknown`,
  method `watch`. Closing the watcher ends the stream.
- `options.onReady` is called once the watcher runs.
- `options.recursive` asks the host to watch subdirectories too.

`FileSystem.WatchBackend` is a key, as in v4 (line 1269).

### 127.7 makeNoop and layerNoop

`FileSystem.makeNoop(partial)` returns a service for tests, and
`layerNoop(partial)` a layer with it (lines 712 to 849). The members
in `partial` win. The rest:
- `access`, `chmod`, `chown`, `copy`, `copyFile`, `glob`, `link`,
  `lstat`, `open`, `readDirectory`, `readDirectoryEntries`, `readFile`,
  `readFileString`, `readLink`, `realPath`, `rename`, `stat`, `symlink`,
  `truncate`, `utimes`, `writeFile` and `writeFileString` fail with
  `systemError`, tag `NotFound`, description `No such file or
  directory`, and their first argument as `pathOrDescriptor`;
- `sink`, `stream` and `watch` are a Sink and Streams that fail so;
- `exists` succeeds with false, and `remove` with nothing;
- `makeDirectory` and the four `makeTemp` members die with
  `not implemented`.

## 128. Path

`leffect.path`, exported as `Path`, follows `Path.ts`. All 4 names are
built: the key `Path`, `TypeId`, `layer` and `make`.

### 128.1 The service

The service holds `sep` and 14 functions (lines 97 to 114):
`basename(path, suffix)`, `dirname`, `extname`, `format(parsed)`,
`fromFileUrl(url)`, `isAbsolute`, `join(...)`, `normalize`,
`parse(path)`, `relative(from, to)`, `resolve(...)`,
`resolveWithin(root, input)`, `toFileUrl(path)` and
`toNamespacedPath`. `parse` returns `{ root, dir, base, ext, name }`,
and `format` takes such a table.

`Path.make(impl)` adds `resolveWithin` (lines 293 to 306): it returns
`None` when `input` has a root, or when it resolves outside `root`, and
otherwise `Some` of the resolved path.

`fromFileUrl` and `toFileUrl` return effects that fail with a
`BadArgument`. URLs are the URL values of §133.3.

### 128.2 POSIX paths

`Path.layer` provides a POSIX implementation in pure Lua, a port of
Node's `path.posix` (lines 317 to 931):
- `resolve` with no absolute argument starts from the current
  directory. v4 reads `process.cwd()`. Leffect's pure layer reads the
  `PWD` environment variable, or `/` without it (decision 218).
  `LuvPath` uses luv's current directory (§137.3).
- `fromFileUrl` fails with `URL must be of scheme file` when the scheme
  isn't `file:`, `Invalid file URL host` when there is a host, and
  `must not include encoded / characters` when the path holds `%2F` or
  `%2f`, each a `BadArgument` with module `Path` and method
  `fromFileUrl`. It then decodes the percent escapes (lines 405 to 447).
- `toFileUrl` resolves the path, keeps a trailing slash, and escapes
  `%`, `\`, newline, carriage return and tab (lines 501 to 539).
- `toNamespacedPath` returns its argument.

### 128.3 Windows paths

`LuvPath.layerWin32`, and `LuvPath.layer` on Windows, port Node's
`path.win32`: `\` separators, drive letters, UNC roots, and
`toNamespacedPath`'s `\\?\` form (§137.3). v4's root module has no
Windows implementation; `NodePath.layerWin32` uses Node's, with
`url.fileURLToPath` and `url.pathToFileURL` in Windows mode, so
Leffect ports those for file URLs too (decision 219).
