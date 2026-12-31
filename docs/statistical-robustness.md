# Statistical robustness of completed portfolios

This guide resamples the returns of a completed portfolio to show how much the result depends on the
particular days it contains. The [daily tutorial](tutorial-daily.md) runs a small bootstrap in step 11.

For [multiple testing and overfitting diagnostics](overfitting-diagnostics.md),
retain the original `Source` and declare the entire research family. A
bootstrap loss frequency is not a null-hypothesis p-value.

[Regime attribution](market-regimes.md) uses the same chronological capture
with stale periods included. Conditional means and sample dispersions are
descriptions, not bootstrap estimates or compounded performance.

Import `market_validation.gpr`. Use [`Market.Validation.Statistics`](api:Market.Validation.Statistics) to capture
the completed evidence and [`Market.Validation.Statistics.Bootstrap`](api:Market.Validation.Statistics.Bootstrap) to run
the experiment. This library has no provider, database, service or GUI
dependency. It accepts no factory, strategy, replay or benchmark policy.
There is no new CLI or HTTP interface.

For [continuous cost sensitivity](continuous-cost-sensitivity.md), capture a
completed scenario directly, capture its already completed passive comparison,
or explicitly capture an aligned scenario/active-baseline pair as
cost-relative evidence. None of these reruns the active strategy or training;
bootstrap budgets remain separate from the sensitivity budget.

## Capture the actual releases

`Capture` takes an ordinary fixed-share or account-aware portfolio, an already
completed benchmark comparison, or a caller's chronological equity array.
`Capture_Paired` is the independent array API when there is a matched benchmark.
Both funding amounts must be positive (not necessarily equal), all marks
nonnegative, and both dates and modeled UTC availability strictly increasing.
Paired arrays must match in count, dates, releases and annualization. Synthetic
or untrusted input still needs valid canonical Gregorian dates and UTC times;
the array API cannot infer whether the caller omitted a scheduled observation.
It never joins series, bridges a known missing row or sorts chronology for you.

Instantiate `Statistics.Continuous` with your completed validation and benchmark
instances. It takes the actual uninterrupted held-out ledger or whole-run
comparison and binds the corresponding enclosing identity. Fold two starts
from the actual exit of fold one; training and warm-up are not observations.
Never stitch independent-reset validation folds into a continuous history.

For minute validations, comparisons and cost scenarios use
[intraday session statistics](intraday-statistical-robustness.md): one
observation per trading day, with the bootstrap below unchanged.

The original funding is the first denominator. Each row owns the original
evaluation ordinal, date, modeled availability, exact before and after amounts,
optional approximate return, and stale-mark diagnostics. Portfolio captures
also preserve the original ledger sequence and retained holdings count;
comparisons expose a stale flag per side. `Reject_Stale` fails on any retained
mark; `Allow_Stale` treats it as marked, not as a fresh price or an imputed
return. The accepted policy and counts appear in every experiment. A period
whose denominator is zero survives capture as unavailable, but any such period
makes the whole series ineligible for resampling, even for a shorter horizon.

## Design the experiment

- **Independent:** select individual observations uniformly with replacement.
  This removes serial dependence and is generally inadequate as the only
  design for autocorrelated financial returns.
- **Circular block:** select an independent uniform start at the beginning of
  each block, then take consecutive observations, wrapping from the final
  source row to the first. Truncate only the last block to fit the exact
  horizon. The circular boundary treats the end and beginning of the source
  as neighbors; different sampled blocks have artificial discontinuities.
  A block of length one consumes exactly the independent method's draws.
- **Paired:** the strategy and benchmark take the same ordinal in each period.
  This retains their contemporaneous relationship while changing chronology.
  Independent per-side sampling is not a benchmark-relative experiment.

The caller chooses the method, seed, replicate count, horizon, block length,
periods per year, stale policy, minimum available share, exact confidence and
percentile levels, event queries, individual retention and limits. The annual
convention and stale policy must equal the admitted source. Lengths are in
scheduled periods, and blocks are between one and the source count. There is
no automatic block selection. Compare explicitly chosen block lengths without
selecting the one that makes the strategy look best. Longer blocks preserve
more local dependence but produce fewer distinct block arrangements; neither
effect guarantees wider intervals.

The versioned non-cryptographic generator is `splitmix64-reject-low-v1`.
The unsigned 64-bit counter starts at the seed and adds `0x9E3779B97F4A7C15`
before each draw. The standard SplitMix64 finalizer applies XOR right shifts
30, 27, 31 and the two modular products documented in `Statistics.Random`.
One word from the root stream initializes each sequential replicate's own
generator, so random draws within one replicate cannot shift another's start.
For bound `b`, reject draws below `2**64 mod b`, then use `word mod b`.
There is no entropy, process information, or implicit mutable shared state.

## Path statistics

Wealth starts at one. Each sampled nonnegative factor is exact current equity
divided by exact prior equity, then approximated for numerical analysis.
The implementation accumulates log factors with compensation and evaluates
wealth and return only where needed. It takes special care near 1 and at the
large-loss boundary: an exact zero factor is ruin, but a rounded −100% return
from positive current equity is not. After ruin there is no recapitalization.
Positive wealth outside the normal `Performance.Ratio` range is unavailable
as a wealth scalar, not clamped or reported as zero. The compounded return
can still round to −1 when the positive wealth is too small to represent.
Drawdown works from log ratios to the running log peak, including the initial
baseline, regardless of whether a terminal or intermediate level is representable.

Arithmetic mean, largest period loss, sample variance, annualized volatility
and zero-risk-free Sharpe describe sampled returns even after synthetic ruin,
not realized changes after zero wealth. Variance uses `n−1`; singleton paths
have no variance, and zero variance gives zero volatility but no Sharpe.
Annualization multiplies standard deviations, Sharpe and information ratio by
the square root of scheduled periods/year. Synthetic paths have no calendar
dates or ACT/365 CAGR. No trade history or synthetic account is created.

In paired mode both sides start at one. Excess return is the difference of
compounded returns. Relative wealth divides strategy by benchmark wealth;
relative return subtracts one from that ratio. A benchmark ruin makes whole-path
relative drawdown and terminal relative wealth/return unavailable. Mean active
return is arithmetic; tracking error uses sample active variance; information
ratio is absent when tracking error is zero. Beta divides covariance by
benchmark variance, and annualized alpha is periods/year times the arithmetic
intercept at zero risk-free rate. Both require nonzero benchmark variance.
Active return is not an investable wealth curve. Exact rational return
centering in near-tie cases preserves the meaningful distinction between
zero dispersion and small nonzero dispersion; small positive dispersion can
produce a large Sharpe or information ratio without making it reliable.

## Distribution, coverage and inference

Reports retain the historical-order metric separately from the resampled
minimum, maximum, mean, median, sample standard deviation and requested
percentiles. Every metric has attempted, available and unavailable counts.
No missing metric becomes zero. Required available count is the ceiling of
replicates times the requested share. No values means insufficient regardless
of policy; a single value has no sample deviation. Quantiles sort available
values and linearly interpolate at zero-based `(n−1)p`; duplicates keep their
rank, endpoints give the extrema, and a singleton gives its value at every
rank. Requests use integer basis points, not floating-point levels.

For confidence `c`, percentile intervals take the empirical quantiles
`(1−c)/2` and `(1+c)/2`. Odd basis-point confidence levels produce exact
half-basis-point ranks. No symmetric or normal approximation is imposed.
Intervals include source count, method, block length, horizon and available
count; bounds are absent when coverage fails or the historical metric is
undefined. Only equal horizons permit confidence requests. A different
horizon is a **scenario** distribution; omit confidence levels explicitly.

Events report exact matching, valid and excluded replicate counts, plus the
ratio of matching to valid when defined. Comparisons are strict (`<` or `>`)
on the reported approximate statistic, except the binary ruin indicator. The
minimum distribution coverage does not hide event denominators. Thresholds for
maximum drawdown and terminal wealth are in units of 1/10,000. The fraction
measures this resampling experiment, not a future probability or a null-test
*p*-value. For example, ordinary bootstrap negative mean active return does not
form a valid formal test against zero active return.

## Bounds, reproducibility and ownership

Each source is bounded by the caller and the replay schedule index type.
Before sampling, `Run` checks source, horizon, replicate, cumulative period,
request, workspace and optional retained summary ceilings. Paired observations
count as one sampled period. The main workspace stores exact prepared source
coordinates, one index path, one compact column per statistic (no missing
entries are inserted), and one sorting buffer. The budget charges one cell
per replicate per statistic plus one sortable copy of a column, and one cell
per percentile or three per confidence level per statistic. These are count
budgets, not a byte limit for allocator metadata or result records.
Approximate peak storage is `O(source + horizon + metrics × replicates +
metrics × levels + queries)` with an additional `O(metrics × replicates)`
when every replicate summary is retained. Runtime is approximately
`O(replicates × (horizon + metrics + queries) + metrics × replicates × log(replicates))`,
plus quantile projections. No replicates-by-horizon array is kept. A returned
report releases transient work and owns its data after input finalization.

Exact digests use framed SHA-256 (decimal byte length, colon, then field).
Source fields include policy/version, parent and optional enclosing identity,
funding time, annualization, flags, funding amounts and all ordered exact
monetary/date/time/count fields. Prior equity is implied by funding and the
preceding row. Each one-based sampled ordinal contributes two unsigned
big-endian bytes to an incremental SHA-256 stream, in horizon order and then
replicate order. The experiment frames the source and index digests, explicit
design and thresholds, and statistical and generator versions. Resource
ceilings and timings do not enter identity; all approximate outputs (including
returns, intervals and threshold frequencies) are omitted. Exact sampled
indices do not depend on the floating-point platform; ratios and borderline
threshold classifications can vary with floating-point representation and
elementary functions. Existing execution and comparison identities are intact.

## Interpret results with care

Uncertainty is conditional on the historical sample, selected strategy and
realized exposure, historical costs and execution assumptions, resampling
method and horizon, and stability of the return-generating process. Resampling
past portfolio returns does not reproduce strategy decisions on an alternative
market path, or independently model changes in liquidity, costs, position
sizing, account constraints or adaptation. It cannot remove look-ahead,
survivorship, revision, multiple-testing or parameter-selection bias, regime
changes, or nonstationarity. A positive interval is not evidence of guaranteed
future profitability or suitability for live trading.

## Develop and qualify

- `make test-validation-statistics test-external-validation-statistics`
  runs the numerical oracle and builds the demo using only the named public GPR
  in a temporary consumer checkout.
- `make demo-validation-statistics` compares synthetic IID and circular-block
  results, including a different-horizon scenario.
- `make benchmark-validation-statistics` reports bounded Linux workloads and
  requires both exact identities to repeat; timings are descriptive only.
- `python3 -B validation/tests/mutate_statistics.py` compiles each deliberate
  defect in a disposable copy of tracked sources, then requires a runtime
  assertion to detect it.

See the [compiled example](example-statistics.md) and the
[qualification ledger](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/VALIDATION-005.md).
