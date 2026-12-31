# Intraday performance and drawdowns

[Regime attribution](intraday-market-regimes.md) uses the session view, not release troughs.

For excess profit, tracking error and relative drawdown use
[executable intraday benchmarks](intraday-benchmarks.md). To resample the
session view of a completed validation use
[session statistics](intraday-statistical-robustness.md).

A portfolio can finish its only trading day up 16% and still lose more than
9% from a peak during the day. Endpoints alone conceal that loss. Use
[`Market.Backtest.Intraday.Performance`](api:Market.Backtest.Intraday.Performance) to measure both paths over the same
completed [cash portfolio](intraday-portfolio.md).

The [research terminal](https://github.com/zackboll/ada-market-framework/blob/main/docs/research-terminal.md#intraday-mode)
shows both views of `Analyze` for a stored-minute simulation and lets the operator
switch between them.

## Choose the report

Import `market_backtest.gpr`. Pass the limited result of `Run` or
`Run_With_Account` and an explicit `Sessions_Per_Year` from 1 through 366.
The [compiled example](example-minute-performance.md) uses 250 as an
assumption, not a property inferred from the data.

- `Summarize` returns a fixed-size `Summary`. It scans valuations once in
  constant workspace and retains no curve. Check `Releases` and `Sessions`
  separately. `Replay_Digest` identifies the input replay, not the strategy.
- `Analyze` returns a limited `Report`. `Summary_Of` gives the same summary.
  Iterate from one through each view's `Count` with `Release_At` or
  `Session_At`. Out-of-range indexes raise `Constraint_Error`.
  The report owns the rows after source finalization. Readers can share it
  until finalization. No failed analysis returns a partial report.
- The standalone `Analyze` overload accepts starting ticks and typed
  evaluations. It checks chronology but does not recreate a calendar or
  authenticate observations. Its replay digest is blank.

All paths take linear time. Detailed storage reserves one row per evaluation
plus the smaller of that count and 4096 for sessions, on the heap.
`Retained_Bytes` includes reserved capacity but not allocator overhead.
Replay still limits schedules to 100000 releases, 4096 days and 1000000
slots. There is no database, strategy callback or settlement in analysis.
The inputs are already net of costs, whether decisions came from fixed
shares, [account feedback](intraday-account-feedback.md) or
[allocation](intraday-allocation.md).

## Two clocks

Starting equity is positive cash at the first evaluation's opening label.
This baseline has evaluation index zero and anchors the first return and
peak in both views. It is not a sample. Each evaluation uses the original
`Timing.Available_At` as `At_Time`; `Timing.Label` identifies the minute
that opened earlier. Sequence includes warm-up; evaluation indexes do not.

1. **Release** means every scheduled evaluation, including unchanged equity
   and all-missing batches. Breaks, overnight gaps and EOF add no samples.
2. **Session** means the last evaluated valuation sharing a `Timing.Day`,
   not the UTC date of the label or its release. Split intervals and a
   midnight crossing can belong to one session. `First_Evaluation`, `Count`
   and `Last.Evaluation` locate the group. `Last.Timing` includes the
   original interval index. Clipping can give partial sessions: the last
   observed endpoint need not be an official market close.

A row's stale counts describe its endpoint. `Stale_Valuations` counts
endpoints with positive `Stale_Held` in that view. The summary's `Stale_Held`
and `Stale_Flat` instead sum instrument counts over releases. Session
`Any_Stale` and `Sessions_With_Stale` include stale holdings before a fresh
endpoint. A stale flat mark alone does not affect equity. Carried closes
can suppress dispersion or move losses to a later observation; they are
not executable prices.

## Returns and risk

Net profit is final minus initial equity. Divide that difference by initial
cash for total return. `Change` is current minus prior equity in the view;
`Period_Return` divides it by prior equity. All differences are in exact USD
ticks of 0.00000001 before conversion. Ratios are fractions. Zero prior
means undefined, including zero over zero. Check `Available` before `Value`.
`Defined` and `Undefined` count periods without dropping any observations.
One undefined period suppresses full-series mean, deviation and Sharpe.

Use the arithmetic mean, sample standard deviation (at least two periods,
divisor count minus one) and zero-risk-free Sharpe (mean divided by positive
deviation). Constant returns have zero dispersion when defined and no
Sharpe. Release statistics are **per evaluation**. Only session volatility
and Sharpe are also scaled by the square root of sessions per year. Neither
252 nor 390 is inferred. As in [daily analytics](backtest-performance.md),
CAGR is `(ending / initial)^(365 / elapsed days) - 1` between first and last
observed trading dates, unavailable for one date or overflow. With duration,
zero ending wealth or underflow gives minus one.

Each view carries its own earliest running peak across every boundary.
`Loss` is peak minus current equity. Compare loss divided by peak exactly by
quotients and remainders; the first equal maximum wins. A flat or rising
path has `Has_Loss` false. Only the final summary reports `Recovered` and
the first subsequent valuation reaching or exceeding the winning peak.
That knowledge is retrospective, not part of any earlier point.

## Numerical accuracy

Adding displayed period returns, even with compensated addition, can lose
the sign of a tiny mean. For example, +10%, +20% and -30% cancel exactly.
A subsequent move from B ticks to B+1 and
back has a **positive** return sum of `1 / (B * (B+1))`, even though total
return on that round trip is zero.

Both views therefore accumulate each signed change divided by prior equity
from integer ticks, truncating toward zero at 108 fractional decimal places.
They sum the columns exactly before floating conversion. The truncation
contribution to mean error is below `1e-108`, independent of history length.
This is not an exact rational sum: cancellation of repeating fractions can
leave a last-place residue, and still smaller genuine residuals may disappear.
There is no tolerance-based zeroing. Sharpe uses this mean and the centered
sample deviation, with close returns differenced before conversion.

As in [daily growth](backtest-performance.md), ACT/365 uses separate
near-zero series for the logarithm and exponential difference. Final
`Long_Long_Float` conversions, dispersion and elementary functions remain
approximate. Use exact equity and timestamps for identity, not floating
equality across platforms. Analytics are outside `market-portfolio-minute-v1`.

## Two examples

The [fixed-share fixture](intraday-portfolio.md) starts at $100 at 14:31 UTC
after one warm-up label. Availability runs from 14:33 through 14:41:
100, 105, 111, 117, 106, 114, 116, 116, 116 dollars. Nine returns include
an initial zero. The 14:36 peak falls by $11 at 14:37 (11/117), unrecovered
at EOF. One stale-held valuation and one stale-flat-only valuation leave a
fresh endpoint. The single session earns 16% ($16), with **zero session
drawdown** and unavailable deviation, Sharpe and CAGR.

The [split-session example](example-minute-performance.md) starts with $100,
zero lag and no costs. The opening at 14:31 ties the first release, so its
$50 price cannot fill the one-share target. The 23:59 opening fills it at
$100. The seven equities are 100, 100, 120, 110, 88, 99 and 121 dollars.
The 110 endpoint belongs to January 2 even though it arrives at 00:01 UTC
on January 3. The three endpoints 110, 99 and 121 yield 1/10, -1/10 and
2/9, mean 2/27 and sample variance 643/24300. Release loss is $32 on $120;
session loss is $11 on $110. Both recover at the last release on January 1,
2025. Total return and ACT/365 CAGR are both 21%. No observations fill the
long gap.

Run `make test-performance-minute-core test-external-performance-minute`
without SQLite. With the pinned toolchain use `alr -n exec -- make
test-performance-minute` for memory and SQLite comparisons. The separate
`mutate-performance-minute` and `benchmark-performance-minute` targets
exercise compiled faults and Linux resource measurements.
