# socket: Socket, SocketServer and DatagramSocket

Part XIV (M14) of the [Leffect specifications](README.md).

## 131. socket

`leffect.socket` follows `effect/socket`. Its three modules have 48
names. M14 builds 41, and leaves out 7 that need Channel or Web streams
(§131.6). The luv implementations port `NodeSocket.ts`,
`NodeSocketServer.ts` and `NodeDatagramSocket.ts` (§137.7 to §137.9).

### 131.1 The Socket model

`leffect.socket.socket`, exported as `Socket`, follows
`socket/Socket.ts`. A socket is a service with two scoped effects
(lines 105 to 148):
- `reader` opens a connection in the current scope and returns
  `{ pull, upgrade }`. `pull` waits for the next chunk, a list of one or
  more pieces of bytes, and fails with a `SocketError` when the
  connection ends: a clean end is a `SocketCloseError` with code 1000.
  `upgrade(options)` turns the connection into TLS.
- `writer` returns `{ write, writeAll }`. `write(piece)` sends bytes,
  or, given a `CloseEvent`, closes the connection. `writeAll(list)`
  sends several pieces. A write before a reader has opened waits for
  one.

Running `reader` again connects again: v4's sockets reconnect unless
`disableReconnects` is set, and a server's sockets set it (lines 983 to
1255). When the reader's scope closes, the connection closes, and a
pending `pull` fails with code 1006.

| Name | Behavior |
|---|---|
| `Socket` | The key. |
| `TypeId`, `isSocket(u)` | The TypeId field, and its guard (lines 38 to 47). |
| `make({ reader, writer })` | A socket (line 196). |
| `readerBytes(socket)` | `reader`, with its pieces as bytes. Pieces are already strings, so this is `reader` (lines 221 to 241). |
| `readerString(socket, encoding)` | `reader`, with its pieces as text, under the encoding rule of §125.4 (lines 265 to 300). |
| `toStream(socket)` | A Stream of the bytes the socket reads (line 758). |
| `CloseEvent(code, reason)` | `{ code, reason }`, code default 1000, with its TypeId field; its text is `code: reason`, or `code` (lines 312 to 337). |
| `isCloseEvent(u)` | Its guard. |

The errors (lines 355 to 572): `SocketError{ reason }`, `_tag`
`"SocketError"`, with `message` its reason's, and `cause` its reason's
cause. The reasons:

| Reason | Fields | `message` |
|---|---|---|
| `SocketReadError` | `cause` | `An error occurred during Read` |
| `SocketWriteError` | `cause` | `An error occurred during Write` |
| `SocketOpenError` | `kind` (`"Unknown"` or `"Timeout"`), `cause` | `timeout waiting for "open"`, or `An error occurred during Open` |
| `SocketUpgradeError` | `cause` (optional) | `Socket does not support TLS upgrade` without a cause, else `An error occurred during TLS upgrade` |
| `SocketCloseError` | `code`, `closeReason` | `code: closeReason`, or `code` |

`SocketErrorTypeId` and `isSocketError(u)` are the error's TypeId and
guard. `SocketErrorReason` is a Schema union of the five reasons, each a
`Schema.declare` on its tag (§88), since Leffect's errors are tagged
tables, not Schema classes.

**No TLS.** luv has none, so every reader's `upgrade` fails with a
`SocketUpgradeError` without a cause, which is v4's
`SocketUpgradeError.unsupported` (line 461, decision 223).

### 131.2 WebSockets

A WebSocket socket is built on a value that acts as a browser's
`WebSocket`: `readyState`, `addEventListener(type, listener, options)`,
`removeEventListener`, `close(code, reason)` and `send(data)` (lines
793 to 829). Leffect's luv layer provides such a value, written in Lua
(§137.8).

| Name | Behavior |
|---|---|
| `WebSocket` | A key whose service is that value (line 876). A WebSocket server adds each connection's value to its handler's context. |
| `WebSocketConstructor` | A key whose service is `function(url, options)` returning that value (line 888). |
| `makeWebSocket(url, options)` | A socket that connects to `url`, a string or an effect of one, through the `WebSocketConstructor` (lines 920 to 943). `options`: `openTimeout` (default 10 seconds), `protocols`, `headers`, `highWaterMark`. Its scope's end closes the connection with code 1000. |
| `fromWebSocket(acquire, options)` | A socket from an effect that acquires the value (lines 983 to 1255): it waits for `open`, buffers messages, and pauses the connection past `highWaterMark` bytes (64 KiB when the value can pause; otherwise it fails the read past that mark and closes with 1008, `Inbound message buffer limit exceeded`). A `close` event fails the read with its code, or 1006. |
| `layerWebSocket(url, options)` | A layer of `makeWebSocket`'s socket (line 1298). |

### 131.3 SocketServer

`leffect.socket.socketserver`, exported as `SocketServer`, follows
`socket/SocketServer.ts`. All 5 names are built.

The key `SocketServer` holds `{ address, run }` (lines 27 to 32).
`address` is the bound address, a `NetAddress.SocketAddress` (§132).
`run(handler)` serves: it calls `handler(socket)` for each connection,
each in its own fiber, and runs until interrupted. A handler's failure
is logged as `Unhandled error in SocketServer`, and doesn't stop the
server.

`SocketServerError{ reason }` has the reasons
`SocketServerOpenError{ cause }`, message `Open`, and
`SocketServerUnknownError{ cause }`, message `Unknown`. `ErrorTypeId`
is the error's TypeId (lines 41 to 127).

### 131.4 DatagramSocket

`leffect.socket.datagramsocket`, exported as `DatagramSocket`, follows
`socket/DatagramSocket.ts`. All 13 names are built. A datagram socket
sends and receives UDP datagrams (lines 77 to 212):
- `reader` binds the socket in the current scope, and returns
  `{ pull, address, dropped, joinMulticast }`. `pull` waits for one or
  more datagrams, each `{ payload, address }`, where `address` is the
  sender's `NetAddress.InetAddress` (§132). `address` is the bound
  address. `dropped()` counts the datagrams the buffer dropped.
  `joinMulticast{ group, interface, source }` joins a group for the
  current scope.
- `writer` returns `{ write, writeAll }`. An outgoing datagram is
  `{ payload, address }`, where `address` is an `InetAddress`, or a
  received datagram to reply to, or nothing on a connected socket.
- Only one reader is open at a time; another waits for it to close.
  Writes wait until a reader is open.
- The receive buffer holds `capacity` datagrams, default 1024. When it
  is full, the `"dropping"` strategy (the default) drops new datagrams,
  and `"sliding"` drops the oldest. A capacity that isn't a positive
  integer raises `DatagramSocket receive buffer capacity must be a
  positive integer, received x` (line 523).

The errors (lines 322 to 478): `DatagramSocketError{ reason }`, with
`DatagramSocketErrorTypeId` and `isDatagramSocketError`. The reasons are
`DatagramSocketOpenError{ kind, cause }` (kinds `AddressInUse`,
`AddressNotAvailable`, `PermissionDenied`, `Unknown`),
`DatagramSocketReadError{ kind, cause }` and
`DatagramSocketWriteError{ kind, address, cause }` (kinds
`MessageTooLarge`, `Unreachable`, `ConnectionRefused`,
`PermissionDenied`, `Unknown`), `DatagramSocketClosedError`, and
`DatagramSocketUnsupportedError{ capability, runtime }`, whose message
is `runtime does not support capability`. `DatagramSocketErrorReason`
is their Schema union, built as `SocketErrorReason` is.

`DatagramSocket.make({ reader, writer })` builds the service, and
`makeFromBackingSocket(open, options)` builds it on a host's socket
(lines 513 to 905): `open(events)` returns a backing socket
`{ address, scopeIds, peer, connected, send, sendMany, joinMulticast,
close }`, and calls `events.onPacket(payload, host, port)`,
`onReadError(error)`, `onError(error)` and `onClose()`. Leffect ports
its buffer, wake and close rules as they are; the luv layer supplies
the backing socket (§137.9).

### 131.5 Lua points

- Pieces are strings. v4's `readerBytes` encodes string pieces to
  bytes, and `readerString` decodes byte pieces; in Lua both pass the
  pieces through.
- A WebSocket message is a string. A binary and a text message both
  arrive as strings; the luv value sends a string as a text message, as
  a browser's `send` does, and v4's binary sends have no separate Lua
  form (§137.8).

### 131.6 Left out

- `toChannel`, `toChannelString`, `toChannelWith`, `makeChannel` and
  `makeWebSocketChannel` return Channels, which stay internal
  (§125.6). `reader`, `writer` and `toStream` cover them.
- `fromTransformStream` takes Web streams, which Lua lacks.
- `layerWebSocketConstructorGlobal` uses the global `WebSocket` of a
  browser or of Deno. `LuvSocket.layerWebSocketConstructor` takes its
  place (§137.8).
