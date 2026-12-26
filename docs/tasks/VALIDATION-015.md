# VALIDATION-015 — Intraday parameter stability and training-surface diagnostics

## Preflight

- PR #82 (VALIDATION-014) had merged. The base is `origin/main` at
  `f588e7c625e7dc2ec72ca34d9bc8a74b6cb9785c`. Worktree `/tmp/v015`, branch
  `feature/validation-015-intraday-parameter-stability`.

## Design decision (recorded before coding)

### What is reused, shared or adapted

| Existing unit | Decision |
|---|---|
| `Market.Optimization.Intraday_Analysis` | Reused directly: retained ranking, decisions, `Assessed`, `Neighborhood`, `Along`, `Slice`, `Value_At`, `Status_At`, `Objectives_Equal`. No second ranking. |
| `Market.Validation.Training` framing | Reused directly: `Frame` and the lossless `Ratio_Field`. |
| `Holdouts.Walk_Forward`, `Holdouts.Continuous` | Read only. Their private evidence is visible to generic children, so no accessor is added. |
| `Continuous.Sensitivity.Visit` | Reused directly to reach each completed scenario. |
| `Market.Validation.Stability` (daily) | Semantics kept, code not shared. It is generic over daily sweep, reset and funded instances, and its metric, ranking, window and outcome types are all daily. |

Generalizing the daily unit would change a published generic profile. The
minute unit therefore restates its accounting over minute types, and the
independent oracle checks that accounting.

### Units

| Unit | Role |
|---|---|
| `Market.Validation.Intraday.Stability` | Not generic. Policy, limits, fold evidence, transitions, report, `Compare` for two completed rankings, `Reserve` for admission. |
| `Market.Validation.Intraday.Stability_Builder` | Private. The only construction, accounting and identity code. |
| `...Holdouts.Walk_Forward.Stability` | Generic child without formals. `Describe` for independently funded folds. |
| `...Holdouts.Continuous.Stability` | Generic child without formals. `Describe` for one funded ledger, and financial evidence for another result of the same frozen schedule. |

- Only the typed winner depends on the sweep. The generic children pair the
  common report with owned typed winners; everything else is an ordinary type.
- This follows VALIDATION-012 to 014, where children without formals read
  private evidence. A single generic would need the sweep, holdout,
  walk-forward and continuous packages as formals.
- Fixed-share and account-aware runs produce the same result types, so they
  need no separate path.

### Semantics

- **Change.** Compared by effective parameter identity, never by ordinal, and
  reported as unknown when an identity is not available.
- **Gap, Incompatible, Comparable.** A gap has no winner on at least one side.
  Two grids are comparable only if axis order, names, ordered values, extents
  and the parameter identity at every raw ordinal agree. A manual import has no
  verified mapping and is never comparable.
- **Previous winner.** Its current rank, or the reason it has none. No
  substitute worst rank.
- **Held-out evidence.** Copied after selection and never read by a selection
  or comparison. Independent folds keep their own funded outcome. Continuous
  folds keep actual entry and exit balances, positions and costs.
- **Availability.** Rates, fractions and returns without a denominator are
  absent, not zero.

### Identities

- The training evidence has its own digest: policy, ordered selection
  identities, grid mappings and winners. Results that share a frozen schedule
  and a policy share it.
- `market-intraday-parameter-stability-v1` binds the funding mode, the parent
  validation identity and that training digest.
- Approximate thresholds are framed by machine digits. Timing, workers, spare
  capacity and paths are not inputs. No existing identity changes.

### Admission

Separate cumulative ceilings cover folds, raw candidate rows, transitions,
surface queries and retained cells. Cells are top-set members, inspected
neighbors, slice cells and boundary positions. All are charged from fold counts
and grid shapes, with checked arithmetic, before any ranking is copied.
Top-set intersection uses a flag per raw ordinal, so each transition is linear
in the grid.

### Cost scenarios

The baseline is described once. Another scenario is accepted against that
report only if its frozen schedule digest is equal. It then contributes its own
parent identity, report identity and financial rows, and no ranking copy.

## Financial acceptance (actual simulations)

`test_minute_stability.adb` reproduces the VALIDATION-010 round-trip bars and the
VALIDATION-011 Case A bars. The existing identities `6c02759e…4f74`, `06b2ef8a…b9e1`
and `8d8ed296…f38f` are asserted. Every report is read after its replay, sweep,
strategies and validation are finalized.

| Case | Winners | Distinct / modal count / longest run | Changes | Held-out equity |
|---|---|---|---|---|
| A rolling | 1, 2, 2, 1 | 2 / 2 / 2 | 2 of 3 | $95, $100, $100, $98 |
| B expanding | 1, 1, 1, 1 | 1 / 4 / 4 | 0 of 3 | $95, $101, $103, $98 |
| C rolling, $1 training minimum | 1, none, none, 1 | 1 / 2 / 1 | no pairs, rate absent | $95, none, none, $98 |
| D continuous | 1, 1 | 1 / 2 / 2 | 0 of 1 | $100 to $110 to $121, 10% each |
| D independent | 1, 1 | same training digest | 0 of 1 | second test $100, three refusals |

- **Case A top sets.** K = 1 overlaps 0, 1, 0. K = 2 overlaps fully.
- **Case E.** Ordinal 1 to 6 on a 3 × 3 grid is (1,1) to (2,3): 2 axes, distance 3,
  largest step 2. Top sets {1,2,4} and {6,2,4} intersect in 2 of 4: fraction 2/3,
  Jaccard 1/2. Unequal and disjoint sets, end positions and singleton axes are
  separate checks.
- **Case F, directed.** Same parameter at other ordinals and another parameter at the
  same ordinal; permuted axes, other names, extents and mappings; ties; excluded and
  filtered previous winners; absent CAGR and Sharpe; missing bars and stale marks; a
  session with a break that crosses UTC midnight; zero entry equity; one quantum above
  a threshold; both directions; six invalid policies and a nonfinite threshold; one to
  three workers.
- **Available risk metrics (R1).** Six training sessions with changing gains and losses give available
  CAGR, release and session deviation, release and session Sharpe, annualized volatility and annualized
  Sharpe. Winner and runner-up values in both folds were computed apart from the program with 60 decimal
  digits. Metric selection, signed leads (negative for the three Sharpe metrics), neighborhood coverage and
  thresholds equal to a value and one machine number beyond it are asserted for each.
- **Charged costs (R1).** With $200, both sessions trade at $1 plus 25 bps per fill and 100 bps slippage:

  | Fold | Fill | Commission | Slippage | Cash at exit | Equity at exit |
  |---|---|---|---|---|---|
  | 1 | buy 10 at $10.10 | $1.2525 | $1.00 | $97.7475 | $207.7475 |
  | 2 | sell 10 at $11.88 | $1.2970 | $1.20 | $215.2505 | $215.2505 |

  Entry balances of fold 2 equal the exit balances of fold 1. Each fold reports its own costs; the ledger
  totals are $2.5495 and $2.20. The cost-free baseline ends at $220.
- **Mixed grids (R1).** Detached folds of four completed runs form one history: two grids of equal shape with
  different mappings and one of equal size with another shape. `Frequency_At` counts only its own grid.
- **Cost scenarios.** With the baseline second of three, the $1 and 100 bps scenarios
  keep the baseline's training digest and schedule and end at $100, not $121.
- **No work.** Counters of factories, starts, finishes, all five grid callbacks and
  replay reads do not change during any analysis.
- **Limits.** Exact limits succeed and each of the five ceilings one unit short is
  refused, as are both ceilings of `Scenario`. A reservation of `Work_Count'Last` folds
  is refused without overflow.

## Oracle

`minute_stability_oracle.py` (seed 150115) settles 600 generated experiments with integers
and fractions, ranks them, walks the grid and rebuilds the grid, training and report
identities. Parameter, configuration, selection and parent digests are opaque inputs.

| Quantity, at each optimization level | Count |
|---|---|
| Reports / declared selection failures | 519 / 81 |
| Folds / transitions and standalone comparisons | 1,419 / 1,419 |
| Identities rebuilt | 2,457 |
| Exact metric values / ratios checked for accuracy | 9,333 / 4,764 |
| Mismatches / evidence errors | 0 / 0 |

- **Exact.** Counts, memberships, movement, ranks, neighborhoods, threshold counts, money,
  digests and every fraction that is one correctly rounded division.
- **Approximate.** Metric values, returns and means, within 1e-12 of the larger of one and
  the expected value.
- **Thresholds.** The program prints ratios without loss as 64-bit mantissas. Extrema,
  differences and threshold counts are recomputed from those values, so no decision is
  excused for being close to its threshold.
- **Coverage.** Twenty-two behaviors must each occur, or the run is invalid.
- **Evidence rules.** Layout, domains and contradictions are checked before any comparison.
  Invalid evidence exits 4, a discrepancy in valid evidence 3.

`test_minute_stability_detection.py` alters a correct prediction. 15 genuine errors must be reported
as exactly their field. 75 kinds of impossible evidence must be refused with exit 4 for their named
reason: alone, beside a genuine error in the same report, and beside one in another report. 17 impossible
summaries and repeated JSON names at every level must earn no credit.

## Mutations

`make mutate-validation-minute-stability` compiles 56 faults in a disposable copy. Each must fail for
its one declared reason: 46 by a named exception of the directed program, 10 by exactly the declared
oracle fields. A clean control, golden and full oracle, runs first and after every fault. The results
are in [VALIDATION-015-mutations.txt](VALIDATION-015-mutations.txt).

## Self-review

- **Oracle coverage.** The first generator counted "previous winner excluded" whenever a
  fold had any exclusion. Within one sweep a winner is never excluded later, so the case
  never occurred. The comparison side now has its own exclusion and the behavior is judged
  from the transition.
- **Fixture.** The first stale-mark check removed the bar after the sale, which leaves a flat
  stale mark. The missing bar now falls while the position is held.
- **Faults without a named reason.** The first form of the frontier check failed with a source
  location instead of its name, so the survey refused it. It now raises the named failure.
- **Shared build directory.** Running the core and external targets at the same time corrupted
  a static library, because both build `build/lib/v15-O*`. CI and the qualification run them
  one after the other.

## R1: corrections after independent review

The review of `7851e19` found that the test harness credited evidence it should have refused. Each finding
was reproduced on that commit first. No production source, API, golden or identity changed.

| Finding at `7851e19` | Before | Now |
|---|---|---|
| Case 1, seven shared of six raw candidates | credited | exit 4 |
| Case 2, mode count 3 or 0 with two selections | credited | exit 4 |
| Change rate of 2.0 | credited | exit 4 |
| Repeated top-set member | credited | exit 4 |
| Case 7, first winner's drawdown removed | unhandled `TypeError` | exit 4 |
| `exact values` or `ratios` missing or zero | credited | refused |
| Negative or Boolean behavior count | credited | refused |

- **Admission.** The other records had similar gaps. Rules now also cover run length, distinct count, gaps
  against the folds beside them, movement within the grid, window order, metric domains, neighbor counts,
  mean and extrema, runner-up, slice size and members, and frequency keys. They state what any experiment can
  produce, never the expected number: a mode count that belongs to another winner stays a discrepancy.
- **Order.** Metric availability is settled against the model before any arithmetic.
- **Totals.** All nine campaign totals, including 9,333 exact values and 4,764 ratios, are derived from the
  generator and model. Fields must be exactly the known ones and integers must be integers. A behavior count may
  differ from the model's only if a reported discrepancy concerns a field that the behavior reads.
- **Controls.** The old fallback replaced four declared corruptions by an unrelated record. Every corruption is
  now applied itself beside a genuine error in the same report. The repeated rank is a valid ordinal.
  Every token of five reports is also replaced or removed; none may escape or pass unnoticed.
- **Grid frequencies.** The old fault made two edits, and the endpoint edit alone could kill it. It is now three
  faults of the grid condition and three of the endpoint count, each with its own check.
- **Mutation audit.** "Threshold direction ignored" was masked: the fixture met the bound twice in either
  direction, so only the adverse movement differed. It is now two faults and the fixture tells them apart. The fault
  that omitted both slice axes from the identity is split. Four faults shared a check with a neighbor and now
  have their own. Three new faults cover per-fold costs and the Sharpe clocks.
- **Expected release metrics.** The first independent calculation showed the intraday mark for two releases. A
  sale at the 14:34 opening settles before the bar labelled 14:33 is released at the same instant, as
  `docs/intraday-backtest.md` states, so only one release shows it. The calculation was wrong, not the program.

## R2: corrections after the second independent review

The review of `cf6770b` found four remaining defects of the test harness. Each was reproduced on that commit
first. No production source, API, golden, example or identity changed.

| Finding at `cf6770b` | Before | Now |
|---|---|---|
| Case 1, 2 x 3 grid, 2 axes, distance 2, largest step 2 | credited | exit 4 |
| Case 3, adverse movement of 4 x (10^37 - 1) + 1 quanta | credited | exit 4 |
| 520 mode discrepancies in 519 reports | credited | refused |
| First discrepancy in case 601 of 600 | credited | refused |
| One mode discrepancy, tied modes 82 to 519 | credited | refused |
| Repeated JSON name, at the top or nested | credited | refused |
| Case 1, change rate 2^63 x 2^-16445 | traceback, exit 1 | exit 3 |

- **Movement.** With each axis able to move its extent less one, a movement needs a distance of at least the
  largest step plus one for every other changed axis, and at most the sum over the longest axes, each capped at
  the largest step. Enumeration of all 27,930 ordered pairs of positions in the 84 shapes of one to three axes of
  extent one to four gives 646 possible combinations. The rule and the record reader admit exactly those. The
  reviewed reader admitted 358 more, in 68 shapes. The enumeration is now a test.
- **Money.** Each field is read in the range of its Ada type: opening, closing and profit as `Amount`, metric
  values, extrema and runner-up as `Exact_Money`, adverse movement as `Money_Difference`, and lead as
  `Money_Change`. Every field is refused one quantum outside its range at both ends. Ends that some valid record
  can show are accepted as evidence and reported as discrepancies.
- **Summaries.** The generator and model give every place where a field is compared, and the evidence rules say
  which wrong values can reach that comparison. The first discrepancy must be such a place with the model's
  expected value. The count of each field is bounded by the places from there on. A behavior count may move only
  as far as the reported discrepancies can move it; for a mode count the effect of the first one is known exactly.
  No observed mutant output is used.
- **Diagnostics.** A ratio with long terms is described as mantissa and binary exponent, without converting a huge
  integer to decimal. Python's conversion limit is unchanged and comparisons stay exact.
- **Check for over-refusal.** 1,950 campaigns with random valid wrong values in one to 40 reports, produced by the
  oracle itself, were all accepted for their own fields. This check is not part of the test target.

## Performance

All rows are in [VALIDATION-015-benchmark.txt](VALIDATION-015-benchmark.txt). Only `Describe`
is measured; the validation before it is reported apart.

| Folds x raw rows | Validation | Analysis CPU | Per raw row | Report bytes |
|---|---|---|---|---|
| 8 x 256 | 402 ms | 5.3 ms | 2.6 us | 2,705,216 |
| 32 x 256 | 1,396 ms | 20.9 ms | 2.6 us | 10,821,440 |
| 128 x 256 | 4,116 ms | 59.0 ms | 1.8 us | 43,286,336 |
| 8 x 1,024 | 878 ms | 10.7 ms | 1.3 us | 10,630,976 |
| 8 x 4,096 | 3,736 ms | 43.0 ms | 1.3 us | 42,334,016 |

- **Growth.** Over all rows CPU time stays between 1.1 and 2.6 us per raw row, for 1 to 6 axes,
  K from 1 to 4,096, a line and a full plane.
- **Investigated.** The first run, on a busier host, showed 10.3 us per row of wall time at 128
  folds and 17.2 us at 512 rows. Repeated in one process, the least CPU time was 1.5 to 2.1 us per
  row at 8 to 128 folds. The excess was host load, so the benchmark now also reports CPU time.
- **Retention.** About 1.3 KB per raw row, nearly all of it the ranking. The size is equal at 5
  and 30 releases per session for both funding modes, so no portfolio journal is kept.
- **No execution.** The probe fails if the analysis calls a factory.

## CI

PR #89 split the statistics lanes during this task. The new checks are one step in each of two
existing parallel lanes, chosen from the run of `main` at `bbfac11`:

| Lane | Before | Added |
|---|---|---|
| `debian-minute-statistics` | 278 s, the shortest lane | core and external targets |
| `alire-minute-validation` | 387 s of 30 minutes | core, external and SQLite targets |

The longest lanes were `debian` (481 s) and `alire` (474 s); they gain only the compiled example.
No timeout, trigger or existing step changed. Mutations and the benchmark stay local.

## Limitations

- Results describe training selections on one history. They say nothing about future
  profitability and correct no selection bias.
- Grid distances count positions, not economic differences between parameter values.
- A report keeps a full ranking per fold. At the default ceiling of 262,144 raw rows that is
  about 340 MB, so set `Candidates` for the memory available.
- The oracle's generated experiments use one instrument, no costs and at most 64 candidates.
  Costs and inherited positions are covered by the directed cost scenarios and Case D.
- Twelve of the 30 metrics are never the diagnostic metric in a test: commissions, slippage, executed
  notional, buy and sell fills, cash deferrals, unresolved targets, both mean returns, both undefined-return
  counts and flat stale marks. They use the same generic path as the 18 that are.
- The available risk metrics are checked on one instrument and independently funded folds.
- The summary bounds are necessary conditions. Where evidence rules interact a bound can be wider than what a
  program could cause, so they do not prove that some program produced a summary.
- Regime attribution, multiple-testing corrections, CSCV, release-level bootstrap, storage and
  command or browser access are out of scope.

## Qualification

R1 candidate `2d9aacc` contains `main` at `cb61502` (PR #91), merged normally without conflicts. Every
gate below ran in a clean detached worktree of it, exited 0 and left the worktree clean. The commit after
it adds only this record and the mutation results.

| Lane | Gates |
|---|---|
| System GNAT 14.2.0, `/usr/bin/gnat` and `/usr/bin/gprbuild` | `test-validation-minute-stability`, `test-external-validation-minute-stability`, `demo-validation-minute-stability`, `test-examples` and the regressions |
| Pinned Alire, `gnat_native_14.2.1_06bb3def/bin/gnat` and `gprbuild_25.0.1_9a2e6cfb/bin/gprbuild` | the same without the demo, and `test-validation-minute-stability-sqlite` |
| Mutations | 56 of 56 |

The core and external targets run at O0 and O2. Regressions in both compiler lanes: `test-validation-stability`,
`test-validation-regimes`, `test-validation-overfitting`, `test-optimization-minute-analysis`,
`test-external-optimization-minute-analysis`, `test-validation-minute-core`, `test-minute-walk`,
`test-validation-minute-continuous`, `test-validation-minute-continuous-sensitivity`,
`test-validation-minute-benchmarks` and `test-validation-minute-statistics`.

The first run was interrupted at 03:11Z on 2026-12-24, when the OOM killer ended the editor session that
contained it. No gate had failed. The 25 recorded gates were kept. `test-validation-minute-continuous` on
system GNAT, `test-minute-walk` on Alire and the mutation campaign were cut off and ran again from their
start, the first two with fresh build directories, followed by the gates that had not started.

The benchmark was not repeated. Its results are from `50d555e`; the production sources and the benchmark
program are identical in the R1 candidate.

### Integration of PRs #94 and #95

`main` advanced to `49f1481` during qualification. It was merged normally, without conflicts, as `9ef17cc`
(tree `5579172`). Only `Makefile` and `.github/workflows/ci.yml` changed; no line of `main` in either file was
removed, and both stability steps are intact.

- **Kept.** The expanded commands of all 24 qualified targets, including the mutation campaign and the benchmark,
  are identical before and after the merge, and so are their sources. Their results were not repeated.
- **Repeated.** CI now builds the holdout, walk-forward and continuous targets with shared objects, which include
  this library's new units. That command, `make -j1 REUSE_MINUTE_OBJECTS=1` with its six goals, and then
  `test-validation-minute-stability` in the same worktree passed on system GNAT and on pinned Alire.

No published guide, example or source changed in R1, so the publication hashes are unchanged. The
documentation gates run on the final commit, which cannot contain its own results. They are listed in the
pull request.

### Integration of PR #93 (WEB-008)

`main` advanced to `fff3625` and was merged normally as `27614ad` (tree `f7de535`). `Makefile`, `README.md` and
`docs/architecture.md` merged cleanly. Only the generated evidence, `docs/gnatdoc/authored.json` and
`docs/gnatdoc/enhance.toml`, conflicted, and only in digests.

- **Evidence.** The entries of both parents were kept and `make docs-source-pin-adopt` recomputed the digests. The
  contract has 79 guides, 38 examples and 119 inputs; none of either parent was lost. Only `docs/architecture.md`
  has a digest that neither parent had, because it is the only published file both changed. The source-view
  evidence is identical in both parents and the result.
- **Kept.** The expanded commands of the 18 VALIDATION-015 targets compared, including the mutation campaign and the
  benchmark, are identical before and after the merge. PR #93 changes no Ada source that they compile. The eight
  targets qualified by WEB-008 expand as on `main`, and this branch changes no source that they build.
- **Repeated on pinned Alire, all passed.** `test-validation-minute-stability`,
  `test-external-validation-minute-stability`, `test-validation-minute-stability-sqlite`, `test-examples`,
  `test-indicators`, `test-indicator-web` and `test-history-web`.
- **Repeated on system GNAT, all passed.** The two stability targets, `test-examples` and `test-indicators`. The
  other three were also started there by mistake and stopped at the missing Sparrow projects, before compiling
  anything. They need Alire, as in CI.
- **Not repeated locally.** The browser targets of WEB-008.

### R2 candidate

R2 candidate `55aad99` (tree `6d4d554`) contains `main` at `fff3625`. Every gate ran once, one after another, as a
systemd user service with a memory limit, in clean detached worktrees of that commit. All 14 exited 0 and left the
worktrees clean. The commit after it adds only this record and the mutation results.

| Lane | Gates |
|---|---|
| System GNAT 14.2.0, `/usr/bin/gnat` and `/usr/bin/gprbuild` | reproduction of the findings, `test-validation-minute-stability`, `test-external-validation-minute-stability` |
| Pinned Alire, `gnat_native_14.2.1_06bb3def/bin/gnat` and `gprbuild_25.0.1_9a2e6cfb/bin/gprbuild` | the same two targets and `test-validation-minute-stability-sqlite` |
| Mutations, system GNAT | 56 of 56: 46 raised, 10 oracle |

- **Clean campaign.** The four oracle summaries, at O0 and O2 on both compilers, are identical and have the totals
  listed under Oracle. All 22 behaviors occur. The 16 control tests passed on both.
- **Mutations.** The declared reasons did not change, and all 56 result lines are identical to those of R1.
- **Kept.** R2 changes only the oracle, the detection classifier and its controls. No other target reads these files
  and the expanded commands are unchanged, so the other regressions, `test-examples` and the benchmark were not
  repeated.

No published guide, example or source changed in R2, so the publication hashes are unchanged. The documentation gates
run on the final commit and are listed in the pull request.

## R3: corrections after the third independent review

Both findings were reproduced on `82aa7ca` before changing the classifier, `minute_stability_detection.py`, and its
controls. The oracle, its tolerance, production sources, API, goldens, examples and identities did not change.

| Finding at `82aa7ca` | Before | Now |
|---|---|---|
| Case 7 adverse movement, expected 0, observed 1/2 (genuine) | credited | credited |
| The same with 1/0 and 1/2, 0 and 0/1, 1/2 and 2/4, -1 and 1/2, or 0 and -0 | credited | refused |
| Case 556, another admitted rounding: 47 reports at the threshold, model 48 | refused | accepted |
| Case 7, another admitted rounding: 41 reports with negative leads, model 40 | refused | accepted |
| Either rounding beside all 34 discrepancies of "mode count of the last winner" | refused | credited |

- **Numbers.** Both operands of a numeric discrepancy must have the oracle's spelling, differ numerically and fit the
  field's domain. A reported machine ratio must be zero or representable with a 64-bit mantissa and an allowed binary
  exponent. For an expected value computed from printed ratios the classifier uses bounds derived from the tolerance,
  or the field's domain if the metric values themselves are reported wrong.
- **Roundings.** The oracle compares ratios within 1e-12 times the larger of one and the absolute expected value.
  It decides threshold equality and the sign of a lead from the printed values. The classifier derives which reports
  can change either decision within tolerance: two for threshold equality and 57 for negative leads. In the absence
  of other discrepancies the possible counts are 46 to 48 and 40 to 97 respectively. The other 20 behavior counts
  stay exact. These bounds are necessary conditions: a summary cannot identify which reports rounded differently.
- **Controls.** The 15 genuine discrepancies, 75 kinds of impossible evidence and 17 impossible summaries are retained.
  New controls exercise both findings through the oracle command, 24 invalid number texts and programs reaching both
  ends of the derived ranges. A control that used to reject any change to these counts now rejects the first count
  outside each bound.
- **Check for over-refusal.** A one-off randomized check accepted all 1,140 valid campaigns, including 400 in which a
  rounding-sensitive behavior count changed.

### R3 candidate

Candidate `4081ca5` (tree `593a0e0`) contains `main` at `fff3625`. All 15 gates exited 0 in a single memory-limited
systemd user service, one gate at a time. All three detached worktrees remained clean. The next commit adds only this
record and the mutation evidence.

- **System GNAT 14.2.0 and pinned Alire** (`gnat_native` 14.2.1, `gprbuild` 25.0.1): `test-validation-minute-stability`
  and `test-external-validation-minute-stability` passed at O0 and O2. The four clean summaries match R2, with all 22
  behaviors and the totals listed under Oracle. All 20 controls passed together on each toolchain without skips.
  `test-validation-minute-stability-sqlite` passed on Alire at both levels.
- **Reproductions.** The R2 and R3 reproductions ran as gates. Each rounding alone and both together passed clean,
  preserved the single case 3 mode discrepancy and preserved all 34 mode discrepancies of the complete mutation
  (first in case 16, expected 3, observed 1).
- **Mutations.** All 56 were detected for their declared reasons: 46 exact exceptions and messages, 10 exact oracle
  field sets. All 56 lines match R2. The golden and full oracle controls passed.
- **Retained results.** No other target reads the changed classifier or controls. The other regressions, `test-examples`
  and the benchmark were not repeated.

No published guide, example or source changed in R3. The pull request lists the documentation gates on the final commit.

### Integration of PR #88 (SECRETS-003)

After the R3 evidence commit `c8ecf0f`, `main` at `1a7236c` was merged into this branch as `bd5b030` (tree `c002b0a`).
Only `Makefile` changed on both sides. It merged without conflicts.

- **Stability.** The expanded commands of all six minute-stability targets (core, external, SQLite, demo, mutations and
  benchmark) match `4081ca5`. The merge changed no input to those commands. The WEB-008 integration and CI workflows
  are unchanged. The R3 qualification stands; no mutation campaign or benchmark was repeated for this merge.
- **OpenBao.** The expanded commands of `test-openbao-example`, `test-openbao-provisioning`, `qualify-openbao` and
  `qualify-openbao-persistent` match `1a7236c`. Their scripts, service sources and build projects are unchanged from
  that commit. This comparison did not run OpenBao or repeat its qualification.

## R4: bounded integer-domain membership

At `841f7ae`, a fabricated fractional amount in a discrepancy summary could make `admitted()` search a monetary
range one quantum at a time. Candidate `91a7ba1` checks the denominator before range membership. A reduced fraction
with denominator one has its integer value as numerator, so the new lookup is identical to the old integer lookup.
No other fraction can equal an integer. None is truncated. Ratio bounds and lists of permitted ratios still admit
`1/2`. Parsing, the oracle, tolerance, rounding bounds and production code are unchanged.

- **Regression.** Start with the genuine case 3 `folds.adverse` discrepancy (expected `200000000`, observed
  `200000001`). Substitute `1/2` or `-1/2` for the observation. A guard on `Fraction.__eq__` fails at the first
  comparison of a linear scan, without a timing threshold. Both substitutions tripped the guard on R3. R4 refuses
  both with `NotDetected` without reaching the guard.
- **Equivalence.** A separate comparison across ten monetary fields matched R3 on 90 integer probes, including
  both type limits and one quantum outside each. R4 rejected both signs of a half quantum in all ten fields without
  scanning. The R3 command-line reproductions gave byte-identical results, including case 7's genuine ratio, the
  malformed numbers and the clean, single-mode and 34-mode outcomes for each rounding and both together.
- **Run on R4.** `test-validation-minute-stability` passed in clean detached worktrees of `91a7ba1` on system
  GNAT 14.2.0 and pinned Alire (`gnat_native` 14.2.1, `gprbuild` 25.0.1). All 21 controls passed without skips
  on each. The O0 and O2 goldens matched. All four clean summaries were identical to R3, with the totals under
  Oracle and all 22 behaviors. Only the test harness and this record changed; no publication hashes changed.
  The pull request lists the documentation gates on the final commit.
- **Retained R3 evidence.** The compiled 56/56 mutation result remains attributed to `4081ca5`. The faults, Ada
  inputs, oracle and assertion rule are unchanged. The stored log matched the committed evidence. Rechecking its
  46 exception/message pairs and ten oracle field sets found no change. All ten first discrepancies matched the
  same comparisons on R3 and R4, and the counts fit the comparison bounds. The log did not contain full mutant
  JSON. Neither a full JSON replay nor a new compiled mutation campaign is claimed. The external and SQLite targets
  do not read the changed files; their R3 results stand.
