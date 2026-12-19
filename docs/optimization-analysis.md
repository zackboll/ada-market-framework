# Analyze completed strategy experiments

Summary ranking is not an aligned return matrix. For [multiple testing and
overfitting diagnostics](overfitting-diagnostics.md), keep every executed
trial including ineligible ones. Enable curve capture before a new sweep;
never infer a path from an existing summary or a rerun.

For an independent held-out evaluation, [chronological validation](validation.md)
uses `Evaluate` and `Rank` only on completed training summaries. The held-out
metrics never enter the selection assessment.

For minute sweeps, which report separate release and session risk, use the
[intraday analysis API](intraday-optimization-analysis.md); it shares this
package's filter, ranking, frontier and grid semantics and algorithms.

Use `Market.Optimization.Analysis` with the [typed sweep API](optimization.md).
Instantiate its generic child `From_Sweeps` with your sweep instance; `Capture`
projects the same completed experiment type for fixed-share and account-aware
runners, sequential or parallel. It reads summary outcomes, never copies typed
parameters, and needs no replay, strategy, storage, or financial history.
`Import` also accepts a synchronous reader of already-completed reports; the caller
is responsible for associating those rows, axis fields and identity correctly.
Do not use `Import` readers to run simulations. They are useful for fabricated
fixtures and adapting another summary source, not for creating a sweep identity.

Run `make demo-optimization-analysis` for the [compiled example](example-optimization-analysis.md).
It gives both invented-price backtest results and clearly labeled fabricated
summaries. The example compares an isolated peak with a patch of consistent
neighbors; it does not recommend using either configuration.

## Metric units, availability and eligibility

`Read` projects fields from the existing [portfolio report](portfolio-accounting.md)
and [performance summary](backtest-performance.md). Monetary values are signed
`Money.Amount` in exact 10⁻⁸ USD quanta, including total modeled slippage and
executed notional before fees. Counts are exact; `Total_Fills` is the checked
wide sum of buy and sell executions, **not** a count of completed round-trip
trades. Performance values retain the existing approximate `Performance.Ratio`;
returns, drawdown and volatility are fractions, not percentages. `Absent` is
not numerical zero. A never-falling equity curve has zero drawdown, and zero
sample volatility can be available even when Sharpe is undefined. Imports
reject nonfinite available values rather than silently ranking or filtering them.

Create `Filters` keyed by `Metric_Name`. An `Absent` bound disables the rule.
`Maximize` means an inclusive lower bound (`value ≥ bound`); `Minimize` means
an inclusive upper bound (`value ≤ bound`). Each enabled bound needs the
metric's native representation; a nonfinite ratio bound raises `Invalid_Metric`.
With all bounds disabled every executed row passes the filter. `Evaluate`
retains a `Decision` for each raw position. Preflight exclusions have
`Executed = False` and no threshold diagnostics. For executed rows `Rejected`
marks each failed comparison and `Missing_Filter` marks every unavailable
required metric; neither kind of failure is eligible. Ranking and frontier
queries also mark every `Missing_Objective`, even on a filter-rejected row.

## Ranking and tradeoffs

Pass an explicit, nonempty ordered list of distinct `Objectives`. Each metric
has its own `Maximize` or `Minimize` direction. `Rank` compares the first unequal
objective, using exact amounts/counts and the original finite approximate ratios,
without an epsilon. Complete objective ties are ordered by increasing raw ordinal;
`Objectives_Equal` tests equality without using that ordinal. Read positions
1 through `min(N, Count (Result))` for top-N; use `Ordinal_At` to recover the
raw position and `Value_At` to inspect values without another simulation.

`Pareto` returns the first nondominated frontier. A row dominates another if
it is no worse on any objective and strictly better on at least one, using
each stated direction. It uses the same filters and objective availability
checks as `Rank`. Identical objective tuples do not dominate one another and
can appear as distinct rows on the frontier. The result is in ascending raw
ordinal order, not in order of preference. No weighted score, default objective,
or automatic production selection is provided.

## Navigate and describe the grid

`Sweep.Grid_Of` and `Axis_Field_At` retain the shape and ordered canonical
names/values captured during experiment preflight. `At_Ordinal` and `To_Ordinal`
translate one-based raw ordinals and coordinates; the last original axis varies
fastest. `Outcome_At` distinguishes executed and excluded positions without
copying parameters; use `Candidate_At` only when you need the typed settings.

Selections retain this mapping for [parameter stability](parameter-stability.md).
Read `Grid_Of`, `Axis_Field` and `Parameter_At` directly on a selection.
The latter returns an empty string for manual imports. Sweep captures keep
the canonical digest even for excluded rows. `Meeting` gives the exact
numerator of the neighborhood threshold fraction.

`Neighbors` returns the immediate predecessor and successor on one axis, and
`Along` shows its full slice (including the center). Ordinal zero means a
boundary, never an excluded candidate. No hole is skipped or wrapped. Cells
carry separate execution and filter-eligibility flags, and a value or explicit
absence. A failed filter does not erase an observed value. Axis order is chosen
by the caller: adjacency for categorical axes is not a gradient, and irregular
numeric axes are not assumed to have equal spacing. No derivatives are computed.

`Slice` takes two distinct axes plus coordinates of all other axes, in original
order. It returns names, ordered values, and a rectangle indexed first by the
first requested axis and then by the second (fastest within the returned data).
Each cell has its **original** raw ordinal. A selected zero-length axis gives
an empty rectangle. If an unselected axis is empty there is no valid fixed
coordinate and the call raises `Constraint_Error`. One-value axes, exclusions,
filter failures and unavailable metrics are not elided.

`Neighborhood` uses at most two immediate neighbors on each axis. Compare
`Potential` (in bounds), `Executed`, `Eligible` (passes filters), `Available`
(has a metric, even if filtered) and `Usable` (eligible and available). Both
the arithmetic mean and inclusive threshold fraction divide by `Usable`, not
by the number of axes or potential neighbors. Minimum and maximum retain native
units. The approximate mean uses scaled arithmetic in native units (monetary
means are in quanta). The worst adverse change is zero if no usable neighbor
is worse, otherwise the distance to the worst usable value in the selected
direction. Money uses checked widened integer subtraction, counts subtract
exactly, and ratios use approximate subtraction; an out-of-range ratio
difference raises `Invalid_Metric`. An unavailable center prevents an adverse
comparison, but not neighbor-only aggregates. Zero usable neighbors means the
aggregates are absent. A boundary can have few potential neighbors even with
full usable coverage. These are local descriptions of this grid and historical
dataset, not statistical significance, future robustness or a universal score.

## Ownership, bounds and external builds

The assessment, selection and grid-query results own their data. They can
outlive the experiment, replay, and supplied axes. Results carry the completed
experiment identity and explicit configuration; no digest of analysis is
computed. The v1 experiment digest deliberately omits approximate metrics, so
identity alone cannot certify a ranking using those values. On the same
toolchain, identical summary values and configuration yield identical results.
Serialize use of the same object (in particular calls borrowing a sweep row);
separate owned objects need no shared analysis state.

- Geometry admits at most 16 axes, 4,096 values on one axis, and 4,096 raw
  candidates (`Limit_Exceeded`); any empty axis means zero candidates. Axis
  metadata is bounded by the sum of the axis lengths plus names, with fields
  of 1–512 bytes. This also bounds metadata in empty grids.
- With `N` candidates, `F` enabled filters and `K` objectives, eligibility costs
  `O(N × (1 + F))`; merge sort costs `O(N log N × K)`. At most 17 distinct
  objectives are accepted; empty, repeated or oversized lists raise
  `Invalid_Configuration`.
- A frontier visits at most 8,386,560 unordered pairs, and at most 17 comparisons
  per pair (142,571,520 total). Time is `O(N² × K)`, with linear storage for
  bounded objective tuples and flags, not an `N × N` matrix. Each selection
  retains its own assessment and ordinal order.
- Neighbor lookup decodes the center and uses axis strides; an immediate
  neighborhood costs `O(axis count)`. Slices cost `O(axis count + returned
  values + cells)` and allocate at most 4,096 cells. All offsets are bounded by
  the admitted geometry; invalid coordinates raise `Constraint_Error`.

From a private Ada project, put the framework checkout's absolute `gpr/`
directory on `GPR_PROJECT_PATH` (or pin the framework with Alire), import
`market_optimization.gpr` by name, and build with `-gnat2022`.
`make test-external-optimization` builds the [external GPR](https://github.com/zackboll/ada-market-framework/blob/main/optimization/tests/external_optimization.gpr)
in a temporary directory with no source-relative references back to the checkout.
Keep private strategy inputs and result output outside the public checkout. There
are no new CLI options, REST endpoints, persistence, or frontend controls.

Use `make test-optimization-analysis` for the independent oracles and
`make benchmark-optimization-analysis` for repeated Linux process measurements
of fabricated summaries; neither requires any provider or secret. See the
[qualification record](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/OPTIMIZATION-003.md) for measured ranges and exclusions.
