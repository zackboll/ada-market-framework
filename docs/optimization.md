# Typed offline strategy experiments

`Market.Optimization` indexes an ordered Cartesian product. The generic
`Market.Optimization.Sweeps` composes it with the existing cash-constrained
portfolio engine. Import `market_optimization.gpr`; no SQLite, HTTP, research
JSON configuration, frontend, or provider is part of its dependency closure.
There is no new CLI configuration, REST endpoint or GUI control.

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
make test-optimization test-external-optimization
make benchmark-optimization
```

The compiled [fixed-share example](guides/example-optimization-fixed.md) uses
the reference dual SMA. The [account example](guides/example-optimization-account.md)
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
apply. Repeated canonical axis names or values are errors, even if they
would not run. Two **admitted** rows with the same effective configuration
are errors; repeated excluded configurations are allowed. Distinct settings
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
phase, raw ordinal (zero for grid metadata) and underlying exception name,
not the caller's potentially private exception message. No partial
experiment is returned, no retries are made, and any external side effects
of callbacks cannot be undone. Neither callback nor factory may depend on
clocks, random state, files, or prior candidates. The framework does not
sandbox Ada code; serialize any shared caller state and do not reenter from
callbacks. Successful experiments can legitimately contain no executions.

## Results and precision

`Count`, `Completed` and `Candidate_At` support typed comparison by stable
ordinal; overall excluded count is `Count - Completed`. The shared
provenance, replay digest and schedule digest apply to every row.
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

## Canonical identities, v1

`H(fields...)` is SHA-256, lowercase hex, over the concatenation of frames
`N:value`, where `N` is the unpadded decimal byte length. Each digest used as
a field is its 64-character lowercase hex representation. Integers are
decimal without padding, capital and fixed fee in monetary quanta, ceiling
in decimal shares with eight places. The fields below are in wire order.

| Digest | Framed fields |
| --- | --- |
| Assumptions (internal) | Strategy name, version, `fixed` or `account`, `cash-constrained-next-open`, execution version, accounting version, `scheduled-sample-returns-zero-risk-free-act365-v1`, capital, share ceiling, fixed fee, commission bps, slippage bps, periods per year. |
| Parameter | `market-optimization-parameters-v1`, canonical parameter text. |
| Configuration | `market-optimization-configuration-v1`, assumptions digest, parameter digest. |
| Opening schedule | `market-opening-schedule-v1`, release count, then session date and canonical UTC opening for each release. |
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
auxiliary space. Run storage is the shared replay, bounded summaries and one
active simulation's ledger, trace-hash state and strategy. Typed caller values
can own additional memory; the framework does not bound callback CPU or heap.
The work unit measures dataset shape, not a time guarantee.

For private use, pin a reviewed framework revision in Alire or put the
checkout's absolute `gpr/` directory on `GPR_PROJECT_PATH`. The
[external project](../optimization/tests/external_optimization.gpr) imports
the public projects by name; the test compiles it outside the checkout,
without any relative source path back to it. Use `-gnat2022` as the examples
do. Keep real replay data, implementations, parameter ranges, result output
and credentials outside the public project. The library does not persist,
print, send or publish experiment inputs or results. The demo and benchmarks
print only invented data. See the [qualification record](tasks/OPTIMIZATION-001.md)
for observed performance, not guarantees.