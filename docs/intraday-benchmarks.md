# Intraday benchmarks and relative performance

A profitable strategy can lose to buying and holding. In the [minute
portfolio](intraday-portfolio.md) example the strategy earns $16 on $100.
Buying six shares of A earns $17 after the same $1 commission. The strategy
beats cash but trails the passive investment by $1. That is **one percentage
point** of starting capital, or **1/117** of the passive ending wealth.

The [research terminal](https://github.com/zackboll/ada-market-framework/blob/main/docs/research-terminal.md#compare-with-a-benchmark)
runs `Compare` for one stored-minute simulation and displays both views.

## Choose the comparison

Import `market_backtest.gpr`. These Ada APIs are offline and do not require
SQLite. Pick the passive policy before inspecting the results. Neither API
runs an active strategy, trains parameters or places orders.

- `Market.Backtest.Intraday.Benchmarks.Compare` takes a completed minute
  portfolio from fixed shares, account feedback or allocation and an admitted
  passive replay. The [compiled example](example-minute-benchmarks.md) shows
  a second investment in the same series. You can instead supply a different
  universe, warm-up and target ceiling. An optional synchronous `Inspect`
  visitor receives the completed passive ledger once, after every identity
  is complete; it never changes the result. An exception from the visitor
  propagates and no result is returned. `Portfolio_Starts` counts the passive
  portfolios this package has started in the process; a rejected admission
  adds nothing.
- `Market.Backtest.Intraday.Performance.Relative.Analyze` accepts two completed
  ledgers or two typed [observation arrays](intraday-performance.md). Arrays
  must satisfy the absolute analyzer's chronology and nonnegative equity
  rules. Supply every scheduled evaluation. The standalone path cannot
  authenticate the calendar, detect a row absent from both clocks or verify
  transaction assumptions; replay digests are blank.

Pass matching positive starting cash and two equal, explicit assumptions
of 1 to 366 trading sessions per year. Portfolio comparisons also require the
same execution model, fixed and proportional commission and slippage. The
passive schedule is checked in full before execution. Every evaluated
`Timing.Day`, UTC opening `Label` and `Available_At` must match, in order,
including releases without any bars. No join, interpolation or truncation
repairs a mismatch. Each side keeps its own sequence and interval ordinal.
Funding is at the first evaluation opening, not its availability time.

## What the passive portfolio buys

All policies use one run of the [cash engine](intraday-portfolio.md).
These are executable **price-return benchmarks** without dividends, corporate
actions or risk-free interest. Do not debit costs again from marked equity.

- `Cash` never submits a target or pays costs.
- `Fixed_Shares` requests a quantity up to the inclusive passive ceiling.
- `Allocated_Capital` floors original funding times 0 through 10000 basis
  points divided by 10000 to $0.00000001 ticks. Dividing the capital first
  and scaling both quotient and remainder avoids overflowing the product.
  `Sizing.Cash_Budget` uses that all-in budget, the completed close adjusted
  for buy slippage, the commission schedule and the ceiling. The allocation
  sizes a request; it does not reserve cash or cap the later fill price.

The last two select by provider, symbol, feed, adjustment, timeframe,
currency and mapping date. The selected raw USD `1Min` key must be in the
passive replay. Selection occurs once on the first present evaluation bar,
never on warm-up or a carried mark. `Execution.Desired.Present` distinguishes
zero selected shares from no selection. Inspect `Desired.Origin`, `Fill`,
`Held`, `Unresolved` and `Account` for provenance, actual settlement, final
balances, costs and cash deferrals. Missing openings and unaffordable buys
leave the original target pending. No partial acquisition, borrowing,
resizing at future prices or EOF liquidation occurs.

For example, with $100, a $1 fixed fee, no other costs, ten-share ceiling,
zero lag and 10000 bps, a first $10 close selects 9.9 shares. For opens
10, 1, 11, missing, 10 and closes 10, 10, 10, missing, 11, the $1 opening
ties the decision and cannot fill. The $11 buy is refused. Opening five
buys the original target for $99 plus $1. It precedes the tied fourth
release, which marks the shares stale at $10. The final close gives $108.90
equity and cash remains zero.

## Read the two views

`Summary_Of` includes absolute reports for both sides. Iterate from one to
`Releases.Count` or `Sessions.Count` using `Release_At` or `Session_At`;
bad indexes raise `Constraint_Error`. Each pair includes both original
points, exact changes, returns, stale-held and stale-flat counts. Session
`Any_Stale` includes stale holdings earlier in the group even at a fresh
endpoint. A session ends at the last evaluated release with that trading
date, including split intervals, UTC midnight crossings and clipped days.
Stale values can hide volatility. A flat stale mark does not change equity.

For common funding C and equity A and B, profits are A−C and B−C. Excess
profit is A−B. Arithmetic excess return is (A−B)/C. Normalized wealth is
A/C and B/C; relative wealth is A/B and cumulative relative return is
(A−B)/B. Ratios are fractions. Each period's active return subtracts the
passive period return from the active one, not the change in relative wealth.
A tie or undefined pair breaks both streaks. Zero prior equity on either side
makes the pair undefined and suppresses full-view moments, not later rows.
Sample tracking error uses divisor n−1 and needs two periods. Zero dispersion
is valid but leaves information ratio (mean divided by tracking error)
unavailable. Only session tracking error and information ratio also appear
scaled by the square root of the supplied frequency.

Relative drawdown is one minus relative wealth divided by its running peak,
starting at one. Exact cross-products select the earliest peak and first
worst trough. `Maximum_Drawdown` indexes evaluations, even for sessions;
zero denotes the funding baseline or absent recovery. Only summaries know
the first subsequent recovery. A zero passive equity invalidates the view's
drawdown, but a later positive value restores pointwise wealth. Release and
session availability are independent.

The opening example has active equities 100, 105, 111, 117, 106, 114, 116,
116, 116 and passive equities 100, 105, 111, 117, 111, 111, 117, 117, 117.
One win, two losses and six ties give a worst relative drawdown of 5/111
from funding to evaluation five, recovered at six. Against cash the worst
loss is 11/117. In the [split-session example](example-minute-benchmarks.md)
the $50 opening ties release one. Both positions fill at $100 at 23:59 UTC.
One share versus half a share earns $10.50 excess, or 10.5 percentage points;
relative wealth ends at 242/221. Session active returns are 1/20, −1/21 and
200/1791. The 20/141 release loss and 10/199 session loss both recover at seven.

## Precision, resources and identity

Active returns use the exact numerator `A * prior_B - B * prior_A` over
`prior_A * prior_B`. Moment inputs truncate toward zero at 168 fractional
decimal places. Integer sums and squares cancel before conversion; no
historical denominator grows. With 37-digit money and 100000 observations,
`n * sum(squares)` is below 10 to the power 420. Mean truncation error is
below 1e-168; finer cancellation can leave residues or vanish. Final ratios
and square roots use approximate `Long_Long_Float`. With M = 10 to the power
34 ticks, starting both at M and observing M+1, M+2 versus M, M+1 gives
second active return `-1/(M*(M+1))` and drawdown `1/(M+1)^2`, even if both
wealth displays read one.

`Budget` caps passive scheduled work (including warm-up) at 100000 releases
and 1000000 instrument slots. `Rows` caps evaluations at 100000, sessions at
4096 and logical pairs at their combined count. Lower each ceiling to fit
your resources. Two absolute reports each reserve one row per evaluation
and up to the smaller of 4096 and the evaluation count for session capacity.
Additional derivatives use exactly one slot per pair. `Retained_Bytes`
excludes allocator overhead and separate text. One temporary passive ledger
is bounded by scheduled slots. Work is linear including streaming both
financial traces. The limited result owns all evidence after finalization
of inputs. Share it read-only until its own finalization. Exceptions publish
no partial result.

Use the [financial framing](intraday-portfolio.md) for each SHA-256 field:
ASCII decimal byte length, colon and bytes. No padding or newline.

1. `market-relative-minute-v1`, common cash, frequency, evaluation count;
   for each evaluation, active then passive sequence, day, interval, label,
   availability, equity, stale-held and stale-flat counts; then session
   count and each group's final evaluation index.
2. `market-passive-benchmark-minute-v1`, passive financial trace SHA-256,
   uppercase mode, then for noncash the seven key fields in the order above
   and either eight-place shares or integer bps.
3. `market-benchmark-comparison-minute-v1`, active financial trace SHA-256,
   passive identity and relative identity. Trace hashes bind both replay
   digests, model, costs and exact settlement. Hashes use lowercase hex.
   No floating results, profile times or host data enter these streams.

Run `make test-benchmarks-minute-core test-external-benchmarks-minute` or
`alr -n exec -- make test-benchmarks-minute` for SQLite parity too. See the
[qualification ledger](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/PORTFOLIO-007.md)
for compiled mutations and Linux measurements. To compare a completed
walk-forward validation fold by fold with one continuously funded passive
investment, see [continuous intraday passive benchmarks](intraday-continuous-benchmarks.md).
