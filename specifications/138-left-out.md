# Left out of M14

Part XIV (M14) of the [Leffect specifications](README.md).

## 138. Left out

M14 builds every module the user named. This section lists each v4
name it doesn't build, with the reason. A name is left out when it
needs a JS or Web type that Lua lacks, a module Leffect doesn't have,
or a capability luv lacks. Every other name of §125.3 is built.

| Modules | Names | Built | Left out |
|---|---|---|---|
| The root modules: FileSystem, Path, Terminal, Stdio, PlatformError, ByteSize | 75 | 71 | 4 |
| process | 20 | 20 | 0 |
| socket | 48 | 41 | 7 |
| net | 168 | 168 | 0 |
| http | 438 | 408 | 30 |
| All the named modules | 749 | 708 | 41 |
| Redacted and Runtime | 12 | 11 | 1 |
| `@effect/platform-node` | 123 | 43 | 80 |

### 138.1 The root modules

| Name | Reason |
|---|---|
| `ByteSize.CombinerMax`, `CombinerMin`, `ReducerSum` | Leffect has no Combiner or Reducer module. `max`, `min` and `sum` cover them. |
| `ByteSize.toBigInt` | Lua has no bigint (decision 208). `toNumber` covers it. |
| `Runtime.InterruptExitCode` | It is read from the annotations of a Cause's reasons, which Leffect's Cause doesn't have. |

Two pieces that aren't names are left out too:
- **The `File.read(buffer)` member.** It fills a buffer the caller
  owns, and Lua strings are immutable. `readAlloc` covers it (§127.4).
- **The `Redactable` and `ErrorReporter` modules**, which v4's HTTP
  modules use but the user didn't name. Redactable's protocol is the
  private `__redact` metamethod (§133.2). ErrorReporter sends a failure
  to the reporters a program installs, none by default, and v4's HTTP
  values mark the failures to skip with `ErrorReporter.ignore`. Leffect
  has no reporters, so it drops the marks; the logger logs failures as
  before.

### 138.2 socket

| Name | Reason |
|---|---|
| `Socket.toChannel`, `toChannelString`, `toChannelWith`, `makeChannel`, `makeWebSocketChannel` | They return Channels, which stay internal (§125.6). `reader`, `writer` and `toStream` cover them. |
| `Socket.fromTransformStream` | It takes Web streams. |
| `Socket.layerWebSocketConstructorGlobal` | It reads the global `WebSocket` of a browser or of Deno. `LuvSocket.layerWebSocketConstructor` takes its place (§137.8). |

### 138.3 http

| Names | Reason |
|---|---|
| `FetchHttpClient`: `Fetch`, `RequestInit`, `StreamBodyFallback`, `layer` | `fetch` is a Web API. LuvHttpClient is the transport (§137.11). |
| `HttpClientRequest.fromWeb`, `toWeb`, `toWebResult`; `HttpClientResponse.fromWeb`, `toWeb`; `HttpServerRequest.fromWeb`, `toWeb`, `toWebResult`; `HttpServerResponse.fileWeb`, `toWeb`, `fromWeb`; `HttpEffect.toWebHandlerWith`, `toWebHandler`, `toWebHandlerLayerWith`, `toWebHandlerLayer`, `fromWebHandler`; `HttpPlatform.compressionTransformWeb`, `makeCompressionWeb`; `HttpRouter.toWebHandler` | They take or make Web `Request`, `Response`, `File` or stream objects. |
| `HttpClientRequest.compressBody`, `HttpMiddleware.compression`, `HttpMiddleware.decompression` | They need zlib, which luv lacks (decision 247). |
| `HttpClientError.HttpClientErrorSchema` | It is built from `Schema.Error` and `Schema.Defect`, which M11 left out (§95). |
| `HttpServerRequest.upgradeChannel`, `Multipart.makeChannel`, `Multipart.collectUint8Array` | They return or take Channels. `upgrade`, Multipart's streams of parts and a file's `contentEffect` cover them. |

### 138.4 The Node modules

| Names | Reason |
|---|---|
| `NodeSocket.makeTls`, `makeTlsChannel`, `layerTls`; `NodeSocketServer.makeTls`, `layerTls` | luv has no TLS (decision 223). |
| `NodeSocket.makeNetChannel` | It returns a Channel. |
| `NodeDns.layerConfig`, `NodeHttpServer.layerConfig` | They read a Config, and Leffect has none. |
| The 14 undici and fetch names of `NodeHttpClient` | They are Node's other two transports. LuvHttpClient is its node:http transport (§137.11). |
| `NodeHttpServer.makeHandler`, `makeUpgradeHandler` | They adapt Node's request and response objects, which LuvHttpServer doesn't have. |
| `NodeHttpIncomingMessage` (1), `NodeHttpServerRequest` (2), `NodeMultipart` (3), `NodeMultipartParser` (3) | They wrap Node's `http` and stream types. §137.11 and §136.3 read the bytes themselves. |
| `NodeClusterHttp` (3), `NodeClusterSocket` (5) | Effect's cluster modules, outside the modules the user named. |
| `NodeCrypto` (10) | Crypto, which luv lacks and the user didn't name. |
| `NodeRedis` (3) | A Redis client. |
| `NodeWorker` (2), `NodeWorkerRunner` (1) | Worker threads. |
| `NodeWS` (9) | It re-exports the `ws` package. §137.8 writes its own WebSocket. |
| `NodeSink` (3), `NodeStream` (11) | Adapters for Node's stream types. Each luv layer reads and writes luv's handles itself. |
