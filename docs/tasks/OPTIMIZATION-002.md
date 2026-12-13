# OPTIMIZATION-002 — Bounded parallel experiments

## Base and scope

`git fetch origin main` exited 0. The starting commit is
`87ad7c77f839b9752d1c59ffc72630912cdd44e0`, tree
`8f4ff9bf73304f1f9bdef399690b48f6e02fd797`, with PRs #41 and #44 merged.
No dependency on the unmerged PR #42 branch. PR #42 merged during qualification;
the implementation fast-forwarded onto the refreshed `origin/main` base
`ead7284706cfb5c7aeccfc23b6864f8c6df20f41`, tree
`530956fc9eedbaa99ee0e7e64dfabc8610fbbaab`, which adds documentation and comments
outside the changed implementation. The [optimization guide](../optimization.md) describes
the new execution policy, caller obligations, profiling and bounds. Both
existing overloads remain sequential; both strategies still use the existing
portfolio runners. No CLI, REST, frontend, finance or identity version changes.

## Concurrency audit

The runtime evidence here refers to Alire's `gnat_native=14.2.1` Linux x86-64
toolchain (GNAT front end 14.2.0). Recheck it when porting to a different runtime.

| Dependency | Sharing and evidence |
| --- | --- |
| Replay admission, snapshot and cursor | `Admit` creates the calendar, sorted keys, slot map, observations and v1 digest before publication. The digest is an inline 64-character array; it has no lazy write. `Replay.Initialize` gives each run a separate cursor. `Advance` updates only its cursor and destination batch; the snapshot never supplies mutable references. No source callback, store or provider is reached by workers. |
| Schedule and calendar | The execution schedule contains fixed-width date and UTC strings. Workers only read it; the API requires the caller to keep it stable. The admitted calendar's `Session_At` uses `Session_Lists.Element` and returns fixed-width date/UTC fields. `Locate`, which can use container indexing, is on admission/planning, not this path. |
| GNAT containers | In `a-convec.adb` and `a-coinve.adb`, indexed `Element` checks bounds and reads the array/element pointer; it does not adjust `Tamper_Counts`. `Constant_Reference` and `Reference` don't have that property. Shared calendar, observations and candidate rows use explicit `Element`; no shared reference handles, concurrent structural operations, or iterators. Each batch vector and portfolio opening log is task-local. The caller takes candidate `Reference` values only outside the pool. |
| Keys, bar symbols and parameters | Series keys and bar symbols contain `Unbounded_String`. Copying reads the unchanged source object; `a-strunb.adb` `Adjust` retains its backing allocation via `Reference` and `System.Atomic_Counters.Increment`. `Finalize` releases through an atomic decrement. Multiple live objects can share a backing buffer safely, but the original object must never be concurrently overwritten/finalized. Buffer bytes are only read from shared copies; mutation through GNAT uses uniqueness checks/copy-on-write. The caller must ensure equivalent safety for any custom controlled parameters, whose copy and finalization run outside protected actions. |
| Strategy and indicators | Factory returns one limited strategy by extended return. Runner's `Start`, releases and `Finish` are sequential within it; `Finish (Failed)` preserves the original callback failure. Initialization and finalization are within the candidate exception boundary. Reference SMA/indicator rolling windows have per-instance storage, not a shared cache. Caller code, custom storage pools, and strategy state are not sandboxed. |
| Portfolios, allocation and performance | `Portfolios.Execute_Run` allocates its own `Result_Data`, decision/close grids, values, marks, positions and bounded event log. Each step has its own decision set and balances. `Run_With_Account` passes a causal owned account view; `Allocation.Assess`/`Plan`, sizing, costs, money and performance use local state and numeric functions, not global caches. No accumulation across candidates changes floating-point operation order. `Result_Data` is freed before the worker claims more work. |
| Trace and identity hashing | `Write_Trace` produces the existing exact bytes to a synchronous sink. Each worker feeds its own GNAT SHA-256 context. `g-sechas.ads` defines an inline context (state, buffer, index and optional key); `Initial_Context` is constant and copied, and the SHA-256 round constants are immutable. There is no shared digest context or centralized hash service. The caller frames the completed digest after the join in raw Cartesian order. |
| Tasks, exceptions and allocation | The protected dispatcher handles only a gate, ascending ordinal claims and exception IDs. The task-array master joins every activated worker. On failed activation the inner block releases the waiting siblings before joining; a control-block creation failure unwinds the task-array declaration before activation and is caught outside its master. Per-candidate failure retains only the task-independent `Ada.Exceptions.Exception_Id`, not the occurrence or its message. The caller reads its exception name after the join. GNAT uses task-local exception state and secondary stacks, pthread-backed tasking, and `System.Memory` over the process allocator. No framework-specific global allocator or heap limit is introduced. |

The task array is bounded to 32; the configured concurrent slot-release
capacity reduces that to at most four workers on full-sized replays. The
pool stores one plain completion slot per raw ordinal; there is no live
portfolio history for completed rows. Each worker requests a 2 MiB primary
stack plus the runtime's task control block and secondary stack. See the
guide for sizing limits and the cooperative shutdown contract.

## Independent checks

- Native workers are counted by Linux/GNAT test-only wrappers around
  `pthread_create` and, on the pinned GNAT build, task-control-block allocation. Protected barriers and
  observed termination prove actual overlap (including 32), capacity limits,
  no extra tasks for an empty/short list, and none active on return or raise.
  The wrappers separately inject a second control-block allocation failure and
  second pthread creation/activation failure, without changes to released code.
  The test statically links the GNAT runtime so the linker can wrap these calls.
  Debian's packaged GNAT inlines control-block allocation; its default test
  omits that runtime-specific injection but still forces a pthread failure.
- With two workers, ordinal 1 waits for ordinal 3 to be constructed, proving
  ordinal 2 finished and published first. For concurrent failures, ordinal 1
  waits for the other worker's termination before failing, proving dispatch
  already stopped when the lower ordinal fails. No sleep-based synchronization.
- Preflight, construction, `Start`, release, `Finish`, and finalization
  failures are not exclusions; original release error takes precedence over
  failing `Finish`. The test compares exact sanitized exception messages, so
  private callback text is not published. Ada/GNAT translates the tested
  escaping controlled finalization failure to `Program_Error`.
- Exact full fixed-share and allocation-aware rows and identities match,
  including under tight cash with pending work. Missing synthetic bars exercise
  replay concurrency and stale marks. Excluded ordinals have no factory call.
  Repeated sweeps and a post-failure sweep reuse the original snapshot without
  reloading it. The unchanged independent Python oracle still checks v1 framing.

## Sequential baseline

On the merged base, `alr -n exec -- make -k JOBS=4 test-optimization
test-external-optimization benchmark-optimization` exited 0. The three
baseline timings were 0.228695 s, 1.180191 s and 0.430747 s respectively;
the digests exactly matched the [OPTIMIZATION-001 record](OPTIMIZATION-001.md).
With the pinned GNATdoc release, `alr -n exec -- make -k docs-check
docs-inventory docs-coverage docs-guard GNATDOC="$GNATDOC"` exited 0:
76 Python tests, 93 specifications classified, 43 measured units, zero gaps,
and byte-identical site regeneration. One prior attempt with the unpinned
`gnatdoc` on PATH failed its version check (Make 2 / Alire 1).

## Offline regression and sanitizer

Tooling: Alire 2.1.1, `gnat_native=14.2.1`, `gprbuild=25.0.1`, Python 3.13.5,
Node 22.23.5, npm 10.9.9, and GNATdoc Alire release `26.0.0 (20260415)`
with SHA-256 `d256f0ece2f181046dfeb3ce490d7aa5c994992550c78da14e9065d453aa52c5`.

```sh
TEST_FIREFOX=1 TZ=America/New_York alr -n exec -- make -k JOBS=4 test test-indicators test-replay test-replay-sqlite test-strategies test-strategy-clock test-backtest test-portfolio test-reference-strategies test-backtest-cli test-external-research test-examples-storage test-alpaca test-storage test-sync test-web test-history-web test-indicator-web test-https test-filesystem test-data-access test-export-import
TEST_FIREFOX=1 TZ=America/New_York alr -n exec -- make -k JOBS=4 test-frontend test-history-terminal test-collection-terminal test-synchronization-terminal test-backtest-terminal
alr -n build
alr -n run market --args='inspect tests/fixtures/synthetic_bars.csv'
alr -n exec -- make -k JOBS=4 OPTIMIZATION_FAULT_RUNTIME=pinned OPTIMIZATION_STRESS_RUNS=100 test-optimization test-external-optimization test-examples demo-optimization-parallel benchmark-optimization
make -k test-docs docs-guard
alr -n exec -- make -k docs-check docs-inventory docs-coverage GNATDOC="$GNATDOC"
```

Each command above exited 0. The native tests passed 100 consecutive processes
with a 30-second external timeout per process; both consumer examples passed
against the public GPRs outside the checkout. The sequential framing oracle
and the 42 Chromium/Firefox tests passed. The optional export/import test
against previous deployed binaries was skipped
(no reviewed binaries supplied). No authenticated provider, deployment, or
live trading checks ran. The documentation checks on refreshed main plus this
change exited 0: 93 specifications, 46 measured units, zero gaps, no scope
reductions, byte-identical regenerated site. A development run caught a source
fence indentation mismatch; the corrected guides match the compiled examples.

On the pinned toolchain, a minimal Ada task probe and the test suite compiled
and linked with ThreadSanitizer. Commands for the suite:

```sh
alr -n exec -- gprbuild -p -j4 -P optimization/tests/optimization_tests.gpr \
  --subdirs=optimization-tsan -XOPTIMIZATION_FAULT_RUNTIME=pinned test_optimization_parallel.adb \
  -cargs:Ada -g -O1 -fsanitize=thread -cargs:C -g -O1 -fsanitize=thread -largs -fsanitize=thread
TSAN_OPTIONS=halt_on_error=1 timeout 45s ./build/bin/optimization-tsan/test_optimization_parallel pinned
TSAN_OPTIONS=halt_on_error=1:report_signal_unsafe=0 timeout 45s ./build/bin/optimization-tsan/test_optimization_parallel pinned
```

The final build and both invocations exited 0. This instruments rebuilt
framework/test sources, not the distributed GNAT runtime. During development,
stress and GDB exposed an unrelated partial-initialization problem in the
synthetic class-wide factory: GNAT attempted to finalize a later, not-yet-
initialized `Unbounded_String` component after an earlier controlled
initializer raised. TSan reported signal-unsafe allocation from that cleanup
(exit 66). The qualification fixture now separates controlled initialization
fault injection from controlled text ownership; effective typed parameters
still exercise `Unbounded_String` copying into workers. As a practical
workaround for such caller types, perform fallible resource acquisition in the
extended return statements after all components have been initialized. The
test does not qualify arbitrary caller-managed controlled types or uninstrumented
runtime internals.

## Multicore benchmark

`alr -n exec -- make JOBS=4 benchmark-optimization-parallel` exited 0.
Linux 6.12.121 (x86-64), AMD Ryzen 9 7945HX, one socket, 16 physical cores,
32 logical CPUs available to the process, no cgroup CPU quota or observed
throttling. The build used the pinned GNAT, `-O2`, assertions and overflow
checks. This was a shared development workstation, not an isolated host:
load average started at 10.93 and ended at 12.90 (one minute); concurrent
processes included editor, browser and compilation workloads. No fixed speed
threshold was applied. PMU profiling was not performed (`perf` unavailable).

The benchmark launches a new process for every data point: three repetitions
per requested count in alternating order, identical synthetic input per case.
Times are seconds, throughput is candidates per second (median wall time),
efficiency is speedup divided by **effective** workers, and RSS is maximum
observed process high-water mark in KiB. Simulation/hash columns are median
sums of per-candidate intervals (not elapsed time). The target also prints
median preflight, setup, shutdown and summary extraction times. `S` denotes
the caller-task sequential reference for each shape.

| Candidates (slots × releases) | Requested/effective | Wall median [min, max] | Candidates/s | Speedup | Efficiency | Peak KiB | Simulation / hash |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: |
| 192 (4 × 96) | S/1 | 0.257870 [0.256144, 0.279311] | 744.56 | 1.000 | 1.000 | 3768 | 0.094522 / 0.162381 |
| | 1/1 | 0.272044 [0.264051, 0.279741] | 705.77 | 0.948 | 0.948 | 4100 | 0.099335 / 0.171459 |
| | 2/2 | 0.173865 [0.147719, 0.177953] | 1104.30 | 1.483 | 0.742 | 4188 | 0.155267 / 0.180582 |
| | 4/4 | 0.110932 [0.091969, 0.115447] | 1730.79 | 2.325 | 0.581 | 4500 | 0.256744 / 0.180178 |
| | 8/8 | 0.089885 [0.081157, 0.100383] | 2136.05 | 2.869 | 0.359 | 5028 | 0.492462 / 0.225908 |
| | 16/16 | 0.078759 [0.067206, 0.079298] | 2437.83 | 3.274 | 0.205 | 6072 | 0.929833 / 0.274224 |
| | 32/32 | 0.072927 [0.062621, 0.074631] | 2632.79 | 3.536 | 0.111 | 8164 | 1.843141 / 0.283273 |
| 1,024 (4 × 96) | S/1 | 1.463291 [1.460628, 1.482512] | 699.79 | 1.000 | 1.000 | 4416 | 0.533837 / 0.924627 |
| | 1/1 | 1.466292 [1.351012, 1.487331] | 698.36 | 0.998 | 0.998 | 4616 | 0.534950 / 0.925379 |
| | 2/2 | 0.785973 [0.763440, 0.788695] | 1302.84 | 1.862 | 0.931 | 4824 | 0.594818 / 0.940717 |
| | 4/4 | 0.455783 [0.430670, 0.642552] | 2246.68 | 3.210 | 0.803 | 5156 | 0.824764 / 0.978165 |
| | 8/8 | 0.442879 [0.431017, 0.518606] | 2312.15 | 3.304 | 0.413 | 5680 | 2.512746 / 0.994199 |
| | 16/16 | 0.359438 [0.353547, 0.377074] | 2848.90 | 4.071 | 0.254 | 6792 | 4.382931 / 1.283947 |
| | 32/32 | 0.327496 [0.302867, 0.330348] | 3126.75 | 4.468 | 0.140 | 8744 | 8.784250 / 1.398392 |
| 4,096 (4 × 96) | S/1 | 5.319424 [5.185116, 5.815318] | 770.01 | 1.000 | 1.000 | 6836 | 1.922675 / 3.377331 |
| | 1/1 | 5.280078 [5.269534, 5.737290] | 775.75 | 1.007 | 1.007 | 9156 | 1.902292 / 3.356114 |
| | 2/2 | 3.154040 [2.763687, 3.462545] | 1298.65 | 1.687 | 0.843 | 9188 | 2.728172 / 3.543759 |
| | 4/4 | 1.848710 [1.594992, 1.916084] | 2215.60 | 2.877 | 0.719 | 9540 | 3.821065 / 3.507712 |
| | 8/8 | 1.632091 [1.615602, 1.733943] | 2509.66 | 3.259 | 0.407 | 9244 | 9.242750 / 3.736227 |
| | 16/16 | 1.357523 [1.334666, 1.392053] | 3017.26 | 3.918 | 0.245 | 10032 | 17.065078 / 4.722568 |
| | 32/32 | 1.194695 [1.183733, 1.198521] | 3428.49 | 4.453 | 0.139 | 11808 | 32.501970 / 5.059823 |
| 2 (32 × 4,096) | S/1 | 0.590365 [0.571036, 0.617149] | 3.39 | 1.000 | 1.000 | 50932 | 0.288191 / 0.285936 |
| | 1/1 | 0.561226 [0.545946, 0.562769] | 3.56 | 1.052 | 1.052 | 50896 | 0.285713 / 0.272404 |
| | 2/2 | 0.344964 [0.337179, 0.359805] | 5.80 | 1.711 | 0.856 | 75104 | 0.387981 / 0.272013 |
| | 4/2 | 0.361846 [0.345638, 0.364231] | 5.53 | 1.632 | 0.816 | 75008 | 0.344304 / 0.284467 |
| | 8/2 | 0.365926 [0.337835, 0.366457] | 5.47 | 1.613 | 0.807 | 75048 | 0.396149 / 0.274446 |
| | 16/2 | 0.370668 [0.344441, 0.403893] | 5.40 | 1.593 | 0.796 | 74956 | 0.423054 / 0.273816 |
| | 32/2 | 0.375596 [0.352421, 0.391498] | 5.32 | 1.572 | 0.786 | 75336 | 0.410898 / 0.268124 |
| 8 (32 × 4,096) | S/1 | 2.062810 [1.877297, 2.084415] | 3.88 | 1.000 | 1.000 | 50924 | 1.076732 / 0.984434 |
| | 1/1 | 2.037390 [1.895980, 2.112468] | 3.93 | 1.012 | 1.012 | 50908 | 1.053399 / 0.982284 |
| | 2/2 | 1.410983 [0.990945, 1.421989] | 5.67 | 1.462 | 0.731 | 75684 | 1.678210 / 1.032826 |
| | 4/4 | 0.831066 [0.616785, 0.937327] | 9.63 | 2.482 | 0.621 | 125420 | 2.001220 / 1.061433 |
| | 8/4 | 0.857081 [0.774754, 0.925721] | 9.33 | 2.407 | 0.602 | 125416 | 2.322233 / 1.075041 |
| | 16/4 | 0.829155 [0.713079, 0.992708] | 9.65 | 2.488 | 0.622 | 125400 | 2.218169 / 0.952929 |
| | 32/4 | 0.876594 [0.723938, 1.000770] | 9.13 | 2.353 | 0.588 | 125464 | 2.343449 / 0.966931 |

Every repeated sequential and parallel run matched its exact completed
identity (the first three are unchanged from OPTIMIZATION-001):

| Case | Completed identity |
| --- | --- |
| 192 | `2868c33ac327df245316077c759e7cf714aaaafc4c18d7a357126ff3b323634b` |
| 1,024 | `e3c58f73b99239bd87d9c94afc0ec3a82f608e31da68050753faca55d19c671e` |
| Maximum replay, 2 candidates | `06373db90a3967b2039e9163bae5a09c91b064cca00053413e6ced5d25de6b82` |
| 4,096 | `d741a9180111320c126ac883082b85106daa52f75bfbaf5194cb1cf3a90adabb` |
| Maximum replay, 8 candidates | `2f0ede91ca8eb5d23cb9e37f42bff75a375897e4bea3d9b91111bdc965c466d5` |

At 32 workers the 1,024-case median setup/join overhead was about 2.26/0.06
ms and preflight about 2.99 ms. Aggregate hashing grew by 1.5× from the
sequential case while simulation grew by 16.5×. This localizes the larger
scaling loss to the simulation phase, not pool startup or a hashing lock.
The simulation path repeatedly copies shared key and symbol backing strings
using atomic reference counts, and allocates local objects; reference-counter
cache-line contention, allocator traffic, scheduling and SMT are plausible
contributors, not measured individual costs. Identical effective worker
counts have overlapping ranges on the full replay; variation is not evidence
of additional parallelism. Four full replay results raised peak RSS to about
123 MiB on this shape; this is not a memory ceiling.