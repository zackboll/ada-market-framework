# Benchmark-relative analytics

This guide compares a completed portfolio with a passive investment that faces the same prices,
capital and costs. See step 8 of the [daily tutorial](tutorial-daily.md) for a first comparison.

This guide covers daily portfolios. For minute equity and passive execution
see [intraday benchmarks](intraday-benchmarks.md).

`Opening_At` reads a retained matched evaluation opening by one-based ordinal.
These additional schedule rows allow [regime attribution](market-regimes.md)
to check every opening, not just funding. They do not change comparison
identities. Pass a completed comparison or a validation comparison's `Whole`.

Choose a benchmark before inspecting the result. The framework neither infers
a benchmark nor searches for a favorable one. Benchmark results are offline,
synthetic in the examples, and are not investment recommendations.

## Passive execution

Import `market_backtest.gpr` for [`Market.Backtest.Benchmarks`](api:Market.Backtest.Benchmarks). Pass a completed
`Portfolios.Run` or `Run_With_Account` result, an admitted replay and its explicit
opening schedule, a `Definition`, matched financial settings, and a `Budget`.
No active strategy instance is needed. A separately admitted replay may select
an instrument not traded by the active portfolio. The key identifies provider,
symbol, feed, adjustment, timeframe, currency and as-of mapping date. As in the
portfolio engine, the replay must contain unique raw USD daily symbols.

- **Cash** stays in original funding at zero interest, with no targets, fills,
  commission or slippage. Input supplies the admitted calendar; empty slot
  observations can still appear in the engine's missing-opening diagnostics.
- **Fixed shares** submits the explicit target once, at the first evaluation
  completion with a present observation for the selected key. It must fit the
  specified target ceiling, and may be fractional.
- **Allocated capital** floors original funding × allocation bps / 10,000 to
  monetary quanta. It uses that amount as the estimated *all-in* buy budget
  (including fixed and proportional commission), the completed close adjusted
  by the ordinary buy slippage and rounding rule, and the passive ceiling.
  It selects the largest affordable quantity on the existing share grid,
  possibly zero. This is an acquisition budget, not a recurring weight target.

Only a later eligible opening can fill the target. An absent opening or
an unfunded full target leaves it pending. The benchmark never resizes based
on a future open, borrows cash, liquidates at EOF, or sells because an active
fold ends. Inspect `Execution` for exact balances, costs, desired target,
actual final shares, deferrals and unresolved targets; `Inspect` optionally
visits the passive ledger and opening events while they exist. A benchmark
that never sees a usable decision observation stays in cash with no target.

These are executable **price-return simulations**, not hypothetical
close-to-close indices or dividend-reinvested total-return indices. The first
opening is not a free entry. Corporate actions, dividends and risk-free yields
are not modeled. Ledger values use exact eight-place USD quanta; commissions
and modeled slippage are already reflected in equity, so do not subtract
them again when evaluating net outperformance. A normalized comparison is
descriptive, not a causal estimate of whether fees paid for skill.

## Alignment and funding

Matched portfolios must use identical original capital, commission, slippage,
execution model and periods per year. Target ceilings, series identities, and
warm-up schedules can differ. Every evaluation session date, opening UTC and
completion UTC must match in chronological order. A missing bar can produce a
scheduled valuation with retained marks, but a missing *valuation record* is
not substituted or discarded. Stale rows remain in analytics and can suppress
observed volatility or make capture misleading. `Compare` funds both curves at
the opening of the first evaluation release; with no evaluation release the
funding instant is the sentinel `0001-01-01T00:00:00Z`, which then labels the
relative drawdown endpoints.

[`Market.Backtest.Performance.Relative.Analyze`](api:Market.Backtest.Performance.Relative.Analyze) accepts just two completed
observation arrays, positive original amounts, a common UTC funding instant,
and explicit annualization on each side. It needs no replay object or strategy.
It rejects unequal arrays, mismatched dates or releases, incompatible
annualization, invalid dates or times, nonincreasing dates or UTC times,
negative equity, and nonpositive capital. This lower-level API cannot verify
opening schedules or the calendar that produced both arrays. Callers must
supply all scheduled observations. Different funding is permitted here:
normalize independently, and leave exact excess P&L unavailable.

## Metrics and availability

For each series `Performance.Analyze` provides absolute equity, exact
P&L (final minus initial), total return and absolute maximum drawdown,
volatility, Sharpe and ACT/365 CAGR (first to last evaluation date). Individual
wealth is equity divided by original funding. Arithmetic excess total return
is strategy total return minus benchmark total return. Relative terminal
wealth is normalized strategy wealth divided by normalized benchmark wealth;
relative cumulative return is that ratio minus one. These are distinct
quantities; both are unavailable when the final benchmark equity is zero. CAGR
difference is arithmetic and needs both CAGRs.

For scheduled release `t`, period return is `(E[t] - E[t-1]) / E[t-1]`,
with original funding as `E[0]`. Active return is strategy minus benchmark
period return. After a zero prior equity the corresponding return is absent.
All paired means, sample moments, regression, tracking and capture use the
full aligned series or are unavailable; undefined periods are never treated
as zero. A mean needs at least one period, sample moments at least two. The
sample variance and covariance use `n-1`, not `n`.

| Metric | Definition (fractions, not percentages) | Extra requirement |
|---|---|---|
| Beta | `cov(strategy, benchmark) / var(benchmark)` | Positive benchmark variance |
| Correlation | `cov(strategy, benchmark) / (sd(strategy) × sd(benchmark))` | Both standard deviations positive |
| Alpha | `periods/year × (mean(strategy) - beta × mean(benchmark))` | Defined beta; zero risk-free rate |
| Tracking error | `sd(active) × sqrt(periods/year)` | Zero is a valid result |
| Information ratio | `mean(active) / sd(active) × sqrt(periods/year)` | Positive active dispersion |
| Arithmetic upside capture | `mean(strategy on benchmark-positive periods) / mean(benchmark on those periods)` | At least one positive benchmark return |
| Arithmetic downside capture | Same ratio restricted to benchmark-negative periods | At least one negative benchmark return |

Capture of `0.70` means 70% under this arithmetic definition, not necessarily
under a commercial reporting convention. Zero benchmark returns belong to
neither subset. Reported positive, negative and zero counts refer to defined
pairs; the undefined count is separate. Alpha is an annualized arithmetic
regression intercept, not compounded excess performance. Beta and correlation
describe the selected sample and factor, not all sources of risk or a claim
of statistical significance. No epsilon denominators or clamping are applied.

Exact rational ordering classifies wins, losses and ties. Ties or undefined
periods break each streak. The win fraction uses only defined periods. The
report also counts scheduled periods, defined relative wealth rows, and
rows whose valuation is stale on each side or on either side (a row stale on
both sides counts once). Each optional result has an
availability flag. An empty series has baseline wealth one and zero drawdown;
even a singleton can have a period return but not sample dispersion or CAGR.

### Relative drawdown

The third drawdown is measured on relative wealth, starting at one. It is
never the difference between the two absolute drawdowns. Peak time is the
earliest occurrence of its level; maximum loss ties keep the first trough.
The report gives peak and trough session dates and times, the difference in
their scheduled ordinals, current loss from the running peak, and whether the
worst episode recovered its peak thereafter. The baseline has ordinal zero
and uses the date of the funding UTC instant. With no loss both endpoints
denote that baseline. Any zero benchmark equity makes the whole relative
drawdown unavailable, even if a later row recovers a defined wealth ratio.

Relative wealth and its peak ordering use approximate `Performance.Ratio`
(`Long_Long_Float`); sufficiently close peaks or losses can round to ties.
Period ordering and exact money are distinct from these approximations. The
sample moments use exact bounded cross products to center about the first
return before floating-point updates, preserving very small active dispersion
even when individual displayed returns round to the same value. No floating
values are supplied by callers. Bounded equity limits keep the period and
dispersion arithmetic finite on the supported Ada toolchains; optional
results tested for finiteness (including CAGR differences) are absent if
out of range. The absolute CAGR availability rules remain unchanged.

## Continuous validation and ownership

For a [continuous cost sensitivity](continuous-cost-sensitivity.md) scenario,
borrow the completed result with `Visit`. Use the scenario's effective settings
and explicitly charge the passive execution in the comparison budget. The
active portfolio is not rerun, and cost-relative equity analysis does not
change the passive API's matched-finance requirement.

Instantiate [`Market.Validation.Benchmarks`](api:Market.Validation.Benchmarks) with the same generic
[`Market.Validation.Continuous`](api:Market.Validation.Continuous) instance that produced the result. Supply a
passive replay (for example an evaluation-only `Replay.Slice`) covering the
entire held-out interval. `Compare` borrows the already-completed ledger via
`Visit_Portfolio`. It does not rerun the strategy or its training sweeps. The
passive run is uninterrupted, including pending targets across fold boundaries.
Fold reports contain the selected parameter ID, carried entry and exit equity,
exact changes, optional returns and excess, incremental commissions, slippage
and fills, active target cancellations, and stale valuation counts. An entry
of zero makes that side's fold return and the difference unavailable. The
whole drawdown and statistics are computed from all paired valuations; they
are not averages of fold statistics. Do not concatenate independently funded
folds; only compare such runs separately, with matched funding and sessions.

Results own the paired rows and summaries and remain usable after both
portfolios, replay and continuous result are finalized. Retained comparison
storage is linear in scheduled sessions plus retained folds. During comparison
there is one temporary passive ledger (bounded by slots × releases), two
exact observation arrays, bounded-size temporary arithmetic, and transient
copies of the curves and at most one full continuous fold report at a time.
Copy-returning accessors copy their owned data. Admission permits one benchmark
per comparison; `Budget` bounds evaluation sessions and all benchmark slot
releases (including warm-up). Retention counts one row per paired observation
and, in continuous mode, one per fold. Limits cannot exceed 4,096 sessions or
retained rows and 131,072 slot releases. Over-budget work is rejected, not
truncated, before executing benchmark callbacks.

## Evidence and qualification

[Statistical robustness](statistical-robustness.md) can consume the exact
matched releases of either completed comparison. Each synthetic period uses
one source ordinal for both sides. This preserves contemporaneous dependence;
neither portfolio is run again, and arithmetic active returns are not compounded.

New, versioned SHA-256 identities use length-framed values. Relative equity
evidence binds both starting capitals, baseline UTC, annualization, exact
dates, UTC releases, monetary values, and stale flags. Passive identity adds
policy and complete selected key (where applicable), and the unchanged exact
passive financial trace binds funding, costs, replay, schedule and execution.
Comparison identity adds the active trace and paired evidence. The continuous
identity adds the original validation identity and fold boundaries and
selected parameter IDs. No identity adds timings, display labels, paths,
hostnames, or worker scheduling. The relative output ratios are not hashed.

Run `make test-validation-benchmarks test-external-validation-benchmarks`;
`make demo-validation-benchmarks` shows synthetic cases. Use
`make benchmark-validation-benchmarks` on Linux for monotonic stages and peak
RSS; no machine-specific performance threshold applies. See the
[qualification ledger](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/VALIDATION-004.md) for results and limitations.