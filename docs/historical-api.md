# Local historical market data REST API

`market-history-server` is a separate, read-only Ada executable. It serves an
explicitly selected SQLite v1 database. It has no collector, provider login,
browser UI, filesystem download route, or installed market-data service client.
`market-server` and `market-terminal` still serve invented data only.
The optional [historical terminal](https://github.com/zackboll/ada-market-framework/blob/main/docs/historical-terminal.md) serves this same API
and a same-origin `/history` dashboard from one executable.
The database may also contain [minute series](intraday-market-data.md). The
daily observation, availability and indicator endpoints only serve `1Day`; they
reject a `1Min` key rather than aggregating it. Three separate one-minute routes,
for [availability and bars](#one-minute-history) and for
[indicators](#one-minute-analysis), serve `1Min` when the operator enables them at
startup.

## Provision and run

Build with the [pinned Alire environment](https://github.com/zackboll/ada-market-framework/blob/main/README.md#build-with-alire-recommended):

```sh
alr exec -- gprbuild -p -P gpr/market_history_server.gpr -XMARKET_WEB_PROFILE=demo
```

Select an **existing** database you are authorized to disclose to the intended
local clients. Keep it on a trusted local filesystem in a `0700` directory,
owned by the server's effective user, outside every Git checkout. The DB must
be a single-link, owner-only regular file (for example `0600` or `0400`), with
the exact supported storage schema and DELETE rollback journal mode. Both the
supplied route and resolved ancestors are checked for Git markers. Final
symlinks, hard links, unsafe journals and WAL/SHM are refused. Keep directories,
ownership, modes, schema, journal mode and file identity stable. Startup never
creates, migrates, repairs or replaces the database. A hot rollback journal,
which SQLite must apply first, prevents startup; other leftover journals do not.
Follow the [steps for a leftover journal](operations.md#a-database-with-a-leftover-journal).

Provision a dedicated 256-bit token. Run the commands locally outside Git;
the directory in this example must already be private, owned by you and trusted.
`noclobber` avoids replacing a token accidentally. Use a new filename when
rotating and restart with the new path.

```sh
( umask 077; set -C; openssl rand -hex 32 > /absolute/private/history-token )
./build/bin/market-history-server \
  --db /absolute/private/history.sqlite3 \
  --token-file /absolute/private/history-token \
  --port 8080
```

The token file follows the same directory and owner-only regular file policy.
Its contents are exactly 64 ASCII hex characters with an optional final LF;
case is preserved and significant. The server checks the opened file descriptor
and snapshots the bytes before starting the listener. Both path options are
required; port defaults to 8080. `--help` does not listen. Configuration,
validation and listener failures exit 1 with fixed diagnostics; CLI syntax
errors exit 2. Wait for HTTP health on `127.0.0.1:<port>` after startup. The
worker validates the DB before the public health route becomes serviceable.
SIGINT and SIGTERM request graceful shutdown.

Add `--minute-history` (no value, at most once) to also disclose stored `1Min`
series to every holder of the token. It is off by default, applies until the
process stops, and is not available in the collection terminal.

### Authorization and deployment boundary

All historical GET requests require exactly one `Authorization` header whose
parsed value is `Bearer ` (literal scheme and one ASCII space) followed by the
exact 64 hex bytes. Header names are case-insensitive; HTTP's outer field
whitespace is stripped by Sparrow. Duplicate fields, combined credentials and
wrong values are rejected. The server compares all 64 bytes of a well-formed
token without exiting on the first mismatch; this is not an end-to-end timing
guarantee. Rejected authorization does not access historical data.

Use a client that reads the token privately into memory. Do not put it in a URL,
command-line argument, shell history, logs, cookies, local storage or embedded
JavaScript. The optional terminal keeps the active token in page memory only.
There is no session, account, TLS, proxy trust or remote access. The listener
binds numeric IPv4 loopback only and requires one exact `Host` and, if sent, one
exact same-origin `Origin` (`http://127.0.0.1:<port>`; the port may be omitted
at port 80). There is no CORS permission. Do not expose the port via a proxy or
tunnel. Application responses are non-cacheable and retain the demo's framing
and CSP protections.

Loopback HTTP and bearer authorization are meant to prevent unintended local
application and browser-origin access. They do **not** isolate a privileged
or compromised same-UID process that can read the token, database, or process
memory, or otherwise observe local traffic. All token holders can read the
same database; there is no per-user authorization or availability protection.
The [shared development identity disposition](data-access.md#trust-and-authority)
is unchanged. Synthetic qualification is not authorization for production use
or actual market-data disclosure.

## API v1

Only exact raw paths and `GET` are accepted. No body, transfer encoding, or
`Expect`; one `Content-Length: 0` is allowed. Query names are exact and may
appear once in any order. Values can be percent-encoded (`+` decodes to space).
Unknown names, empty or invalid values, and a bare `?` are rejected. Limits
are canonical decimal integers without signs or leading zeroes.

| Path | Query | Success fields beyond `schema_version: 1` |
| --- | --- | --- |
| `/api/v1/health` | None; no token required | Public, fixed `{"status":"ok","service":"ada-market-framework","api_version":1}` instead of `schema_version`. Does not probe the DB. |
| `/api/v1/history/symbols` | Optional `limit` (1–256, default 100), `after` (exclusive symbol) | `symbols` array of unique [`Market.Bars`](api:Market.Bars) symbols; `next_after` string or null. |
| `/api/v1/history/series` | Required `symbol`; optional `limit` (1–128, default 100), `after` (exclusive series cursor) | `series` array of full identities for that symbol; `next_after` string or null. Discovery may include non-daily identities. |
| `/api/v1/history/availability` | Exactly `provider,symbol,feed,adjustment,timeframe,currency,asof` | `series`, `observation_count`, `first_timestamp`, `last_timestamp`, `suggested_range`. |
| `/api/v1/history/bars` | Required `provider,symbol,feed,adjustment,timeframe,currency,asof,start,end`; optional `limit` (1–1,000, default 252) | `series` is the exact requested identity. `bars` is the chronological array within the inclusive range, or an error if over limit (no partial success). |
| `/api/v1/history/minute-availability` | Exactly the seven series fields; optional `before` **or** `after` (exclusive minute label). Opt-in. | `series`, `observation_count`, `first_timestamp`, `last_timestamp`, `window`. |
| `/api/v1/history/minute-bars` | Exactly the seven series fields, `start` and `end` (inclusive minute labels). No `limit`. Opt-in. | `series`, `interval_seconds` (60), `bars`. |
| `/api/v1/history/minute-analysis` | Exactly the seven series fields, `start`, `end` and `indicators`; optional `from` minute label. No `limit`, `before` or `after`. Opt-in. | `series`, `interval_seconds` (60), `calculation`, `bars`, `indicators` from one bounded snapshot. |
| `/api/v1/history/analysis` | Same required fields as bars plus `indicators`; optional `from` date, **no** `limit` | `series`, `calculation`, `bars`, `indicators` from one bounded daily snapshot. |

Discovery uses binary order (ascending ASCII for valid keys). Series are ordered
lexicographically by `provider,symbol,feed,adjustment,timeframe,currency,asof`.
Pass `next_after` back verbatim as `after` with the same `symbol` on a series
request. The cursor is the last full identity joined by `~` in that field order,
e.g. `alpaca~SYNTHA~sip~raw~1Day~USD~2024-12-31`. It is validated, bounded query
state, not a token; the referenced row need not exist. A null cursor signals
the end. Empty results have empty arrays. Each page uses an independent SQLite
statement snapshot; pages do not form a frozen catalog through external commits.

`provider` and `feed` must be a supported pair (`alpaca` with `sip` or `iex`,
or `synthetic` with `synthetic`). Adjustment is `raw`, `split`, `dividend` or
`all`; symbol is up to 32 ASCII bytes per `Market.Bars`; timeframe is 1–16 ASCII
alphanumerics; currency is three uppercase ASCII letters. Daily bars and availability support only
`1Day`. `asof` is a Gregorian `YYYY-MM-DD` mapping date. `start` and `end` are
canonical Gregorian UTC `YYYY-MM-DDTHH:MM:SSZ` labels, with start not after end.
An unknown valid complete daily identity and a known identity with no rows in
range both return `bars: []`.

Invented example request target:

```text
/api/v1/history/bars?provider=alpaca&symbol=SYNTHA&feed=sip&adjustment=raw&timeframe=1Day&currency=USD&asof=2024-12-31&start=2024-01-01T00:00:00Z&end=2024-01-05T23:59:59Z&limit=252
```

Invented example success (the same `series` object format is used in discovery):

```text
{
  "schema_version": 1,
  "series": {
    "provider": "alpaca", "symbol": "SYNTHA", "feed": "sip",
    "adjustment": "raw", "timeframe": "1Day", "currency": "USD", "asof": "2024-12-31"
  },
  "bars": [{
    "timestamp": "2024-01-02T05:00:00Z",
    "open": "100.00000000", "high": "105.00000000", "low": "99.00000000",
    "close": "103.00000000", "volume": "1234567.00000000"
  }]
}
```

OHLC and volume are exact strings with eight fractional digits, converted
from stored scaled integers through Ada decimal types without binary floating
point. No gaps are filled and no resampling, adjustment or feed fallback takes
place. A range contains observation **labels**, not retrieval times or the
time a completed bar became available. `asof` fixes symbol mapping; it is not
historical vintage or a point-in-time availability cutoff. Provenance and
retrieval times are not returned.

### Stored availability and initial range

For example, the invented request
`/api/v1/history/availability?provider=alpaca&symbol=SYNTHA&feed=sip&adjustment=raw&timeframe=1Day&currency=USD&asof=2024-01-05`
could return:

```text
{
  "schema_version": 1,
  "series": {
    "provider": "alpaca", "symbol": "SYNTHA", "feed": "sip", "adjustment": "raw",
    "timeframe": "1Day", "currency": "USD", "asof": "2024-01-05"
  },
  "observation_count": "4",
  "first_timestamp": "2024-01-02T05:00:00Z",
  "last_timestamp": "2024-01-05T05:00:00Z",
  "suggested_range": { "start": "2024-01-02T00:00:00Z", "end": "2024-01-05T23:59:59Z" }
}
```

The count is an exact canonical decimal **string** (0 through 9,223,372,036,854,775,807),
not a JavaScript number. A valid identity with no matching rows returns `"0"`
and null for both timestamps and the suggested range. Availability describes
observations present in SQLite under this full series identity, not provider
coverage, exchange-session completeness, or point-in-time availability.

For up to 1,000 rows, the recommendation covers the entire stored UTC date
extent. For larger series, the worker finds the 1,001st most recent stored label
and starts on the first observed UTC day strictly after that label's day. The
range ends on the latest stored day. It excludes the entire boundary day even
if some of its rows would fit. If the latest day itself exceeds the limit,
the recommendation is null, even if an earlier manual range could fit. This is
not resampling or truncation. A bars call must specify `limit=1000` to accept up
to 1,000 rows; the default bars limit remains 252.

Count, timestamps, and range share one read snapshot. The later bars request
gets its own snapshot; a concurrent compatible commit can change the result or
lead to `result_limit`. Narrow the requested dates and retry explicitly.

### One-minute history

These routes exist in every history composition but answer an authorized request
with 403 `minute_history_disabled`, without reading its query or the database,
unless the server was started with `--minute-history`. When enabled, each
successful symbol page carries the response headers
`Market-History-Capabilities: minute-bars-v1` and
`Market-History-Analysis-Capabilities: minute-analysis-v1`. The second one is
separate because clients compare the whole value of the first. A server that
sends only the first offers minute bars without indicators. Response bodies of
the daily routes are unchanged, and unauthorized responses carry neither header.

Only the exact timeframe `1Min` is accepted; others are 422
`unsupported_series`. Every label in a request or response is a canonical UTC
whole minute, `YYYY-MM-DDTHH:MM:00Z`, up to `9999-12-31T23:58:00Z` so that its
interval end is representable. Three times must not be confused:

- `timestamp` is the label: the first instant of the interval, included.
- The interval end is the label plus `interval_seconds`, excluded. A range
  selects labels, so the interval of the `end` label finishes after `end`.
- Publication time is not stored or returned. Neither the label nor the interval
  end shows when a provider first published the observation. A
  [replay](replay.md) models that time separately.

Invented example of `minute-availability` for a series with 1,001 rows on one
UTC date:

```text
{
  "schema_version": 1,
  "series": {
    "provider": "alpaca", "symbol": "CROWDED", "feed": "sip", "adjustment": "raw",
    "timeframe": "1Min", "currency": "USD", "asof": "2024-12-31"
  },
  "observation_count": "1001",
  "first_timestamp": "2024-03-05T00:00:00Z",
  "last_timestamp": "2024-03-05T16:40:00Z",
  "window": { "start": "2024-03-05T00:01:00Z", "end": "2024-03-05T16:40:00Z", "observation_count": 1000 }
}
```

The total is an exact decimal string, as for daily availability. `window`
describes at most 1,000 stored rows: the latest ones, or with `before` or
`after` the ones nearest to that label on its earlier or later side. Its `start`
and `end` are stored labels, valid as an inclusive `minute-bars` range, and its
count is a number. It is null for an empty series or when no row lies on the
requested side. Unlike the daily recommendation it is not aligned to whole
dates, so a crowded date stays reachable. Rows outside the window are described
by the total and extent, not dropped silently.

`minute-bars` returns the `bars` objects described above, in strictly increasing
order. More than 1,000 matching rows is 400 `result_limit` with no partial data.
Missing minutes are absent from the array: they are not filled, explained or
treated as a market closure. Extended-hours rows are returned like any other.

A stored `1Min` label that is not a valid whole minute is a database defect and
gives 500 `database_failure` without partial data. `minute-bars` checks every row
it reads, including the one that shows an overflow. `minute-availability` checks
every row of the offered window and the first and last label of the series. Other
rows are only counted, so a defect elsewhere appears when a window or range
reaches it.

One statement gives the total and the window, so both come from one snapshot;
`minute-bars` reads its own. A commit in between can lead to `result_limit`. The
window is an index seek of at most 1,000 entries, whose labels are the only ones
held in memory. The exact total scans the covering index entries of the series
inside SQLite. No prices are read, but the time grows with the series.

### Daily analysis

`GET /api/v1/history/analysis` requires the history bearer, including on the
collection terminal. No operation token, write, background job or service call.
Use canonical inclusive UTC timestamps as for bars and an optional `from`
Gregorian `YYYY-MM-DD` interpreted as UTC midnight, no later than `start`.
Example invented target (omit `from` for default initialization):

```text
/api/v1/history/analysis?provider=alpaca&symbol=SYNTHA&feed=sip&adjustment=raw&timeframe=1Day&currency=USD&asof=2024-12-31&start=2024-04-01T00:00:00Z&end=2024-05-01T23:59:59Z&indicators=s20-e50-b20_2-r14-m12_26_9-a14&from=2020-01-01
```

`indicators` is one to eight case-sensitive entries separated by `-`, at most
64 decoded ASCII bytes. No whitespace. In this table `N`, `F`, `S`, `G` are
canonical positive decimal integers 1–4096 (no sign or leading zeroes), `F < S`.
`K` is a positive decimal 0.001–100 with one to three integer digits, optional
dot and one to three fractional digits, no exponent, redundant leading zeroes
or trailing fractional zeroes. Use `0.5`, `2` or `99.999`, not `.5` or `2.0`.

| Entry | Meaning | Output keys besides `config` |
| --- | --- | --- |
| `sN`, `eN` | SMA, EMA; at most four combined, no repeated kind/period | `values` |
| `bN_K` | Bollinger | `middle`, `upper`, `lower`, `standard_deviation` |
| `rN`, `aN` | RSI, ATR | `values` |
| `mF_S_G` | MACD fast, slow, signal | `line`, `signal`, `histogram` |

Only one each of Bollinger, RSI, ATR and MACD. The maximal configuration
`s4096-s4095-e4096-e4095-b4096_99.999-r4096-m4095_4096_4096-a4096` fits
even with all daily fields at maximum width and `from`: 306 raw target bytes,
314 with browser-encoded timestamp colons. The unchanged 512-byte raw limit
permits 99 further escaped bytes in that case; percent-encoding **every** value
byte can exceed the limit (684 bytes). Do not escape unreserved bytes needlessly.

Success has exactly `schema_version: 1`, `series` and `bars` as above, plus:

- `calculation`: `first_timestamp` (actual first processed UTC label or null
  iff none), `preceding_observations` (integer count strictly before `start`),
  `observations_processed` (integer preceding count plus bars length, ≤16,384),
  `full_stored_prefix` (boolean true iff `from` absent). Even an empty display
  may have preceding observations. Without `from`, the lower bound is
  `0001-01-01T00:00:00Z`. With it, the first stored row at or after the bound
  seeds a fresh replay. The inclusive upper bound is `end` in both cases.
- `indicators`: objects in request order, each containing the exact `config`
  entry string and only the output arrays listed above. Every array has one
  string or null per returned bar, aligned by index. For example with two rows,
  no preceding bars and config `m1_2_2`: `{"config":"m1_2_2","line":[null,"1.00000000000000000000E+0000"],"signal":[null,null],"histogram":[null,null]}`
  for a two-unit close increase. Unready is null, never zero. See the
  [seed and readiness table](indicators.md#definitions-and-first-ready-observation).

One full-key `ORDER BY timestamp LIMIT 16385` statement on the existing
read-only worker supplies both replay and exact bars. It is released before
computation. Only the first excess row is needed; no preceding bars or samples
are exposed. One chronological update per configuration per observation, no
future inputs. Overlaps agree with the same history and seed. Later requests
can see commits, including backfills that change initialization. Explicit
shortening can change recursive results. Neither overflow returns a partial
analysis. See [operator guidance](https://github.com/zackboll/ada-market-framework/blob/main/docs/indicator-terminal.md).

#### Derived numbers and capacity

OHLCV keeps the unchanged exact representation. Derived values use ASCII
`-?D.D{20}E[+-]D{4}` (`D` is one digit, dot literal), 28 or 29 bytes, no
locale separators. One leading digit, normalized except zero. Ada Float_IO
writes 21 significant digits, sufficient for round-trip with correctly rounded
conversion for the pinned 64-bit binary significand (`ceil(1+64 log10(2))`).
This does not make the calculation exact. Non-finite values are rejected, not
emitted. The client checks syntax, exponent bounds and finite conversion;
binary64 rounds the decimal to the nearest representable value, potentially
subnormal or signed zero for very small magnitudes. The inspector keeps the
wire text, not the converted value. See also [library limitations](indicators.md#precision-and-resource-bounds).

The endpoint has a 1 MiB success budget. Pinned Sparrow 1.0.0 uses growable
`Sparrow.Buffers` for response content and HTTP/1 transmission output (including
headers), each with `Max_Capacity = 2**30`. No increase to global limits.
At most 184 bytes per compact bar including separator, 13 × 32 per row for
quoted derived strings with separators (`null,` takes only five), plus a
conservative 4,096 bytes for envelope, seven-field identity, calculation,
eight config objects, names and array brackets: **604,096 bytes** for 1,000.
The serializer and client enforce the endpoint cap; no streaming/truncation.
In addition to HTTP buffers, temporary memory is bounded by 16,384 exact bars
plus at most 1,000 displayed copies, 13,000 sample slots, vector and string
overhead, a working row and states (up to five 4,096-entry 8-byte rings).
Maximum 131,072 updates. Bollinger scans its period on each ready update, at
most `4096 × (16384 − 4096 + 1) = 50,335,744` deviations. The single worker
can delay other requests; no hard execution deadline. See [qualification](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/WEB-006.md).

### One-minute analysis

`GET /api/v1/history/minute-analysis` calculates the same indicators over a stored
`1Min` series. It has the opt-in, authorization and label rules of the other
[one-minute routes](#one-minute-history) and the `indicators` grammar,
`calculation` and `indicators` objects, derived-number format and limits of the
[daily analysis](#daily-analysis). The differences are:

- `start`, `end` and `from` are whole-minute labels `YYYY-MM-DDTHH:MM:00Z`. A date
  is rejected. `from` must not be later than `start` and need not be stored.
- The response adds `interval_seconds: 60`.
- One period is one stored observation, not one elapsed minute. Missing minutes
  add no observation, price or zero. Gaps, midnight, closures and session
  boundaries reset nothing, and extended-hours rows count like any other. True
  range therefore uses the close of the previous stored observation, across any
  gap.
- Every row read is checked, including warm-up rows and the row that shows an
  overflow. A label that is not a valid whole minute gives 500 `database_failure`.

Invented example target:

```text
/api/v1/history/minute-analysis?provider=alpaca&symbol=SYNTHA&feed=sip&adjustment=raw&timeframe=1Min&currency=USD&asof=2024-12-31&start=2024-01-03T14:30:00Z&end=2024-01-03T20:59:00Z&indicators=s20-r14&from=2024-01-03T09:00:00Z
```

Without `from` the calculation starts at the earliest stored observation. Sixteen
thousand minutes are only some weeks of trading, so a longer history often gives
400 `history_limit`. The server then never shortens the history or moves the
start. Send a `from`, for example equal to `start`. This changes readiness and
can change EMA, RSI, MACD and ATR values. With the same stored rows and the same
start, overlapping ranges give identical samples. More than 1,000 displayed rows
is 400 `result_limit`; if both limits are exceeded, the answer depends on which
one the rows reach first in label order.

The maximal configuration with the widest identity and `from` takes 323 raw target
bytes, or 335 with browser-encoded colons, of the 512 allowed. Percent-encoding
**every** value byte would take 721 and is rejected with 414. The largest
response measured, 1,000 rows and 13 columns, has 589,712 bytes. With every sample
at its maximum 29 characters it has 600,712, within the 604,096-byte bound derived
above and the 1 MiB budget. See the
[qualification](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/WEB-008.md).

### Errors and resource bounds

Application errors use `{ "error": { "code": "result_limit", "message": "Choose a narrower historical range." } }`.
They never echo inputs, paths, headers, credentials, SQL or exception details.

| HTTP | Application code / outcome |
| --- | --- |
| 400 | `invalid_authority`, `unexpected_body`, `invalid_query`, `result_limit` (display), `history_limit` (analysis prefix; use a later `from` or earlier `end`) |
| 401 | `unauthorized` (`WWW-Authenticate: Bearer`) |
| 403 | `minute_history_disabled` (authorized request to any minute route without the startup opt-in) |
| 404 | `not_found` |
| 405 | `method_not_allowed` (`Allow: GET`; no response body for HEAD) |
| 414 | `target_too_long` |
| 422 | `unsupported_series` (non-`1Day` bars, analysis or availability request, or non-`1Min` minute request, with otherwise valid query) |
| 500 | `database_failure` for storage/read failures; `numerical_error` for indicator numerical failure; `internal_error` for unexpected application failures |
| 503 | `database_busy` or `worker_unavailable` for an application worker-context failure; a full Sparrow queue is a pre-handler 503 with fixed plain-text `Service Unavailable` |

Sparrow can reject malformed, excessive or overloaded requests before invoking
the handler. Those replies are not application JSON and do not carry the app's
response headers; the queue-full reply contains no private data. At connection
capacity new connections can be closed without a response. A request rejected
by transport/authority/method checks need not receive 401.

The listener has 16 connections, one reactor, one storage worker, and four
pending worker requests. The smaller queue sheds work before occupying all
connections under pure historical load; health is not an admission reservation.
The request head is at most 4,096 bytes and the raw target at most 512. Even
percent-encoding every value byte gives conservative maxima of 142 bytes for
symbol discovery, 428 for series discovery (including the full 93-byte cursor),
495 for bars (459 for `1Day`), and 352 for availability (316 for `1Day`). With `1Min` the
maxima are 447 for minute bars and 391 for minute availability. Names,
delimiters and paths are included.

The application caps both availability success bodies and errors at 4 KiB, both analysis routes at 1 MiB, and other
historical success bodies at 256 KiB. A daily availability success is at most 400
compact ASCII bytes: at most 167 bytes for the daily identity object, 19 for
count digits, 80 for four timestamp values, and 134 for field names, quotes and
structural punctuation. A minute availability success is at most 416: the same
167, 19 and 80 bytes, 4 for the digits of the window's count, and 146 for field
names, quotes and punctuation. The widest identity with 1,000 stored rows takes
401 of them. A null field is smaller and no escaping is needed.
A compact bar object takes at most 183 bytes, plus a comma per row. Each identity
is under 200 bytes with all validated widths. The 1,000-row array plus envelope
is under 185,000 bytes; series pages (128 identities plus one cursor) are below
26 KiB and symbol pages (256 × 35 bytes plus envelope/cursor) below 10 KiB.
There are no escape expansions for the allowed characters in these values.

## Worker and storage details

Sparrow 1.0.0 worker start/stop hooks open and close one persistent SQLite
connection in the same worker task that prepares and executes all historical
queries. The reactor handles health without SQLite. Sparrow owns request and
response lifetimes from queue through dispatch and drops results for closed
connections; the application retains neither object nor callback. A disconnect
does not cancel a running query. The v1 lock-preserving header check happens
once, in startup: the waited child only performs async-signal-safe file reads
and `_exit`, so its descriptor close does not remove parent SQLite locks.
No per-request open, fork, write, collection or DB reconfiguration occurs.

Queries bind all caller values. For discovery and bars, SQL `LIMIT` is the requested page/row size plus
one; the extra result determines continuation or overflow. Each statement
releases its snapshot on return or failure. Standard compatible external
rollback-journal transactions are allowed; do not replace or reconfigure a
live DB. SQLite's existing 250 ms busy policy applies per lock acquisition.
A row-count limit does not bound execution time: DISTINCT can visit multiple
index entries per returned row, an exact availability count can scan the full
selected index range, and disk operations can block. No hard deadlines
or resource isolation against a hostile local peer are claimed.

`alr exec -- make test-history-web` uses invented rows and temporary private
databases only, including the minute availability and bars routes ([WEB-007](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/WEB-007.md)). `make test-indicator-web` covers both analysis routes. See the [qualification record](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/WEB-003.md) for query
plans and the baseline regression matrix, and [WEB-005A](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/WEB-005A.md) for
availability query-plan and snapshot evidence.