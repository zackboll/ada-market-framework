# Chronological strategy validation

This guide tests a parameter choice on sessions that the choice has not seen, with new capital for
each test. The [daily tutorial](tutorial-daily.md) explains the training boundary and runs a complete example.

For minute data use the separate [intraday holdout](intraday-validation.md).

[CSCV](overfitting-diagnostics.md) describes complementary rankings in a
completed matrix; it does not replace chronological evaluation. Never join
independently funded test folds into a synthetic return path.

For [parameter stability](parameter-stability.md), retain the completed result.
`Raw_Count` reads a fold's training size without copying its ranking. A fold
without a winner interrupts transitions. Independent funding does not produce
an uninterrupted curve for [market attribution](market-regimes.md).

Use [continuous cost sensitivity](continuous-cost-sensitivity.md) when cost
comparisons require capital and holdings to carry across evaluation folds.
For minute bars use
[continuous intraday cost sensitivity](intraday-continuous-cost-sensitivity.md)
and [continuous intraday passive benchmarks](intraday-continuous-benchmarks.md),
then [session statistics](intraday-statistical-robustness.md) or
[intraday market regime attribution](intraday-market-regimes.md) of either result.
[Intraday parameter stability](intraday-parameter-stability.md) describes the
training selections of a completed minute validation.

Import `market_validation.gpr` and instantiate [`Market.Validation.Walk_Forward`](api:Market.Validation.Walk_Forward)
with an existing `Market.Optimization.Sweeps` instance. It consumes an admitted
daily replay and an explicit opening schedule, without a provider, SQLite,
HTTP, JSON, browser or brokerage dependency. [`Market.Validation.Windows.Generate`](api:Market.Validation.Windows.Generate)
previews boundaries without reading bars; [`Market.Validation.Analysis`](api:Market.Validation.Analysis) describes
completed folds. See the [compiled demonstration](example-validation.md).

This guide describes independent reset semantics. For adjacent test intervals
sharing one funded ledger, use [continuous-capital validation](validation-continuous.md);
the training policy and evidence are shared, but the test reports and performance
are not interchangeable.

## Configure the chronology

`Windows.Configuration.First` and `Last` are inclusive, one-based indexes in
the original snapshot. Training begins at `First`. Testing begins after the
training interval and exactly `Gap` intervening sessions. Fixed holdout uses
one pair and ignores `Step`; rolling moves both training endpoints by `Step`;
expanding moves only the training end by `Step`. Both walk-forward modes move
the test start by `Step` and require `Step >= Testing`, so test evaluations
never overlap. Later folds can reuse earlier test observations as training
history once those observations are in the past. Dates, labels and modeled
availability come from the supplied calendar; no weekends, holidays, missing
sessions or timezone transitions are inferred. Missing bars do not change the
session counts.

If a test starts in range but cannot reach its configured length, choose
`Reject`, `Drop`, or `Include` (shorten the last test). A plan must contain at
least one fold. An interval before `First`, invalid source range, insufficient
warm-up or training history, and a test with no start in range are not silently
repaired. The full opening schedule must pass existing portfolio chronology
and key checks.

`Warm_Up` adds exactly that many releases immediately before each test. They
can come from training, the gap, or earlier permitted history. `Gap` excludes
those releases from training and test evaluation, not from explicit warm-up.
There is no training warm-up. An account-aware strategy can see earlier
completed marks during test warm-up, but cash remains at starting capital,
holdings and pending targets remain empty, and the portfolio samples no
warm-up returns. A warm-up target is an invalid decision, not a test order.
Evaluation proposes targets at the modeled completed-bar release and uses the
existing next-open execution, cost, missing-price and pending-target rules.

## Select before testing

Supply explicit `Filters` (possibly all disabled) and a nonempty ordered list
of distinct `Objectives`. Each sweep ranks only completed, eligible training
candidates, comparing objectives lexicographically and resolving exact ties by
raw ordinal. An unavailable required metric makes its candidate ineligible.
If there is no winner, the fold reports `No_Eligible_Candidate` and no strategy
runs on the test interval. There is no default objective or fallback.

The winner's typed parameters and training evidence are frozen before the test
snapshot is copied. Training and testing use different bounded snapshots;
training gets neither test observations nor test openings or performance.
Each strategy instance, cash balance, holdings, target history and accounting
ledger is fresh. No pending training order can carry into testing. Factory and
callback failures abort validation without publishing a partial result; workers
join and owned resources finalize under the existing sweep and runner rules.
Later folds do not receive previous reports or parameters from the framework.

This is chronological isolation at the API boundary, not a sandbox for Ada
code. Factories, axes and strategies must not close over future data, share
mutable strategy/account state or use nondeterministic inputs. Parallel
candidate lifecycles may overlap. Callers must supply stable sweep callbacks
and provenance identifying their implementation and parameter semantics.
Chronological validation does not cure historical revisions, survivorship
bias, multiple testing (including tuning a plan against previous held-out
results), or inaccurate data-availability assumptions.

## Reports and cross-fold analysis

Each owned fold report has source boundaries, candidate counts, ranking and
eligibility diagnostics, replay digests and (if evaluated) both portfolio
summaries. These include starting and final equity, net profit, fills,
commissions, slippage, missing openings and unresolved targets. The unchanged
[portfolio definitions](backtest-performance.md) use signed 10⁻⁸ USD units for
money and approximate fractions, not percentages, for ratios. Unavailable
CAGR, volatility and Sharpe remain absent. An evaluated zero-trade run is not
an unevaluable fold.

`Describe` gives equal weight to each completed test. A profitable fold has
strictly positive exact net profit, and the profitable fraction divides by the
number evaluated. Mean and median use test total returns (the median averages
the two middle values when necessary). Best and worst are observed return
extrema; worst drawdown is the largest individual test drawdown magnitude.
Degradation is the mean paired difference `training total return − testing
total return`; positive means deterioration, without adjustment for length or
regime. Coverage counts give the denominator for every aggregate; zero coverage
means absent. Frequencies group completed tests by canonical parameter digest,
sorted by digest. Changes compare adjacent scheduled folds only when both have
winners, without skipping gaps. Folds do not share capital. There is no combined
CAGR, Sharpe or drawdown, nor a statistical significance claim.

## Reproducibility and budgets

Each SHA-256 input uses decimal byte length, `:`, then the field bytes.
Integers are minimal decimal and enum fields use Ada uppercase names. The
four versioned encodings, in field order, are:

- `market-validation-selection-v1`: first and last training boundaries,
  completed sweep digest, policy digest, raw-order diagnoses and projected
  metrics, ranked count and ordinal sequence. A boundary contains index,
  date, label and availability. The policy contains each metric name,
  direction (or `DISABLED` for absent bounds) and bound in enum order, then the objective count and ordered
  name/direction pairs. Candidate evidence contains execution status, then
  rejection, missing-filter, missing-objective and value for each metric in
  enum order. A value contains its kind and either exact amount/count, zero,
  or sign/radix/exponent and machine mantissa digits (single binary bytes);
  absence has no payload.
- `market-validation-testing-v1`: winning configuration digest, test replay
  digest and exact SHA-256 of the existing portfolio trace bytes.
- `market-validation-fold-v1`: ordinal, selection digest, test replay start,
  warm-up presence and (if present) its last boundary, test evaluation
  boundaries, test replay digest, date/opening time of
  each test replay release, then `no-eligible-candidate` or `evaluated`.
  The latter adds parameter, training execution and testing execution digests.
- `market-validation-plan-v1`: mode, first and last source indexes, training,
  testing, step (zero for fixed), gap, warm-up, partial policy, fold count,
  and fold digests in chronological order.

The replay, experiment and exact trace formats are unchanged. Selection
evidence includes machine-precision approximate metrics and is not an exact
financial trace. Different compiler/runtime floating-point models can change
ratios, objective order or ties. Timing, hostnames, paths and worker scheduling
are not encoded.

Give all four ceilings explicitly. Preflight checks fold count, raw training
candidates plus one possible test per fold, retained ranking rows plus fold
records, and cumulative series-slot releases. Work includes raw training
candidates before exclusions (at least one training slice for an empty grid),
and testing including warm-up even if no winner is chosen. Per-sweep caps and
parallel workspace capacity apply conservatively before the first simulation;
a parallel policy that cannot hold one training run raises
`Market.Optimization.Invalid_Execution_Policy`, not `Limit_Exceeded`.
Preflight uses division checks before multiplication and rejects rather than
truncates. Retained rows are a logical storage limit, not a byte cap on typed
values, worker stacks, temporary portfolio logs, or metadata allocations.

For `F` folds and `C` raw candidates, retained storage is `O(F × (1 + C))`
rows and only one fold's sweep/test workspace is live at a time. Replay and
execution work scale with charged slot visits, aside from caller work,
encoding, sweep preflight and `O(C log C)` sorting per fold. Cross-fold
analysis uses `O(F log F)` time and `O(F)` additional space. Folds and tests
are sequential; training can use the existing bounded native worker pool.
`Measure` enables sweep wall profiling and testing seconds without changing
identities.

## Build and qualify

For return resampling see [statistical robustness](statistical-robustness.md).
Independently funded folds are not a chronological continuous equity series;
do not concatenate them or pass stitched valuations to the lower-level API.

From the repository root:

```sh
make test-validation test-external-validation test-examples
make demo-validation
make benchmark-validation
```

External applications set `GPR_PROJECT_PATH` to the repository's `gpr/`
directory and import `market_validation.gpr`. The demonstration also imports
the reference strategy project. The bounded benchmark reports throughput and
peak RSS without a host-specific threshold. No CLI options or HTTP endpoints
are added.

For [transaction-cost sensitivity](cost-sensitivity.md), run training once per
fold at the explicitly designated baseline cost. The existing validation
report remains the source of fold geometry and selection evidence. Each
additional test receives the same typed winner on the same held-out replay,
not the configuration that maximizes stressed held-out performance.
