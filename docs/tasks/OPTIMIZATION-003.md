# OPTIMIZATION-003 — Deterministic completed-experiment analysis

## Baseline and scope

`git fetch origin main` exited 0. The starting revision is
`466c3147f143b3169fb5f0891c90a35a0fe0a59e`, tree
`e4b2b08898317356540c85b7da3e5608d679a22d` (OPTIMIZATION-002, PR #49).
Documentation PRs #45–48 were still open at refresh; no unmerged branch is
included or used as a prerequisite. The [analysis guide](../optimization-analysis.md)
describes the public API, configuration, ownership and bounds. No execution,
financial or research framing changed. There is no new persistence, CLI schema,
REST endpoint, frontend control, broker integration or strategy recommendation.

## Qualification design

- The expected-value tests project exact amounts and counts directly from
  reports, including maximum amounts, a one-quantum difference, a widened fill
  sum and a widened adverse monetary difference. Finite ratios compare without
  an epsilon, including a value adjacent to zero. Tests distinguish unavailable
  volatility/CAGR/Sharpe from zero, reject both NaN and infinity, and exercise
  extreme finite averages and out-of-range approximate differences.
- Table-based tests check inclusive limits and coexisting diagnostics. An
  independent ordinal-counting rank oracle and an exhaustive dominator oracle
  cover conflicting directions, a last-row dominator, identical tuples,
  negative/zero values, missing metrics and 4,096-row workloads. Ranking
  tie-breaking doesn't change objective equality.
- A nested-loop oracle checks Cartesian round trips. Typed sweep tests cover
  integer, exact decimal, Boolean and enumeration metadata; the grid tests
  cover fixed-coordinate slices with reversed selected-axis order, empty and
  singleton dimensions, exclusions, boundaries without wrapping or skipping,
  and detached results. Neighborhood counts, extrema, mean, adverse change and
  threshold fraction are checked against explicit expected values.
- The fixed-share tests make grid and strategy callbacks fail if invoked
  during capture, and check lifecycle counters. The parallel test compares
  the full projected metric and decision rows, ranked and Pareto ordinals,
  and neighborhood summaries for both sweep routes. Strategy counters do
  not change during fixed-share analysis. The original independent Python
  framing oracle still verifies replay, definition and completed identities.
- The public example runs synthetic backtests and separately labeled fabricated
  summaries, and is built and checked again from a separate external GPR project
  using named public imports.

## Local qualification

Alire 2.1.1, selected `gnat_native=14.2.1` and `gprbuild=25.0.1`
(verified toolchain paths), Python 3.13.5, Node 22.23.5 and npm 10.9.9.
`GNATDOC` points to the GNATdoc Alire release `26.0.0 (20260415)`, checksum
`d256f0ece2f181046dfeb3ce490d7aa5c994992550c78da14e9065d453aa52c5`.

On the baseline, the following exited **0**, establishing all five identities
and the starting behavior of the native and external tests:

```sh
alr -n exec -- make -k JOBS=4 OPTIMIZATION_FAULT_RUNTIME=pinned test-optimization test-external-optimization benchmark-optimization-parallel
```

The applicable offline regression commands are:

```sh
TEST_FIREFOX=1 TZ=America/New_York alr -n exec -- make -k JOBS=4 test test-indicators test-replay test-replay-sqlite test-strategies test-strategy-clock test-backtest test-portfolio test-reference-strategies test-backtest-cli test-external-research test-examples-storage test-alpaca test-storage test-sync test-web test-history-web test-indicator-web test-https test-filesystem test-data-access test-export-import
TEST_FIREFOX=1 TZ=America/New_York alr -n exec -- make -k JOBS=4 test-frontend test-history-terminal test-collection-terminal test-synchronization-terminal test-backtest-terminal
alr -n exec -- make -k JOBS=4 OPTIMIZATION_FAULT_RUNTIME=pinned OPTIMIZATION_STRESS_RUNS=100 test-optimization test-external-optimization test-examples demo-optimization demo-optimization-parallel demo-optimization-analysis
alr -n exec -- make -k JOBS=4 benchmark-optimization benchmark-optimization-parallel
alr -n exec -- make JOBS=4 benchmark-optimization-analysis
alr -n build
alr -n run market --args='inspect tests/fixtures/synthetic_bars.csv'
PATH=/usr/bin:/bin gprbuild -p -j4 -P optimization/tests/optimization_tests.gpr --subdirs=optimization-analysis-debian test_optimization.adb test_optimization_parallel.adb test_optimization_analysis.adb
./build/bin/optimization-analysis-debian/test_optimization_parallel portable
./build/bin/optimization-analysis-debian/test_optimization_analysis
make test-docs docs-guard DOCS_BASE=origin/main
alr -n exec -- make -k docs-check docs-inventory docs-coverage GNATDOC="$GNATDOC"
git diff --check origin/main HEAD
```

The broad Ada/Python checks and both browser engines exited **0** (42 browser
tests). `test-portfolio` includes the account feedback and allocation tests.
`test-backtest-terminal` includes the research REST and embedded asset checks.
The optional export/import check against previous deployed binaries skipped
because no reviewed binaries were supplied. No authenticated provider,
deployment, or live broker checks ran. The unchanged financial-trace and research
demo output digests, including console newlines, are respectively
`81207c585bd144c23ef2f2f0deb88649a2a59f288107c4c1310e9ebf59ca257c`
and `8520ed3b63432cb1664ced1df4a4fa0f9b1d3b4ca1430117d43cb76171820bc2`
(`set -o pipefail; ./build/bin/example_portfolio --trace | sha256sum;`
`./build/bin/market-backtest --demo --json | sha256sum`). The independent
research oracles check exact traces and research CLI/REST behavior.

The feature checks ran the pinned native parallel test in 100 consecutive
processes, the independent framing and analysis oracles, all ten non-storage
compiled examples, the storage example, and the external research and
optimization projects. Both Alire invocations exited **0**. Documentation
checks exited **0**: 76 Python tests, 95 specifications classified, 48 measured
units, zero coverage gaps, no scope reduction, 624 links and 96 search
records checked, and byte-identical site regeneration. Development runs caught
Ada visibility/aggregate errors and a missing newline in the expected demo
output; these were corrected before qualification.
One concurrent stress run also exposed a preexisting race in the test fixture's
reverse-completion overlap assertion: ordinal 2 could finish before ordinal 1
constructed its strategy. The fixture now synchronizes both starts before
allowing ordinal 2 to complete. No change to worker scheduling was needed.
The Debian compiler build, portable native-worker test and new analysis test
also exited **0**.

| Benchmark experiment | Completed identity |
| --- | --- |
| 192 | `2868c33ac327df245316077c759e7cf714aaaafc4c18d7a357126ff3b323634b` |
| 1,024 | `e3c58f73b99239bd87d9c94afc0ec3a82f608e31da68050753faca55d19c671e` |
| Maximum replay, 2 candidates | `06373db90a3967b2039e9163bae5a09c91b064cca00053413e6ced5d25de6b82` |
| 4,096 | `d741a9180111320c126ac883082b85106daa52f75bfbaf5194cb1cf3a90adabb` |
| Maximum replay, 8 candidates | `2f0ede91ca8eb5d23cb9e37f42bff75a375897e4bea3d9b91111bdc965c466d5` |

## Analysis-only benchmark

Linux x86-64, AMD Ryzen 9 7945HX, pinned GNAT with `-O2`, assertions and
overflow checks. The benchmark runs five independent processes per size, using
fabricated summary values (not simulated backtest outputs). Import is outside
the measured intervals. No simulation is performed. Neighborhood time covers
all centers; the slice is the full two-axis rectangle. All rows are
nondominated and every pair inspects all 17 objectives: the first 15 tie and
the last two strictly conflict for every pair. At 4,096 rows this exercises
8,386,560 pairs and 142,571,520 metric comparisons, without a dominance matrix.

Timings are monotonic seconds, median [min, max]; RSS is process `VmHWM` in
KiB, including allocations made by input import and all retained outputs.
Retained vector estimates cover inline capacity, not descriptor, allocator,
axis-string or other metadata overhead; slice estimates count only cells.
These are observations, not guarantees or CI thresholds.

| Phase | 192 candidates | 1,024 candidates | 4,096 candidates |
| --- | ---: | ---: | ---: |
| Filter | 0.000084 [0.000067, 0.001868] | 0.000415 [0.000383, 0.000488] | 0.004411 [0.001301, 0.007624] |
| Rank | 0.000316 [0.000301, 0.000392] | 0.006085 [0.002097, 0.012496] | 0.012955 [0.010194, 0.017377] |
| Pareto | 0.006913 [0.001710, 0.013272] | 0.169945 [0.141501, 0.218257] | 1.631874 [1.213053, 1.722602] |
| All neighborhoods | 0.000131 [0.000076, 0.000137] | 0.000822 [0.000683, 0.004721] | 0.003387 [0.002591, 0.010976] |
| Full slice | 0.000014 [0.000011, 0.000016] | 0.000058 [0.000052, 0.000088] | 0.000257 [0.000202, 0.000354] |
| Peak RSS (KiB) | 3,772 [3,684, 3,868] | 6,200 [6,196, 6,312] | 15,476 [15,396, 15,512] |
| Assessment bytes | 117,504 | 626,688 | 2,506,752 |
| Ranking / frontier bytes (each) | 128,256 | 684,032 | 2,736,128 |
| Slice cell bytes | 9,216 | 49,152 | 196,608 |

`benchmark-optimization-analysis` exited **0**. These measurements were taken
on a shared workstation while offline qualification jobs were also running.

## Remaining limitations and delivery

Only the first Pareto frontier and immediate axis-aligned neighborhoods are
implemented. Axis metadata is canonical text and ordered, not a typed distance
scale. No statistical significance, out-of-sample robustness or trading
performance is inferred. Approximate metrics are not committed by the v1
experiment identity; there is no analysis-specific digest. The PR records the
qualified and delivered Git identities, synthetic merge/tree equivalence,
hosted check status and independent review request separately from this file.