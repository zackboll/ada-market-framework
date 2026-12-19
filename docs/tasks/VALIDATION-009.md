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

## Reproduction and results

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
