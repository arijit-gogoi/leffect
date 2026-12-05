# HTTP: the model and its data

Part XIV (M14) of the [Leffect specifications](README.md).

## 133. HTTP

`leffect.http` follows `effect/http`: 31 modules with 438 names. The
client is §134, the server §135, and the router and multipart bodies
§136. This section holds the model and the data the three share. The
wire, HTTP/1.1 on luv's TCP, is §137.11.

| Module | File | Section |
|---|---|---|
| `Headers`, `UrlParams`, `Url`, `Cookies` | `http/headers.lua`, `http/urlparams.lua`, `http/url.lua`, `http/cookies.lua` | §133.3 to §133.6 |
| `HttpMethod`, `HttpStatus`, `Mime`, `Etag` | `http/httpmethod.lua`, `http/httpstatus.lua`, `http/mime.lua`, `http/etag.lua` | §133.7 |
| `HttpBody`, `HttpIncomingMessage` | `http/httpbody.lua`, `http/httpincomingmessage.lua` | §133.8, §133.9 |
| `ProblemDetails`, `HttpTraceContext`, `Template` | `http/problemdetails.lua`, `http/httptracecontext.lua`, `http/template.lua` | §133.10 |
| `HttpClient`, `HttpClientRequest`, `HttpClientResponse`, `HttpClientError` | `http/httpclient.lua`, `http/httpclientrequest.lua`, `http/httpclientresponse.lua`, `http/httpclienterror.lua` | §134 |
| `HttpServer`, `HttpServerRequest`, `HttpServerResponse`, `HttpServerError`, `HttpServerRespondable`, `HttpEffect`, `HttpMiddleware`, `HttpPlatform`, `HttpStaticServer` | `http/httpserver*.lua`, `http/httpeffect.lua`, `http/httpmiddleware.lua`, `http/httpplatform.lua`, `http/httpstaticserver.lua` | §135 |
| `HttpRouter`, `FindMyWay`, `Multipart`, `MultipartParser` | `http/httprouter.lua`, `http/findmyway.lua`, `http/multipart.lua`, `http/multipartparser.lua` | §136 |

### 133.1 JSON

HTTP reads JSON bodies, and Leffect could only write JSON (§77). M14
adds a public module, `Json`, in `src/leffect/json.lua`, exported from
`init.lua`, so that Schema and user code can read JSON too (decision
256). It takes the shape of JS's global `JSON`, since v4 has no JSON
module of its own: `parse` and `stringify`. Each returns a Result
(§68), so neither raises:
- **`Json.parse(text, reviver)`** reads RFC 8259 JSON as JS's
  `JSON.parse` does. Objects become tables, and arrays become lists
  with `n` (§77). Strings are UTF-8: a `\u` escape is encoded as UTF-8,
  and a surrogate pair is joined first; a lone surrogate is encoded as
  its own three bytes, as JS keeps it. JSON's `null` becomes nil, so an
  object member that is null is absent, and an array keeps its length
  in `n`. A failure is `Result.fail({ _tag = "SyntaxError", message =
  m })`, where `m` is Node 18's message for the same text, such as
  `Unexpected token } in JSON at position 5` or `Unexpected end of JSON
  input`, with positions counted in UTF-16 units (§125.4's
  `leffect.jstext`). Node 18 is the ground truth, as for the rest of
  M14, so an HTTP error that quotes a message matches v4's there. A
  `text` that isn't a string fails as JS fails on `String(text)`.
- **The reviver**, when given, is called as JS calls it, depth first,
  children before their holder: `reviver(key, value, holder)`, where
  `key` is an object member's name or an array item's index from 1, and
  the whole text's value comes last with the key `""`. Its result
  replaces the value; nil removes an object member and leaves a hole in
  an array, whose `n` stays.
- **Numbers.** A number reads as JS reads it, to the nearest double, so
  `1e400` is the infinity and `-0` is the float -0. On Lua 5.4, a
  number written without a fraction or an exponent whose magnitude is
  at most 2^53 is an integer, so that `leffect.format` writes it back
  as it was; any other number is a float. LuaJIT has only doubles.
- **`Json.stringify(value, replacer, space)`** writes with
  `leffect.format`'s JSON writer (§77.3) and its rules, with three
  changes that make it JS's `JSON.stringify`. A table on the path
  being written, a cycle, fails with `Result.fail({ _tag =
  "TypeError", message = "Converting circular structure to JSON" })`,
  where the loggers' writer prints `null`. A top-level value that JSON
  can't hold, a function, a thread or a userdata, fails with the
  message `Value cannot be represented as JSON`, where JS returns
  `undefined`. And a table with a `toJSON` method is written as what
  `value:toJSON(key)` returns, as JS does. Keys are written in
  `leffect.format`'s order, since Lua tables keep none.
- **The replacer** is a function, called as JS calls it,
  `replacer(key, value, holder)`, the top level first with the key
  `""`, its result written in the value's place; or a list of keys,
  numbers among them turned into strings, which keeps only those object
  members, in the list's order.
- **`space`** indents as JS indents: a number gives that many spaces,
  at most 10, and less than 1 gives none; a string gives its first 10
  UTF-16 units.

Two forms change on a round trip: an empty object reads as an empty
table, which `stringify` writes as `[]`; and object members come back
in `leffect.format`'s order, not the text's.

**Schema's JSON names** (decision 258). With a parser, M14 builds the
seven names of v4's Schema modules that parsing unlocks, which M11
left out (§95):
- `Schema.Json`, a declaration (§94.5) whose expected text is `JSON
  value`. It accepts nil, a string, a boolean, a finite number, and a
  table without a metatable whose keys are all strings or which
  `leffect.format`'s list rule reads as a list, with each value JSON in
  turn. A cycle is rejected, as v4's `isJson` rejects it, and a table
  reached twice without a cycle is accepted. `Schema.MutableJson` is
  the same schema, since Lua has no readonly tables, and
  `Schema.JsonObject` is `Record(String, Json)`.
- `SchemaGetter.parseJson(options)` parses a present string with
  `Json.parse` and `options.reviver`. A failure is
  `InvalidValue({ expected = "a valid JSON string" }, input, options)`,
  so the message is `Expected a valid JSON string`, and the parser's
  own message is dropped, as in v4. It skips `none()`.
- `SchemaGetter.stringifyJson(options)` writes a present value with
  `Json.stringify`, `options.replacer` and `options.space`. A failure
  is `InvalidValue({ expected = "a JSON-serializable value" }, input,
  options)`. It skips `none()`.
- `SchemaTransformation.fromJsonString(options)` is
  `Transformation(parseJson(options), stringifyJson(options))`.
- `Schema.fromJsonString(schema, options)` is a string, annotated with
  the expected text `a string that will be decoded as JSON`,
  `decodeTo(schema, SchemaTransformation.fromJsonString(options))`.

`Schema.UnknownFromJsonString` is internal in 4.1.5, so it isn't
built. `toCodecJson`, `toCodecStringTree` and JSON Schema stay left
out: they turn schemas into JSON codecs and documents, which is work of
its own. So HTTP's JSON schema helpers parse with `Json.parse`, then
decode the value with the schema as it is. v4 first turns the schema
into a JSON codec with `Schema.toCodecJson`, so a schema of JSON's own
types decodes the same, and one that needs JSON encodings of other
types, such as dates, doesn't (decision 238).

### 133.2 Redaction

v4's `Redactable` protocol lets a value redact itself when it is logged
or written as JSON, under the names in the current fiber's references.
Leffect keeps it as a private metamethod, `__redact(value, fiber)`,
which `leffect.format`'s writer calls with the current fiber, when
there is one (decision 204). Headers, UrlParams and HttpIncomingMessage
have it.

The names live in two references, each a list:
- `Headers.CurrentRedactedNames`, key
  `effect/Headers/CurrentRedactedNames`, default `authorization`,
  `cookie`, `set-cookie` and `x-api-key`;
- `UrlParams.CurrentRedactedNames`, key
  `effect/http/UrlParams/CurrentRedactedNames`, default
  `X-Amz-Signature`, `X-Amz-Credential`, `X-Amz-Security-Token`,
  `AWSAccessKeyId`, `Signature`, `sig` and `X-Goog-Signature`.

A string entry matches a name in any case. v4 also takes a RegExp;
Leffect takes a function from the name to a boolean in its place, and
passes it the name v4's RegExp would see: lower-case in `redact`, as
given in `isRedactedName` (decision 248). A redacted header writes as
`<redacted>`, and a redacted URL value as `REDACTED`, as in v4.

### 133.3 Url

v4's Url module wraps the WHATWG `URL` class. Lua has none, so M14
writes a URL parser by the WHATWG URL Standard, `leffect.url`, private,
and `leffect.http.url`, exported as `Url`, works on its values
(decision 204).

A URL value is immutable, with v4's fields: `href`, `protocol`,
`username`, `password`, `host`, `hostname`, `port`, `pathname`,
`search`, `hash` and `origin`, all strings, as a `URL` has them. Its
text is `href`. The parser handles the special schemes and their
default ports, percent-encoding sets, IPv4 and IPv6 hosts, dot
segments, `file:` URLs and bases. Hosts are ASCII: the parser has no
IDNA, so a non-ASCII host fails, as §132.2 says (decision 234).
`searchParams` is a UrlParams (§133.4) read from `search`.

All 17 names are built:
- `fromString(url, base)` returns a Result. Its failure is a
  `Cause.IllegalArgumentError` whose message is `Invalid URL: "url"`,
  then ` with base "base"` when there is a base (line 169). Leffect's
  Cause has no `IllegalArgumentError` yet, so M14 adds it, as a
  constructor beside `NoSuchElementError` (decision 246).
- `make(url, params, hash)` builds the URL a request sends, and fails
  with `UrlError{ cause }`. It rewrites the query only when `params`
  isn't empty, as v4 does.
- The setters `setHash`, `setHost`, `setHostname`, `setHref`,
  `setPassword`, `setPathname`, `setPort`, `setProtocol`, `setSearch`,
  `setUsername` and `setUrlParams` return a new URL, and ignore input
  the standard rejects, as v4's do. `setHref` raises on an invalid URL,
  as v4's throws.
- `mutate(url, f)` passes `f` a mutable copy, a table of the fields,
  and parses the result; `urlParams` and `modifyUrlParams` read and
  change the query.

### 133.4 Headers and UrlParams

`leffect.http.headers`, exported as `Headers`, follows
`http/Headers.ts`. All 27 names are built.

Headers are a plain table from each lower-case name to one string, as
v4's are a record (decision 241). Repeated values are joined with
`, `. The table's metatable has `__tostring`, `__equals`, `__hash` and
`__redact`, and no `__index`, so every name, `get` included, reads as a
header, and other modules index headers directly, as v4's do
(`headers["accept-encoding"]`). Every function copies. Where v4 visits
the names in the order they were added, as in `toJSON`, Leffect visits
them sorted (decision 233).

- `empty`, `fromInput` (a table of strings, lists of strings or
  nothing, or a list of `{ name, value }` pairs; the table form
  overwrites a repeated name, the pair form joins it, as in v4),
  `fromRecordUnsafe`, `has`, `get` (an Option), `set`, `setAll`,
  `merge` (which doesn't lower-case, as v4's doesn't), `remove`,
  `redact` (Redacted values for the matched names), `isHeaders`,
  `isRedactedName`, `Equivalence`, `CurrentRedactedNames` and `TypeId`.
- HTTP dates, by RFC 9110: `formatHttpDate(ms)` writes the IMF-fixdate
  `Www, DD Mmm YYYY HH:MM:SS GMT`, by civil-from-days arithmetic, not
  `os.date`. `parseHttpDate(text)` reads the IMF-fixdate, RFC 850 and
  asctime forms, and fails with `HeaderParseError`, message
  `InvalidHttpDate: "text"` (decision 240).
- Retry-After: a `RetryAfter` is `{ _tag = "Duration", duration }` or
  `{ _tag = "DateTime", dateTime }`, the date in milliseconds.
  `parseRetryAfter`, `formatRetryAfter` (whole seconds, rounded up, or
  an HTTP date), `retryAfterDelay`, `retryAfterDateTime` and
  `RetryAfterEquivalence`. An infinite duration fails with `Cannot
  create a Retry-After value from an infinite duration`.

`leffect.http.urlparams`, exported as `UrlParams`, follows
`http/UrlParams.ts`. All 21 names are built. A UrlParams is
`{ params = { { name, value }, ... } }`: an ordered list of pairs, with
repeats, and names in their own case. A value is a string or a Redacted
string. `fromInput` takes a UrlParams, a table (nested tables become
bracket names, as in v4; its keys are visited sorted), or a list of
pairs. `set` moves the name to the end, and `setAll` puts the new names
first, as v4's do. `toString` writes the form encoding and unwraps
Redacted values. `toRecord` gives a table, a repeated name giving a
list. `redactUrl` writes `REDACTED` for the redacted values and
`REDACTED:REDACTED` for user info.

### 133.5 Cookies

`leffect.http.cookies`, exported as `Cookies`, follows
`http/Cookies.ts`. All 31 names are built. A Cookies value holds one
cookie per name, the later one winning. A cookie is `{ name, value,
valueEncoded, options }`, whose options are v4's: `domain`, `expires`
(milliseconds), `maxAge` (a duration input; a number is milliseconds,
by the Duration rule, as in v4), `path`, `priority`, `httpOnly`,
`secure`, `partitioned`, `sameSite` and `hostOnly`.

- The checks fail with `CookiesError`, whose message is the reason:
  `InvalidCookieName`, `InvalidCookieValue`, `InvalidCookieDomain`,
  `InvalidCookiePath` or `CookieInfinityMaxAge`.
- `serializeCookie` writes the attributes as v4 does, joined with `; `:
  `Max-Age=`, `Domain=`, `Path=`, `Priority=`, `Expires=`, `HttpOnly`,
  `Secure`, `Partitioned` and `SameSite=`.
- `fromSetCookie` reads `Set-Cookie` headers. v4 reads `Expires` with
  JS's lenient `new Date(text)`. Leffect reads the forms that
  `parseHttpDate` reads, and ISO 8601; a form without a zone is UTC,
  where V8 uses the host's zone (decision 240).
- `mergeIntoArray`, `toRequestCookieHeader` and the cookie jar of
  `HttpClient.withCookiesRef` match cookies to URLs as v4 does: domain,
  path and the secure flag. `toRequestCookieHeader` sorts by path
  length with a stable sort, as JS's sort is stable (`table.sort` isn't).

### 133.6 Url values in other modules

`NetAddress.toUrl` (§132.3), `HttpClientRequest` (§134.2) and
`HttpServerRequest.toURL` (§135.2) return the URL values of §133.3.

### 133.7 HttpMethod, HttpStatus, Mime and Etag

- `HttpMethod` (4 names): `all`, `allShort` (the client's short names
  `get`, `post`, `put`, `del`, `patch`, `head`, `options`, `trace` and
  `query`), `hasBody` (false for `GET`, `HEAD`, `OPTIONS` and `TRACE`,
  true for any other text, lower case included, as in v4) and
  `isHttpMethod`.
- `HttpStatus` (1 name): `fromLiteral`'s table of v4's 62 names, such as
  `OK`, `Ok` and `NotFound`, to their codes. A name outside the table
  gives nil, where v4's object lookup can return a prototype member.
- `Mime` (3 names): `getType(path)`, `getExtension(type)` and
  `getAllExtensions(type)`, over v4's table from `mime` 4.1.0, with its
  starred extensions that never map back to their type. The table is a
  data module, `leffect.http.mimetypes`.
- `Etag` (4 names): an Etag is `{ _tag = "Weak", value }` or
  `{ _tag = "Strong", value }`. `toString` writes `W/"value"` or
  `"value"`. The key `Etag.Generator` holds `fromFileInfo` and
  `fromFileWeb`; `layer` makes strong tags and `layerWeak` weak ones,
  each `<size in hex>-<mtime in hex>`, with hex written by arithmetic,
  since `%x` can't take every number on both runtimes.

### 133.8 HttpBody

`leffect.http.httpbody`, exported as `HttpBody`, follows
`http/HttpBody.ts`. All 21 names are built. A body is one of:
- `Empty`;
- `Raw{ body, contentType, contentLength }`, whose body only the host
  understands (§137.11);
- `Uint8Array{ body, contentType, contentLength }`, whose body is a
  string of bytes (§125.4);
- `FormData{ formData }`;
- `Stream{ stream, contentType, contentLength }`, a stream of byte
  strings.

**Form data** (decision 239). v4's `FormData` is the Web class. In Lua
a form is a list of entries, each `{ name, value }`, where `value` is a
string or a file `{ name, contentType, content }` or `{ name,
contentType, path }`. `formDataRecord(record)` builds one from a table,
its keys sorted. A host encodes it as `multipart/form-data` with a
random boundary (§137.11).

- `empty`, `raw`, `uint8Array`, `text` (`text/plain` by default),
  `json` and `jsonUnsafe` (`application/json`, written by
  `leffect.format`'s JSON writer; that writer writes a cycle as null,
  so `json` checks for one first, and fails with `HttpBodyError` where
  v4's `JSON.stringify` throws), `jsonSchema`, `urlParams`
  (`application/x-www-form-urlencoded`), `formData`, `formDataRecord`,
  `stream`, `file` and `fileFromInfo` (through FileSystem, with v4's
  `badArgument` messages, such as `HttpBody.file: Invalid offset:
  x`), `isHttpBody`, `HttpBodyError` and `TypeId`.

### 133.9 HttpIncomingMessage

`leffect.http.httpincomingmessage`, exported as `HttpIncomingMessage`,
follows `http/HttpIncomingMessage.ts`. All 7 names are built. A server
request and a client response share its fields: `headers`,
`remoteAddress` (an Option), `json`, `text`, `urlParamsBody`,
`arrayBuffer` (the body's bytes, a string) and `stream`.

- `MaxBodySize` is a reference, key
  `effect/http/HttpIncomingMessage/MaxBodySize`, holding a ByteSize, or
  nil for no limit, the default, as v4's holds `undefined`.
- `schemaBodyJson`, `schemaBodyUrlParams` and `schemaHeaders` decode a
  message with a schema (§133.1), and `inspect` writes a message with
  its headers redacted.
- `isIncomingMessage` and `TypeId`.

### 133.10 ProblemDetails, HttpTraceContext and Template

- `ProblemDetails` (6 names) follows RFC 9457. `Schema` decodes v4's
  lenient way: a missing or bad `type` becomes `about:blank`, a bad
  standard member is dropped, and other members are kept. v4 builds it
  with `Schema.catchDecoding`, which M11 left out, so Leffect builds the
  same rules with `Schema.declare` and a private decoder (decision
  245). `fixedMember`, `optionalMember`, `make` and `toResponse`
  (`application/problem+json`, status 500 by default).
- `HttpTraceContext` (5 names): `toHeaders(span)` writes `b3` and
  `traceparent`. `fromHeaders` tries W3C, then B3 single, then the
  X-B3 headers, and returns an Option of an external span (§81).
  `w3c`, `b3` and `xb3` are the three readers.
- `Template` (2 names) takes a list of text parts, then the values
  (decision 210). `make` returns an effect of the text, and `stream` a
  stream of text chunks. A value is a primitive, a list of them, an
  Option, an effect, or, for `stream`, a stream; numbers are written as
  JS writes them (`leffect.format.number`).
