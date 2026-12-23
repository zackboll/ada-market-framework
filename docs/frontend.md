# Ada Market Terminal

This guide covers the terminal for **invented** daily market observations. Ada
owns the data, validation and exact values. The browser renders them and never
reads SQLite, uses broker credentials, or makes requests to a data provider.
The optional [historical terminal](historical-terminal.md) reuses the chart,
inspector and viewport controls but uses a separately built shell and API client.
Its optional one-minute mode uses UTC minute coordinates in the same chart; the
day coordinates described below apply to daily data.

![Ada Market Terminal showing three months of synthetic candlesticks, volume and exact inspection values](images/web-002-terminal.png)

## Debian 13 quick start

Install the [native prerequisites and Alire toolchain](../README.md#build-with-alire-recommended)
first (Alire 2.1.1, GNAT Native 14.2.1 and GPRbuild 25.0.1). Use Node.js
**22.23.5** and its bundled npm **10.9.9**. For example, on Debian 13 x86-64,
from the checkout root, install the verified official Node archive without sudo:

```sh
(
  set -eu
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  name=node-v22.23.5-linux-x64
  curl -fsSL "https://nodejs.org/dist/v22.23.5/$name.tar.xz" -o "$tmp/$name.tar.xz"
  printf '%s  %s\n' cdeb8670a0c81f51b4dc4ac61919f9b1ad917b304bf8221eb939570663d240f8 \
    "$tmp/$name.tar.xz" | sha256sum --check
  mkdir -p "$HOME/.local/opt"
  tar -xJf "$tmp/$name.tar.xz" -C "$HOME/.local/opt"
)
export PATH="$HOME/.local/opt/node-v22.23.5-linux-x64/bin:$PATH"
node --version  # v22.23.5
npm --version   # 10.9.9
alr exec -- make build-terminal
./build/bin/market-terminal --port 8080
```

Open <http://127.0.0.1:8080/charts>. The executable needs neither Node.js, npm,
Python, a Vite server, nor a runtime asset directory. It needs the usual native
Ada server runtime libraries, including OpenSSL 3. Stop with Ctrl+C or SIGTERM.
The original demo is still at `/`; normal `alr build` builds `market-server`,
which has no `/charts` UI and does not need Node.js even at build time.

## Frontend tools and source layout

| Dependency | Pinned version | Use / license |
| --- | --- | --- |
| Node.js / npm | 22.23.5 / 10.9.9 | Supported Node 22 LTS, above Vite's 22.12 minimum; npm ships with this Node release. |
| TypeScript / `@types/node` | 5.9.3 / 22.20.7 | Strict browser and test types; Apache-2.0 / MIT. |
| Vite | 7.3.8 | Framework-free production build with locked tooling; MIT. |
| TradingView Lightweight Charts | 5.4.0 | Candles, histogram, synchronized resizable panes, crosshair and time scale; Apache-2.0. |
| fancy-canvas | 2.1.0 | Transitive canvas support; MIT. |
| Playwright | 1.65.2 | Locked Chromium and Firefox qualification; Apache-2.0. |

`web/frontend/src/api` contains the runtime decoder and same-origin Fetch
client. `src/charts` owns the TradingView adapter and approximate conversions.
`src/components` contains the inspection and calendar-range behavior; `main.ts`
binds UI state, and `styles.css` and `index.html` own presentation. `tests/unit`
uses Node's built-in runner, `tests/browser` uses Playwright, and `scripts`
contains the build-time asset generator. There is no frontend framework.

Use `alr exec -- make build-terminal` after editing for the production preview.
Stop and restart the executable to pick up changes. `make build-frontend` only
installs the lockfile with `npm ci`, type-checks, bundles, and generates Ada
sources; it does not build the server. Network access may be needed to install
public dependencies and test browsers, but not to run the terminal. The Vite
development server is not part of this workflow or the qualified deployment.

### Embedded asset profile

The `MARKET_WEB_PROFILE=terminal` scenario in `gpr/market_http.gpr` and
`gpr/market_server.gpr` selects the generated `Market.Web.Terminal_Assets` body
instead of the Ada-only stub. Both use the same `Market.Web.Server.Run`,
handler and CLI source. Terminal web and CLI object directories are separate
(`build/obj/terminal_http`, `build/obj/terminal_server`); the core is shared.

Vite writes to `build/terminal/dist`. The Python generator checks a four-file
inventory (no extra output or symlinks), exact bytes and size bounds, and writes
Ada source plus a path/size/SHA-256 manifest under `build/terminal/generated`.
Only `/charts`, `/charts-assets/terminal.css`, `/charts-assets/terminal.js`, and
`/charts-assets/notices.txt` are served. The build refreshes the output, checks
for stale or missing generated files before GPRbuild, and removes any previous
terminal binary at the start of `build-terminal` so a failed build cannot pass
off an old executable as new. A direct GPR build with no generated package
fails; prefer the Make target, which also rebuilds from source. Already built
binaries are self-contained and are not affected by deleting or editing build
files. No runtime path lookup, source maps, source directories, or node_modules
are served. Bundle and generated sources are not committed.

### Notices and security

The footer includes the required upstream TradingView notice and a direct,
user-selected link; it replaces the library's in-chart attribution logo.
The [third-party notices](../web/frontend/legal/THIRD_PARTY_NOTICES.txt) cover
Lightweight Charts, fancy-canvas and the embedded tslib portions. The build
serves them together with the Apache-2.0 license text. Build/test tools are
not bundled into the browser; dependency licenses remain in their packages.

Only successful terminal HTML (`/charts`, `/history` in the historical and
collection compositions, or `/research`) adds `img-src data:`, for the inline
SVG favicon of the chart and history pages; the research page has no favicon.
This prevents an implicit Firefox favicon fetch, without permitting a network
image source. No inline or eval script allowance and no style relaxation are
needed. Scripts, CSS, and Fetch requests stay on the same origin. No CDN,
telemetry, remote fonts, permissive CORS, provider calls, or runtime transfers
of private data. Loopback does not authenticate local processes; do not proxy
or expose this server. See [web architecture](web-architecture.md#local-security-and-future-boundary).

## Data and chart behavior

```sh
curl --noproxy '*' -fsSG http://127.0.0.1:8080/api/v1/demo/chart-bars \
  --data-urlencode symbol=SYNTHD \
  --data-urlencode start=2024-12-18T05:00:00Z \
  --data-urlencode end=2024-12-18T05:00:00Z \
  --data-urlencode limit=1
```

The endpoint returns v1 series metadata and ordered `bars` for a canonical UTC
whole-second inclusive time range. There are 252 observations from January 2
through December 18, 2024, with skipped dates and invented winter `05:00:00Z`
and summer `04:00:00Z` labels. These are **not** exchange sessions or a DST
calendar. `limit` is optional, from 1 to 252 with default 252; exceeding it is
an error, not partial success. An empty bounded query returns `bars: []`.
The original `SYNTHA` demo API retains its separate three-row limit.

Prices and volume are JSON strings with exactly eight fractional digits and
at most ten integer digits. Prices are positive and enclose open and close in
the low–high interval, and volume is nonnegative. Maximum magnitude is
`9999999999.99999999`. `decodeChartBars(unknown)` in TypeScript checks format,
metadata, requested dates, one observation per day, bounds, ordering and exact
OHLC relationships by decimal-string comparison. It does not calculate
financial values. `mountMarketChart` converts validated values only for the
chart. For instance, the maximum volume becomes `10000000000` as a JavaScript
number; the crosshair inspector and its keyboard-accessible table retain the
original `9999999999.99999999` string.

The date sent to TradingView is the `YYYY-MM-DD` prefix of each validated UTC
label, not its date in the browser time zone. The exact label remains in the
inspector. The chart uses one time scale and two independent vertical scales.
Move the crosshair on either pane to inspect the original row; on leaving a
data point the last selected row stays in the table. Previous/Next observation
buttons permit keyboard inspection independently of the visible chart range.

The UI initially fits all rows. The 1/3/6/12-month presets subtract calendar
months from the latest **available observation date**, clamp the day to the
end of the target month (e.g. March 31 → February 29 in 2024), and start at the
first observation on/after that cutoff. If the cutoff predates all rows, the
preset fits everything. Gaps are not filled. The time scale skips unobserved
dates, so it shows evenly spaced observations rather than elapsed-time gaps.
Use wheel zoom, drag to pan, drag the pane separator to resize, or toggle the
volume pane. These interactions and presets use only the already fetched rows.
Explicit Reload requests health and chart data; a five-second combined deadline
and cancellation/ownership token prevent an old load from replacing newer state.

## Qualification

With Node and Alire on `PATH`, install browsers with the locked local runner:

```sh
(cd web/frontend && npm ci && npm exec --no -- playwright install --with-deps chromium)
alr exec -- make test-frontend
# Optional Firefox qualification (install its native packages/binary first):
(cd web/frontend && npm exec --no -- playwright install --with-deps firefox)
TEST_FIREFOX=1 alr exec -- make test-frontend
```

The browser job starts the actual built Ada binary on an available loopback
port from a temporary directory, waits for health, and terminates it on success
or failure. It checks that the port can be reused. Tests examine painted candles
and bars, the actual visible range, zoom/pan, crosshair selection, the exact
table, pane resize/toggle, errors, invalid payloads, and the request inventory.
`build/terminal/browser-results` contains synthetic desktop and compact
screenshots. The separate hosted job uploads Chromium screenshots on success.
See the [qualification record](tasks/WEB-002.md) for byte budgets and results.