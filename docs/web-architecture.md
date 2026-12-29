# Local HTTP service and browser demo

This guide describes the **synthetic** compositions. The separately built
[`market-history-server`](historical-api.md) shares authority, request bounds,
error encoding and response protections, but serves only health and authenticated
history routes. Its SQLite queries run on a dedicated Sparrow worker. Its
one-minute routes, including one-minute indicators, refuse every request unless
enabled at startup.
The optional [`market-history-terminal`](https://github.com/zackboll/ada-market-framework/blob/main/docs/historical-terminal.md) adds an exact
`/history` route and the three shared-named, query-free `/charts-assets/` routes
to that composition; it does not register `/charts`, `/`, or any synthetic API.
History assets run on the reactor; only the historical API runs on the worker.

The [research terminal](https://github.com/zackboll/ada-market-framework/blob/main/docs/research-terminal.md) is a separate embedded
`research_terminal` profile. It registers only `/research`, the shared asset
names, health, and [authenticated research routes](research-api.md). The HTTP
layer shares exact loopback authority, request framing, CSP and private bearer
checks; no history reader or collection operations are registered. Its native
research worker owns capture, simulation, hashing and projection, with only
bounded immutable result reads on the reactor. The executable serves either daily
or, with `--minute-config`, [minute documents](research-api.md#minute-mode-v2);
`result/sessions` and the three `result/comparison` resources are registered only for
minutes. The same worker simulates an optional passive benchmark after the strategy,
against the same snapshot, before it publishes both together.

## Quick start

Install the [Alire toolchain and native prerequisites](https://github.com/zackboll/ada-market-framework/blob/main/README.md#build-with-alire-recommended), then:

```sh
alr build
./build/bin/market-server --port 8080
```

Open `http://127.0.0.1:8080/`. The page reports health and displays three
invented bars. For the interactive `/charts` terminal, build the optional
[embedded frontend](https://github.com/zackboll/ada-market-framework/blob/main/docs/frontend.md). Both compositions share the server and APIs.
Stop with Ctrl+C or SIGTERM. `--help` and `--version` do not
start a listener. The default port is 8080; use `--port` with a decimal
number in `1..65535`. There is no bind-address option. Exit status is 0
after normal shutdown, 1 on startup/service failure, and 2 on invalid CLI
syntax. Startup and shutdown messages are fixed except for the validated port.
Use a successful health request as the readiness check:

```sh
curl --noproxy '*' -fsS http://127.0.0.1:8080/api/v1/health
curl --noproxy '*' -fsS -G 'http://127.0.0.1:8080/api/v1/demo/bars' \
  --data-urlencode 'symbol=SYNTHA' \
  --data-urlencode 'start=2024-01-02T05:00:00Z' \
  --data-urlencode 'end=2024-01-02T05:00:00Z'
```

## HTTP contract

| GET path | Contract |
| --- | --- |
| `/api/v1/health` | `{"status":"ok","service":"ada-market-framework","api_version":1}`. No query. |
| `/api/v1/demo/bars` | Required `symbol`, `start`, and `end`, once each, in any order. Only `SYNTHA` is supported. Endpoints are inclusive canonical UTC `YYYY-MM-DDTHH:MM:SSZ`; start must not follow end. |
| `/api/v1/demo/chart-bars` | Same required fields, with `symbol=SYNTHD`. Optional `limit` once, canonical integer `1..252`, default 252; too many matches return 400 `result_limit`. Available in both compositions. |
| `/`, `/assets/demo.css`, `/assets/demo.js` | UTF-8 HTML, CSS and JavaScript; no query. |
| `/charts`, `/charts-assets/terminal.css`, `/charts-assets/terminal.js`, `/charts-assets/notices.txt` | Exact, query-free routes only in `market-terminal`; HTML, CSS, JavaScript and plain text respectively, all UTF-8. |

Query names are exact, case-sensitive ASCII. Values accept percent encoding
and standard form `+` handling before validation. The parser rejects empty,
repeated, malformed and unknown fields, including encoded parameter names.
Successful bar responses contain `schema_version: 1`, a `series` object
(`provider=synthetic`, `symbol=SYNTHA`, `feed=synthetic`, `adjustment=raw`,
`timeframe=1Day`, `currency=USD`) and chronological `bars`. The seed includes
January 2–5, 2024. A valid range containing no observations returns `bars: []`.
At most **three bars** are returned; a range matching all four is rejected
rather than clipped. This applies only to `/api/v1/demo/bars`. The chart API
uses separate, invented `SYNTHD` observations spanning January 2–December 18,
2024; its response otherwise uses the same metadata fields and v1 shape.
Both endpoints return OHLC and volume as exact decimal fixed-point strings
with eight fractional places, not JSON numbers. For example:

```text
{"timestamp":"2024-01-02T05:00:00Z","open":"125.50000000","high":"127.00000000","low":"124.75000000","close":"126.25000000","volume":"1234567.00000000"}
```

Application errors use `{ "error": { "code": "…", "message": "…" } }`. They never
echo the input. A parsed request must pass authority, target and request-body
checks before dispatch. The application returns 200 (success), 400
(authority, query, result limit or unexpected body/framing), 404 (unknown
GET route), 405 (non-GET, `Allow: GET`), 414 (target limit), or a sanitized
500 (unexpected application failure). As required by HTTP, HEAD carries no
response body even on 405. Library-level malformed or oversized requests can
be disconnected or receive Sparrow's minimal error (e.g. 400, 413 or 431)
before application dispatch; these aren't covered by the JSON contract.

## Ada architecture and lifecycle

- `gpr/market_server.gpr` builds the CLI. `gpr/market_http.gpr` depends only on the
  market core and Sparrow HTTP/JSON projects, not provider, storage or sync.
  `MARKET_WEB_PROFILE=terminal` selects an alternate embedded asset body,
  separate web/CLI object directories, and the `market-terminal` executable.
- The public entry point is `Market.Web.Server.Run`, with `Listening_Port`,
  `Default_Port`, and `Startup_Failure`. Call it once on the main task of the
  dedicated process. No HTTP types cross this entry point or the core APIs.
- Private children `Market.Web.API`, `Market.Web.Demo`, and
  `Market.Web.Assets` provide the REST responses, validated
  [`Market.Bars.Bar`](api:Market.Bars.Bar) values, and byte-exact bundled
  assets. `Market.Web.Chart_Data` constructs the chart fixture with
  [`Market.Bars.Create`](api:Market.Bars.Create); `Market.Web.Terminal_Assets`
  supplies the optional static assets; `Market.Web.Queries` reads query
  strings for every route that takes one. The private part of
  `Market.Web.Server` (`Run_Server` and the history, operation and research
  handler types) is how the history, collection and research compositions add
  their routes.
- The specifications of `Market.Web`, `Market.Web.Server`,
  `Sparrow.Http.Requests.Market_Local`, the private children and
  `Market.Web.Server.Local_Auth` document these contracts. They are measured
  for documentation coverage as internal components
  ([API documentation](https://github.com/zackboll/ada-market-framework/blob/main/docs/api-documentation.md)); none of them is a supported
  library interface. Routing uses Sparrow; the handler
  additionally compares the original path against the exact allowlist. There
  is no runtime file lookup, writable state or external service access.
- The authenticated compositions `Market.Web.Server.History`,
  `Market.Web.Server.History.Collection` (with
  `Market.Data_Access.Coordinator`), `Market.Web.Server.Research` and
  `Market.Web.Server.Research_Minute` belong to their application
  projects. The two research modes are instances of the generic
  `Market.Web.Server.Research_Host` over `Research_Jobs.Slots`, with
  `Research_Results` and `Research_Results.Minute` as their results. Their specifications describe routes, tokens, task structure,
  limits and failure categories for maintainers; they are excluded from
  coverage and are not library interfaces. Each executable's main
  procedure starts with its usage, defaults and exit statuses.
- Sparrow copies the route handler settings. The reactor owns sockets and
  calls the nonblocking application handlers synchronously; each request and
  response is owned by the library and not retained by application code.
  JSON state and validated bar vectors are per request. There are no body
  streams, blocking disk reads or worker-dispatched application routes.
- `Sparrow.Http.Servers.Run` binds the numeric IPv4 loopback address and runs
  until its SIGINT/SIGTERM handlers wake the reactor. Sparrow stops accepting,
  finishes or closes clients, joins its tasks and releases sockets. The
  adapter frees the router after `Run` returns. A startup collision does not
  share the port: one reactor uses a single listener without `SO_REUSEPORT`.
  A sanitized `ready` notice is based on the pinned library's post-listen
  startup event; health is the authoritative readiness probe. Upstream
  request and exception logs are not forwarded.

## Bounds

| Resource | Configured bound |
| --- | --- |
| Request target | 512 bytes including `?` and the encoded query; longer parsed targets receive 414. |
| HTTP request head | 4,096 bytes including request line, headers and terminating CRLF; at most 64 header fields (Sparrow fixed limit). |
| Body | Zero bytes buffered or streamed. Chunked framing is not accepted by the app even for an empty chunk, and `Expect` is rejected. A single `Content-Length: 0` is accepted. |
| Response | 4,096 body bytes for WEB-001 and all application errors, 65,536 for successful chart-data responses, 393,216 per compiled chart asset and 524,288 combined at build time. Fixed response headers; no caller-supplied headers are reflected. |
| Connections | 16 accepted connection slots, one reactor, one library worker, queue limit 16 (not used by app routes). Sparrow requests a TCP listen backlog of 4,096, capped by the OS; these are not app slots. Every app response closes the connection. |
| Inactivity | 2 seconds, checked by Sparrow's approximately 1-second sweep; not a wall-clock deadline for a peer that keeps sending bytes. |
| Shutdown | Sparrow's internal grace is 30 seconds before closing any remaining sockets. The tested idle/partial shutdowns finish within the suite's 6-second deadline. |

## Local security and future boundary

The process ignores environment-driven bind settings. It checks one `Host`
of `127.0.0.1:<port>` and, if present, one exact `Origin` of
`http://127.0.0.1:<port>`. At standard HTTP port 80 the port may be omitted.
No `localhost`, DNS aliases, IPv6, foreign origins, origin lists or forwarded
hosts are accepted. A small child of `Sparrow.Http.Requests` counts already
parsed header names so a second Origin cannot be hidden by the first-value
accessor; no duplicate HTTP parser or dependency fork is used. Requalify this
private-type coupling on dependency upgrades.

The demo uses only relative same-origin URLs and renders values with
`textContent`. Application responses set `nosniff`, `X-Frame-Options: DENY`,
`Cache-Control: no-store`, and a CSP that allows only same-origin scripts,
styles and connections and forbids framing, base URLs and form actions. Only
successful terminal HTML (`/charts`, `/history` or `/research`) adds `img-src data:`, for the embedded
SVG favicon of the chart and history pages (the research page has none); there
is no image URL fetched and no change to the script or style policies.
There is no CORS, TLS listener, HTTP/2, authentication, brokerage session,
outbound provider call, or private runtime data. In particular, loopback and
these browser checks **do not authenticate local processes**. Do not place
this server behind a proxy or use it to serve private datasets. Additional
authorization and security qualification are required before private or
state-changing endpoints are added.

The terminal's TypeScript client validates the v1 contract and retains decimal
strings. Only its visual chart data is converted to approximate numbers.
Neither synthetic endpoint is a private historical endpoint. See
[WEB-001](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/WEB-001.md) and [WEB-002](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/WEB-002.md) for qualification.