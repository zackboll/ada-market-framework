# Reference strategies for daily and minute bars

Import `market_reference_strategies.gpr` to use the four daily strategies
under [`Market.Reference`](api:Market.Reference) or their [minute versions](#minute-versions).
The daily ones are ordinary limited tagged implementations of
[`Market.Strategies.Strategy`](strategies.md), not plugins and not part of the
core strategy interface. The library needs GNAT but no SQLite, JSON or network
library. The caller owns each instance and must serialize configuration and
runs on that instance. `Start` clears previous run state; no strategy gets
account, holding, or fill feedback. Canonical replay slots isolate complete
series identities, not just symbols. The financial runner is narrower: it
accepts only one raw USD daily series per symbol.

| Type | Parameters | Completed evaluation release |
| --- | --- | --- |
| `cash` | None | Never proposes a target. All cash and no costs; total return and drawdown are zero. Volatility is zero with sufficient valuations; Sharpe is unavailable. |
| `buy_hold` | `target_shares` | At the first present evaluation bar per slot, proposes a fixed share quantity once. An unaffordable target may fill later; the strategy does not assume it filled. |
| `dual_sma` | `fast_period`, `slow_period`, `target_shares` | Updates both SMAs across the whole release first. When both are ready and the slot is present, requests the configured shares if fast > slow, otherwise zero. |
| `rsi` | `period`, `entry_threshold`, `exit_threshold`, `target_shares` | When ready and present, requests the long target at or below entry, and zero at or above exit. Between the thresholds it leaves the prior desired regime unchanged and emits nothing. |

The exact target is the same configured quantity *per* selected series (not a
budget or a percentage), from zero to the engine's inclusive maximum target.
All periods are in 1 through 4,096; require fast < slow (e.g. 20 and 50).
RSI requires finite thresholds with `0 <= entry < exit <= 100` (e.g. 30 and
70 with period 14). The v1 runner accepts thresholds as JSON decimal numbers
with up to eight places, without exponent notation. Indicator comparisons are
on the library's approximate values, not exact rational averages or ratios;
there is no epsilon. Equality is flat for SMA and inclusive at each RSI
boundary. Dual SMA is a regime rule, not an edge-triggered crossover, following
the existing `Example_Averages` update/compare pattern and the same public SMA
implementation. The standalone example retains its reverse-proposal mode.

Warm-up processes present observations without staging any target. SMA needs
`slow_period` present closes; Wilder RSI needs `period + 1` present closes
and returns 50 for constant prices. RSI starts every run with a flat desired
regime and emits nothing on an initial interior RSI. In particular an entry
threshold reached only in warm-up does not create a holding or pending target.
Missing bars never advance an indicator or generate a target. An all-missing
release still reaches the callback. Repeated SMA or RSI targets cost nothing
when actual holdings already match. A strategy's desired regime is not an
actual portfolio position.

The first completed evaluation bar can produce an intention, **not a fill at
that session's opening or close**. The next eligible opening uses prior
accepted targets. Open holdings are marked, not liquidated, at replay end.
Fixed-share buy-and-hold is neither fully invested nor capitalization-weighted.
Targets do not adapt to portfolio equity. Cash and buy-and-hold are controls;
differences in exposure and target sizes limit economic interpretation.
Synthetic results do not support a profitability ranking or parameter choice.

```sh
make build-reference-strategies
make test-reference-strategies
alr exec -- make demo-reference-strategies
```

See the [offline runner](research-runner.md) for configuration, reports and an
external Ada consumer; see [indicators](indicators.md) for numerical conventions.

## Minute versions

[`Market.Reference.Intraday`](api:Market.Reference.Intraday) has
[`Cash`](api:Market.Reference.Intraday.Cash),
[`Buy_Hold`](api:Market.Reference.Intraday.Buy_Hold),
[`Dual_SMA`](api:Market.Reference.Intraday.Dual_SMA) and
[`RSI`](api:Market.Reference.Intraday.RSI) for the
[minute strategy interface](intraday-strategies.md). They take the same parameter
records and follow the same rules as the table above, with these points specific to
minutes:

- State belongs to one canonical series slot. `Start` clears it for each run.
- Every present bar of a release is processed before any target is proposed.
- Warm-up only updates indicators. A missing bar does nothing.
- Periods count present bars. Midnight, breaks and new sessions do not reset them.

The minute rules have their own `Implementation_Version`, separate from the daily
version. The [research terminal](https://github.com/zackboll/ada-market-framework/blob/main/docs/research-terminal.md#intraday-mode)
runs these strategies on stored minutes; the CLI runs only the daily ones.

The [fixed-share optimization example](example-optimization-fixed.md)
reuses the daily dual-SMA implementation with typed periods and share targets.