# Ada Research Terminal

`market-backtest-terminal` configures and inspects **simulated** strategy
executions on daily bars or, with `--minute-config`, on
[one-minute bars](#intraday-mode). It shares the [offline runner](research-runner.md)'s typed Ada
configuration, strategies, cash-constrained engine and hashes. It does not
invoke the CLI, write the database, contact a provider or broker, or collect
missing data. Nothing here places orders.

## Build, start and unlock

Install the existing [pinned frontend tools](frontend.md) and
[Ada toolchain](../README.md#build-with-alire-recommended). In an existing
owner-only directory outside Git, create a **new independent** local research
token. Do not use a history or collection token or a provider credential.

```sh
alr exec -- make build-backtest-terminal
( umask 077; set -C; openssl rand -hex 32 > /absolute/private/research-token )
./build/bin/market-backtest-terminal \
    --config /absolute/private/research.json \
    --token-file /absolute/private/research-token \
    --port 8081
```

The [v1 CLI configuration](research-runner.md#config-v1), trusted calendar,
opening schedule, token file and existing read-only storage v1 SQLite database
must validate before readiness. The token is exactly 64 hexadecimal characters
(case matters), with an optional trailing newline in the file. Keep all paths,
permissions and parents stable; follow the [filesystem policy](filesystem.md).
The server doesn't disclose filesystem paths. This is an operator application,
not an OS sandbox or a new OS authorization mechanism. In particular, don't
proxy or tunnel its numeric IPv4 loopback listener. An authorized client can
copy results, and Lock is not secure erasure from browser memory or developer
tools. See [privacy](privacy.md).

Open <http://127.0.0.1:8081/research> and unlock with the research token. Node,
npm and separate asset files are not needed at runtime. The public shell,
assets and health endpoint contain no research settings or observations.

## Apply settings, then run

In daily mode, choose a nonempty subset of complete approved daily raw USD identities and dates
within the fixed startup interval. Keep the supplied calendar, modeled availability
cutoff and the exact approved openings for those dates. To expand the approved
scope, edit the private configuration and restart; the browser cannot set paths,
invent sessions or choose arbitrary series. The startup settings are initially applied.

Choose Cash, Buy and hold, Dual SMA or RSI. The panel offers each rule's
[parameters](reference-strategies.md), starting capital, a per-instrument share
ceiling, fixed and proportional commissions, adverse slippage, missing-observation
policy and periods per year. Use canonical eight-place strings, e.g.
`1.25000000` for shares or `10000.00000000` for capital. RSI thresholds also use
eight-place strings in the web editor. Dates are inclusive. Replay start through
the day before evaluation start is **warm-up**; it never produces a financial
return period or an accepted target.

1. **Apply settings** validates and returns the selected settings without starting
   work. Review the applied settings and selected scope. Unapplied edits disable Run.
2. **Run backtest** and confirm. The Ada worker receives an immutable copy and is
   the only owner of the new capture. A simultaneous submission is rejected, not queued.
3. Progress is `accepted → capturing → simulating → finalizing → completed` or
   `failed`. The browser polls active status, not the run submission. If the
   submission response is lost, **Refresh run status**, not Run. A timeout,
   Lock or navigation does not cancel an admitted native run.
4. **Acknowledge and clear run** retires a completed or failed run. A later
   explicitly confirmed run uses a fresh capture. Compatible imports can change
   the next digest, not the retained earlier result.

Lock, navigation, reload and a current HTTP 401 clear the browser's token, editor,
charts and ledgers. Nothing is stored in cookies or browser storage. Unlocking
can recover the server's current active or retained run, not unsent edits.
SIGINT/SIGTERM stop HTTP admission, then the Ada parent drains and joins the
single worker before freeing the retained result. There is no native cancellation
or hard interruption deadline. A process restart loses the run and changes the
instance identifier; no run is replayed automatically.

## Inspect the run

- **Performance and reproducibility:** exact amounts, model versions, completed
  run assumptions and four STRATEGY-002 hashes. Unavailable ratios are not zero.
  CAGR and volatility describe the simulation, not future returns.
- **Equity and drawdown:** a separate initial-capital baseline, one valuation per
  scheduled evaluation release, optional cash/invested lines, synchronized
  drawdown and exact observations. Amber dots show stale held marks. Empty
  evaluation shows the baseline without inventing a valuation. Peak and trough
  are modeled UTC timestamps. Maximum drawdown is shown as a positive loss
  magnitude; the curve is nonpositive and approximate. For nearly equal losses,
  rounding can obscure or reverse their order in the chart. Use the reported
  peak and trough to identify the maximum selected from exact equity.
- **Admitted prices:** select one completed-run instrument. Gray candles are
  warm-up; exact OHLCV and indicator values are inspectable in a bounded table.
  Dual SMA uses the configured fast and slow periods; RSI has a pane and
  configured entry/exit levels. Both start from the full admitted prefix, not
  a page or a chart viewport. Missing openings do not create candles.
- **Simulated fills:** only actual simulated buys and sells get arrows, on the
  execution date. Use the crosshair or keyboard observation buttons and then
  **Inspect simulated buy/sell**. Stored open and slippage-adjusted execution
  price, exact quantity, origin decision, cash and position changes are separate.
- **Ledgers:** select fills, missing openings, insufficient cash, both deferrals,
  or accepted targets. Page by exclusive cursor and filter by instrument.
  No target is a fill; zero is a real flat target. Execution rows preserve actual
  settlement order, including sells before buys at the same opening.
- **Final portfolio:** actual holdings, acquisition basis, retained closing marks
  with staleness/provenance, invested value, P&L, latest targets and unresolved
  targets. Ending equity is marked, not all available cash. No forced liquidation.

The [API contract](research-api.md) defines exact strings, bounded pages and
result identity. Chart coordinates alone use binary64; exact text remains in
the inspectors. Chart zoom, panning and visibility never execute a strategy.
There is no history of past runs or automatic export. These reference strategies
and research assumptions do not model liquidity, corporate actions, or revisions
to past observations. See [accounting](portfolio-accounting.md) and
[performance](backtest-performance.md) for details.

## Intraday mode

Start the same executable with a minute configuration instead of a daily one:

```sh
./build/bin/market-backtest-terminal \
    --minute-config /absolute/private/minute-research.json \
    --token-file /absolute/private/research-token \
    --port 8081
```

`--config` and `--minute-config` exclude each other. The page learns the mode only
from the authenticated configuration. The [CLI](research-runner.md) stays daily.

### Minute configuration

Start from the [invented configuration](../examples/minute-research-config.json) and
[calendar](../examples/minute-research-calendar.json). Both files follow the same
owner-only policy as the daily files. All 17 members are required, and unknown or
duplicate members are refused.

| Member | Rule |
| --- | --- |
| `schema_version` | `2` |
| `database`, `calendar` | Absolute paths: an existing storage v1 database and a [v2 session calendar](incremental-collection.md) |
| `series` | 1–32 complete keys with distinct symbols, `raw`, `1Min`, `USD` |
| `replay_start`, `evaluation_start`, `replay_end` | Inclusive UTC minute labels in this order, each scheduled by the calendar |
| `availability_lag_seconds` | 0–604800, added after the bar's 60 seconds |
| `availability_cutoff` | Not before the last release; equality is accepted |
| `missing_policy` | `complete` or `allow-missing` |
| `strategy` | A [reference strategy](reference-strategies.md) and its parameters, as in the daily file |
| `starting_capital`, `maximum_target_quantity`, `fixed_commission` | Eight-place strings |
| `commission_bps`, `slippage_bps`, `sessions_per_year` | Integers up to 10000, 9999 and 366 |

One run has at most 32 series, 4,096 scheduled releases including warm-up, and
131,072 slots (releases × series). The approved range may be larger. The page then
shows its size and keeps **Run backtest** disabled until a smaller selection is
applied. Nothing is truncated. The browser can narrow the series and the range;
the calendar, lag, cutoff and paths stay fixed.

### Chronology

- A bar labeled T becomes available at T + 60 seconds + lag.
- A decision can execute only at a scheduled opening **strictly later** than its
  availability. An opening at the same second is too early.
- A missing opening keeps the target pending. So does insufficient cash.
- At one opening, sales settle before purchases.
- Indicators run over the whole replay from its first minute. A missing bar does not
  advance them, and midnight, breaks and new sessions do not reset them.
- A missing close keeps the last known close as a stale mark. Every evaluation
  release is valued, even if no bar arrived. Nothing is sold at the end.

### Inspect an intraday run

- **Prices:** candles use full UTC minutes. Warm-up candles are gray. Each gap is one
  empty slot, and the gap list says whether minutes were unobserved or unscheduled.
- **Markers:** arrows are fills and stand at the opening that executed. An orange
  square is a cash deferral, not a trade. A violet dot marks a bar whose decision
  changed the target. Click a marker, or use **Next execution**, to see quantities,
  prices, costs, cash, and the decision with its delay. Markers, the table, the
  observation inspector and the two execution buttons share one selection, so
  **Previous** and **Next** always continue from the execution shown.
- **Valuation view:** choose every evaluation release or the last evaluated release
  of each trading session. Each view has its own drawdown. A session keeps its
  calendar date after UTC midnight. Only session statistics are annualized. The
  crosshair shows the seconds of an availability time when the lag is not a whole
  number of minutes.
- **Ledgers:** fills, missing openings, cash deferrals and accepted targets are
  separate lists. An accepted target is not a trade. The page remembers counts for
  instruments you have charted. It compares the current ledger with the displayed
  instrument and checks holdings and basis across ledger pages. A single-instrument
  filter can skip changes to account cash from other instruments.
- **Refused pages:** a new response can reveal a mismatch with an earlier one. For
  example, loading a chart can remove a contradictory target table; a matching ledger
  entry can invalidate an execution inspector. The affected section shows a validation
  error instead of the disputed rows. Use **Reload ledger** to retry the same page,
  or select the execution again to retry its detail. Changing a ledger filter starts
  again at page one.

### Compare with a benchmark

Under **Benchmark**, choose what the strategy has to beat, then apply and run:

| Policy | Passive portfolio |
| --- | --- |
| No benchmark | None. This is the default |
| Cash | Keeps the starting capital, without orders, costs or interest |
| Buy and hold — fixed shares | Buys the given quantity once, at most the maximum target quantity |
| Buy and hold — allocated capital | Buys once, as much as the given part of the starting capital can pay for, costs included |

The instrument must be one of the included series. If you leave it out, the page asks for
another one or for no benchmark; it never substitutes one. The benchmark has the capital,
costs, availability and execution rule of the strategy. An allocation is sized from the
first completed evaluation close, but the purchase executes at a later opening, so its
cost can differ. If that opening is missing or too expensive, the same target waits.

One confirmed run captures the data once, then simulates the strategy and the benchmark
once each. If the benchmark fails, the run fails and shows no strategy result.

**Performance comparison** then answers:

- **Did it pay?** Excess profit is strategy equity minus benchmark equity. The arithmetic
  excess return divides it by the starting capital, the cumulative relative return by the
  final benchmark equity. Relative wealth is one equity divided by the other.
- **What did costs do?** The table splits the excess profit into costs and the rest, at the
  quantities that were executed. It does not say how the strategy would have traded with
  other costs.
- **When?** The equity, drawdown and relative charts share their time range and
  selection. Use the crosshair, the two buttons or the table. **Relative presentation**
  switches between relative wealth, cumulative relative return, period active return and
  relative drawdown.
- **How bad, for how long?** The episode table gives peak, trough and recovery with the
  time between them. Relative drawdown is the loss from the highest relative wealth, not
  the difference between the two drawdowns.
- **Can I trust the prices?** Amber dots and the stale counts show valuations at a carried
  close. Carried prices can hide volatility on either side.
- **Release or session?** The comparison clock switches between two separate reports. Only
  session statistics are annualized.

An undefined value is shown as **Unavailable** and as a gap in the chart. It is never
zero. The cards and overview tables round; the inspector and the observation table keep
every digit. If the comparison contradicts itself or another view, all of it is replaced
by an error; **Reload comparison** reads it again without running anything.

These are simulated price returns without dividends, corporate actions or interest. They
are not a forecast.

### Benchmark walkthrough

The images come from the embedded Chromium tests and use invented data. To reproduce the
first example, provision its files in a new owner-only directory outside Git, start the
terminal and choose fixed shares of `0.50000000`:

```sh
alr exec -- make build-backtest-terminal build-research-fixture
mkdir -m 700 /absolute/private/example
python3 -B services/market_research/tests/minute_fixtures.py b /absolute/private/example
./build/bin/market-backtest-terminal --minute-config /absolute/private/example/minute.json \
    --token-file /absolute/private/example/research-token --port 8081
```

The strategy holds one share and the benchmark half a share. Both buy at the $100 opening
at 23:59 UTC. The $50 opening at 14:31 is too early, because it has the same second as the
decision's availability.

| Session | Strategy | Benchmark | Active return |
| --- | --- | --- | --- |
| 2024-01-02 | 110.00 | 105.00 | 1/20 |
| 2024-01-03 | 99.00 | 99.50 | −1/21 |
| 2025-01-01 | 121.00 | 110.50 | 200/1791 |

The excess profit is $10.50, or 10.5 percentage points. Relative wealth ends at 242/221.
The largest relative loss is 20/141 over releases and 10/199 over sessions; both recover at
evaluation 7.

![Benchmark policy, instrument and quantity with the applied settings](images/web-010/benchmark-configuration.png)

![Equity of the strategy and the benchmark with the starting capital](images/web-010/strategy-benchmark-equity.png)

![Drawdown of each portfolio with its trough](images/web-010/absolute-drawdowns.png)

![Relative wealth with its peak, trough and recovery](images/web-010/relative-wealth.png)

![Relative drawdown, the loss from the highest relative wealth](images/web-010/relative-drawdown.png)

![Exact values of one paired observation](images/web-010/paired-inspector.png)

![Complete comparison over trading sessions](images/web-010/session-comparison.png)

![Comparison on a screen of 390 pixels](images/web-010/narrow-comparison.png)

Fixture `deferral` is the allocation example of the
[benchmark guide](intraday-benchmarks.md#what-the-passive-portfolio-buys): 9.9 shares are
chosen at $10, refused at $11 and bought at the fifth opening.

![Deferred purchase with its decision, prices, costs and remaining cash](images/web-010/benchmark-acquisition.png)

Applying, running, acknowledging, locking and recovery work as in daily mode.
See [performance](intraday-performance.md) and [settlement](intraday-portfolio.md)
for the definitions and the [API](research-api.md#minute-mode-v2) for the documents.

### Intraday walkthrough

These images show invented data from the embedded Chromium tests.

![Intraday settings with approved series, UTC minutes, costs and scheduled size](images/web-009/strategy-configuration.png)

![Minute candles with warm-up, moving averages, buy and sell arrows, cash deferrals and a break](images/web-009/candlesticks-executions.png)

![Exact values of one simulated execution and its originating decision](images/web-009/execution-inspector.png)

![Equity and drawdown for every evaluation release](images/web-009/performance-equity.png)

![Equity and drawdown for the last evaluated release of each trading session](images/web-009/performance-sessions.png)

![Simulated executions in settlement order](images/web-009/execution-ledger.png)

![Final holdings with basis, marks and an outstanding target](images/web-009/final-holdings.png)

![Price chart and inspector on a narrow screen](images/web-009/narrow-layout.png)

## Invented-data walkthrough

All six images come from the embedded Chromium fixture; no operator files were
used. Reproduce them with `alr exec -- make test-backtest-terminal` (also set
`TEST_FIREFOX=1` when the pinned Firefox is installed).

![Approved synthetic series and applied dual-SMA settings](images/backtest-003/strategy-configuration.png)

![Exact performance totals and available and unavailable research metrics](images/backtest-003/performance-dashboard.png)

![Admitted invented prices with warm-up candles, configured SMA lines and simulated fill arrows](images/backtest-003/candlesticks-executions.png)

![Equity, separate starting capital baseline, and synchronized Ada drawdown samples](images/backtest-003/equity-drawdown.png)

![Simulated executions in deterministic settlement order](images/backtest-003/execution-ledger.png)

![Final actual positions with marks, retained targets and cash allocation](images/backtest-003/final-positions.png)