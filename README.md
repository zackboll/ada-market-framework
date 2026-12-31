# Ada Market Framework

An Ada-first foundation for personal market-data research. The first provider
is Alpaca, beginning with historical bars for US-listed stocks and ETFs.
The framework is intended to remain independent of a particular data provider,
strategy implementation, GUI, or brokerage account.

## Documentation

The [documentation site](https://zackboll.github.io/ada-market-framework/) has the
guides, compiled examples and Ada reference pages, published from `main`.

| You want to | Start with |
| --- | --- |
| Build the framework and write a first program | [Getting started](docs/getting-started.md) |
| Learn the whole research path | [Daily tutorial](docs/tutorial-daily.md), [minute tutorial](docs/tutorial-minute.md) |
| Pick a library or see the dependencies | [Choosing a library](docs/library-selection.md) |
| Understand how the parts fit together | [Architecture](docs/architecture.md) |
| Add a strategy, indicator or backend | [Extending the framework](docs/extending.md) |
| Collect data and run the local programs | [Operating local services](docs/operations.md) |
| Look up a message or an error | [Troubleshooting](docs/troubleshooting.md) |
| Contribute a change | [Rules](AGENTS.md), [Ada documentation standard](docs/documentation-standard.md), [building the documentation](docs/api-documentation.md) |

## Current status

**The core inspector, bounded Alpaca collector, offline SQLite storage, and
incremental synchronization are implemented.** Zack reported an authenticated
Alpaca collector qualification pass; the exact source revision he tested is not
yet known. See [ALPACA-002](docs/tasks/ALPACA-002.md).

This repository currently provides:

- A reusable Ada library with distinct decimal price and volume types.
- An immutable-through-the-public-API bar value with checked OHLC, symbol,
  UTC timestamp, and source/feed/adjustment fields.
- A streaming CSV inspector that rejects malformed rows, mixed provenance,
  duplicate bars, and non-increasing timestamps within an instrument.
- A loader for small datasets that preserves input ordering.
- A provider-independent Ada library for streaming SMA, EMA, Wilder RSI,
  MACD, Bollinger Bands, and Wilder ATR.
- Deterministic offline daily and minute replay, with separate provider-independent
  Ada strategy interfaces for validated, long-only target-position intentions.
- An offline [minute backtest](docs/intraday-backtest.md) with strict-after
  opening fills, preserved missing slots and an independently checked trace.
  Try `make demo-backtest-minute` or `alr -n exec -- make test-backtest-minute`.
- A [cash-constrained minute portfolio](docs/intraday-portfolio.md) with
  transaction costs, acquisition basis, delayed marks and reconciled equity.
  Try `make demo-portfolio-minute` for fixed shares or `make demo-account-minute`
  for [dynamic sizing from settled balances](docs/intraday-account-feedback.md).
- [Intraday capital allocation](docs/intraday-allocation.md) ranks competing
  purchases against held exposure, retained commitments and a cash reserve.
  Run `make demo-allocation-minute` for the [compiled example](docs/example-minute-allocation.md).
- [Intraday performance](docs/intraday-performance.md) measures returns and
  drawdowns at every evaluation and at each observed trading-day endpoint.
  Run `make demo-performance-minute` for the [split-session example](docs/example-minute-performance.md).
- [Intraday benchmarks](docs/intraday-benchmarks.md) compare completed portfolios
  with cash, fixed shares or an allocated buy-and-hold position. Run
  `make demo-benchmarks-minute` for the [compiled example](docs/example-minute-benchmarks.md).
- An offline [daily-bar backtest](docs/backtest.md) with explicit UTC opening
  schedules, exact next-session-open simulated fills, and a canonical trace.
- A separate [cash-constrained portfolio backtest](docs/portfolio-accounting.md)
  with explicit starting USD, transaction costs, exact P&L and equity, and
  [return and risk analytics](docs/backtest-performance.md). Try
  `make demo-portfolio` for a report on invented observations, or
  `make demo-account-feedback` for equity-based sizing and later settlement.
- A command-line inspector, invented fixtures, and offline regression checks.
- A separate `market-alpaca` command for historical daily and [one-minute bars](docs/intraday-market-data.md) with dataset provenance.
- A reusable SQLite library and separate `market-storage` CLI for verified
  offline imports and deterministic series queries.
- A separate `market-sync` CLI for offline, calendar-relative gap planning and
  bounded daily or one-minute Alpaca collection into SQLite.
- A restricted Unix-socket `market-data-service` and unprivileged
  `market-data-request` CLI, and `market-storage import-export` for authorized
  normalized history with exact values and acquisition provenance. See the
  [data access guide](docs/data-access.md) and administrator deployment notes.
- A loopback-only `market-server` with a versioned, synthetic REST API and a
  minimal browser demo. It neither reads storage nor contacts Alpaca.
- An optional **Ada Market Terminal** with interactive candlestick and volume
  panes, backed by 252 invented daily observations and an exact-value inspector.
- A separate, bearer-authorized `market-history-server` for bounded series
  discovery and exact daily bars from an explicitly selected read-only SQLite DB.
- An optional `market-history-terminal` for same-origin browsing of that API,
  with an in-memory unlock, paginated discovery, and exact OHLCV inspection.
- A separately built `market-collection-terminal` for explicitly authorized
  local collection and normalized import into an existing development database.
- Direct Debian and Alire builds that require no provider credentials.

No shipped CLI accesses an account endpoint or places orders. The standalone
strategy tests run an invented example; no proprietary strategy is included.

## Repository layout

- `gpr/` contains the framework, library, and executable GNAT projects.
  Component test and dependency-probe projects stay with their tests.
- `src/` and `app/` hold the core Ada library and application entry points;
  `indicators/`, `replay/`, `strategies/`, `providers/`, `storage/`, `sync/`,
  `filesystem/`, and `services/` hold the supporting components. `web/` holds
  the browser assets and frontend tooling.
- `examples/ada/` holds compiled API example programs and their expected
  output, shown in the documentation guides (`make test-examples`).
  `examples/data/` holds the invented datasets of the tutorials, and
  `examples/consumer/` is a small application to copy for a project of your own.
- `build/` holds generated output: executables in `build/bin/`, libraries in
  `build/lib/`, objects in `build/obj/`, and frontend assets under
  `build/terminal/`, `build/history-terminal/`, `build/collection-terminal/`, and
  `build/research-terminal/`.

Run Make and Alire commands from the repository root. For a direct GPRbuild
invocation, pass the path under `gpr/`, for example `gprbuild -p -P gpr/market_cli.gpr`.

## Build with Alire (recommended)

Alire manages the compiler/build-tool environment and provider dependencies.
The existing GPR projects remain the source of build settings. The tested
baseline is GNAT 14 with Ada 2022. Toolchain selection is explicit.

Install **Alire 2.1.1** from its
[official release](https://github.com/alire-project/alire/releases/tag/v2.1.1)
and put `alr` on your `PATH`. On an x86-64 Debian workstation:

```sh
sudo apt-get update
sudo apt-get install --no-install-recommends ca-certificates curl git libc6-dev \
  libcurl4-openssl-dev libsqlite3-dev libssl-dev make openssl python3 unzip
(
set -eu
alire_download_dir=$(mktemp -d)
trap 'rm -rf "$alire_download_dir"' EXIT
curl --fail --location --output "$alire_download_dir/alire.zip" \
  https://github.com/alire-project/alire/releases/download/v2.1.1/alr-2.1.1-bin-x86_64-linux.zip
printf '%s  %s\n' \
  09c66bcd8c35dd4b97b72c3d9b76e44caa6964a2db35aba069f396f00f1f64c7 \
  "$alire_download_dir/alire.zip" | sha256sum --check
unzip -q "$alire_download_dir/alire.zip" -d "$alire_download_dir"
mkdir -p "$HOME/.local/bin"
install -m 755 "$alire_download_dir/bin/alr" "$HOME/.local/bin/alr"
)
export PATH="$HOME/.local/bin:$PATH"
alr --version
```

The installation block stops if the download or checksum verification fails.
Keep `$HOME/.local/bin` in your shell's `PATH` for future terminals. Debian 13's
[`alire` package](https://packages.debian.org/trixie/alire) is older than the
version used here; installing `gnat` and `gprbuild` from Debian remains a
supported alternative for the core and inspector below.

Clone the repository, or enter your existing checkout, then select a toolchain
for this project and build:

```sh
git clone https://github.com/zackboll/ada-market-framework.git
cd ada-market-framework
alr toolchain --select gnat_native=14.2.1 gprbuild=25.0.1
alr toolchain --select --local gnat_native=14.2.1 gprbuild=25.0.1
alr update
alr exec -- which gnat gprbuild
alr build
alr exec -- make test
alr exec -- make test-indicators
alr exec -- make test-replay
alr exec -- make test-replay-sqlite
alr exec -- make test-replay-minute
alr exec -- make test-strategies-minute
alr exec -- make test-portfolio-minute
alr exec -- make test-strategies
alr exec -- make test-backtest
alr exec -- make test-portfolio
alr exec -- make test-reference-strategies
alr exec -- make test-backtest-cli
alr exec -- make test-examples
alr exec -- make test-examples-storage
alr exec -- make test-getting-started
make test-getting-started-alire
alr exec -- make test-alpaca
alr exec -- make test-storage
alr exec -- make test-sync
alr exec -- make test-web
alr exec -- make test-history-web
alr exec -- make test-indicator-web
alr exec -- make test-https
alr exec -- make test-filesystem
alr exec -- make test-data-access
alr exec -- make test-export-import
alr run market --args="inspect tests/fixtures/synthetic_bars.csv"
```

These toolchain versions are also selected in CI. `alr update` resolves the
dependencies with those selections, including on hosts with a system GNAT.
Check the effective paths for `gnat_native_14.2.1_` and `gprbuild_25.0.1_`:
with Alire 2.1.1, a local selection alone can leave a different compiler in
the dependency solution. The first selection sets Alire's user-wide default.
Toolchain and dependency installation need network access. Tests use only
synthetic responses and never need credentials. Python 3 is used by the offline
provider, storage, sync, web and HTTPS tests and the optional qualification
verifier, not by any executable. The HTTPS tests generate disposable certificates
with the `openssl` CLI and contact only loopback.
`alr exec -- make test` exposes the selected
tools to the Makefile; plain `make test` uses tools already on your shell's
`PATH`. Alire does not globally add its managed toolchains to that path.

The core and inspector GPRs do not link SQLite, JSON, or HTTP. The collector
uses Sparrow JSON 1.0.0 and system libcurl (7.87+ with asynchronous DNS and
system CA certificates). See the [HTTPS transport guide](docs/https-transport.md).
The SQLite library uses Sparrow SQLite 1.0.0 and
system SQLite 3.37+; the storage CLI uses the offline Alpaca parser, not libcurl.
The server uses Sparrow HTTP and JSON 1.0.0; it links OpenSSL 3 via Sparrow Crypto,
but serves plain HTTP only on IPv4 loopback.
The shared [filesystem component](docs/filesystem.md) requires Linux/glibc and
archive publication requires a filesystem supporting no-replace rename.
To use the framework from your own project, with or without Alire, follow
[getting started](docs/getting-started.md). Local toolchain settings and
the generated lockfile stay under the ignored `alire/` directory. No publication
to the Alire community index is needed to work from this Git checkout.

## Build directly on Debian 13

Install the distribution toolchain once:

```sh
sudo apt-get update
sudo apt-get install --no-install-recommends git gnat gprbuild make
```

Then clone and run the offline example:

```sh
git clone https://github.com/zackboll/ada-market-framework.git
cd ada-market-framework
make test
make demo
```

The project uses Ada 2022. `gprbuild` builds the public library, CLI, and tests
directly; this path does not require Alire. If `make` reports
`gprbuild: No such file or directory`, install the packages above or use
`alr exec -- make test` after selecting an Alire toolchain. Check
`command -v gprbuild` to see whether your shell can find the direct-build tool.

## Expected demo output

The demonstration inspects invented observations:

```text
bars=4
symbols=2
first_timestamp=2026-01-05T14:30:00Z
last_timestamp=2026-01-05T14:31:00Z
source=synthetic
feed=synthetic
adjustment=raw
```

Run the command directly with:

```sh
./build/bin/market inspect tests/fixtures/synthetic_bars.csv
./build/bin/market --help
```

Exit codes are `0` for success, `1` for an invalid/unreadable dataset, and `2`
for invalid command syntax. Successful summaries are written to standard
output; dataset errors go to standard error. `make clean` removes build output.

## Calculate technical indicators offline

Use `with "market_indicators.gpr";` in a consuming Ada project (or import
`gpr/market_indicators.gpr` from this checkout). The indicator GPR is also
exported by the existing Alire crate. Feed validated, completed bars for one
series in timestamp order and read explicitly ready, timestamped results.
Historical replay uses the same `Update` procedures as one-at-a-time processing.

```sh
make build-indicators
make test-indicators      # Python 3 standard library for the Decimal oracle
```

The standalone build depends only on the market core and the Ada toolchain;
the tests need no provider credentials, SQLite, Node.js, or browser. See the
[indicator guide](docs/indicators.md) for an Ada example, formulas, stream rules,
precision, and benchmark results.

## Replay completed daily or minute bars offline

[`Market.Replay`](docs/replay.md) admits one immutable historical snapshot and
advances a simulated clock through complete same-time release batches. Choose
full series keys, a trusted session calendar, replay and evaluation dates, an
explicit release cutoff, and optionally allow missing observations. The SQLite
adapter captures all requested keys in one read-only database transaction.
Neither component runs strategies, models fills, nor connects to a broker.

```sh
make build-replay
make test-replay                      # Ada only; no SQLite or network
alr exec -- make test-replay-sqlite     # Invented data in private temporary DBs
alr exec -- make benchmark-replay
```

For completed `1Min` bars, use [`Market.Replay.Intraday`](docs/replay.md#completed-minute-bars)
with an explicit v2 schedule, or `Market.Replay.Intraday.SQLite` for read-only
capture. Run `alr exec -- make test-replay-minute` to exercise both sources
and the [standalone Ada example](docs/example-minute-replay.md). The minute
clock has a [distinct strategy runner](docs/intraday-strategies.md) in
`market_strategies.gpr`. Implement `Market.Strategies.Intraday.Strategy` and
pass a fresh minute session to `Market.Strategies.Intraday.Runner.Run`.
See the [compiled two-series example](docs/example-minute-strategy.md) or
run `make test-external-strategies-minute`. To simulate fills, pass the snapshot and
strategy to `Market.Backtest.Intraday.Run` instead. See the [compiled execution
example](docs/example-minute-backtest.md). For cash settlement use
`Market.Backtest.Intraday.Portfolios.Run` instead, as in the [compiled
portfolio example](docs/example-minute-portfolio.md). To inspect the account
before each decision, implement `Account_Strategy` and use `Run_With_Account`
as in the [compiled sizing example](docs/example-minute-account-feedback.md).
Run `make test-external-account-minute` to build it outside the framework.
The research CLI
remains daily-only; the [research terminal](docs/research-terminal.md#intraday-mode)
also simulates stored minutes.

## Implement an Ada strategy against offline replay

Import `market_strategies.gpr` and implement `Market.Strategies.Strategy` in
your own Ada project. The runner dispatches once per complete release and
publishes validated evaluation decision batches. Targets are desired positions,
not orders or holdings. No decisions are published during warm-up.

```sh
make build-strategies
make test-strategies                  # Ada only; no SQLite, network or browser
```

See the [strategy guide](docs/strategies.md) for the synthetic consumer,
lifecycle, canonical decision format, and private project pinning.

## Run an offline portfolio backtest

`market-backtest` composes read-only SQLite replay, an explicit UTC opening
schedule and a cash-constrained financial simulation. Choose from four
[reference strategies](docs/reference-strategies.md): cash, fixed-share
buy and hold, dual SMA, and Wilder RSI mean reversion. These are qualification
examples, not recommendations. The demo uses only invented observations.

```sh
alr exec -- make build-backtest-cli
./build/bin/market-backtest --demo
./build/bin/market-backtest --config /absolute/private/research.json --json
alr exec -- make demo-reference-strategies
```

See the [research runner guide](docs/research-runner.md) for the strict config,
report and trace formats, private-data requirements, and external Ada example.

### Typed parameter sweeps from Ada

Use [intraday optimization](docs/intraday-optimization.md) for sequential or bounded parallel minute
sweeps and optional equity comparisons (`make demo-optimization-minute`).
Run `make demo-optimization-minute-parallel` for native tasks and identity parity.
`make demo-optimization-minute-analysis` shows [intraday sweep analysis](docs/intraday-optimization-analysis.md):
filters, rankings, Pareto frontiers and neighbors over completed minute summaries,
with release- and session-clock risk kept separate and no strategy rerun.
Results describe historical in-sample behavior, not out-of-sample robustness.

Import `market_optimization.gpr` to evaluate ordered, typed strategy parameters
against one immutable replay, with fresh fixed-share or account-aware portfolio
state for each admitted candidate. This library is offline and does not read the
research CLI's JSON schema. `make demo-optimization` runs two invented-data
examples sequentially; `make demo-optimization-parallel` shows explicit native
worker selection and verifies matching identities. See the
[optimization guide](docs/optimization.md) for resource limits, canonical
identities and private application integration.
`make demo-optimization-analysis` shows [completed experiment analysis](docs/optimization-analysis.md):
typed filters and ranking, Pareto frontiers, and local parameter sensitivity
without rerunning strategies.

### Chronological validation from Ada

`make demo-validation-regimes` shows [parameter stability](docs/parameter-stability.md)
and [pre-opening market regimes](docs/market-regimes.md) on invented data.
Inspect training rankings without reruns, then reconcile strategy, benchmark
and stressed equity changes across every label, including Unknown.

Import `market_validation.gpr` to select parameters on training sessions and
test only the winner on later sessions with fresh strategy and portfolio state.
The [validation guide](docs/validation.md) covers fixed holdout, rolling and
expanding walk-forward plans, indicator warm-up and independent-reset fold
statistics. `make demo-validation` compares sequential and parallel training
on invented market regimes. The example is not evidence of profitability.

For adjacent evaluation windows, [continuous-capital validation](docs/validation-continuous.md)
replaces the selected strategy in each fold while retaining one funded ledger.
`make demo-validation-continuous` shows synthetic $100 → $110 → $121 equity,
target cancellation, and how this differs from independently funded tests.

Use [benchmark-relative analytics](docs/benchmark-analytics.md) to compare a
completed portfolio or continuous validation with explicit cash or an
executable passive price-return benchmark. `make demo-validation-benchmarks`
shows matched execution costs, relative risk, and cross-fold drawdown on
invented data, without rerunning the active strategy.

[Statistical robustness](docs/statistical-robustness.md) resamples completed
scheduled portfolio returns, optionally paired with a completed benchmark.
`make demo-validation-statistics` compares independent observations and circular
blocks on synthetic data and separates percentile confidence intervals from
different-horizon scenarios. No strategies or benchmarks are rerun.

The same library provides [transaction-cost sensitivity](docs/cost-sensitivity.md).
For continuously funded portfolios, [continuous cost sensitivity](docs/continuous-cost-sensitivity.md)
trains at an explicitly selected baseline and executes frozen parameters on
independent ledgers that react to their own execution costs.
[Continuous intraday cost sensitivity](docs/intraday-continuous-cost-sensitivity.md)
does the same over minute replay, and
[continuous intraday passive benchmarks](docs/intraday-continuous-benchmarks.md)
compare a completed minute validation or cost scenario with cash or an
executable passive investment funded once across every fold.
[Intraday session statistics](docs/intraday-statistical-robustness.md) bootstrap
the trading sessions of any of these results without rerunning them.
[Intraday market regimes](docs/intraday-market-regimes.md) attribute session
profit, costs, benchmark differences and drawdowns by pre-opening conditions.
Run `make demo-validation-minute-regimes` for a synthetic Unknown bucket.
[Intraday parameter stability](docs/intraday-parameter-stability.md) reports how
selected parameters, their neighbors and rankings change between training windows.
Evaluate fixed-share or account-aware strategies under explicit commission and
slippage scenarios, or stress the frozen training winner in each held-out fold.
`make demo-validation-sensitivity` shows with synthetic data why cost effects
need not be monotonic.

### Interactive local research

The optional [research terminal](docs/research-terminal.md) uses that same Ada
runner and an operator-approved startup scope. Apply settings, explicitly run
one simulation, and inspect frozen results with exact financial values,
interactive charts and paginated ledgers. It does not collect data or trade.

```sh
alr exec -- make build-backtest-terminal
./build/bin/market-backtest-terminal --config /absolute/private/research.json \
  --token-file /absolute/private/research-token --port 8081
```

Open <http://127.0.0.1:8081/research>. See the guide for owner-only token
provisioning, invented screenshots and [REST limits](docs/research-api.md).
To simulate stored one-minute bars, start it with `--minute-config` and a
[minute configuration](examples/minute-research-config.json) instead of `--config`.
The page then shows candles with simulated buy and sell markers and two performance
views. See the [intraday guide](docs/research-terminal.md#intraday-mode).

## Collect Alpaca historical daily bars

`market-alpaca collect --request REQUEST.json --output-dir DIRECTORY` accepts
the [non-secret example request](examples/alpaca-request.json): AAPL, MSFT,
and SPY for January 2–5, 2024. Request schema 1 is daily (`1Day`); schema 2 is
for [one-minute bars](docs/intraday-market-data.md), as in the
[minute request](examples/alpaca-minute-request.json). Both use SIP, raw, USD and
ascending order, with explicit timestamps and a fixed `asof` mapping date.
Symbols, time window, and bounds are configurable within the
[request contract](docs/tasks/ALPACA-001.md#request-contract). The collector
does not change the feed or dates if your subscription refuses the request.

Follow the [ALPACA-002 qualification runbook](docs/tasks/ALPACA-002.md) for paper
credentials, a private manual download, and read-only verification. This is not
an automated authenticated check: the user runs it locally and shares only
aggregate results, never downloaded data or credentials.

The command prints the completed run path on stdout and reports missing
symbols on stderr. An entirely empty result is an error. Invalid command
syntax exits `2`; failed collection exits `1`. Exit `0` means a validated run
was published, not that every symbol or exchange session had bars.

Each completed `run-*` contains `raw/page-000001.json` (and subsequent pages),
the original successful response bodies; `bars.csv`, sorted by symbol and UTC
time; and `manifest.json`, with request settings/bounds, run times, counts,
timestamp ranges, missing symbols, and SHA-256 hashes. No existing run is
overwritten. Only consume final `run-*` directories with a manifest; a crash
can leave a hidden `.incomplete-*` directory. Publication is atomic, but
files/directories are not `fsync`ed and power-loss durability is not guaranteed.

## Store and query historical bars offline

Use `market-storage init`, `import`, `summary`, `series`, and `query` on a
database in a private local directory outside **every** Git worktree. Import
validates the completed Alpaca run, its hashes, and raw-to-CSV agreement without
credentials or network access. Keep the original run archive. Queries emit
statistics by default; `--csv` explicitly emits normalized prices and volume.
Daily v1 and minute v2 archives can coexist in the same SQLite v1 database
without migration. Select `--timeframe 1Day` or `--timeframe 1Min` explicitly.
See the [intraday guide](docs/intraday-market-data.md) for the minute request,
completed-interval semantics, and an offline Ada retrieval example. The separate
[minute replay API](docs/replay.md#completed-minute-bars) plays completed bars
offline. The installed market-data service, synchronization terminal and research
CLI remain daily-only. Historical charts are
daily unless the operator starts the terminal with `--minute-history`.
See the [storage guide](docs/storage.md) for examples, API, and local import steps.

For authorized data from a compatible installed local service, use
[`market-storage import-export --db DATABASE --run-id ABC123`](docs/storage.md#import-an-authorized-normalized-export).
It validates and imports directly into an existing private database without
credentials, raw archive access, or a plaintext CSV file. Export is disabled by
default. See [data access](docs/data-access.md#normalized-dataset-export-schema-1)
and the [administrator upgrade guide](docs/deployment/marketdata-service.md#upgrade-for-normalized-dataset-export).

## Collect missing eligible daily or minute bars

`market-sync plan --db DATABASE --config CONFIG.json` compares a locally supplied
session calendar to an existing database without writing or using credentials.
`market-sync sync` with the same options collects and imports only the resulting
gaps. Use the [v2 minute configuration](examples/sync-minute-config.json) with
its [synthetic UTC intervals](examples/sync-minute-sessions.json) for offline
planning; missing minutes need not have qualifying trades. The installed service
and graphical workflow still use daily bars only. See the [incremental collection guide](docs/incremental-collection.md) for
calendar validation, configuration, privacy, and recovery instructions.

## Run the local browser demo

```sh
alr build
./build/bin/market-server --port 8080
```

Open <http://127.0.0.1:8080/>. The page uses the same-origin health and
synthetic bars APIs. No credentials, private data, or frontend tooling are
required. See the [web service guide](docs/web-architecture.md) for curl
examples, limit and security details, and `make test-web` instructions.

## Run the Ada Market Terminal

On Debian 13, complete the [Alire setup](#build-with-alire-recommended) and
install the [pinned Node.js/npm build tools](docs/frontend.md#debian-13-quick-start):

```sh
alr exec -- make build-terminal
./build/bin/market-terminal --port 8080
```

Open <http://127.0.0.1:8080/charts>. Node.js is needed to build and test the
frontend, **not** to run the executable. The server embeds the production assets
and never contacts a market-data provider. See the [frontend guide](docs/frontend.md)
for chart behavior, setup, and Playwright qualification.

## Serve local historical data (operator only)

`market-history-server --db ABSOLUTE_PATH --token-file ABSOLUTE_PATH [--port PORT]`
validates an existing private storage v1 database before serving loopback HTTP.
It does not open the market-data service socket, collect observations or modify
the DB. No Node.js or Python is needed at runtime. Before selecting any private
data, read the [historical API and token provisioning guide](docs/historical-api.md).
`make test-history-web` uses only invented observations and temporary databases.

To use the interactive dashboard instead, build with the same pinned frontend
tools as the synthetic terminal:

```sh
alr exec -- make build-history-terminal
./build/bin/market-history-terminal \
  --db /absolute/private/history.sqlite3 \
  --token-file /absolute/private/history-token --port 8080
```

Open <http://127.0.0.1:8080/history>, unlock with the dedicated local token, and
select the complete stored daily series. The terminal displays the exact stored
count and timestamp extent and automatically loads the recommended bounded UTC
date range. Edit the dates or use a query preset to request a different range. See the
[historical terminal guide](docs/historical-terminal.md) for operator workflow,
limits, and `make test-history-terminal`. The headless build still needs no Node.js.
Add `--minute-history` to also browse stored `1Min` series in UTC, at most 1,000
observations per load, with the same technical indicators. It is off by default.

Both database terminals support [historical indicators](docs/indicator-terminal.md).
Choose **Technical indicators**, add price overlays or separate RSI, MACD and
ATR panes, then **Apply indicators**. Ada computes a single bars-and-samples
snapshot, normally initialized from the first stored observation. For `1Min`
series a period counts stored observations, across gaps and sessions. These are
visualization settings, not trading recommendations.

For the optional operator-only workflow, see the [collection terminal guide](docs/collection-terminal.md).
`alr exec -- make build-collection-terminal` enables that composition only;
the historical terminal remains read-only. A separate collection token and
administrator export policy are required for their respective operations.
With a private v1 session calendar supplied via `--calendar`, the same terminal
also offers [multi-year synchronization](docs/synchronization-terminal.md): an
offline coverage plan, exact batch review, and explicitly authorized local IPC
collection and normalized import. No calendar is required for manual collection.

## Dataset contract and current limits

The small CSV format is documented in
[`Market.Bars`](src/market-bars.ads). It has an exact ten-column header, no quoted
fields, UTC whole-second timestamps, and at most eight fractional decimal
places. Unsupported precision is rejected rather than silently rounded. Prices
must be positive; volume must be nonnegative. Both types currently have a
maximum magnitude of `9,999,999,999.99999999`.

This is a normalized bootstrap interchange format, not a general CSV parser
or an Alpaca response format. The Alpaca adapter checks provider precision and
quantity range before using the core model; vendor-only fields remain in raw pages.

The inspector checks record validity and per-symbol ordering. It does not
establish that all exchange sessions are present, infer a bar's timeframe,
verify data entitlement, or certify point-in-time backtest correctness. Daily
timestamps label intervals, not when completed bars first became available.
The manifest holds timeframe, currency, request symbols, and `asof` mapping
provenance, which are not part of the CSV. There are no stable instrument
identifiers yet, and there is no order submission.

## Public framework and private application

Reusable framework code and synthetic examples belong here. Real strategies,
research, tuning, and account-specific application composition belong in a
separate private repository that depends on this library. Credentials, licensed
market data, account records, and runtime logs remain outside both repositories.

- [Architecture and dependency direction](docs/architecture.md)
- [Ada API reference](https://zackboll.github.io/ada-market-framework/),
  published from `main`; [building it](docs/api-documentation.md)
  (`alr -n exec -- make docs`) and its [writing standard](docs/documentation-standard.md),
  including the [documentation checklist for feature work](docs/documentation-standard.md#documentation-in-feature-work)
  (`make docs-guard`)
- [Privacy and publication rules](docs/privacy.md)
- [Security guidance](SECURITY.md)
- [Bootstrap scope and checks](docs/tasks/BOOTSTRAP-001.md)

New original framework code is licensed under [Apache-2.0](LICENSE).
