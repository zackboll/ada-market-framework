# Ada Historical Market Terminal

Use the optional terminal to inspect an existing, locally authorized storage v1
SQLite database. It runs the [read-only historical REST API](historical-api.md)
and embedded UI in one Ada process, on numeric IPv4 loopback only. The headless
`market-history-server` is still available and has no dashboard. Neither
historical executable contacts a provider or the installed market-data service.

## Build and unlock

Install the [pinned Ada toolchain](../README.md#build-with-alire-recommended) and
[pinned Node.js/npm build tools](frontend.md#debian-13-quick-start). Select an
already existing authorized database and provision a dedicated local bearer token
(**not** an Alpaca API key). Both files must satisfy the [filesystem and token
policies](historical-api.md#provision-and-run): absolute paths outside Git,
single-link owner-only files in a trusted, owner-only directory, and supported
SQLite v1/DELETE journal mode. The terminal never creates or modifies the DB.

```sh
alr exec -- make build-history-terminal
# In an existing private directory; fail if the token file already exists.
( umask 077; set -C; openssl rand -hex 32 > /absolute/private/history-token )
./build/bin/market-history-terminal \
  --db /absolute/private/history.sqlite3 \
  --token-file /absolute/private/history-token --port 8080
```

Open <http://127.0.0.1:8080/history>. Node.js, npm, Python, Vite and separate asset
files are not needed at runtime. Stop with Ctrl+C or SIGTERM. Before unlocking,
the browser loads only the public shell and static assets; the shell contains
no database, catalog, token, private paths or observations. Enter exactly 64 hex
characters in the masked field (case matters) and choose **Unlock**. The first
authorized symbol page confirms admission. The input is cleared on submission.

## Select and query

1. Select a **Symbol** from the current alphabetically ordered page. The **Next**
   and **First** page buttons issue explicit requests. The UI keeps one page of
   up to 100 symbols and one of up to 100 series, with exclusive continuation
   cursors. Pages are separate SQLite snapshots, not a frozen catalog.
2. Select the **Complete series identity**: provider, symbol, feed, adjustment,
   timeframe, currency, and asof. No option is preselected. Non-`1Day` entries
   are marked unsupported and cannot be queried in the chart. **Asof** identifies
   the provider's symbol mapping, not retrieval time, adjustment vintage or
   historical point-in-time availability. Changing the symbol or series clears
   the previous observations.
3. Choose **Start date** and **End date**, then **Load historical data**. The
   initial End date is today in UTC; Start is that UTC calendar date minus 12
   months, clamped to the end of the target month. Older dates are allowed.
   The range is inclusive, from `T00:00:00Z` on Start to `T23:59:59Z` on End.
   A load returns at most 1,000 observations for the exact selected identity.
   Narrow a range that exceeds the limit; the terminal neither clips nor splits
   it. An empty range says nothing about availability outside that range. The
   API supplies no earliest/latest stored dates. The displayed loaded extent
   reports the first and last timestamps of this successful load, not availability.

**Visible range** buttons, wheel zoom, drag pan and the volume toggle operate
only on the loaded observations. **All / Fit** does not load more history. The
chart uses UTC label days, not the browser's timezone. It leaves missing dates
unfilled; multiple labels for one UTC chart day cause the whole load to be
rejected rather than merged. The chart's numeric coordinates are approximate.
The crosshair and keyboard Previous/Next buttons display the original exact
eight-place OHLCV strings and full UTC label.

## Authorization, errors and limitations

Only the approved same-origin historical GETs carry `Authorization: Bearer`;
Fetch rejects redirects and omits ambient credentials. The active token lives
in JavaScript memory, not in URLs, the history stack, cookies, storage or logs.
**Lock**, a current HTTP 401, reload or navigation clears the application token,
catalog, chart and inspector. Back/forward restoration remains locked. There
is no session or automatic refresh. Requests have five-second browser deadlines;
obsolete responses cannot update the UI. Browser cancellation does not interrupt
a query already executing on the server. Busy, overloaded, invalid, unavailable
and timed-out requests show fixed diagnostics. Retry only via an explicit action;
there is no automatic retry and no fallback to invented observations.

Do not expose the port via a proxy or tunnel. Browser memory, extensions,
developer tools, password managers, screenshots, privileged and compromised
same-UID processes are outside the confidentiality guarantees. Lock clears
application state; it is not secure erasure. An authorized token holder can read
and copy the selected database. The terminal does not determine entitlement,
exchange-session completeness, retrieval time, or what was knowable at any
historical point. Production data selection and disclosure require separate
operator authorization; do not commit or upload private databases or captures.

## Build inventory and checks

`market_history_server.gpr -XMARKET_WEB_PROFILE=history_terminal` chooses
`market-history-terminal` with separate HTTP and CLI/history object directories
(`build/obj/history_terminal_http`, `build/obj/market_history_terminal`). Vite's
historical mode emits `history.html`, `charts-assets/terminal.css` and
`charts-assets/terminal.js` under `build/history-terminal/dist`; the embedder adds
`charts-assets/notices.txt`. These four files alone are embedded. The manifest
under `build/history-terminal/generated` verifies exact bytes and SHA-256; the
same limits apply as in the synthetic build (393,216 bytes per asset, 524,288
combined). The Make target removes old generated output and the old binary
before rebuilding and verifies the generated files before invoking GPRbuild.
The default headless history profile still uses the Ada-only asset stub.

```sh
(cd web/frontend && npm ci && npm exec --no -- playwright install --with-deps chromium)
alr exec -- make test-history-terminal
# Optional, with the pinned Firefox installed as described in the frontend guide:
TEST_FIREFOX=1 alr exec -- make test-history-terminal
```

All qualification uses invented observations and tokens in temporary private
DBs; the hosted Chromium job uploads screenshots made only from these fixtures.
See [WEB-004](tasks/WEB-004.md) for the verification record.

![Historical market terminal showing invented candlesticks, volume, and exact inspection values](images/web-004-history-terminal.png)