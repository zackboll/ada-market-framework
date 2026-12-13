# OPTIMIZATION-001 — Typed strategy parameter sweeps

## Baseline and scope

`git fetch origin main` returned 0. The starting revision is
`c1ec060967ea48de950d955e9ff693cac5ee37ec` (PR #43, with #38 already merged),
tree `e51a1fa5abc665abd64de37f6d7ec45f4b297696`. At inspection PRs #41 and #42
were open; this implementation does not depend on their branches.

See the [public guide](../optimization.md) for ownership, bounds and canonical
framing, and the [fixed-share](../guides/example-optimization-fixed.md) and
[account-aware](../guides/example-optimization-account.md) examples. The core
uses the existing engines and exact trace writer, with no JSON, persistence,
provider, brokerage or parallel path. Replay v1 identity is computed at
admission instead of on each call. Portfolio configuration preflight uses the
engine's own validation. No existing report, REST endpoint or frontend
contract changes.

## Independent checks

- The Ada test uses nested loops for the Cartesian oracle, typed exact shares,
  integers, Boolean and enumeration values, explicit exclusions and alternative
  ordering. It checks bounds and duplicates, repeats sweeps against one snapshot,
  compares exact reports and streamed trace digests to direct portfolio runs,
  and checks stale marks, missing openings and undefined risk values.
- The fixed and account-aware comparisons use the corresponding portfolio
  entry points directly. Distinct account configurations alter the trace when
  allocation or reserve changes. A 1,024-candidate sweep exercises summary
  storage; the separate benchmark executes 1,024 account-aware candidates
  on four series × 96 releases.
- Resource lifecycle checks count controlled construction and deallocation,
  and exercise failures during parameter construction, admission, strategy
  configuration, `Start`, release processing and `Finish`. The available
  candidates after a successful run have no live strategy instances. The
  second-candidate failures identify ordinal 2 and return no experiment.
- The Python oracle independently frames both layer identities and ordered
  outcomes, checking unchanged schedule framing and a known replay digest.
  Changed replay contents, openings, order and annualization affect the
  corresponding identities; timing does not. The external test builds a
  separate Ada project by name and compares both synthetic outputs.

## Local qualification record

The qualified implementation is `2a07f6fe05c46c3ec8807300bc209cdb5bdd98ab`,
tree `ec7b90bc162b9e213ccc50b4b01bc2d751ddee9d`. Initial GitHub test merge
`b95ecd9417c06cc2559c35bdc3f0155277ff5aca` had the exact same tree as that
implementation. The [non-draft PR #44](https://github.com/zackboll/ada-market-framework/pull/44)
records the final delivery HEAD and tree, the corresponding GitHub test merge,
hosted status and the review request. This follow-up records the evidence and
updates the documentation inventory test's expected measured package set;
it changes no compiled Ada. It does not embed its own commit hash.

Toolchain: Alire 2.1.1 with selected `gnat_native=14.2.1` and
`gprbuild=25.0.1` (verified by toolchain paths); Python 3.13.5; Node 22.23.5,
npm 10.9.9, Playwright 1.65.2. `$GNATDOC` is the pinned Alire release binary
reporting `GNATdoc 26.0.0 (20260415)`, SHA-256
`d256f0ece2f181046dfeb3ce490d7aa5c994992550c78da14e9065d453aa52c5`.
Commands run from the repository root, all with final exit code **0**:

```sh
TEST_FIREFOX=1 TZ=America/New_York alr -n exec -- make -k JOBS=4 test test-indicators test-replay test-replay-sqlite test-strategies test-strategy-clock test-backtest test-portfolio test-reference-strategies test-backtest-cli test-external-research test-examples test-examples-storage test-alpaca test-storage test-sync test-web test-history-web test-indicator-web test-https test-filesystem test-data-access test-export-import
TEST_FIREFOX=1 TZ=America/New_York alr -n exec -- make -k JOBS=4 test-frontend test-history-terminal test-collection-terminal test-synchronization-terminal test-backtest-terminal
alr -n exec -- make JOBS=4 test-optimization test-external-optimization test-examples
alr -n exec -- make JOBS=4 demo-optimization
alr -n exec -- make JOBS=4 benchmark-optimization
alr -n build
alr -n run market --args='inspect tests/fixtures/synthetic_bars.csv'
make test-docs docs-guard DOCS_BASE=origin/main
alr -n exec -- make docs-check docs-coverage docs-inventory GNATDOC="$GNATDOC"
git diff --check origin/main HEAD
```

The 42 Chromium/Firefox tests and the embedded asset, frontend unit and
loopback REST checks passed. The existing strategy, idealized and portfolio
traces and research CLI and REST run hashes passed their existing independent
oracles; the trace and run framing were not changed. The portfolio demo with
`--trace` and research demo with `--json` matched the previously qualified
SHA-256 values (including console newline), respectively
`81207c585bd144c23ef2f2f0deb88649a2a59f288107c4c1310e9ebf59ca257c` and
`8520ed3b63432cb1664ced1df4a4fa0f9b1d3b4ca1430117d43cb76171820bc2`.
`test-export-import`
skipped `test_actual_previous_client_and_service` (optional previous binaries
not supplied). No authenticated provider, deployment or live broker checks
ran. Documentation checks ran 76 Python tests, checked 591 links and 95 search
records, reproduced the site byte-for-byte, classified 93 specifications, and
found zero coverage gaps and no scope reductions. GNATdoc coverage now recognizes public generic formals;
the two new public packages are measured, and the compiled examples appear
in the site despite the existing enhancer restriction on abstract interfaces.
Early development invocations caught Ada profile, initialization-exception
handling, and guide/scope mismatches. The initial tracked-tree documentation
job returned 2 because its test still expected the old measured package set;
the final local documentation checks ran on the updated tracked inventory.

## Sequential benchmark baseline

Linux x86-64, AMD Ryzen 9 7945HX, pinned GNAT with checks enabled and `-O2`.
Each case is a separate process using the invented, account-aware strategy
and explicit portfolio costs. The small-grid cases use the exact same replay
shape; the last case separately exercises 131,072 admitted observations
(32 slots × 4,096 releases) with two candidates. Times are from monotonic
wall-clock intervals; RSS is the executable's `/proc/self/status` `VmHWM`
(Linux KiB). Measurements are single-run observations, not guarantees.

| Candidates | Slots × releases | Admission (s) | Experiment (s) | Candidates/s | Simulation (s), mean/run (s) | Trace encode + SHA-256 (s) | Summary extraction (s) | Inline rows (bytes) | Peak RSS (KiB) |
| ---: | --- | ---: | ---: | ---: | --- | ---: | ---: | ---: | ---: |
| 192 | 4 × 96 | 0.000387 | 0.233481 | 822.3 | 0.084651, 0.000441 | 0.147995 | 0.000217 | 144,384 | 3,756 |
| 1,024 | 4 × 96 | 0.000394 | 1.164900 | 879.0 | 0.420671, 0.000411 | 0.740053 | 0.001089 | 770,048 | 4,408 |
| 2 | 32 × 4,096 | 0.112911 | 0.432282 | 4.63 | 0.217798, 0.108899 | 0.213352 | 0.000005 | 1,504 | 50,808 |

Admission includes generation and cached replay digest; simulation includes
strategy construction/cleanup, ledger and performance analysis. The trace
column measures canonical encoding and streaming SHA-256 together, not a
hash-only microbenchmark. Summary extraction copies the report and builds
execution identity; the remaining elapsed time includes preflight, allocations,
candidate teardown and experiment hashing. Inline bytes exclude allocator,
vector and other transient overhead. The observed RSS increase from 192 to
1,024 on the same snapshot was 652 KiB for 625,664 extra inline row bytes;
this is consistent with retaining summaries rather than portfolio histories.
The maximum-replay RSS includes one large portfolio result and the replay,
not two retained ledgers. At this host/workload, trace extraction was
about 63–64% of experiment time in the two smaller-data sweeps.

Stable benchmark experiment digests, in table order:

- `2868c33ac327df245316077c759e7cf714aaaafc4c18d7a357126ff3b323634b`
- `e3c58f73b99239bd87d9c94afc0ec3a82f608e31da68050753faca55d19c671e`
- `06373db90a3967b2039e9163bae5a09c91b064cca00053413e6ced5d25de6b82`

## Remaining limitations

Execution is sequential only. The workload bound is a slot-release proxy,
not a CPU, duration or heap constraint on caller code. Identity depends on
the correctness of caller-declared strategy provenance and canonicalization.
Metrics are approximate; no profitability, ranking policy or statistical
selection is inferred. No self-approval, auto-merge, merge or deployment.