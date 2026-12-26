# Analyze completed intraday sweeps

Use `Market.Optimization.Intraday_Analysis` to filter, rank, compare and
inspect the rows of a completed [minute sweep](intraday-optimization.md)
without running any strategy again. It follows the
[daily analysis API](optimization-analysis.md) (same filters, directions,
diagnostics, ranking, frontier and grid queries) but projects minute
settlement and **both** performance clocks. Every result describes how a
configuration behaved on one historical replay. It is an in-sample
description and cannot establish out-of-sample robustness; use separate
[holdout validation](intraday-validation.md) before relying on any configuration.
To compare rankings of successive training windows, see
[intraday parameter stability](intraday-parameter-stability.md).

Run `make demo-optimization-minute-analysis` for the
[compiled example](example-minute-optimization-analysis.md).

## Capture completed summaries

Instantiate the child `From_Sweeps` with your `Intraday_Sweeps` instance and
call `Capture` on a finished experiment. It works the same for `Run_Fixed`
and `Run_Account`, sequential or `Parallel` execution, with or without
capture. It reads only `Outcome_At`, `Grid_Of`, `Axis_Field_At`,
`Parameter_At`, `Configuration_At`, `Frequency_Of` and the experiment identities. It never
calls `Candidate_At`, copies typed parameters, or invokes shape, field,
build, canonical, admission, factory or strategy callbacks, replay,
settlement, storage or trace serialization. The returned `Summary_Set` owns
its rows and stays valid after the experiment, replay, axes and strategies
finalize.

`Summary_Set`, `Assessment` and `Selection` retain full `Provenance`:
completed `Result_ID`, `Definition_ID`, `Replay_ID` and the sessions-per-year
assumption. The `Source` context of `Neighbor_Pair`, `Axis_Slice`, `Rectangle`
and `Local_Statistics` contains only the completed experiment identity
(`Result_ID`), filters and metric. For captured sweeps, `Parameter_At` and
`Configuration_At` return the sweep's digests for every raw ordinal,
including exclusions. `Import` accepts already-completed summaries from
another source (for example fabricated test data). It retains no parameter
or configuration digests, and the caller attests the identities.

## Metrics, units and clocks

`Kind_Of` gives each metric's representation and `Clock_Of` its clock.
Money is `Exact_Money`, exact USD quanta of 10⁻⁸ wide enough for the sum of
two amounts. Counts are exact. Ratios are the engine's finite
`Long_Long_Float` fractions, not percentages. `Absent` means unavailable,
never zero. Nothing is recomputed or annualized again.

| Clock | Metric | Kind | Availability |
|---|---|---|---|
| Whole run | `Final_Equity`, `Net_Profit`, `Commissions`, `Slippage` | money | always |
| Whole run | `Executed_Notional` (exact buy + sell notional) | money | always |
| Whole run | `Buy_Fills`, `Sell_Fills`, `Total_Fills` (exact sum, not round trips) | count | always |
| Whole run | `Cash_Deferrals`, `Missing_Openings`, `Unresolved_Targets` | count | always |
| Whole run | `Total_Return` | ratio | always |
| Whole run | `CAGR` (ACT/365 between first and last trading dates) | ratio | absent for one date or numerical overflow |
| Release | `Release_Maximum_Drawdown` | ratio | always (zero without loss) |
| Release | `Release_Mean_Return`, `Release_Deviation`, `Release_Sharpe` | ratio | absent if undefined |
| Release | `Release_Undefined_Returns`, `Release_Stale_Valuations` | count | always |
| Session | `Session_Maximum_Drawdown` | ratio | always |
| Session | `Session_Mean_Return`, `Session_Deviation`, `Session_Sharpe` | ratio | absent if undefined |
| Session | `Session_Undefined_Returns`, `Session_Stale_Endpoints`, `Sessions_With_Stale` | count | always |
| Session | `Annualized_Volatility`, `Annualized_Sharpe` (engine's √sessions-per-year scaling) | ratio | absent if undefined |
| Data quality | `Stale_Held_Observations`, `Stale_Flat_Observations` | count | always |

Release statistics are per scheduled evaluation and never annualized.
Session statistics use the last evaluation of each trading day. A path can
lose 7% within the day and still show zero session drawdown. Rank by the
clock that matches your question; release and session metrics are distinct
names and never substitute for one another. Available zero volatility
differs from an absent Sharpe. `Import` and `Capture` reject (`Invalid_Metric`)
NaN, infinities, negative drawdowns, deviations or volatilities, and invalid
scalar representations instead of ranking them.

## Filter, rank and compare

Filters, `Decision`, `Rank`, `Pareto`, `Objectives_Equal`, top-N access and
neighborhood semantics are exactly those of the
[daily guide](optimization-analysis.md). `Maximize` bounds are inclusive
minimums and `Minimize` bounds inclusive maximums. Every enabled filter is
evaluated, so all failed thresholds and missing metrics are recorded. Disabled
filters impose nothing, and raw ordinals are never removed or renumbered.
Money and counts compare as exact integers, ratios directly, with no
epsilon. Complete ties fall back to increasing raw ordinal. The objective
list must hold 1 through 30 distinct metrics. No composite score, default
objective or automatic selection exists.

`Pareto` returns the first nondominated frontier in ascending raw ordinal,
keeping distinct rows with identical tuples. For R raw candidates, E eligible
rows with all K objectives available, both selection methods allocate an
R × K temporary tuple cache and an R-position list. Dominance visits at most
E(E−1)/2 pairs (8,386,560 at 4,096 eligible rows) with at most K comparisons
each (251,596,800 at K = 30). It needs O(E) flags, not a dominance matrix.
After O(RK) tuple preparation, sorting costs O(EK log E) with an E-position
merge buffer. Filtering scans all raw rows.

`Neighbors`, `Along`, `Slice` and `Neighborhood` keep original Cartesian order,
canonical names and values, exclusions (never skipped) and boundaries
(never wrapped). `Usable` (filter-eligible with a value) is the denominator
of the mean and threshold fraction. Zero usable neighbors leave all
aggregates absent; an unavailable center leaves only the adverse change
absent. Money adverse changes use exact widened subtraction (`Money_Difference`);
only the mean is approximate.

## Worked fixture

The [intraday sweep guide](intraday-optimization.md) describes a $100 grid
with a $1 fixed fee, shares 3, 6 and 10, signal evaluations 1 and 2, and
(3, 2) excluded. Raw ordinals 1–6 end at $105, excluded, $111, $117, $139
and $139, with 0, —, 0, 0, 2 and 1 cash deferrals. The analysis gives:

- Maximize equity: 5, 6, 4, 3, 1. Rows 5 and 6 tie
  (`Objectives_Equal`) and keep ordinal order.
- Then minimize deferrals: 6, 5, 4, 3, 1. The tie is resolved by a real
  difference.
- Pareto frontier (maximize equity, minimize deferrals): 4, 6.
- At most zero deferrals: 4, 3, 1, with `Rejected (Cash_Deferrals)` on 5 and 6.
- At most 5% release drawdown: 5, 6, 4, 1. Row 3 loses 7% on the release
  clock and has zero session drawdown.
- Requiring available `CAGR` leaves nothing. This single-session run has no
  CAGR, so every executed row records `Missing_Filter (CAGR)`.
- Row 3's neighbors are 1 and 5 on the shares axis and 4 on the signal axis.
  Final equity yields three usable neighbors: minimum $105, maximum $139, mean
  $361/3, worst adverse change $6 and two of three at or above $117.

In the account-aware allocation sweep the projected ending equities are
exactly $111.63636362 (ranked priority) and $117.16363635 (equal priority).
Refusal yields $109.63636362 with more cash deferrals. A missing opening
yields $111.63636362 with one more missing opening.

## Ownership, bounds and builds

Results are ordinary owned values. Serialize use of one object; separate
objects share no state. Each assessment stores one projected row of 30
values per raw ordinal. At 4,096 rows, all eligible, checked system GNAT on
x86-64 reported these `Retained_Bytes` values:

| Summary source | Assessment (bytes) | Ranked selection including its assessment (bytes) |
|---|---|---|
| Fabricated `Import`, no identity vectors | 4,370,432 | 4,759,552 |
| `From_Sweeps.Capture`, both identity vectors | 4,894,720 | 5,283,840 |

The captured summary adds two 64-byte digests per raw ordinal (524,288
bytes total), independent of equity-history retention. These are inline
vector capacities, not whole-process sizes. They exclude axis metadata,
container headers, allocator overhead, other live objects and temporary
workspace. For example, a four-objective rank here needs 524,288 bytes of
tuple payload plus 16,384 bytes each for the position list and merge buffer.
Process peak RSS includes the sweep, replay and other resident memory; see
the qualification record below for separate measurements.

Import a private project by name, as described in
the [daily guide](optimization-analysis.md#ownership-bounds-and-external-builds).
`make test-external-optimization-minute-analysis` builds the example from
an outside-tree project.

Run `make test-optimization-minute-analysis` (checked O0 and O2: actual Case A
and Case B sweeps, fabricated boundary cases and 1,200 oracle scenarios).
`alr -n exec -- make test-optimization-minute` also checks memory- and
SQLite-admitted sweeps. `make mutate-optimization-minute-analysis` runs the
compiled mutants. `make benchmark-optimization-minute-analysis` reports
resource use on your machine. See the [qualification record](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/OPTIMIZATION-006.md).
No CLI, REST, persistence or frontend controls are added.
