# OPTIMIZATION-006 — intraday optimization analysis

## Baseline

`git fetch origin` advanced `origin/main` to
`9fb591c54f2b6e47f1b430abbce8b5cbaa8eca8a`, the merge of PR 75. Its tree
`91f283f3ab644f9ef7f428773b0c5f333795dd2e` equals the reviewed PR 75 head
`f912d8f583b9b36a23cdceb844265357f0744538`, which is an ancestor of main.
The branch starts from that merge. With system GNAT 14.2.0 on the
unmodified base, `make test-optimization-analysis test-optimization-minute-core
test-external-optimization-minute test-optimization-minute-parallel
test-external-optimization-minute-parallel` exited 0 and reproduced all
three Case A identities. Validation stability also passed in a fresh
worktree. The only failure seen was a stale `build/lib` validation archive
from an earlier mixed-toolchain build (a PIE relocation link error). That
archive is not repository state and was removed.

## Architecture

- `Market.Optimization.Intraday_Analysis` and its generic child
  `From_Sweeps` mirror the daily `Analysis` API. Filters, decisions,
  `Rank`, `Pareto`, `Objectives_Equal`, `Neighbors`, `Along`, `Slice` and
  `Neighborhood` have the same semantics. It reuses the daily
  `Invalid_Metric` and `Invalid_Configuration` exceptions by renaming.
- The metric set and representation differ. The new package has 30 metrics,
  each with a separate release or session clock. `Exact_Money` widens
  monetary values to twice the `Money.Amount` range, so executed notional
  (buy + sell) and the adverse change between any two values stay exact.
  `Provenance` keeps the result, definition and replay identities and
  sessions per year. Each summary set also keeps per-ordinal parameter and
  configuration digests.
- Shared algorithms: `Selection_Order` (private generic) performs the
  stable lexicographic merge sort with ordinal tie-break and the first-front
  dominance scan. `Grid_Walk` (private child) computes strides,
  boundary-aware neighbors, axis lines and slice corners. The daily
  `Analysis` body now uses both, so its algorithms exist only once. Its public
  specification, results and every existing test are unchanged. The daily
  neighborhood accumulation text, which a validation mutant patches, is
  untouched.
- `Capture` reads `Outcome_At`, `Grid_Of`, `Axis_Field_At`, `Parameter_At`,
  `Configuration_At`, the three identities and `Frequency_Of`. It never calls
  `Candidate_At` or any callback, replay, settlement, storage or trace
  operation. No settlement, trace, replay or experiment identity code changed.

## Qualification

- **Actual simulations** (`test_optimization_minute_analysis`, checked O0
  and O2). Case A runs the original six-candidate grid and asserts the
  identities `a6b5f8cc…c25f`, `a9f94a87…c700` and `1750b733…8f03`. It checks
  every expectation of the
  [worked fixture](../intraday-optimization-analysis.md#worked-fixture),
  including row 3's neighborhood. Case B reruns the four allocation
  scenarios and compares exact ending equities $111.63636362, $117.16363635,
  $109.63636362 and $111.63636362 with each original outcome. Rankings are
  2,1 and 1,2. An inclusive bound one quantum above ranked equity is checked,
  and deferral and missing-opening diagnostics stay distinct. Every metric,
  decision, digest, ranking and frontier must match the sequential
  capture-on reference. This holds for sequential without capture,
  `Parallel (1/2/4/32)` with and without capture (1/2/4/5 effective
  workers), and `Parallel (32, 14)` (2 workers). Callback counters
  (factories, build, encoding, admission, shape, field, replay reads) never
  change during analysis.
- **Memory and SQLite.** The generated minute probe captures both two-row
  sweeps (sequential and two workers) over memory-admitted and SQLite
  snapshots under the read audit. Every metric must equal `Read` of the
  direct run's own `Summary` and `Summarize`. Rows, decisions, configuration
  digests, rankings and frontiers must match across policies. Checked O2
  `optimization_minute_oracle.py opt-minute-O2` exited 0: 2044 cases,
  1301620 checked fields.
- **Fabricated boundaries** (`test_minute_analysis_fabricated`), kept apart
  from simulation evidence. The cases cover:
  - every metric's source and clock, widened notional and fill sums, and zero equity;
  - one-quantum ranking at `Amount'Last` (whose floats are equal) and a
    widened adverse 2·`Amount'Last`−1;
  - adjacent ratios; zero volatility next to an absent Sharpe;
  - NaN, ±infinity, negative magnitudes and invalid count representations;
  - empty, duplicate, 31-entry and full 30-entry objective lists;
  - invalid digests, coordinates, centers and axes;
  - all-excluded, all-rejected, zero-dimensional and empty-axis grids;
  - 16 axes and 4096 rows, 4096 identical tuples, a final-ordinal dominator
    and detached results.
- **Independent oracle** (`minute_analysis_oracle.py`). It generates 1200
  deterministic scenarios per build. They cover 0–16 axes, empty and
  singleton axes, exclusions, missing values, conflicting directions, 0–3
  filters and 1–4 objectives (all 30 in every 97th scenario), plus
  neighborhood, axis, pair and rectangle queries. The oracle ranks with
  repeated stable `sorted`, finds the frontier by exhaustive dominator
  search and maps geometry with `itertools.product`. Ratios cross as exact
  binary `M:E` text. Each build checks 305490 values, 12286 decisions, 1200
  rankings, 2056 frontier members, 2523 identical adjacent tuples, 2103
  excluded rows, 811 neighborhoods, 548 axis slices, 646 pairs and 425
  rectangles. A deliberately reversed tie-break failed at scenario 7.
- **Mutation** (`make mutate-optimization-minute-analysis`): 16/16 compiled
  and detected for their named reasons, with clean controls before and
  after. The faults are: reversed direction, tie-break, missing value as
  zero, exclusive threshold, filter eligibility, excluded row admitted,
  exchanged clocks, annualized projection, dropped deferrals, dominance,
  identical tuples eliminated, wrapping, skipped exclusion, denominator,
  float money comparison and configuration identity.

## Benchmark

`make benchmark-optimization-minute-analysis`: checked `-O2` on system GNAT
14.2.0, AMD Ryzen 9 7945HX, three fresh processes per row. Each cell is
median [min, max] in seconds. The input is fabricated summaries on a
square-ish 2-D grid. Conflict puts every row on the two-objective frontier,
identical ties every tuple, and mixed has a small frontier. Neighborhoods
cover all centers; axis slices cover every line through one axis-1
position; the rectangle spans the whole grid. Assessment and selection
bytes count inline vector capacity, not allocator overhead. RSS is `VmHWM`
in KiB. These timings reflect a shared workstation and set no thresholds.


| N | Pattern | Frontier | Projection | Filter | Rank (1) | Rank (4) | Pareto (2) |
|---:|---|---:|---|---|---|---|---|
| 64 | conflict | 64 | 0.000055 [0.000052, 0.000067] | 0.000029 [0.000027, 0.000042] | 0.000031 [0.000030, 0.000032] | 0.000032 [0.000031, 0.000040] | 0.000049 [0.000046, 0.000089] |
| 64 | identical | 64 | 0.000060 [0.000048, 0.000078] | 0.000027 [0.000024, 0.000041] | 0.000031 [0.000027, 0.000047] | 0.000049 [0.000032, 0.000050] | 0.000046 [0.000044, 0.000062] |
| 64 | mixed | 5 | 0.000056 [0.000055, 0.000060] | 0.000028 [0.000028, 0.000029] | 0.000040 [0.000034, 0.000041] | 0.000034 [0.000034, 0.000036] | 0.000032 [0.000029, 0.000033] |
| 256 | conflict | 256 | 0.000173 [0.000170, 0.000232] | 0.000095 [0.000094, 0.000115] | 0.000121 [0.000110, 0.000156] | 0.000157 [0.000133, 0.000161] | 0.000405 [0.000399, 0.000472] |
| 256 | identical | 256 | 0.000173 [0.000163, 0.000191] | 0.000092 [0.000087, 0.000104] | 0.000128 [0.000113, 0.000131] | 0.000146 [0.000141, 0.000162] | 0.000433 [0.000431, 0.000438] |
| 256 | mixed | 4 | 0.000162 [0.000162, 0.000191] | 0.000084 [0.000077, 0.000090] | 0.000122 [0.000109, 0.000158] | 0.000143 [0.000130, 0.000147] | 0.000112 [0.000098, 0.000113] |
| 1,024 | conflict | 1,024 | 0.000685 [0.000678, 0.000780] | 0.000390 [0.000386, 0.000420] | 0.000490 [0.000447, 0.000498] | 0.000628 [0.000605, 0.000733] | 0.005711 [0.005481, 0.006457] |
| 1,024 | identical | 1,024 | 0.000815 [0.000641, 0.000816] | 0.000358 [0.000357, 0.000561] | 0.000493 [0.000490, 0.000657] | 0.000727 [0.000674, 0.000740] | 0.005497 [0.005235, 0.005584] |
| 1,024 | mixed | 2 | 0.000601 [0.000600, 0.000623] | 0.000363 [0.000319, 0.000384] | 0.000511 [0.000430, 0.000533] | 0.000613 [0.000589, 0.000653] | 0.000442 [0.000417, 0.000478] |
| 4,096 | conflict | 4,096 | 0.001968 [0.001890, 0.002076] | 0.001019 [0.000813, 0.001121] | 0.001689 [0.001658, 0.002077] | 0.002064 [0.001840, 0.002260] | 0.101326 [0.084739, 0.101615] |
| 4,096 | identical | 4,096 | 0.002135 [0.002093, 0.002209] | 0.001047 [0.000969, 0.001163] | 0.001447 [0.001385, 0.001448] | 0.002454 [0.002443, 0.002777] | 0.084592 [0.079809, 0.096089] |
| 4,096 | mixed | 2 | 0.002107 [0.002042, 0.002109] | 0.001172 [0.001137, 0.001685] | 0.001442 [0.001438, 0.002405] | 0.002208 [0.001988, 0.002456] | 0.001233 [0.001222, 0.001308] |

| N | Pattern | Neighborhoods | Axis slices | Rectangle | Assessment bytes | Selection bytes | Peak RSS KiB |
|---:|---|---|---|---|---:|---:|---|
| 64 | conflict | 0.000022 [0.000021, 0.000025] | 0.000012 [0.000012, 0.000014] | 0.000003 [0.000003, 0.000004] | 68,288 | 74,368 | 6,568 [6,548, 6,604] |
| 64 | identical | 0.000021 [0.000020, 0.000024] | 0.000012 [0.000012, 0.000015] | 0.000003 [0.000003, 0.000004] | 68,288 | 74,368 | 6,596 [6,548, 6,616] |
| 64 | mixed | 0.000021 [0.000020, 0.000023] | 0.000012 [0.000012, 0.000013] | 0.000003 [0.000003, 0.000003] | 68,288 | 74,368 | 6,604 [6,504, 6,636] |
| 256 | conflict | 0.000074 [0.000074, 0.000141] | 0.000038 [0.000037, 0.000054] | 0.000011 [0.000010, 0.000017] | 273,152 | 297,472 | 7,680 [7,660, 7,788] |
| 256 | identical | 0.000076 [0.000075, 0.000077] | 0.000038 [0.000037, 0.000039] | 0.000010 [0.000010, 0.000013] | 273,152 | 297,472 | 7,692 [7,532, 7,816] |
| 256 | mixed | 0.000080 [0.000077, 0.000081] | 0.000038 [0.000038, 0.000038] | 0.000010 [0.000010, 0.000010] | 273,152 | 297,472 | 7,756 [7,696, 7,760] |
| 1,024 | conflict | 0.000406 [0.000319, 0.000452] | 0.000157 [0.000123, 0.000193] | 0.000051 [0.000033, 0.000057] | 1,092,608 | 1,189,888 | 11,896 [11,788, 11,952] |
| 1,024 | identical | 0.000314 [0.000282, 0.000626] | 0.000134 [0.000120, 0.000188] | 0.000036 [0.000032, 0.000050] | 1,092,608 | 1,189,888 | 11,948 [11,856, 12,008] |
| 1,024 | mixed | 0.000326 [0.000293, 0.000326] | 0.000134 [0.000134, 0.000137] | 0.000036 [0.000036, 0.000036] | 1,092,608 | 1,189,888 | 11,880 [11,792, 11,900] |
| 4,096 | conflict | 0.001664 [0.001434, 0.001696] | 0.000498 [0.000497, 0.000505] | 0.000140 [0.000135, 0.000140] | 4,370,432 | 4,759,552 | 28,696 [28,656, 28,812] |
| 4,096 | identical | 0.001609 [0.001495, 0.001654] | 0.000490 [0.000460, 0.000545] | 0.000178 [0.000132, 0.000250] | 4,370,432 | 4,759,552 | 28,692 [28,540, 28,732] |
| 4,096 | mixed | 0.001147 [0.001143, 0.001318] | 0.000448 [0.000440, 0.000506] | 0.000126 [0.000122, 0.000138] | 4,370,432 | 4,759,552 | 28,688 [28,680, 28,716] |

At 4096 rows the conflicting and identical frontiers (every row kept) took
about 0.08 s. That is the full N(N−1)/2 = 8,386,560 pairs, about 10 ns per
pair. The mixed frontier stopped early, at about 0.001 s. Ranking and
projection stay in the millisecond range. Storage is linear: 1067 inline
bytes per assessment row and 1162 per selection row, and peak RSS stayed
under 29 MiB at 4096 rows. Pareto time grows quadratically; the
4096-candidate grid limit bounds it. There is no dominance matrix.

## Regression and documentation

The system lane ran system GNAT 14.2.0 in a fresh worktree of the branch
applied to the PR 75 merge, with a new `build/`. `make -k` of the following
exited 0: `test-optimization`, `test-external-optimization`,
`test-optimization-analysis`, `test-optimization-minute-core`,
`test-external-optimization-minute`, `test-optimization-minute-parallel`
(12 processes each at O0 and O2), `test-external-optimization-minute-parallel`,
`test-optimization-minute-analysis`, `test-external-optimization-minute-analysis`,
`test-performance-minute-core`, `test-external-performance-minute`,
`test-portfolio-minute-core`, `test-account-minute-core`,
`test-allocation-minute-core`, `test-portfolio`, `test-validation`,
`test-validation-stability`, `test-validation-continuous`,
`test-validation-regimes` and `test-examples` (28 programs, two runs
each). The daily analysis and validation stability results are unchanged
after the shared-algorithm refactoring. With Alire 2.1.1 pinned to
`gnat_native=14.2.1 gprbuild=25.0.1` in a separate worktree,
`alr -n exec -- make -k OPTIMIZATION_FAULT_RUNTIME=pinned` of `test-optimization`,
`test-external-optimization`, `test-optimization-minute` (memory and SQLite,
O0 and O2), `test-optimization-minute-parallel`,
`test-external-optimization-minute-parallel`,
`test-optimization-minute-analysis`, `test-external-optimization-minute-analysis`,
`test-performance-minute`, `test-portfolio`, `test-validation`,
`test-validation-stability`, `test-examples` and `test-examples-storage`
exited 0 with no raised exception. The same command also exited 0 under
the Alire default GNAT 16.1.0 and GPRbuild 26.0.1. `make docs-browser`
passed.

Documentation: `make test-docs docs-guard` passed: 113 Python tests (the tracked-scope
expectation in `docs/gnatdoc/tests/test_docs.py` now lists both new units), 23
declarations checked, 0 gaps admitted. With the pinned GNATdoc 26.0.0
(20260415), `make docs-check docs-inventory` and
`alr -n exec -- make docs-coverage` passed. The results were 8650 links and
152 search records, byte-identical regeneration, 68 guides, 150
specifications and 270 bodies classified, and 0 coverage gaps.
`docs-source-pin-adopt` newly authorized `docs/intraday-optimization-analysis.md`,
`docs/example-minute-optimization-analysis.md` and
`examples/ada/example_minute_optimization_analysis.adb`. It changed
`docs/architecture.md`, `docs/index.html`, `docs/intraday-optimization.md`
and `docs/optimization-analysis.md`. No published `src/` or `indicators/src/`
file changed. Both hosted Ada lanes now run the core and external analysis
targets.

## Limitations

Only the first frontier and immediate axis-aligned neighborhoods exist.
Axis order is the caller's canonical order, not a distance scale. The
neighborhood mean is approximate in native units. The v1 completed identity
does not commit to approximate ratios, so it cannot certify a ratio
ranking. Every result is a historical in-sample description of one replay
and cannot establish out-of-sample robustness. Deferred: intraday
chronological validation, walk-forward, bootstrap and overfitting
diagnostics, persistent experiment storage, Bayesian or genetic search,
distributed or GPU execution, broker or live integration, and REST, CLI or
frontend expansion.
