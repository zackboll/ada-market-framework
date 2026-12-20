# VALIDATION-009 — one chronological minute holdout

## Integration and scope

Started at PR 76's actual merge `8a2614811b5489090efd32a7e68f13080d75b5e8`.
Its second parent `5d9114653d99c5fdcd49653a5bc00ca25869e1d0` and the merge
both resolve to tree `06c5a83897d61e67d2f0604d5f391507ca365ccc`.
No previous VALIDATION-009 worktree or qualification was found. No pending
prerequisite, daily algorithm change, trading integration or live data.
Rolling and expanding minute validation belong to VALIDATION-010.

`Market.Replay.Intraday` now exposes clock inspection and independently
owned slices. The existing admission encoding is unchanged. The new
`Market.Validation.Intraday` plans one split and its generic child
`Holdouts` uses the existing sweep, From_Sweeps, Evaluate, Rank, portfolio
and performance APIs. It reuses the daily validator's exact ratio framing.
See the [guide and compiled example](../intraday-validation.md). The only
workflow changes are two targets in each Ada lane and a 30-minute Alire
job timeout; Debian remains 10 minutes. No retries or oracle reductions.

## Independent calculations and leakage controls

All prices are synthetic. Case A has $100 capital, a $1 fee, and the grid
(3, 6, 10) shares by signals (1, 2), with ordinal 2 excluded. The opening
at publication is too early; the first signal can buy at $11, the second
at $10 after the missing minute. Both ten-share orders must wait for $9.
At $13 the formula is `99 + shares * (13 - fill)`:

| Ordinal | Fill | Equity | Cash deferrals |
| --- | ---: | ---: | ---: |
| 1 | 11 | 105 | 0 |
| 3 | 11 | 111 | 0 |
| 4 | 10 | 117 | 0 |
| 5 | 9 | 139 | 2 |
| 6 | 9 | 139 | 1 |

Equity order 5,6,4,3,1; then minimizing deferrals gives 6,5,4,3,1.
A zero-deferral ceiling leaves 4,3,1. Required unavailable CAGR yields
no winner or holdout dispatch. Row 3 loses $1 fee plus $6 when the mark is
$10: 7% release drawdown. Its only endpoint is $111: zero session drawdown.
The original OPTIMIZATION-006 admission, definition and result identities
remain asserted in `test-optimization-minute-analysis`. A slice deliberately
has a separate digest domain; it does not inherit the full source hash.

Frozen row 6 is ten shares, signal 2. Fresh cash after settlement is
`100 - 10*9 - 1 = 9`. Ten at $8 gives $89; ten at $12 gives $129.
Across those observations the full owned training selection (metrics,
decisions, order and metadata), typed row and selection ID are unchanged;
validation ID changes. The deterministic Python oracle checks integer
10^-8 USD results across 200 runs (30 distinct terminal marks), not just
the two endpoints. The training sweep's identity includes its budget, so
only the exact training charge is passed, never leftover holdout capacity.

Case B uses two instruments, 60 s additional lag, $10 reserve, $60 name
cap, $90 gross cap and two fees. At decision prices $11/$20, B-first
reserves $60 for three B, leaving $28 for 2.54545454 A. Equal priority
allocates $60 to 5.45454545 A and $28 to 1.4 B. At $10/$20 execution and
$13/$22 marks, `98 + 3*A + 2*B` gives $111.63636362 and $117.16363635.
The account strategy selects row 2, replays an independent second day,
settles two buys with $15.45454550 left and ends at $117.16363635.

## Original qualification at `1ccf99f` (selection v1, superseded by R1 below)

All reported passes require exit 0, not just log markers. System GNAT
14.2.0 and Alire 2.1.1 with verified GNAT Native 14.2.1 and GPRbuild
25.0.1 used separate build trees. Run the pinned commands under
`alr -n exec --` after toolchain selection, update and `alr -n build`.
The initially resolved GNAT 16 workspace is not pinned evidence. Two
concurrent Alire dependency setups collided in the shared cache; separate
setup invocations, not relaxed checks, resolved this.

- `make test-validation-minute-core test-external-validation-minute` and
  `make test-examples`: passed on both compilers. Checked O0 and O2, outside
  consumer importing only `market_validation.gpr`, expected output diff,
  all 29 regular examples run twice. No SQLite dependency in the core.
- Sequential, Parallel(1/2/4/32), and Parallel(32,20) agree on both
  fixtures. Actual workers A: 0/1/2/4/5/2; B: 0/1/2/2/2/1. Five training
  strategies and one holdout for A, two plus one for B. No reconstruction
  of typed parameters. Detached reports and slices survive owner exit.
- Split intervals, an empty gap day, overlapping lookback, phase resets,
  extreme session counts, invalid slices, factory exception then recovery,
  empty grid and one-short evaluation/retention/slot budgets passed. A
  4,096-row grid times 561,210 training slots exceeds signed 32-bit range;
  rejection precedes candidate construction. The small exact limits are
  seven evaluations, seven retained rows, 49 slots for A and 3/3/60 for B.
- `alr -n exec -- make test-validation-minute-sqlite`: O0 and O2 memory
  and SQLite compared byte-for-byte on the compiled example (ordinal 6,
  $89). Selection `c727755ea24753789f093ad560e546c3dff2b1726466cb3b1a2090b7e1458bcc`;
  validation `c8127151168d8ceacdd197511688b6558c1b9ff0a6e29ba77da83f48aa9fdcb7`.
- `python3 -B validation/tests/mutate_minute_validation.py`: seven built
  mutants exited 1, initial and seven restored controls exited 0. Extending
  training to EOF exceeded the independent sweep charge; leaking spare
  budget, picking last, skipping warm-up and omitting objective failed
  assertions; dropping reserve bypassed a required rejection; suppressing
  the test run failed a discriminant check. No build failure counts as a kill.
- `make benchmark-validation-minute`: five O2 checked processes including
  admission, large rejection control, policy matrix, 200 perturbations,
  output and oracle. Linux median elapsed / child peak RSS: system 0.1942 s
  / 12,940 KiB; pinned 0.1577 s / 12,764 KiB using the same Python benchmark
  against its O2 binary. Local measurements under load, not throughput
  guarantees or an upper bound on caller-defined allocations.

## Documentation and publication

Pinned GNATdoc 26.0.0 (20260415). The default binary lacked the required
build stamp. An initial nested generic failed inventory consistency despite
zero gaps; the measured child unit fixes this without exclusions. Updated
`docs/gnatdoc/api-scope.json` and both explicit measured package expectations
in `docs/gnatdoc/tests/test_docs.py`. The isolated
`ScopeTests.test_every_tracked_specification_is_classified` passed.

`make test-docs docs-guard` (113 tests), `make docs-check docs-inventory`
(109 files regenerated byte-identically, 8,809 links, 152 specifications,
274 bodies), `alr -n exec -- make docs-coverage` (107/107 packages, zero
gaps, baseline unchanged) and `make docs-browser` (Chromium, 69 guides,
34 examples, 141 source links, loopback only) passed. `make docs-source-pin-adopt`
refreshed guide evidence. New publication: `docs/intraday-validation.md`
and `examples/ada/example_minute_validation.adb`. Changed: `docs/architecture.md`,
`docs/index.html`, `docs/intraday-optimization-analysis.md`, `docs/replay.md`
and `docs/validation.md`. No native source-view authorization changed.

## Regression scope

System GNAT passed the Debian workflow's daily and minute core and external
commands, with `test-examples` run separately on the final example project.
The pinned lane passed `test`, indicators, replay (daily, SQLite and minute),
strategies, backtest, portfolio, account, allocation, performance and benchmark
minute targets. The allocation oracle includes 2,000 generated cases and 240
boundary cases per backend. Performance and benchmarks also passed the
100,000-release, 1,000,000-slot controls. Daily backtest, portfolio,
optimization (including analysis and parallel fault controls), external
consumers, reference strategies, research CLI and the validation family
(base, sensitivity, continuous, benchmarks, statistics, continuous
sensitivity, stability, regimes, inference, multiple testing and overfitting)
passed with the pinned tools. The minute sweep oracle compared 2,044 cases
and 1,301,620 fields at each optimization level. No existing golden updated.

The qualification used separate local copies to isolate object directories.
Early regression commands on the unchanged dependency closure were retained;
changes to the new units, including the retained-row guard, were requalified
on both compilers. No earlier run of an edited feature test is counted as
final. Standalone pinned groups were used for the long regression commands;
redundant dispatchers were retired, not counted as whole-workflow successes.
Only the scoped offline suites are claimed, not a full hosted runner or a
broker session. Strategies must obey the value ownership, data independence
and concurrency contracts; no sandbox prevents reading unrelated globals.


## R1 — independent review corrections

Reviewed `1ccf99f14b5f42781290f1395bde823fc2afb3d4`, tree
`7ec30165bac427093bd41ebf3bc1a6b7e95f23c4`. The ten green hosted jobs
reported at review belong to that revision, not R1. No workflow changes.

### Selection evidence (P1)

The completed sweep deliberately omits approximate performance. The v1
selection therefore could not attest to every decision. The new domain
`market-validation-minute-selection-v2` frames training replay, definition,
result, sessions/year, effective filters, objective count and order, raw
count, each ordinal and execution flag, then rejection, missing filter,
missing objective and tagged value for each of the 30 metrics. Ranked count
and ordered eligible ordinals finish the encoding. Exact amounts and counts
are not narrowed. `Ratio_Field` retains every machine digit. No worker,
holdout or spare budget is used. No change to daily, replay, optimization,
financial trace or frozen test encoders.

Memory and SQLite at O0 and O2 gave selection
`cce70e2420a1c93cdd7434033b5b6649beb86c954d2fa5a7302dcfec7261fd01`
and validation
`f1aba8401c02c16614eaf26b66c371f9fcb2d975607c2e793ecbd2d0c9f6d0cd`.
The Ada fixture asserts the selection golden after checking the ranking.
The isolated evidence mutations change only the post-ranking encoder input:
row 3 release drawdown to 0.125, one `Adjacent` step toward 1, or absent;
separately invert each of its three CAGR diagnostic flags. Each must fail
specifically at the selection golden. This is not a production test API.

### Detached comparison and isolation (P2)

`Compare` scans detached statuses and reads the two performance summaries.
The source and sweep have gone out of scope when `Pairs` checks repeated
queries. Every instrumented counter (grid, factory, lifecycle, releases and
reader) remains unchanged. No source, replay session or callback is in the
query signature. Raw/completed/excluded/eligible are 6/5/1/5. Both replay
digests remain available for a missing winner, but financial pairs do not.
Release and session maximum drawdowns use separate clocks, not joined paths.

Training equity $139 means $39 profit and 0.39 return. At $89 the test
profit is -$11: widened difference $50, return degradation 0.50. At $129
profit is $29: difference $10 and degradation 0.10. The Python oracle alone
compares alternatives: at $8, `100 - 3*9 - 1 + 3*8 = 96` beats $89.
The validator constructs only five training strategies and the frozen
ordinal 6 for testing. The 200 future-price runs and removing the terminal
observation preserve the selection. The missing terminal mark leaves $99.

The overnight fixture spans 23:59 through 00:01 UTC (exclusive) with the
second session opening at 00:01. Lag zero ties and passes; one extra second
fails. Excluding all six rows creates no strategies. A final training order
remains unresolved, while a fresh zero-trade test completes with $100 and
no pending target. Account callbacks check initial cash, zero holdings and
current mark origins. Warm-up submission and a failing holdout callback
both propagate, finish all six attempted starts with one failure, do not
retry another candidate, and allow clean reuse. A shape callback mutates
caller capital, objectives, filters and worker policy; the original result
and sequential execution survive. Both entry points snapshot assumptions
before invoking grid code; callers still own stable axes and immutable data.

### Bounded phase measurements

`make benchmark-validation-minute` runs the original five-process campaign
(system median 0.2438 s, peak 12,920 KiB; pinned 0.2067 s, 13,188 KiB),
then builds an instrumented temporary copy at checked O2. Two signals times
1 through N/2 shares, one exclusion, one instrument, seven releases per
slice, at most 28,679 charged slots. Large unaffordable requests exercise
cash deferral. Three processes per cell; medians in milliseconds, maximum
Linux child RSS in KiB. Workers 0 means sequential. Each size requires one
validation ID across all six runs. No timing pass threshold.

Slice measures both copies and digests. Train includes sweep preflight,
execution and completion. Rank includes projection, filters and sorting.
Evidence times `Selected_ID` alone. Test times frozen factory and portfolio
execution, excluding subsequent trace hashing and summary. Report bytes
estimate inline report plus analysis vector storage via `Retained_Bytes`;
not all heap allocations, axis strings, runtime or allocator overhead.
RSS is the whole child high-water mark, including process startup; small
cases can share the launcher's memory floor. These are local observations
under load, not capacity guarantees.

System GNAT 14.2.0:

```text
raw workers slice_ms train_ms rank_ms evidence_ms test_ms report_bytes peak_KiB
64 0 0.0273 3.8310 0.1313 0.9617 0.0089 89068 13764
64 4 0.0277 2.0564 0.0863 0.9197 0.0117 89068 13764
256 0 0.0275 13.9747 0.5360 2.8254 0.0097 336748 13764
256 4 0.0275 5.9440 0.6265 2.7955 0.0115 336748 13764
1024 0 0.0296 50.2152 2.0413 10.2032 0.0189 1327468 13764
1024 4 0.0287 21.4109 1.9606 10.6016 0.0164 1327468 13764
4096 0 0.0347 224.2788 7.5153 46.2191 0.0356 5290348 30200
4096 4 0.0316 72.4653 6.2547 40.9194 0.0310 5290348 33556
```

Pinned GNAT Native 14.2.1:

```text
raw workers slice_ms train_ms rank_ms evidence_ms test_ms report_bytes peak_KiB
64 0 0.0208 2.9572 0.1179 0.7762 0.0053 89068 13744
64 4 0.0198 1.6306 0.0777 0.7738 0.0082 89068 13744
256 0 0.0201 11.7378 0.5297 2.5464 0.0088 336748 13744
256 4 0.0201 4.8899 0.4222 2.4039 0.0084 336748 13744
1024 0 0.0200 42.4567 1.9549 8.9249 0.0099 1327468 13744
1024 4 0.0199 18.1986 1.8008 9.2228 0.0088 1327468 13744
4096 0 0.0202 171.0539 7.5068 35.6644 0.0239 5290348 27400
4096 4 0.0206 65.0821 6.7441 35.7793 0.0232 5290348 30132
```

### R1 requalification

Separate system and Alire workspaces, Alire 2.1.1 selecting GNAT Native
14.2.1 and GPRbuild 25.0.1. Both passed `test-validation-minute-core`,
`test-external-validation-minute` (assertions and overflow checks, O0/O2),
`test-examples` (29 examples, twice), `benchmark-validation-minute`, and
sequential, 1/2/4/32-worker and capacity-limited equivalence. Pinned
`test-validation-minute-sqlite` compared byte output including IDs.
`make mutate-validation-minute` on system GNAT killed the seven original
faults and six evidence faults, with 14 clean executions. No compilation
failure counted. The independent Python oracle retained both Case B exact
values and all Case A financial values.

System replay, daily validation and optimization, minute portfolio,
account and performance core, sweep, parallel and analysis checks passed.
Pinned daily optimization and validation including external consumers,
sensitivity, continuous, benchmarks, statistics, continuous sensitivity,
stability, regimes and overfitting passed. Pinned minute sweep, parallel
and analysis including external consumers passed: 2,044 memory/SQLite
cases and 1,301,620 fields; analysis checked 1,200 scenarios with 305,490
values per optimization level. No upstream golden or CI coverage changes.

GNATdoc contracts cover comparison fields and input ownership. Relative
to the reviewed revision, `make docs-source-pin-adopt` refreshed only
`docs/intraday-validation.md` and `examples/ada/example_minute_validation.adb`
in authored evidence; no new publication inputs or source authorizations.
GNATdoc 26.0.0: `make test-docs docs-guard` passed (113 tests), as did the
isolated explicit inventory test, `make docs-check docs-inventory` (109
files byte-identical, 8,809 links, 152 specs and 274 bodies), `make docs-browser`
(69 guides, 34 highlighted examples, loopback only) and `alr -n exec -- make
docs-coverage` (107/107 packages, zero gaps, unchanged baseline).

The pinned mutation campaign also killed 13/13 with 14 clean controls.
For an independent before/after check, build the example in separate
archives of the reviewed and R1 sources, printing `A.Origin (R.Ranking)`,
`A.Provenance_Of (R.Ranking).Replay_ID`, `R.Result.Winner.Result.Trace`,
`R.Result.Testing.Trace`, `R.Result.Testing.Identity`, `R.Selection_ID`
and `R.Validation_ID` from the eligible branch. Checked O0 system builds
matched on the first five values below; only the last two changed as above.

```text
sweep     d6563115f4773e21890b762792142a6d6b9f84bf29cfa978067153893d38e3dd
training  360ef2ae2459b278ba7d56be35ea5444598fb301db082b40a67165ddec52cf4e
winner    5eb697bed886a2f6dbafdfb5790e39747a05ad245d0a401036fc1d2532a5ec84
holdout   2ced78d906fa265d1c0bc7f57b313998805268a101f2b6bc99c37b5c7cfab697
test ID   e7ee4306b66f3ed75a018f167431114498f071438ff3315a94d58e1eb432b143
```
