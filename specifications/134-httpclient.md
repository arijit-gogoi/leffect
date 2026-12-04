# HTTP: the client

Part XIV (M14) of the [Leffect specifications](README.md).

## 134. The client

The client follows v4's five client modules, with 122 names. 111 are
built. The 11 left out are `FetchHttpClient`'s 4 names, the 5 Web
conversions, `compressBody` and `HttpClientErrorSchema` (§134.5). The
transport on luv, `LuvHttpClient`, is §137.11.

| Module | Names | Built |
|---|---|---|
| `HttpClient` | 45 | 45 |
| `HttpClientRequest` | 50 | 46 |
| `HttpClientResponse` | 12 | 10 |
| `HttpClientError` | 11 | 10 |
| `FetchHttpClient` | 4 | 0 |

### 134.1 HttpClient

`leffect.http.httpclient`, exported as `HttpClient`, follows
`http/HttpClient.ts`. `HttpClient` is the service key, named
`effect/HttpClient`.

**The client value.** A client is a table with two functions, as in v4:
`preprocess(request)`, an effect of the request, and
`postprocess(requestEffect)`, which takes that effect and returns an
effect of the response. Its members are `execute(request)`, which is
`postprocess(preprocess(request))`, and `get`, `query`, `head`, `post`,
`patch`, `put`, `del`, `options` and `trace`, each `(url, options)`. As
in v4, `trace` is a member only, with no module function. The module's
combinators are also methods of a client, so a chain reads
`client:mapRequest(f):filterStatusOk()` (decision 251).

**The accessors.** `execute`, `get`, `query`, `head`, `post`, `patch`,
`put`, `del` and `options` read the client from the context and call
it. Options are applied after the method and the URL, so
`options.method` and `options.url` win, as in v4.

**`make(f)`** turns a transport into a client. `f(request, url, signal,
fiber)` returns an effect of a response. Its preprocess is
`Effect.succeed`. Each execute, `make`:
1. reads the request scope set by `withScope` and
   `UrlParams.CurrentRedactedNames`;
2. builds the URL with `Url.make(request.url, request.urlParams,
   request.hash)` (§133.3), and fails with `InvalidUrlError{ request,
   cause }` when it can't, so a relative URL fails;
3. makes one abort signal; under `withScope`, it first adds the abort
   to that scope;
4. runs the transport inside `uninterruptibleMask`, restored, and
   tracks the response it gets. When the transport fails with an
   interrupt in its cause, it aborts. Each HttpClientError in the
   cause gets the redacted names (`addFailureRedactedNames`).

v4 passes the transport an `AbortSignal`. Leffect passes a private
signal of the same use: `signal.aborted` is a boolean, and
`signal:onAbort(fn)` registers `fn`, runs it once on the abort, and
returns a function that removes it (decision 249).

**Responses.** Without `withScope`, `make` wraps a response so that a
body read aborts the request when it is interrupted, and `stream`
aborts it when the stream ends. A transport ignores an abort that
comes after the body is complete. v4 also aborts a response that no
one reads: when it is garbage collected, through
`FinalizationRegistry`, or after 5000 ms where the runtime lacks one.
Leffect always takes the second path: a response whose body isn't read
within 5000 ms is aborted, and reading any body member cancels that
timer (decision 250). A transport cancels its timers when its layer
closes. Under `withScope`, responses aren't wrapped, and closing the
scope aborts every request sent during the execute, every redirect and
every retry included. The innermost `withScope` wins.

**Tracing.** Each request gets a client span, named by
`SpanNameGenerator` (the method, by default), with no span when
`References.TracerEnabled` is false, `Tracer.DisablePropagation` is
true, or `TracerDisabledWhen(request)` is true. The attributes come in
v4's order: `http.request.method`, `url.full` (the URL redacted with
`UrlParams.redactUrl`, under the redacted names and the names of
Redacted parameters), `url.path`, `url.query` (when not empty, without
its `?`), `url.scheme`, `server.address` (without IPv6 brackets) and
`server.port` (the URL's port, else 80 or 443 by scheme). Then come the
request headers that `TracerHeaderFilter` keeps, as
`http.request.header.<name>`, with a redacted name's value written
`<redacted>`. A response adds `http.response.status_code` and its
headers. A status from 400 to 599 sets `error.type` to the status and
ends the span with the failure of a StatusCodeError. When
`TracerPropagationEnabled` is true, the default, the request gets `b3`
and `traceparent` headers (§133.10).

**The combinators.** Each returns a new client, and is also a method of
a client:
- `transformResponse(client, f)` wraps the whole effect, preprocessing
  included, so a retry inside it runs preprocessing again, as in v4.
  `catch`, `catchTag`, `catchTags`, `filterOrElse`, `filterOrFail`,
  `filterStatus`, `filterStatusOk`, `retry`, `retryTransient`, `tap`,
  `tapError`, `withScope` and `layerMergedContext` are built on it.
- `transform(client, f)` runs after preprocessing, once, and `f` gets
  the final request. `timeout`, `withRateLimiter` and
  `withCircuitBreaker` are built on it.
- `mapRequest`, `mapRequestEffect` and `tapRequest` run after the
  existing preprocessing; `mapRequestInput` and `mapRequestInputEffect`
  run before it.
- `makeWith(postprocess, preprocess)`, postprocess first, as in v4.
- `filterStatus` fails with a StatusCodeError described `invalid status
  code`, and `filterStatusOk` with `non 2xx status code`.
- `retryTransient(client, options)` retries while the response is
  transient and while the error is transient, the repeat inside the
  retry, as in v4. `retryOn` defaults to `errors-and-responses`, and
  `schedule` to `Schedule.forever`. Each delay is at least the
  response's `retry-after`, read as seconds or an HTTP date, and at
  least 1 ms.
- `isTransientResponse(response)` is true for 408, 429, 500, 502, 503
  and 504. `isTransientError(error)` is true for a `TimeoutError`, a
  TransportError, and a StatusCodeError of a transient response.
- `timeout(client, duration)` fails, when the time runs out, with a
  TransportError whose cause is `Cause.TimeoutError("Operation timed
  out after <d>")` and whose description is `timed out after <d>`,
  where `<d>` is `Duration.format` of the duration: `Transport: timed
  out after 1s 500ms (GET http://a.test/x)`.
- `withCookiesRef(client, ref)` sets the `cookie` header from the
  cookies that match `request.url`, replacing the header the request
  had, and merges each response's cookies into the Ref, with the time
  from the fiber's Clock.
- `followRedirects(client, maxRedirects)` follows a 3xx response that
  has a `location` header, up to 10 times by default, 304 included, as
  in v4. A Location that doesn't parse returns the 3xx response. A 301
  or 302 to a POST, and a 303 to anything but GET or HEAD, becomes a
  GET with no body, without `content-encoding`, `content-language` and
  `content-location`. A redirect to another origin drops
  `authorization`, `proxy-authorization` and `cookie`.
- `withRateLimiter(client, options)` and `withCircuitBreaker(client,
  options)` take v4's options. Leffect has no persistence modules, so
  `options.limiter` is any table with v4's `consume`, `adaptiveConsume`
  and `adaptiveFeedback`, each returning an effect, and
  `options.breaker` is any table with `execute(effect, { key, classify
  })` (decision 244). The rate limiter learns from the
  `ratelimit-*` and `x-ratelimit-*` headers and retries a 429 as v4
  does, with v4's state per key, kept per client value. A header's
  number is the first number in its value, so `"100;w=60"` reads as
  100, as in v4.
- `circuitBreakerClassifier(options)` judges an exit as v4 does: 408,
  500, 502, 503 and 504 fail, 429 is ignored, a TimeoutError or a
  TransportError fails, and Failure wins over Success, which wins over
  Ignored.
- `layerMergedContext(effect)` builds a client layer whose responses
  see the services of the layer's context, the caller's winning.
- `TracerDisabledWhen`, `TracerHeaderFilter`,
  `TracerPropagationEnabled` and `SpanNameGenerator` are the tracing
  references; `isHttpClient` is the guard.

### 134.2 HttpClientRequest

`leffect.http.httpclientrequest`, exported as `HttpClientRequest`,
follows `http/HttpClientRequest.ts`. 46 of its 50 names are built.

A request is immutable, with v4's six fields: `method`, a string,
neither checked nor upper-cased; `url`, the string as given; `urlParams`;
`hash`, an Option; `headers`; and `body`, an HttpBody (§133.8). Every
function that takes a request first is also its method:
`HttpClientRequest.get(url):setHeader("Accept", "text/plain")` (§125.4).

- **Constructors.** `make(method)` returns `(url, options)`, and `get`,
  `post`, `put`, `patch`, `delete`, `head`, `options`, `trace` and
  `query` are its forms. `empty` is a GET of `""`. `makeWith` builds a
  request from its six fields as they are.
- **`modify(request, options)`** applies the options in v4's order,
  each only when it is truthy: `method`, `url`, `headers`, `urlParams`,
  `hash`, `body`, `accept`, `acceptJson`. A body's content headers
  replace the ones `headers` set.
- **The URL.** `setUrl` stores a string as it is, and keeps the
  parameters and the hash; given a URL value, it moves the URL's query
  into `urlParams` and its fragment into `hash`. `appendUrl` and
  `prependUrl` join with one `/`, and `""` changes nothing.
  `updateUrl` changes the string only. `toUrl` gives an Option of the
  URL a transport would send, None for a relative URL. `setHash` and
  `removeHash`; `setUrlParam`, `setUrlParams`, `appendUrlParam` and
  `appendUrlParams`, with v4's coercions (§133.4).
- **Headers.** `setHeader`, `setHeaders`, `removeHeader` and
  `updateHeaders` lower-case names and keep values as given.
  `accept(mediaType)` and `acceptJson`. `basicAuth(user, password)`
  sets `Basic` and the Base64 of `user:password`, each part a string or
  a Redacted string. `bearerToken(token)` sets `Bearer token`.
- **Bodies.** `setBody` keeps `content-type` and `content-length` in
  step with the body, and removes both for an empty body or a form, as
  in v4. A GET may carry a body. `bodyText` (`text/plain`, the length in
  bytes), `bodyUint8Array` (`application/octet-stream`), `bodyJson` and
  `bodyJsonUnsafe` (§133.8; `bodyJson` returns an effect that fails
  with `HttpBodyError{ reason = { _tag = "JsonError" } }`),
  `schemaBodyJson(schema)` (it encodes with the schema, then writes
  JSON, decision 238), `bodyUrlParams`, `bodyFormData` and
  `bodyFormDataRecord` (decision 239), `bodyStream` (a length only when
  given), and `bodyFile`, an effect through FileSystem.
- **`upgrade(request, protocol)`** sets `connection: Upgrade` and
  `upgrade: protocol`. A transport that sees the `upgrade` header hands
  over the connection (§137.11).
- `setMethod`, `isHttpClientRequest` and the request's `toJSON`: `{
  _id = "HttpClientRequest", method, url, urlParams, hash, headers,
  body }`, with the URL redacted by `UrlParams.redactUrl` and the
  headers redacted (§133.2).

### 134.3 HttpClientResponse

`leffect.http.httpclientresponse`, exported as `HttpClientResponse`,
follows `http/HttpClientResponse.ts`. 10 of its 12 names are built.

A response is an incoming message (§133.9) with `request`, the request
as sent, tracing headers included; `url`, the request's URL without its
fragment; `status`; `headers`; `cookies`, read from the `set-cookie`
headers once, one cookie per header; and `upgrade`. The body members
follow v4's Node transport, which §137.11 matches:
- `arrayBuffer` reads the whole body once and keeps it, so it can be
  read again. It honors `HttpIncomingMessage.MaxBodySize`: a longer body
  fails with a DecodeError and closes the connection.
- `text` is the body's bytes with a leading byte order mark removed.
  Bad UTF-8 stays as it is (§125.4). `json` parses the text (§133.1);
  an empty text gives nil, and a parse error is a DecodeError.
- `urlParamsBody` reads the form encoding, a leading `?` read as `%3F`,
  as v4 does.
- `stream` reads the live body, and isn't kept: a second run, or a run
  after `arrayBuffer`, gives no chunks. `arrayBuffer` after `stream`
  gives `""`.
- `formData` reads the live body with the multipart parser (§136.3) or
  the form encoding, and isn't kept, as on Node.
- `upgrade` turns a handed-over connection into a Socket (§131), with
  no reconnects. A 101 without one fails with a TransportError, `the
  runtime did not hand over the connection of the upgrade`, and another
  status with a StatusCodeError, `expected 101 Switching Protocols`.
- `remoteAddress` is the peer's address while the connection is open,
  None after.

The module's functions:
- `filterStatus(response, f)` and `filterStatusOk(response)`, with the
  descriptions of §134.1.
- `matchStatus(response, cases)`: `cases` is a table with status
  numbers, `"2xx"`, `"3xx"`, `"4xx"` and `"5xx"`, and `orElse`. An exact
  status wins, then its range, then `orElse`; a status below 200 or
  from 600 up goes to `orElse`.
- `schemaBodyJson`, `schemaBodyUrlParams` and `schemaHeaders`, as in
  §133.9. `schemaBodyUrlParams` reads the params into a table, a
  repeated name giving a list, as v4's `Schema.RecordFromUrlParams`
  does, then decodes it (decision 238).
- `schemaJson(schema)` decodes `{ status, headers, body }`, and
  `schemaNoBody(schema)` decodes `{ status, headers }` without reading
  the body.
- `stream(effect)` streams the body of an effect's response.
- `TypeId`. A response's `toJSON` is `{ _id =
  "effect/http/HttpClientResponse", request, status, headers,
  remoteAddress }`, the form of v4's Node transports.

### 134.4 HttpClientError

`leffect.http.httpclienterror`, exported as `HttpClientError`, follows
`http/HttpClientError.ts`. 10 of its 11 names are built.

An HttpClientError is `{ _tag = "HttpClientError", reason }`. Its
`message`, `request`, `response` and `cause` come from the reason,
through its metatable, as v4's getters do: `cause` only when the reason
has one. A reason is one of six tagged tables. `TransportError`,
`EncodeError` and `InvalidUrlError` hold `request`, `cause` and
`description`; `StatusCodeError`, `DecodeError` and `EmptyBodyError`
also hold `response`.

A reason's message is `<Reason>: <description> (<info>)`, or `<Reason>
error (<info>)` without a description. `<Reason>` is the tag without
`Error`. `<info>` is `METHOD url`, after `status ` for a response error.
The URL is `request.url`, without the parameters, redacted
(`UrlParams.redactUrl`) with the names the error has collected and the
current fiber's `UrlParams.CurrentRedactedNames`, read each time the
message is read, as in v4. So `StatusCode error (404 GET
http://a.test/x)`, and `InvalidUrl error (GET /relative)`.

- `TransportError`, `EncodeError`, `InvalidUrlError`,
  `StatusCodeError`, `DecodeError` and `EmptyBodyError` build reasons,
  and `HttpClientError(reason)` the error.
- `addFailureRedactedNames(cause, names)` adds names to each
  HttpClientError among the cause's failures, and
  `addResponseRedactedNames(response, names)` to each error later built
  with that response, kept in a table with weak keys.
- `isHttpClientError`.

### 134.5 Left out

- **`FetchHttpClient`** (4 names): `fetch` is a Web API. LuvHttpClient
  is the transport (§137.11).
- **The Web conversions:** `HttpClientRequest.fromWeb`, `toWeb` and
  `toWebResult`, and `HttpClientResponse.fromWeb` and `toWeb`. They
  take or make Web `Request` and `Response` objects.
- **`HttpClientRequest.compressBody`**: it needs zlib, which luv
  lacks (decision 247).
- **`HttpClientError.HttpClientErrorSchema`**: it is built from
  `Schema.Error` and `Schema.Defect`, which M11 left out (§95).
