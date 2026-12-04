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
  returns an effect of the response and the cause to report, as v4's
  does, since a respondable's response is an effect, and the effect
  reads the abort flag from the request's state.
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

## 136. The router and multipart bodies

The router and the multipart modules have 51 names. 48 are built: the
3 left out are `HttpRouter.toWebHandler`, and `Multipart.makeChannel`
and `collectUint8Array`, which take or return a Channel (§136.4).

| Module | Names | Built |
|---|---|---|
| `HttpRouter` | 23 | 22 |
| `FindMyWay` | 2 | 2 |
| `Multipart` | 23 | 21 |
| `MultipartParser` | 3 | 3 |

### 136.1 HttpRouter

`leffect.http.httprouter`, exported as `HttpRouter`, follows
`http/HttpRouter.ts`. 22 of its 23 names are built. `HttpRouter` is the
service key, named `effect/http/HttpRouter`. A router holds one
FindMyWay tree (§136.2) and a set of global middleware. Routes and
middleware register themselves while the app's layer is built, and
the router then answers each request.

A route is a table: `method`, `path`, `handler` (an effect of a
response), `uninterruptible`, `redactedParams` and `prefix` (an
Option). `route(method, path, handler, options)` makes one: a handler
may be a response, an effect, or a function of the request. Method
`"*"` registers the route for FindMyWay's 35 methods. A path that ends
in `/*` also gets a fallback at the path without it, so `/x/*` answers
`/x`, as in v4.

For each request the router:
1. finds the route for the method and the URL; a HEAD that finds none
   tries GET, and a GET never tries HEAD;
2. without a route, fails with a RouteNotFound, a 404, whose
   description is `path parameter is longer than maxParamLength (N)`
   when a parameter was too long: `RouteNotFound (GET /u/abcd): path
   parameter is longer than maxParamLength (3)`;
3. cuts a prefixed route's prefix from the request's `url`, by
   segments;
4. provides `ParsedSearchParams` and `RouteContext`, named
   `effect/http/HttpRouter/RouteContext`, which holds `{ route, params
   }`, and records the redacted path for the logger;
5. sets the span attribute `http.route` when the tracer isn't the
   native one and the parent span is sampled;
6. runs the handler interruptible, unless the route is
   `uninterruptible`, as in v4.

The names:
- `make`, which reads `RouterConfig` once. `RouterConfig` is the
  reference named `effect/http/HttpRouter/RouterConfig`, holding
  FindMyWay's options.
- `add(method, path, handler, options)`, `addAll(routes, options)` and
  `use(f)` are layers that register routes. A duplicate or bad pattern
  dies when the layer is built: `Method 'GET' already declared for
  route '/dup'`. `layer` is a fresh router for each build, and
  `toHttpEffect(appLayer)` builds the app and returns its handler.
- `prefixPath(path, prefix)` and `prefixRoute(route, prefix)` prefix as
  v4 does, one trailing `/` of the prefix removed; a router's
  `prefixed(prefix)` member registers its routes under the prefix,
  outer prefixes first.
- `middleware(fn, options)` makes route middleware: a value whose
  `layer` publishes `fn` under its own key, and which applies to the
  routes registered where that layer is provided. Later layers wrap
  earlier ones, as in v4. v4 reads the stacks in the order the
  context's keys were added, so Leffect's Context keeps that order
  (decision 232, a change to M3's `context.lua`). `combine` joins two
  middleware values. With `{ global = true }`, the middleware wraps the
  whole handler, the matching included, so it runs for 404s too; the
  first added is the outermost.
- `cors(options)` is `HttpMiddleware.cors` as global middleware, so it
  answers a preflight before routing. `disableLogger` is route
  middleware that turns the logger off. `provideRequest(layer)` builds
  the layer once, when the router is built, and provides its services
  to the routes.
- `serve(appLayer, options)` serves the app through HttpServer, with
  `HttpMiddleware.logger` outermost unless `disableLogger`, a
  `routerConfig` that replaces the whole config, and the address logged
  unless `disableListenLog`.
- `params`, an effect of the matched route's params; it dies outside a
  route. `schemaPathParams(schema)` decodes them, and
  `schemaParams(schema)` decodes the query's parameters and the path's
  together, a path parameter winning. `schemaJson(schema)` decodes `{
  method, url, headers, cookies, pathParams, searchParams, body }`, and
  `schemaNoBody(schema)` the same without `body`.
- `RouteContext` and `RouterConfig`, above.

### 136.2 FindMyWay

`leffect.http.findmyway`, exported as `FindMyWay`, ports the copy of
find-my-way that v4 carries (MIT): a radix tree for each method.
Both names are built.

- `make(config)` returns a router with `on(method, path, handler)`,
  `all(path, handler)`, `find(method, path)` and `has(method, path)`.
  The defaults are `ignoreTrailingSlash`, `ignoreDuplicateSlashes`,
  `useSemicolonDelimiter` and `decodeStaticPath` true, `caseSensitive`
  false and `maxParamLength` 100. v4 lets a key set to `undefined`
  override a default; a Lua table can't hold nil, so an absent key
  gives the default.
- `strictConfig` is v4's: `caseSensitive` true, and
  `ignoreTrailingSlash`, `ignoreDuplicateSlashes`,
  `useSemicolonDelimiter` and `decodeStaticPath` false.
- `find` returns `{ handler, params, searchParams }`, or nil. `params`
  maps each parameter name to its decoded value, the wildcard under
  `"*"`. `searchParams` is the query, read as v4's fast query parser
  reads it: pairs split on `&`, `+` read as a space, a key without `=`
  given `""`, a repeated key giving a list, and a bad escape kept as
  it is.
- `has` ignores the root's `/`, as v4's does, so `has("GET", "/m")` is
  false for a route `/m`. HttpRouter doesn't use it.

Registration follows v4's rules: an optional `/:name?` only at the
end, registered with and without the parameter; `::` for a literal
`:`; a `*` only as the last character; a parameter name ending at `(`,
`-`, `.` or `/`; the duplicate check on the pattern without parameter
names, so `/u/:id` and `/u/:name` clash; and v4's messages: `Optional
Parameter needs to be the last parameter of the path`, `Wildcard must
be the last character in the route`, `Method 'GET' already declared
for route '/u/:'` and `Invalid regexp expression in "path"`.

Matching follows v4's rules: the static store, the single-parameter
store, then the tree walk with backtracking, the precedence static,
then constrained parameter (the longer static suffix first), then plain
parameter, then wildcard; `http://host` and `https://host` cut from the
front of a path; the path cut at `?`, `#` and, by default, `;`;
percent-decoding by `decodeURI` rules, with a parameter decoded once
more when it holds an escaped reserved character, and a bad escape
making the whole lookup miss; and `maxParamLength` counted in UTF-16
units of the decoded value, as JS counts it (decision 229).

Three parts of FindMyWay rest on JS's regular expressions, which Lua
lacks:
- **Constraints.** v4's `/:id(\d+)` takes a JS regex. Leffect takes a
  Lua pattern, as M11's `isPattern` does: `/:id(%d+)`. The pattern must
  match the whole decoded value; its own captures don't assign
  parameters, where v4's extra groups shift them. The closing
  parenthesis is found skipping the character after `%`, as v4 skips
  the one after `\` (decision 230).
- **Segments with several parts.** v4 compiles a segment such as
  `/:from-:to` or `/:name.png` to a regex. Leffect matches the same
  forms with a private matcher that keeps the regex's meaning: the
  first plain parameter takes as little as it can, a later plain
  parameter takes the separator before it or a run without that
  separator, and no parameter takes a line feed, a carriage return,
  U+2028 or U+2029, as JS's `.` doesn't. `/a-b-c` gives `from = "a-b"`
  and `to = "c"`, as in v4.
- **Case.** v4 lower-cases with JS's `toLowerCase`, which knows
  Unicode. Leffect lower-cases ASCII only (decision 231), so a route
  `/café` doesn't match `/CAFÉ`.

### 136.3 Multipart and MultipartParser

`leffect.http.multipart`, exported as `Multipart`, follows
`http/Multipart.ts`. 21 of its 23 names are built. A part is one of:
- a field, `{ _tag = "Field", key, contentType, value }`, its value
  the text of its bytes;
- a file, `{ _tag = "File", key, name, contentType, content,
  contentEffect }`, where `content` is a stream of byte strings and
  `contentEffect` the whole content, both reading the same body;
- a persisted file, `{ _tag = "PersistedFile", key, name, contentType,
  path }`, saved to a temporary file.

Each holds the key `TypeId`, `~effect/http/Multipart`.
- `isPart`, `isStreamPart`, `isField`, `isFile` (a streamed file only)
  and `isPersistedFile`.
- `MultipartError{ reason }`, whose message is the reason's tag:
  `FileTooLarge`, `FieldTooLarge`, `BodyTooLarge` or `TooManyParts`,
  each a 413, `InternalError`, a 500, or `Parse`, a 400.
  `MultipartErrorReason{ _tag, cause }` has the message `""`.
  `isMultipartError`.
- The references `MaxParts` (`effect/http/Multipart/MaxParts`, nil for
  no limit), `MaxFieldSize` (`effect/http/Multipart/MaxFieldSize`,
  10 MiB), `MaxFileSize` (`effect/http/Multipart/MaxFileSize`, which
  counts every byte of every part, its headers included, as in v4) and
  `FieldMimeTypes` (`effect/http/Multipart/FieldMimeTypes`: a part
  whose content type holds one of them is a field).
  `limitsServices(options)` gives a context with the limits that are
  set, `maxTotalSize` going to `HttpIncomingMessage.MaxBodySize`, and
  `makeConfig(headers)` reads them into the parser's config.
- `toPersisted(stream, writeFile)` saves the files of a stream of
  parts to a temporary directory that its scope removes, and returns a
  table: a field's first value is a string, a second makes a list, and
  files go in lists. A file named `""` is skipped. A file's name is the
  last 128 bytes of its base name, without splitting a character, or
  `file`, and a name used before in the same call gets `0-`, `1-` and
  so on in front.
- The schemas: `PersistedFileSchema`, which accepts persisted files and
  is built with `Schema.declare`; `FilesSchema`, a list of them; and
  `SingleFileSchema`, a list of exactly one, decoded to the file.
  `schemaPersisted(schema)` decodes a persisted table, and
  `schemaJson(schema, field)` parses one field's JSON (§133.1) and
  decodes it, failing with v4's `Expected a valid JSON string` at the
  field's path when the field isn't JSON (decision 238).

`leffect.http.multipartparser`, exported as `MultipartParser`, follows
`http/MultipartParser.ts`. All 3 names are built.
- `make(config)` returns a parser with `write(chunk)` and `end()`. It
  reports through `onField(info, value)`, `onFile(info)`, which returns
  a function that takes the file's chunks and then nil, `onError(error)`
  and `onDone()`. `info` holds `name`, `filename`, `contentType`,
  `contentTypeParameters`, `contentDisposition`,
  `contentDispositionParameters` and `headers`. The errors are
  `InvalidBoundary`, `BadHeaders`, `InvalidDisposition`,
  `ReachedLimit` (with `limit` `MaxParts`, `MaxTotalSize`,
  `MaxPartSize` or `MaxFieldSize`) and `EndNotReached`. The limits
  default as in v4: none, except a field's 1 MiB.
- `defaultIsFile(info)`: a part with a filename, `""` included, or with
  the content type `application/octet-stream`.
- `decodeField(info, bytes)` gives the field's text. Every charset is
  read as UTF-8, the bytes kept as they are (§125.4); v4 decodes the
  charsets `TextDecoder` knows, and reads only an unknown one as UTF-8.

The parser ports v4's `internal/multipart.ts`, with its boundary
search, its header parser and its limits. v4 reads `content-type` and
`content-disposition` with Unicode regular expressions; Leffect reads
them with a scanner for the same grammar, RFC 7230's tokens and quoted
strings, and RFC 8187's extended values.

The port keeps v4's edges. A header block that the next delimiter cuts
off carries its partial state into the next part's headers. When that
happens to the first part, the parser reports a field with no `info`,
so v4's part stream dies with a `TypeError` and Leffect's with Lua's
message. `\r\n--boundaryX` counts as a delimiter, and gives a field of
its own.

### 136.4 Left out

- **`HttpRouter.toWebHandler`**: it returns a Web handler.
- **`Multipart.makeChannel` and `collectUint8Array`**: they return and
  take Channels, which stay internal (§125.6). `Multipart` builds its
  streams of parts from MultipartParser directly, and a file's
  `contentEffect` covers `collectUint8Array`.
