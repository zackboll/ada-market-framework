# Ada Research Terminal

`market-backtest-terminal` configures and inspects **simulated** daily strategy
executions. It shares the [offline runner](research-runner.md)'s typed Ada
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

Choose a nonempty subset of complete approved daily raw USD identities and dates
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