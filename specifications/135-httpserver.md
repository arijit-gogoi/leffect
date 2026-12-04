# HTTP: the server and the router

Part XIV (M14) of the [Leffect specifications](README.md).

## 135. The server

The server follows v4's nine server modules, with 116 names. 100 are
built. The 16 left out are the Web conversions and handlers, the zlib
names and `upgradeChannel` (§135.9). The server on luv,
`LuvHttpServer`, is §137.11.

| Module | Names | Built |
|---|---|---|
| `HttpServer` | 11 | 11 |
| `HttpServerRequest` | 20 | 16 |
| `HttpServerResponse` | 37 | 34 |
| `HttpServerError` | 11 | 11 |
| `HttpServerRespondable` | 5 | 5 |
| `HttpEffect` | 11 | 6 |
| `HttpMiddleware` | 14 | 12 |
| `HttpPlatform` | 5 | 3 |
| `HttpStaticServer` | 2 | 2 |

### 135.1 HttpServer

`leffect.http.httpserver`, exported as `HttpServer`, follows
`http/HttpServer.ts`. All 11 names are built. `HttpServer` is the
service key, named `effect/http/HttpServer`. A server has two members:
`serve(app, middleware)`, an effect that installs the app until the
calling scope closes, and `address`, a NetAddress (§132.3). An app is
an effect of an HttpServerResponse that may read `HttpServerRequest`
and `Scope`. Each request runs on its own fiber, with its own scope, as
§135.5 says.

- `make(options)` returns the options as they are, as in v4.
- `serve(app, middleware)` is a layer that keeps the app installed
  while it lives; `serveEffect(app, middleware)` is the effect, bound
  by the caller's scope.
- `formatAddress(address)` is `NetAddress.formatUrlUnsafe` (§132.3):
  `http://127.0.0.1:3000`, with port 80 dropped, IPv6 in brackets, and
  `unix:///tmp/s.sock` for a socket path. A scoped IPv6 address raises
  `scoped IPv6 addresses are not supported by WHATWG URLs`.
  `addressFormattedWith(f)` passes `f` the server's formatted address.
- `logAddress` logs `Listening on <address>` at Info, and
  `withLogAddress(layer)` logs it once, when the layer is built.
- `makeTestClient` is an HttpClient whose requests go to the server's
  origin, with `0.0.0.0` and `::` replaced by `127.0.0.1`. A socket path
  dies with `HttpServer.layerTestClient: UnixPathAddress not
  supported`. `layerTestClient` provides it.
- `layerServices` merges `HttpPlatform.layer`, `Path.layer` and
  `Etag.layerWeak`, over `FileSystem.layerNoop({})`, as in v4.

### 135.2 HttpServerRequest

`leffect.http.httpserverrequest`, exported as `HttpServerRequest`,
follows `http/HttpServerRequest.ts`. 16 of its 20 names are built.
`HttpServerRequest` is the service key, named
`effect/http/HttpServerRequest`, that holds the current request.

A request is an incoming message (§133.9) with v4's members:
- `url`, the path and the query, without scheme or host. A request
  target in absolute form gives its path and query, and sets the `host`
  header from it.
- `originalUrl`, as received: `scheme://host` followed by `url` when
  `url` starts with `/` and the request has a host, else the target as
  it came, so an HTTP/1.0 request without `Host` gives `/echo`.
- `method`, as received, upper case, not limited to HttpMethod's names.
- `cookies`, read from the `cookie` header once: the first value of a
  name wins, quotes are removed, and values are percent-decoded.
- `multipart`, the parts with their files saved to temporary files,
  read once, and `multipartStream`, the parts as a stream (§136.3).
- `upgrade`, which is `upgradeWith({})`, and `upgradeWith(options)`,
  which give a Socket (§137.11). A request that isn't an upgrade fails
  with a RequestParseError, `not an upgradeable ServerRequest`, as
  v4's Node server writes it.
- `peerAddress`, the transport's peer, which `xForwardedHeaders` keeps
  when it replaces `remoteAddress`; `protocol`, nil unless `modify` set
  it; `source`, the host's connection object.
- `modify(options)`, a new request over the same source, with its own
  body caches. `remoteAddress` changes only when the key is present.
- The body members of §133.9, read as v4's Node server reads them:
  `arrayBuffer` and `text` once, kept, under `MaxBodySize`; `json` of an
  empty body gives nil; `stream` once, not kept. The first read of the
  body sends a pending `100 Continue` (§137.11). A body longer than
  `MaxBodySize` fails with a RequestParseError whose reason is
  `BodyTooLarge`, so a 413; a parse error fails with reason `Parse`, a
  400.

The module's functions:
- `MaxBodySize`, the reference of §133.9.
- `ParsedSearchParams`, the service key named
  `effect/http/ParsedSearchParams`, which `searchParamsParser` and the
  router provide. `searchParamsFromURL(url)` reads a URL's query into a
  table: one value gives a string, a repeated name a list in order, and
  a name without `=` gives `""`.
- `schemaCookies`, `schemaHeaders`, `schemaSearchParams` and
  `schemaBodyJson` decode a part of the request with a schema;
  `schemaBodyUrlParams` reads the form encoding as §134.3 says.
- `schemaBodyForm(schema)` reads multipart when the `content-type`
  holds `multipart/form-data` in any case, through
  `Multipart.schemaPersisted`, and the form encoding otherwise.
  `schemaBodyMultipart` reads multipart only. `schemaBodyFormJson(schema,
  field)` decodes one field's JSON: v4 builds it from
  `Schema.JsonFromUrlParamsField`, which M11 left out, so Leffect parses
  the field (§133.1) and decodes the value (decision 238).
- `fromClientRequest(request)` makes a server request of a client
  request, and `toClientRequest(request)` the reverse. `toURL(request)`
  gives an Option of the URL, its base `protocol://host` from the `host`
  header, else `localhost`, and its protocol from `protocol`, else
  `https` when `originalUrl` starts with `https:`, else `http`. A `url`
  that starts with `//` stays a path, as in v4.
- `TypeId`.

### 135.3 HttpServerResponse

`leffect.http.httpserverresponse`, exported as `HttpServerResponse`,
follows `http/HttpServerResponse.ts`. 34 of its 37 names are built.

A response is immutable: `{ status, statusText, headers, cookies, body
}`, where `headers` are Headers (§133.4), `cookies` a Cookies value
that the host writes as `set-cookie` headers, and `body` an HttpBody
(§133.8). Every function that takes a response first is also its
method. The headers own their names: a body's `content-type` and
`content-length` only fill names the headers lack, so `setHeader` wins
over the body, and `removeHeader` can't remove a name the body
declares, as in v4.

- **Constructors.** `empty` (204 by default, headers only from the
  options), `redirect(location)` (302 by default, the options' headers
  after `location`), `text` (200, `text/plain`, the length in bytes),
  `html` (a string, or a template, its text parts then its values,
  decision 210, through `Template.make`, with values written as they
  are, not escaped, as in v4), `htmlStream` (a template through
  `Template.stream`), `json` (an effect, failing with HttpBodyError
  where JSON can't be written) and `jsonUnsafe` (`application/json`),
  `schemaJson(schema)`, `urlParams` (`application/x-www-form-urlencoded`,
  a list repeating its name), `uint8Array`
  (`application/octet-stream`), `raw` (no content type and no headers
  of its own), `formData` (the host writes the multipart type),
  `stream` (`application/octet-stream`, a length only when given) and
  `file(path, options)`, an effect through HttpPlatform (§135.7).
  Each takes v4's options: `status`, `statusText`, `headers`,
  `cookies`, `contentType` and `contentLength`.
- **Headers and status.** `setHeader`, `setHeaders`, `removeHeader`,
  `setStatus` (which keeps `statusText` unless given one; no check of
  the status) and `omitsBody` (true for 204, 205 and 304).
- **Bodies.** `setBody` sets or removes the content headers from the
  new body, and `setBodyKeepHeaders` keeps the old headers.
- **Cookies.** `setCookie` and `setCookies` return effects that fail
  with CookiesError (§133.5); `setCookieUnsafe` and `setCookiesUnsafe`
  raise. `expireCookie` and `expireCookieUnsafe`, `removeCookie`,
  `replaceCookies`, `updateCookies` and `mergeCookies`.
- **The client's types.** `toClientResponse(response, request)` makes a
  client response (§134.3) of a server response; its `upgrade` fails
  with a StatusCodeError, `a server response has no connection to hand
  over`. `fromClientResponse(response)` makes a server response of a
  client response, its `set-cookie` header moved into its cookies, and
  its body a stream.
- `isHttpServerResponse`. A response's `toJSON` is `{ _id =
  "HttpServerResponse", status, statusText, headers, cookies, body }`,
  with the headers redacted and `statusText` absent when nil.

### 135.4 HttpServerError and HttpServerRespondable

`leffect.http.httpservererror`, exported as `HttpServerError`, follows
`http/HttpServerError.ts`. All 11 names are built. An HttpServerError
is `{ _tag = "HttpServerError", reason }`. Its `message` is the
reason's, and its `request` and `response` come from the reason, as in
§134.4. The reasons hold `request`, `description` and `cause`, and each
picks the status of the response its failure gives:
- `RequestParseError`: 413 when its reason is `BodyTooLarge`, else
  400;
- `RouteNotFound`: 404;
- `InternalError`: 500;
- `ResponseError`, which also holds `response`: 500.

A reason's message is `<Tag> (<METHOD> <path>)`, then `: <description>`
when there is one: `RequestParseError (GET /a/b): bad`, `RouteNotFound
(GET /a/b)`. A ResponseError puts the status first: `ResponseError (500
GET /a/b): d`. `ServeError{ cause }` is a failure to listen, and its
message is `""`, as in v4. `isHttpServerError` is the guard.

**ClientAbort.** v4 interrupts a request whose client went away, and
marks the interrupt with an annotation, so `causeResponse` can tell a
client abort from a server interrupt, and give the first a 499 and the
second a 503. Leffect's Interrupt reason has no annotations. The host
sets a flag in the request's state before it interrupts the fiber, and
`causeResponse` reads it there (decision 243). `ClientAbort`, the
service key named `effect/http/HttpServerError/ClientAbort`, keeps
v4's name, without its `annotation`, which has nothing to annotate.

**Turning a cause into a response.**
- `causeResponse(cause)` walks the reasons in order, as v4 does. A Fail
  gives `toResponseOrElse(error, 500)` and stays in the cause. A Die
  whose defect is a response gives that response, and leaves the cause.
  Another Die gives `toResponseOrElseDefect(defect, 500)` and stays. An
  Interrupt gives 499 for a client abort, else 503, and stays only
  while no Fail or Die came before it. The last Fail or Die wins. It
  returns the response and the cause to report.
- `causeResponseStripped(cause)` takes the last Die whose defect is a
  response, else 500, and returns it with the rest of the cause, an
  Option. It ignores Fail reasons, as in v4.
- `exitResponse(exit)` is the value of a success, and
  `causeResponseStripped`'s response for a failure, so a failure with a
  404 response gives 500, as in v4.

`leffect.http.httpserverrespondable`, exported as
`HttpServerRespondable`, follows `http/HttpServerRespondable.ts`. All 5
names are built. A respondable value has a method under the string key
`symbol`, `~effect/http/HttpServerRespondable`, that returns an effect
of a response. The error reasons are respondable, and a response is its
own response.
- `isRespondable`, and `toResponse(value)`, which dies when the method
  fails.
- `toResponseOrElse(value, orElse)`: a response, a respondable's
  response, 400 for a SchemaError (§96), 404 for a
  `NoSuchElementError`, else `orElse`. It is used for failures.
- `toResponseOrElseDefect(value, orElse)`: a response or a
  respondable's response, else `orElse`. It is used for defects.

### 135.5 HttpEffect

`leffect.http.httpeffect`, exported as `HttpEffect`, follows
`http/HttpEffect.ts`. 6 of its 11 names are built.

**`toHandled(app, handleResponse, middleware)`** is the engine every
host runs for a request. It enters uninterruptible mode, makes a
request scope, and provides it with the request's state: the
pre-response handlers, the logger flag, the redacted names and the
redacted path, under the private key
`effect/http/HttpEffect/CurrentRequestState`. Then it runs the app,
turns a failure into a response with `causeResponse`, runs the
pre-response handlers, calls the host's `handleResponse(request,
response)`, and closes the scope. A handler is uninterruptible unless
it opts in with `Effect.interruptible`, as in v4, so a client abort
during the default handler lets it finish.

v4 pushes the request as a continuation frame onto the fiber's stack.
Leffect builds the same steps from Effect's combinators, so the run
loop doesn't change (decision 242). The result keeps v4's two paths:
- With no middleware, and the native tracer or tracing off, no server
  span is made. A failing pre-response handler then sends nothing, as
  v4's fast path does.
- Otherwise the app runs under the middleware, and a failing
  pre-response handler gives a 500.

The names:
- `toHandled`.
- `scopeDisableClose(scope)` keeps `toHandled` from closing the scope;
  the host must close it. `scopeTransferToStream(response)` moves the
  close to the end of a stream body: the scope closes when both the body
  and the request are done. Other bodies are returned as they are.
- `appendPreResponseHandler(handler)` and
  `appendPreResponseHandlerUnsafe(handler)` add a handler, run after
  the earlier ones; outside `toHandled` they do nothing, as in v4.
  `withPreResponseHandler(effect, handler)` adds it, then runs the
  effect. Handlers run for error responses too.

### 135.6 HttpMiddleware

`leffect.http.httpmiddleware`, exported as `HttpMiddleware`, follows
`http/HttpMiddleware.ts`. 12 of its 14 names are built. A middleware is
a function from app to app; `make` returns it as it is.

- `logger(app)` logs `Sent HTTP response` at Info, under the log span
  `http.span`, with the annotations `http.method`, `http.url` (the
  redacted path, else the URL without query and fragment) and
  `http.status`. On a failure it logs the cause. `withLoggerDisabled`
  turns it off for the current request.
- `tracer(app)` opens a server span named by `SpanNameGenerator`, its
  parent read from the request's trace headers (§133.10), with v4's
  attributes: `http.request.method`, `url.full`, `url.path`,
  `url.query`, `url.scheme`, `server.address`, `server.port`,
  `user_agent.original`, the request headers that `TracerHeaderFilter`
  keeps, `client.address`, `http.response.status_code` and the
  response headers. With the native tracer, a successful request
  records no attributes, as in v4. `isTracerDisabledUnsafe(fiber,
  request)` reads the tracer flag and `TracerDisabledWhen`.
- The references: `TracerDisabledWhen`
  (`effect/http/HttpMiddleware/TracerDisabledWhen`), `SpanNameGenerator`
  (`@effect/platform/HttpMiddleware/SpanNameGenerator`, v4's old
  prefix kept), and `TracerHeaderFilter`
  (`effect/http/HttpMiddleware/TracerHeaderFilter`).
  `layerTracerDisabledForUrls(urls)` disables tracing for requests
  whose `url`, query included, is in the list.
- `xForwardedHeaders(options)` trusts the proxies of
  `options.trustedProxies`, a list of networks (§132.5) or a function
  of an address. When the peer is a trusted IP, it walks
  `x-forwarded-for` from the right and skips trusted entries, but not
  the first. The address it stops at becomes `remoteAddress`, in its
  canonical form, without brackets or port. An entry that isn't an IP
  stops the walk and leaves the request as it was. `x-forwarded-host`
  and `x-forwarded-proto` apply only with one entry for each entry of
  `x-forwarded-for`, taken at the same index; the host must be a host
  name or an IP with an optional port, and the protocol, lower-cased,
  `http` or `https`. `peerAddress` keeps the transport's peer.
- `searchParamsParser(app)` provides ParsedSearchParams from
  `originalUrl`. A relative `originalUrl` dies, so a 500, as in v4.
- `cors(options)` answers CORS with v4's defaults and headers: `*`
  without origins; one configured origin always, with `vary: Origin`;
  several origins or a predicate, the matching origin echoed; an
  `OPTIONS` request gets 204 at once, with
  `access-control-allow-methods: GET, HEAD, PUT, PATCH, POST, DELETE`
  and the requested headers, an empty
  `access-control-allow-headers` when none were requested;
  `allowedHeaders` and `exposedHeaders` joined with `,`, no space;
  `access-control-max-age` only when not 0.

### 135.7 HttpPlatform

`leffect.http.httpplatform`, exported as `HttpPlatform`, follows
`http/HttpPlatform.ts`. 3 of its 5 names are built. `HttpPlatform` is
the service key, named `effect/http/HttpPlatform`. A platform has v4's
members `platform`, a name, `fileResponse(path, options)` and
`compression`. v4's `fileWebResponse` takes a Web `File`, so a
platform has none.

- `make(impl)` builds a platform from a host's raw file response.
  `fileResponse` stats the file, adds `etag` from `Etag.Generator`
  and `last-modified` as an HTTP date, and clamps `offset` and
  `bytesToRead` to the file. A bad ByteSize fails with a BadArgument,
  module `HttpPlatform`, method `fileResponse`: `Invalid <field>:
  <input>`, or `<field> exceeds the safe integer range: <value>`.
- `layer` is the platform v4 calls `web`: a stream body through
  FileSystem, the content type from the headers or Mime (default
  `application/octet-stream`), and weak ETags.
- `compression` holds no algorithms, because luv has no zlib, and the
  compression names are left out (decision 252).

### 135.8 HttpStaticServer

`leffect.http.httpstaticserver`, exported as `HttpStaticServer`,
follows `http/HttpStaticServer.ts`. Both names are built.
`make(options)` is an app that serves the files under `options.root`,
resolved once:
- A request path can't leave the root. A file is served with its
  content type from v4's own table (`html` is `text/html;
  charset=utf-8`, an unknown extension `application/octet-stream`),
  merged with `options.mimeTypes` by lower-case extension,
  `accept-ranges: bytes`, `cache-control` when given, and the
  platform's `etag` and `last-modified`.
- It evaluates the RFC 9110 conditions, `If-Match`, `If-None-Match`,
  `If-Modified-Since`, `If-Unmodified-Since` and `If-Range`, as v4
  does, for every method, and serves one byte range for a GET:
  `content-range: bytes 2-5/20`, or `bytes */20` when it can't. A 304
  keeps `cache-control`, `content-location`, `date`, `etag`, `expires`,
  `last-modified` and `vary`.
- A directory without its trailing slash gets a 301 to the path with
  the slash; with it, its index file, `index.html` unless `index` is
  set. With `spa = true`, a missing path without an extension, whose
  `Accept` holds `text/html`, gets the index. A missing file is a 404,
  and another stat error a 500.

`layer(options)` mounts the app as `GET /*` on the HttpRouter, or under
`options.prefix`, with its errors turned into responses.

### 135.9 Left out

- **The Web glue.** `HttpEffect.toWebHandlerWith`, `toWebHandler`,
  `toWebHandlerLayerWith`, `toWebHandlerLayer` and `fromWebHandler`;
  `HttpServerRequest.fromWeb`, `toWeb` and `toWebResult`;
  `HttpServerResponse.fileWeb`, `toWeb` and `fromWeb`; and
  `HttpPlatform.compressionTransformWeb` and `makeCompressionWeb`. They
  take or make Web `Request`, `Response`, `File` or stream objects.
- **zlib.** `HttpMiddleware.compression` and `decompression` (decision
  247).
- **`HttpServerRequest.upgradeChannel`**: it returns a Channel, which
  stays internal (§125.6). `upgrade` covers it.
