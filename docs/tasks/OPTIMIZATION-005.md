# OPTIMIZATION-005 — bounded native intraday sweeps

Base `373891aef459653c1d95fe57f2d36678f84ba740`, PR 74 second parent
`bf02f28bff8a26a310b2ee15b50e747acee97562`, tree
`d2cd8ab789dcc7fa51b73e1d7023e6c766840c7d`. The merge and reviewed head
have the same tree. Clean system GNAT baseline: `make test-optimization-minute-core
test-external-optimization-minute test-optimization-parallel`. No baseline
failure observed. See the [execution contract](../intraday-optimization.md).

## Ownership audit

- `Replay.Intraday.Admit` and SQLite capture populate a detached `Data_Set`
  before the sweep. `Totals` reads dimensions and `Last_Index`; `Advance`
  indexes immutable clock, key and slot arrays and copies `Rows.Element`
  into the session's batch. The snapshots and all aliased inputs must
  remain alive and unchanged. There is no worker-side reader or SQL handle.
- Checked GNAT 14.2.0 and Alire 14.2.1 runtime sources under
  `gcc -print-file-name=adainclude`: `a-convec.adb` indexed `Element`
  checks bounds and reads the backing array without reference handles.
  Do not substitute implicit indexing, `Reference` or `Constant_Reference`
  on shared vectors: their tampering bookkeeping is mutable. Candidate
  copies use `Element`. `a-strunb.adb` retains and drops shared key and
  symbol buffers with `System.Atomic_Counters`; no shared descriptor is
  overwritten. Caller-controlled parameter adjustment, finalization and
  custom pools need equivalent safety. Keep finalizers nonraising.
- Preflight freezes policy, funding, provenance and limits. Shape, fields,
  build, encoding, validation, duplicate sets and the admitted ordinal list
  are caller-only. The local protected gate serializes release, claim and
  failure selection, not factory calls or allocation. The task-array master
  joins before publication. Like the daily gate, the inner activation
  handler opens cancellation before join; the outer handler covers failure
  during declaration. Only exception IDs cross tasks. The execution stage
  includes strategy creation through row cleanup; private messages do not.
- Both factories return fresh limited strategies. The existing strategy
  runner starts once, processes a fresh decision set per batch, tries
  failed Finish on processing failure without replacing the original
  exception, and never retries successful-path Finish. Construction precedes
  entry to the runner. Portfolio execution allocates one `Result_Data` with
  separate journal, timeline, balances, holdings and cells, two local cursors,
  batches and deferral flags. Account dispatch constructs a value snapshot
  from that ledger. Allocation builds local holdings and planning arrays;
  money and costs operate on scalar inputs. No mutable package cache is used.
- Performance scans one result using local release/session accumulators and
  arithmetic temporaries. `g-sechas.ads` defines an inline SHA context and
  constant initial value. Trace and execution contexts are local per row.
  Definition and completed hashes run only on the caller, in Cartesian order.
- Each completion is a distinct heap-array element including its own vector.
  The worker appends evaluation marks there, releases the ledger and row
  copy, then flags completion. Only after join does the caller borrow row
  references and move vectors into pre-sized evidence. The buffer is freed
  on success and exception; moved curves belong to the limited return object,
  which finalizes on failed assembly. No history-sized stack array or shared
  vector append. Daily execution and capture restrictions are unchanged.

## Qualification recipe and observations

Run `make test-optimization-minute-parallel OPTIMIZATION_STRESS_RUNS=100`
(system GNAT 14.2.0) and in a separate GNAT 14.2.1/GPRbuild 25.0.1 worktree
`alr -n exec -- make OPTIMIZATION_FAULT_RUNTIME=pinned test-optimization-minute-parallel
test-optimization-minute`. Both use checked O0 and O2. The task test has a
30-second external deadline per fresh process. Use `make test-external-optimization-minute-parallel`
for outside-tree fixed and account callers. `make mutate-optimization-minute
mutate-optimization-minute-parallel` builds disposable variants, not production hooks.

The protected factory barrier requires simultaneous arrivals; pthread wrapping
and Ada termination handlers check pool size and exit. Six raw rows, five
admissions, 35 releases, 42 charged slots, 35 capture cells and 30 retained
marks reproduce [Case A](OPTIMIZATION-004.md) including all three v1 digests.
Requested 1/2/4/8/16/32 workers yielded 1/2/4/5/5/5. Capacities 6/7/13/14/20/21/35
yield rejection/1/1/2/2/3/5. A 16-axis 4096-row grid reached 32 simultaneous
factories. Row 1 waits for the third factory to prove out-of-order publication;
in the dual failure case it waits for the other task's termination before
raising, so row 3 fails first but row 1 wins. First and later pthread creation
failures and pinned second task-control-block allocation failure dispatch no
factory. Clean runs reuse the same snapshot after rejection.

The generated probe disables direct-run diagnostic writes during sweeps.
It compares a two-row forward/reversed visitation grid against sequential
rows and direct evidence, including all summary fields and marks. The direct
wire stream remains subject to the Python settlement and performance oracles
and SQLite read audit. Each checked build covered 1022 scenarios per backend
(2044 parallel rows per backend), including fixed, account and planning paths,
zero equity and undefined returns. Combined per build: 34382 releases, 6066
sessions, 8488 held, 5632 deferred, 1354 partial and 1301620 checked fields.

Pinned sanitizer command:

```sh
alr -n exec -- gprbuild -p -j8 -P optimization/tests/optimization_tests.gpr \
  --subdirs=minute-tsan -XOPTIMIZATION_FAULT_RUNTIME=pinned test_optimization_minute_parallel.adb \
  -cargs:Ada -g -O1 -fsanitize=thread -cargs:C -g -O1 -fsanitize=thread -largs -fsanitize=thread
TSAN_OPTIONS=halt_on_error=1 timeout 60 build/bin/minute-tsan/test_optimization_minute_parallel pinned
```

No report in the instrumented Ada framework, test and C wrappers. The
prebuilt GNAT runtime is not instrumented; this does not prove absence of
races in runtime internals or private callbacks. No suppression file used.

System checked O0/O2 each passed 100 fresh processes; pinned O0/O2 each
passed 12. The two simultaneous account experiments synchronize four
factories on the same snapshot. A separate account callback fault also
raises during failed Finish; the primary exception survives. The 13 existing
and 15 parallel compiled mutants were detected. A disposable task attribute
around portfolio allocation/finalization checks for overlapping ledgers.

## R1 — source compatibility and failure cleanup

`Execution_Statistics` still returns the four-component `Wall_Timings`.
Use `Worker_Statistics` for `Worker_Timings`; effective count does not
require measurement. Neither record enters any financial hash. The external
account test supplies complete named and positional aggregates. Both failed
on `6cc838d` (three missing components each) and pass after R1. In a scratch
external project, the unchanged minute example and allocation test extracted
from `373891a` passed checked O0/O2 with the original sequential overloads
and defaults. The example's lifecycle assertions and exact output passed.

- **Sequential** (`make mutate-optimization-minute`): 1000 extraction and
  1000 partial-capture rejections, each campaign limited to 64000000 bytes.
- **Parallel** (`make mutate-optimization-minute-parallel`): 1000 rejections
  **per stage** for trace hashing, summary extraction, capture before mark
  four, worker publication, and ordered caller assembly after one and three
  moves (6000 total). Each process runs under a 128 MiB address-space limit
  with two glibc arenas maximum and a 180-second deadline. Two workers meet
  at a factory barrier on the five-admission capture grid. Both terminate
  before the handler sees `Candidate_Failure`. Each rejection is followed
  by sequential and three-worker comparisons on the same snapshot including
  all marks and the three Case A identities.

The original assembly path re-raised the injected private message. The
caller now normalizes errors at the row boundary using `execution`, the
current raw ordinal and the original exception name. Exact-message checks
expect ordinal 3 for worker faults, 1 and 4 for assembly; returning an
experiment instead fails the test. No production injection hooks are used.
Disposable Linux/GNAT link wrappers tag actual capture reserve allocations
by ordinal. After completion deallocation, the live sets must be empty for
worker failures, {1} after one move or {1,3,4} after three. On propagation
all must be gone with balanced allocations and frees on every cycle. This
checks capture ownership directly, not every allocation in the runtime.

Pinned checked O2 repeated the 390 × 10 × 128 benchmark below (28 dense and
sparse configurations, three processes each). All identities matched the
reviewed results with and without capture. Caller/P4 median seconds were
1.043/0.365 dense and 1.084/0.336 sparse without capture; 1.095/0.433 and
1.090/0.285 with capture. Counts matched requests and pool times were zero
on the caller. These spot checks do not replace the original matrix.

## Measuring throughput

`alr -n exec -- make benchmark-optimization-minute-parallel` runs the checked
O2 probe in fresh processes. Each metric is median[min,max] for three runs;
worker request 0 denotes caller execution, stride 1 dense and 20 sparse.
Slot throughput counts expected slots, not observed bars. The two 100000
minute single-key capture cases reduce 16 rows to 10. The million-slot
case cannot fit any parallel policy. Trace serialization remains enabled.

On a Ryzen 9 7945HX (16 cores, 32 available logical processors) the first
three summary-only workloads gave these elapsed seconds. Measurements
include other local qualification load and are not timing thresholds.

| Minutes × keys × rows | Stride | Caller | P1 | P2 | P4 | P8 | P16 | P32 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 7 × 1 × 4096 | 1 | 0.374 | 0.356 | 0.198 | 0.138 | 0.085 | 0.076 | 0.078 |
| 7 × 1 × 4096 | 20 | 0.191 | 0.189 | 0.111 | 0.062 | 0.054 | 0.046 | 0.041 |
| 390 × 10 × 128 | 1 | 1.205 | 1.217 | 0.642 | 0.455 | 0.504 | 0.610 | 0.655 |
| 390 × 10 × 128 | 20 | 1.497 | 1.116 | 0.521 | 0.284 | 0.169 | 0.138 | 0.119 |
| 9750 × 10 × 32 | 1 | 7.852 | 6.898 | 3.811 | 3.150 | 2.861 | 2.994 | 2.807 |
| 9750 × 10 × 32 | 20 | 6.375 | 6.023 | 3.179 | 1.748 | 1.487 | 1.532 | 1.613 |

The 9750-minute runs cap at five native workers; smaller grids above use
the full request. Dense 9750 × 10 at P32 took 2.807 s (2.780–3.324),
versus 7.852 s caller (6.955–9.040), 2.80×. Peak RSS rose from 43492 to
103096 KiB. Summed trace time of 5.79 s exceeds elapsed time, confirming
overlap. Simulation grew from under two seconds to 7.80 summed seconds:
dense simulation, not serialized access to a common digest, increasingly
limits scaling. These timings do not isolate allocator or cache costs.
