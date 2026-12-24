# Ada Historical Market Terminal

Use the optional terminal to inspect an existing, locally authorized storage v1
SQLite database. It runs the [read-only historical REST API](historical-api.md)
and embedded UI in one Ada process, on numeric IPv4 loopback only. The headless
`market-history-server` is still available and has no dashboard. Neither
historical executable contacts a provider or the installed market-data service.
The separately built [collection terminal](collection-terminal.md) reuses this
dashboard but is not a mode unlocked by the historical token or executable.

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
   timeframe, currency, and asof. No option is preselected. `1Min` entries use
   the [one-minute controls](#one-minute-series) if the operator enabled them.
   Other entries are marked unsupported and cannot be queried in the chart. **Asof** identifies
   the provider's symbol mapping, not retrieval time, adjustment vintage or
   historical point-in-time availability. Changing the symbol or series clears
   the previous observations, stored availability, and query dates.
3. The terminal checks **Stored availability** only for the series you selected:
   the exact count and the first and last stored UTC timestamps. It fills
   **Start date** and **End date** with the server's recommendation and
   automatically loads the chart and exact inspector. The initial query covers
   the whole stored extent if it fits, or the most recent whole UTC days ending
   on the latest stored date that fit within 1,000 observations. If the series
   is empty, there is no chart request. If no recent whole-day range fits, choose
   dates manually. If the check fails, use **Retry availability**. There is no
   fallback to today's date.
4. Change the query dates manually or use a **Database query range preset**,
   then choose **Load historical data**. The range is inclusive, from
   `T00:00:00Z` on Start to `T23:59:59Z` on End. The displayed **Loaded UTC
   extent** reports actual timestamps returned by that request, separately
   from the query dates and stored extent. Availability and bars use separate
   snapshots, so new commits can change results or cause a result-limit error.
   Narrow the range if necessary; nothing is clipped or split.

| Database query preset | Dates filled (does not query until explicitly loaded) |
| --- | --- |
| Latest month / Latest year | One / twelve calendar months ending on the last stored UTC date, clamped to the stored extent. Neither preset guarantees a row count. |
| Latest 1,000 | The server's recommended bounded range of whole UTC dates, when available. |
| All stored | The entire stored extent; disabled when the known count exceeds 1,000. |

**Visible range** buttons, wheel zoom, drag pan and the volume toggle operate
only on the loaded observations. **All / Fit** does not load more history. The
chart uses UTC label days, not the browser's timezone. It leaves missing dates
unfilled; multiple labels for one UTC chart day cause the whole load to be
rejected rather than merged. The chart's numeric coordinates are approximate.
The crosshair and keyboard Previous/Next buttons display the original exact
eight-place OHLCV strings and full UTC label.

**Technical indicators** adds SMA, EMA, Bollinger Bands, RSI, MACD and ATR.
With applied indicators, one analysis GET replaces the chart bars GET. Its
calculation extent is separate from the stored, requested, loaded and visible
extents. See [overlays, panes and warm-up](indicator-terminal.md) before
selecting a shortened history. The inspector retains approximate derived text
alongside exact OHLCV. Lock also resets settings and derived results.

### One-minute series

Start the terminal with `--minute-history` to let token holders browse stored
`1Min` series. This is an additional disclosure, off by default, and the
collection terminal does not offer it. The page learns about it from the first
authorized symbol page. Without it, `1Min` entries stay marked unsupported.

1. Select a `1Min` identity. The terminal shows the exact stored count and
   extent, fills in the latest window of at most 1,000 observations and loads
   it. The window may start in the middle of a date.
2. **First label (UTC)** and **Last label (UTC)** set another range. Both are
   inclusive whole minutes in UTC, whatever the browser's time zone; the browser
   may display the fields in a 12-hour format. Choose **Load minute data**. A
   range with more than 1,000 observations is rejected, not shortened.
3. **Load preceding window** and **Load following window** load up to 1,000
   stored observations next to the range last loaded. **Load latest window**
   returns to the end of the series.

The query fields, chart, inspector and loaded extent always describe the same
window. They change together when a replacement has loaded. If a replacement
fails, is overtaken by another request or finds nothing further in that
direction, the last loaded window stays, and paging continues from it. Editing a
label, selecting another series and **Lock** clear the window at once.

If the server is restarted without the option, the next minute request is
refused. The terminal then clears all minute data and fields, hides the minute
controls, marks the `1Min` entries unsupported and says why. The token, the
catalog and daily series stay usable. After the operator enables the option
again, choose **First symbol page** to offer minute series again.

Candles use their UTC minute as the coordinate, and the axis, crosshair and
visible range show UTC. The terminal shows the requested and loaded labels
separately, with the end of the last interval. The chart places observations
side by side, so elapsed time is not to scale. Each jump between stored labels is
drawn as one empty slot, however long it is, and stated in the text and the
inspector with the number of missing labels. At full zoom-out on a narrow screen
a slot can be thinner than a pixel; rely on the text. A jump means only that no
row is stored. The terminal adds no bars and infers no closures.

The inspector keeps the exact eight-place values and adds the interval start and
end. Publication time is not stored. **Last 60 rows**, **Last 240 rows**, zoom
and pan use only the loaded rows.

**Technical indicators** work here too, with their own list, calculation start and
visibility. Daily settings are kept apart and return with a daily series. With
applied indicators, one request loads the bars and the samples of a window
together, and the paging buttons keep using the applied settings. Editing the list
leaves the loaded window as it is until **Apply indicators** succeeds. See
[one-minute series](indicator-terminal.md#one-minute-series) for the calculation
rules and for histories over the limit. If the server offers minute bars without
indicators, the controls are hidden and a note says so.

## Authorization, errors and limitations

Only the approved same-origin historical GETs carry `Authorization: Bearer`;
Fetch rejects redirects and omits ambient credentials. The active token lives
in JavaScript memory, not in URLs, the history stack, cookies, storage or logs.
**Lock**, a current HTTP 401, reload or navigation clears the application token,
catalog, availability, query dates, chart and inspector. Back/forward restoration remains locked. There
is no session or automatic refresh. Requests have five-second browser deadlines;
obsolete responses cannot update the UI or trigger an obsolete chart load.
Editing a query date while availability is pending cancels that automatic load;
an explicit availability retry preserves those dates. Browser cancellation does not interrupt
a query already executing on the server. Busy, overloaded, invalid, unavailable
and timed-out requests show fixed diagnostics. Retry only via an explicit action;
there is no automatic retry and no fallback to invented observations.

Do not expose the port via a proxy or tunnel. Browser memory, extensions,
developer tools, password managers, screenshots, privileged and compromised
same-UID processes are outside the confidentiality guarantees. Lock clears
application state; it is not secure erasure. An authorized token holder can read
and copy the selected database. Stored availability does not determine provider
coverage, entitlement, exchange-session completeness, or what was knowable at any
historical point. Production data selection and disclosure require separate
operator authorization; do not commit or upload private databases or captures.

## Build inventory and checks

`-P gpr/market_history_server.gpr -XMARKET_WEB_PROFILE=history_terminal` chooses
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
See [WEB-008](tasks/WEB-008.md), [WEB-007](tasks/WEB-007.md), [WEB-005A](tasks/WEB-005A.md) and [WEB-004](tasks/WEB-004.md) for the verification records.

![Historical market terminal showing stored availability, query presets, and an automatically loaded invented chart](images/web-005a-history-terminal.png)

![One-minute chart of 388 invented observations with two missing labels, UTC axis and exact inspector](images/web-007-minute-history.png)

![The same invented one-minute series on a narrow screen](images/web-007-minute-history-narrow.png)
