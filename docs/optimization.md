# Typed offline strategy experiments

This guide runs one strategy with many parameter values on the same history. Steps 9 and 10 of the
[daily tutorial](tutorial-daily.md) show a small sweep and why its winner needs validation.

For a 1Min snapshot use [intraday optimization](intraday-optimization.md).
Minute sweeps reuse the execution policy but charge scheduled instrument slots
and support parallel equity capture. The schedule and identities below are daily.

For training-only selection followed by a fresh held-out simulation, use the
[chronological validation library](validation.md). It reuses the same sweep,
bounded worker pool and portfolio engine. `Candidate_Count` and `Check_Capacity`
let callers check a larger workload before running any strategy factories.

`Market.Optimization` indexes an ordered Cartesian product. The generic
`Market.Optimization.Sweeps` composes it with the existing cash-constrained
portfolio engine. Import `market_optimization.gpr`; no SQLite, HTTP, research
JSON configuration, frontend, or provider is part of its dependency closure.
There is no new CLI configuration, REST endpoint or GUI control.

For post-run filters, ranking, Pareto frontiers and grid sensitivity, see the
[completed experiment analysis guide](optimization-analysis.md). Analysis uses
only owned summaries and does not rerun strategies.

## Define and run a sweep

1. Define an Ada `Parameters` record. Use integers for periods or basis
   points, decimal fixed-point types for exact thresholds or quantities, and
   Boolean or enumeration types for options. Include constant settings that
   influence the strategy, such as allocator exposure caps, not just the axes.
   Parameters must be definite and independently copyable. Do not include
   borrowed access values or references to mutable shared state.
2. Define an `Axes` record holding the ordered typed values and any constant
   settings. `Shape` returns the lengths; `Axis_Field` returns each stable
   axis name at index zero and its canonical values at one-based indexes.
   `Build` maps a coordinate tuple to one effective parameter record.
3. `Canonical` assigns that record a deterministic, unambiguous encoding of
   effective values. It must encode exclusions too, and encode semantically
   equivalent configurations identically. Canonical fields are 1–512 bytes
   of printable ASCII. Construction and validation remain typed; the strings
   are for identity and duplicate detection, not configuration parsing.
4. `Admit` returns `False` for a deliberate exclusion (e.g. fast ≥ slow).
   Declare strategy name/version and validation policy identity in `Provenance`.
   Bump the declared version for changes to the implementation or its
   canonical encodings; bump the policy identity when validation changes.
5. Admit the replay once, with an explicit calendar, scope and missing-data
   policy. Pass it by read-only access with the exact execution schedule,
   [`Portfolios.Configuration`](portfolio-accounting.md) and a `Budget`.
   Use `Run_Fixed` with a factory returning `Strategies.Strategy'Class`, or
   `Run_Account` with one returning `Portfolios.Account_Strategy'Class`.
   An extended return creates a fresh limited instance and configures it
   in place. For the account route, consume only the causal pre-decision state
   and current completed batch; map the parameterized constraints into
   `Allocation.Plan`. The engine does not impose arbitrary strategy-level
   allocator constraints independently of the selected strategy.

```sh
make demo-optimization
make demo-optimization-parallel OPTIMIZATION_WORKERS=4
make test-optimization test-external-optimization
make benchmark-optimization
make benchmark-optimization-parallel
```

The compiled [fixed-share example](example-optimization-fixed.md) uses
the reference dual SMA. The [account example](example-optimization-account.md)
uses SMAs, `Sizing.Percent_Of_Equity` and `Allocation.Plan` to request targets
from each run's own equity, holdings and settled cash. Its 192 combinations
vary both periods, desired allocation and cash reserve. The Make demo prints
all rows; the guide shows selected rows including three consecutive reserve
settings. The example compares highest final equity and smallest drawdown
separately (ties go to the first ordinal); neither is an objective imposed
by the library. Fitting and selecting parameters on the same data is prone
to overfitting, multiple-testing bias and sensitivity to period and costs.
Invented results cannot establish profitability or an optimal investment.

## Order, exclusions and lifecycle

The rightmost axis varies fastest. Axis positions and raw ordinals are
one-based, irrespective of Ada array lower bounds. Exclusions retain their
ordinal and typed configuration and have no financial outcome. No axes mean
one candidate; any empty axis means zero, even if other dimensions alone
would exceed the product cap. Axis limits and canonical axis metadata still
apply. Repeated canonical axis names, and a value repeated within one axis,
are errors, even if they would not run; different axes may share a value.
Two **admitted** rows with the same effective configuration are errors;
repeated excluded configurations are allowed. Distinct settings
may produce the same trace (for example, a reserve that never binds); this
is not a duplicate definition. Duplicate detection uses SHA-256 keys in
balanced ordered sets; a digest collision also fails closed.

Budget and portfolio preconditions are checked before candidate construction.
All parameter mapping, canonicalization, validation and duplicate checks
finish before the first simulation. A Boolean exclusion never constructs a
strategy. For each admitted row the factory constructs an owned limited
instance. The engine creates its own replay cursor and ledger and controls
`Start`, release callbacks and `Finish`. It invokes `Finish` once per
attempted `Start`, including failed `Start` or processing; it cannot call
`Finish` if the factory never returned. Use Ada finalization for owned
resources, including partially constructed instances. A failing `Finish`
on an otherwise successful run fails the sweep. During failure cleanup the
engine preserves the original processing failure over a failing `Finish`.

Unexpected callback or per-run exceptions produce `Candidate_Failure` with
phase, raw ordinal (zero for grid metadata and for `Parameter_Identity`) and
underlying exception name,
not the caller's potentially private exception message. No partial
experiment is returned, no retries are made, and any external side effects
of callbacks cannot be undone. Neither callback nor factory may depend on
clocks, random state, files, or prior candidates. The framework does not
sandbox Ada code; serialize any shared caller state and do not reenter from
callbacks. Successful experiments can legitimately contain no executions.

## Native parallel execution

The original `Run_Fixed` and `Run_Account` overloads run sequentially on the
caller task. To opt in, pass `Execution => Market.Optimization.Parallel (4)` to
either runner. The same preflight runs entirely on the caller task, building
one list of admitted ordinals in ascending order. No factory runs before it
finishes. `Parallel (1)` uses a native worker, unlike `Sequential`. The demo
passes a worker count to each example, compares its identity to a sequential
run and displays timing separately from the stable output.

Each worker claims one ordinal, copies its prepared parameters, runs a fresh
strategy on its own replay cursor and portfolio state, hashes the streaming
trace, and writes to that ordinal's private result slot. No worker mutates the
candidate vector or retains its container references. Only the caller task
assembles the completed rows and hashes the ordered results, after joining
all workers. On the same qualified toolchain, a deterministic strategy gives
the same exact report (including the same computed analytical values) and all
the same hashes regardless of execution policy, worker count or completion order.

Parallel factories, controlled parameter copies, initialization, callbacks
and finalization can overlap for distinct candidates. Keep their state
independent, and synchronize any unavoidable shared state without making
decisions depend on scheduling. Do not retain borrows, reenter the sweep or
abort workers. The replay and schedule must outlive the call and cannot be
modified or finalized during it. The [qualification record](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/OPTIMIZATION-002.md)
describes the read-only runtime paths and pinned GNAT implementation evidence.

A protected gate holds workers until the entire pool activates. A task
creation or activation failure closes dispatch, joins the workers and raises
`Worker_Startup_Failure` with the runtime exception name. A candidate failure
stops new claims once recorded under the same protected synchronization used
for claims. Already claimed candidates may finish; after the join, the lowest
failed raw ordinal is reported through `Candidate_Failure`, using the exception
name observed by the executor (Ada can translate an escaping controlled
finalization exception to `Program_Error`). Neither mechanism prints private
exception messages or result data. Nothing is retried or returned as a partial
success. There is no asynchronous abort or timeout within the library;
cooperative shutdown cannot bound the time to join caller code that never returns.

### Profiling

Pass `Measure => True`. `Profile` sums candidate simulation (including strategy
lifecycle), trace encoding and hashing, and report/identity extraction times.
These are monotonic intervals measured in the worker; sums can exceed elapsed
wall time. `Execution_Statistics` gives total time from executor entry through
the completed digest, preflight time, worker setup through gate release, and
shutdown from the last candidate's cleanup through the join. Times are seconds.
Throughput is completed candidates divided by total measured time. Effective
worker count is available without profiling, when the library reads no clocks.

## Results and precision

`Count`, `Completed` and `Candidate_At` support typed comparison by stable
ordinal; overall excluded count is `Count - Completed`. The shared
provenance, replay digest and schedule digest apply to every row.
`Grid_Of` and `Axis_Field_At` expose the original Cartesian shape, names and
canonical value order. `Outcome_At` reads execution status and summary without
copying caller parameters. Metadata is owned, including for empty grids.
Executed rows have exact starting capital and the existing `Portfolios.Report`:
cash, invested value, equity, realized/unrealized P&L, fees, slippage and
notionals in USD quanta (10⁻⁸ USD); net P&L and the
[existing performance summary](backtest-performance.md); intention, fill,
deferral, missing-open and unresolved-target counts. Missing bars and stale
marks follow existing engine semantics. Check `Available` before reading
CAGR, Sharpe or annualized volatility; `Has_Loss` guards drawdown times.
Approximate ratios are fractions, not percentages. They are not hashed.
Floating-point precision and near-boundary strategy comparisons can differ
across compilers/targets; where actual decisions differ, so will the exact
trace identity. Exact accounting is distinct from approximate analytics.

## Retaining evaluation curves

New sequential experiments may opt in to [trial diagnostics](overfitting-diagnostics.md).
Use the explicit execution overload of `Run_Fixed` or `Run_Account` with
`Execution => Market.Optimization.Sequential` and
`Capture => (Enabled => True, Max_Cells => limit)`. Admission additionally
charges admitted positions times schedule length, including warm-up, before
factories. Parallel capture raises `Invalid_Execution_Policy`. `Mark_Count`
and `Mark_At` expose only evaluation releases, not a second ledger.
`Summary_Bytes` excludes curves. Disabled capture retains no curves and
neither mode changes the financial definition or execution hashes.

## Canonical identities, v1

`H(fields...)` is SHA-256, lowercase hex, over the concatenation of frames
`N:value`, where `N` is the unpadded decimal byte length. Each digest used as
a field is its 64-character lowercase hex representation. Integers are
decimal without padding, capital and fixed fee in monetary quanta, ceiling
in decimal shares with eight places. The fields below are in wire order.
Digests marked with a function name are public, so that validation and
sensitivity runs can commit to the same values without running a sweep.

| Digest | Framed fields |
| --- | --- |
| Assumptions (`Assumption_Identity`) | Strategy name, version, `fixed` or `account`, `cash-constrained-next-open`, execution version, accounting version, `scheduled-sample-returns-zero-risk-free-act365-v1`, capital, share ceiling, fixed fee, commission bps, slippage bps, periods per year. |
| Parameter (`Parameter_Identity`) | `market-optimization-parameters-v1`, canonical parameter text. |
| Configuration | `market-optimization-configuration-v1`, assumptions digest, parameter digest. |
| Opening schedule (`Schedule_Digest`) | `market-opening-schedule-v1`, release count, then session date and canonical UTC opening for each release. |
| Definition | `market-optimization-definition-v1`, assumptions, replay, opening schedule, policy identity, candidate budget, slot-release budget, axis count; then each axis's name, length and ordered values; then candidate count and, for each raw ordinal, configuration digest and `admitted` or `excluded`. |
| Execution | `market-optimization-execution-v1`, configuration, replay, opening schedule and exact financial trace digest. |
| Completed experiment | `market-optimization-completed-v1`, definition, then `excluded` or `executed` followed by execution identity and exact financial trace digest, in ordinal order. |

The replay digest is the unchanged `market-replay-v1`. The exact financial
trace uses the existing `Portfolios.Write_Trace` bytes (no console newline).
Nothing changes `market-research-run-v1`. Reordering the grid changes the
definition and completed identity but not the configuration or execution
identity of an otherwise identical candidate. Paths, clocks, hostnames,
process IDs, addresses, durations and approximate metrics are excluded.
The strategy identity is declared provenance, not a code measurement. The
caller must encode any implicit semantic version that affects strategy decisions
(including custom allocation or indicator semantics if relevant).

## Bounds and external consumption

Hard limits: 16 axes, 4,096 values per axis and 4,096 raw candidates, with
a caller-supplied lower/equal candidate limit. Work is charged as raw
cardinality × `max(1, selected series × scheduled releases)` and capped at
16,777,216 units, with a required caller limit no larger than that. Exclusions
and warm-up are charged; there is no sampling. Product checks use division
before multiplication. The grid itself stores only extents; preflight visits
axes and enumerates coordinates on demand, retaining exactly one summary row
per validated ordinal. With `A` axes, lengths `v` and `C` candidates, preflight
takes `O(C × A + C log C + Σ(v log v))` plus caller work, using `O(C + max(v) + A)`
auxiliary space. Retained canonical fields occupy `O(Σ(v) + A)` bounded strings
in addition to the summary rows. Parallel execution adds a bounded buffer of plain outcomes and
timings indexed by raw ordinal. The immutable snapshot and schedule are shared;
each active worker has at most one live portfolio result, which is released
before its next claim. Per-worker storage includes the ledger and trace-hash
workspace, replay batch, strategy and a requested 2 MiB primary task stack
(plus runtime control and secondary-stack overhead). Stack size is a GNAT
request, not a guarantee for arbitrary caller code.

`Parallel` accepts 1–32 workers and optionally a smaller
`Concurrent_Slot_Releases` capacity. The default and hard maximum is 524,288
units. Capacity must be positive; after preflight, if there is work, it must
fit one simulation. Effective concurrency is the minimum of admitted count,
requested workers and capacity divided by `max(1, slots × releases)`, rounded
down. Thus at most four portfolio results coexist for a full 32 × 4,096 replay.
No tasks are started when no candidates are admitted. This capacity is an
admission proxy, not a byte estimate or operating-system memory limit. Typed
parameters and strategies can own additional memory; the framework does not
bound callback stack, CPU, or heap usage.

For private use, pin a reviewed framework revision in Alire or put the
checkout's absolute `gpr/` directory on `GPR_PROJECT_PATH`. The
[external project](https://github.com/zackboll/ada-market-framework/blob/main/optimization/tests/external_optimization.gpr) imports
the public projects by name; the test compiles it outside the checkout,
without any relative source path back to it. Use `-gnat2022` as the examples
do. Keep real replay data, implementations, parameter ranges, result output
and credentials outside the public project. The library does not persist,
print, send or publish experiment inputs or results. The demo and benchmarks
print only invented data. See the [sequential baseline](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/OPTIMIZATION-001.md)
and [parallel qualification](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/OPTIMIZATION-002.md) for observed performance,
not guarantees.