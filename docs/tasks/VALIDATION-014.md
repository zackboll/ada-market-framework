# VALIDATION-014 — Session bootstrap for continuous intraday validation

## Preflight

- PR #81 (VALIDATION-013) had merged. The base is `origin/main` at
  `0b50edface7182696ebe1fdf05fc42b1eac9844e`. Its tree,
  `b48f040b58f2265956fa07ce3c2db5ee6f8f173e`, equals the reviewed one. Worktree
  `/tmp/v014`, branch `feature/validation-014-intraday-statistics`. PR #81, its
  branch and its worktree were not touched.
- The constants of the sampling acceptance (index paths, multiplicities, both
  index identities, benchmark returns, coverage boundary, Case A3 fractions)
  were reproduced in standalone Python, written from the documented algorithm,
  before any assertion was written.

- **Integration (R2).** `origin/main` at `0bcc8a14dbb7f231e111e8ec754ed0331329349d`
  (SECRETS-001, PR #83) was merged in `07b1811`. Only `docs/gnatdoc/enhance.toml`
  conflicted, in the digest of the guide manifest. The merged `authored.json` keeps the 77
  guides and 37 examples of this branch and the `docs/privacy.md` digest of `main`. All 116
  input digests match their files. The manifest's SHA-256 is
  `af6d93fad0ccc40bcf27bc237396c5801d48ac65789c3a6919b9a703038bc146`. The merged
  `Makefile` and workflow keep the targets and steps of both tasks. `main` then advanced to
  `b4c58f9e6e5445612892c22c834fad039c7f9eb3` (PRs #85, #87 and #86), merged without conflicts
  in `e999b7f`. The manifest and its 116 inputs did not change. Compared with `main`, the
  workflow differs only by this task's step in each of the two `minute-cost-sensitivity` jobs.

## Reuse decision

Reused unchanged: `Statistics.Bootstrap`, `Random`, `Distributions`, the
`Statistics.Source` type, its `market-bootstrap-source-v1` digest and its
builder, `Performance.Relative`'s session view, and every parent identity.

New units, each a thin adapter returning the existing `Source`:

| Unit | Role |
|---|---|
| `Market.Validation.Statistics.Intraday` | Maps a minute ledger or a benchmark result to session rows |
| `...Holdouts.Continuous.Sources` | Generic child; borrows the private ledger, rate and identity of a validation or scenario |
| `...Holdouts.Continuous.Benchmarks.Sources` | Generic child; borrows the private benchmark result and identity of a comparison |

Why this structure:

- `Market.Validation.Statistics.Continuous` takes a daily instance as a formal. A
  similar generic for minute evidence would need the sweep, holdout, continuous
  and benchmark packages as formals. A child without formals reads the private
  evidence directly, as `Sensitivity` and `Benchmarks` already do.
- The standalone mapping is a child of `Statistics`, because it needs the private
  builder. Both generic children are one call each.

Changes to the shared `Market.Validation.Statistics`:

- `Check_Count` is declared in the private part, so children apply the same
  admission.
- `Source` gained session diagnostics (`Session_Count`, `Session_At`), empty for
  every other source, and `Retained_Bytes`.
- No digest, daily behavior or golden changed.

## Decisions

- **Sequence.** The row's `Sequence`, which is hashed, is the endpoint's evaluation
  ordinal. Each side's own ledger sequence differs with warm-up, so it is a
  diagnostic.
- **Diagnostics outside the digest.** Interior and flat staleness are not hashed by
  the source. The parent ledger trace or comparison identity already binds them.
- **Alignment.** `market-comparison-contract-minute-v1` binds costs, model,
  annualization and every evaluation's clock. The overfitting register therefore
  refuses to align a minute source with a daily one or with another schedule.
- **No release bootstrap.** Release-level and hierarchical sampling stay deferred.

## Financial acceptance (actual simulations)

The VALIDATION-011 to 013 bars, strategies and policies are reproduced in
`test_minute_statistics.adb`. The VALIDATION-011 identities `8d8ed296…f38f` and
`28a4e58c…6a67` are asserted. Money is compared in exact ticks; ratios within 1e-14
of the larger of one and the expected value.

| Case | Strategy endpoints | Passive endpoints | Historical result |
|---|---|---|---|
| A | $110, $121 at evaluations 5, 10 | none | return 21%, mean 10%, variance and volatility 0, no Sharpe |
| A1 cash | $110, $121 | $100, $100 | excess 21%, relative wealth 1.21, tracking error 0; no information ratio, beta or alpha |
| A2 ten shares | $110, $121 | $110, $121 | excess, active mean and relative drawdown 0; no information ratio |
| A3 five shares | $110, $121 | $105, $110.50 | mean active 41/840, excess 21/200, wealth 242/221, tracking error sqrt(125)/420, information ratio 41 sqrt(125), beta 0, alpha 25 |
| B account, $1 + 100 bps | $130.60, $99.36 | $130.60, $94.60 | excess 4.76%, relative 119/2365, session relative drawdown 0 |
| C deferred purchase | $110, $121 | $100, $110 | relative wealth 1.10, session relative drawdown 0 |

- **Session statistics.** For A1 to A3 the bootstrap's historical mean active
  return, tracking error, information ratio, relative wealth, relative drawdown,
  volatility and Sharpe equal VALIDATION-013's session values.
- **Case B.** The release drawdown of the same comparison is 13015/575641. It is
  asserted beside the session value of zero.
- **Case C.** Fixed shares and allocated capital give equal rows, different parents
  and different source identities.
- **Case D.** The four cost scenarios end at $99.00/$96.00, $99.36/$94.60,
  $90.00/$90.00 and $100.00/$100.00. The baseline is the second scenario. Each
  source carries its scenario's validation identity and its own cost convention.
- **No work.** Every directed capture and bootstrap checks unchanged counts of
  factories, starts, finishes, parameter builds, replay reads, passive portfolios
  and comparisons.

### Zero equity

| Fixture | Passive endpoints, ticks | Undefined | Bootstrap |
|---|---|---|---|
| Recovers | 0, 100 | 1 | rejected at horizons 1 and 2 |
| Terminal | 0, 0 | 1 | rejected at horizons 1 and 2 |
| Interior | 100, 100 | 0 | eligible, although one release return is undefined |
| Final_Only | 100, 0 | 0 | eligible: benchmark -1, excess +1, no relative wealth, return or drawdown |

Final_Only keeps relative wealth in 5 of 16 independent replicates and in none of
the 16 two-session blocks; the event denominators are 5 and 0. Real active
accounts add an exact ruin at the last session (eligible), an exact zero at the
first (rejected), and 1,001 ticks left of 10^24, whose return rounds to -1 without
being ruin.

## Oracle

`minute_statistics_oracle.py` (seed 140114) simulates 1,296 generated cases on the
VALIDATION-013 v2 matrix plus 30 zero-equity and ruin cases. It uses exact
fractions, 50-digit decimals and its own SplitMix64, and rebuilds every identity
from its framing. Only the opaque parent digests come from the program, which
prints them from the parents' own interfaces.

| Quantity, at each optimization level | Count |
|---|---|
| Generated cases, all successful simulations | 1,326 |
| Captures attempted / admitted / rejected as stale | 2,652 / 2,565 / 87 |
| Bootstraps / rejected as undefined | 2,551 / 14 |
| Replicates sampled / compared one by one | 63,152 / 63,152 |
| Exact values / ratios / digests compared | 2,275,702 / 1,268,648 / 17,096 |
| Event classifications / independently verified / unchecked | 631,520 / 631,520 / 0 |
| Event counts and fractions compared exactly | 163,036 |
| Mismatches / evidence errors | 0 / 0 |

Thirty-six behaviors must each appear in the program's own validated records, or
the run is invalid. In 748 bootstraps the replicates exhaust the resampling space,
and the extrema equal those of the enumerated space. 436 of them have one session
and so a single path; the other 312 enumerate 2 to 64 paths.

**Tolerance.** Ratios must agree within 1e-12 of the larger of one and the expected
value. The tolerance is unchanged and applies only to accuracy, never to event counts.

### Event accounting

The contract compares events strictly on the *reported approximate* statistic. Two
separate checks follow from that:

- **Accuracy.** Every replicate statistic must agree with exact arithmetic within the
  tolerance above.
- **Accounting.** Every classification is redone on the program's own replicate values.
  The program prints them without loss, as a 64-bit integer mantissa and a binary
  exponent, and Python rebuilds them as exact fractions. Thresholds and fractions are
  rounded to the same 64-bit precision. Occurrences, valid, unavailable, fraction
  availability and the fraction itself must agree exactly.

The directed program repeats the accounting in Ada for each of its experiments, from
`Bootstrap.Replicate`, without the engine's selection or comparison functions. An
experiment without retained replicates is run again with retention. The index identity,
historical values, distributions, intervals and event frequencies must be equal, and
only the experiment identity may differ.

The first version of this oracle was weaker. It accepted either classification for a
value near its threshold that was not retained, or that its 18 printed digits did not
separate from the threshold. That left 32,440 of 505,216 classifications unchecked. An
engine altered to count a relative wealth only below 1 - 2^-60 passed that oracle and
every directed check. The revised checks both reject it.

| Same eight events, same cases | First oracle | Revised oracle |
|---|---|---|
| Classifications left open | 32,440 | 0 |
| Of those, occurs / does not occur | not decided | 26 / 32,414 |
| Of those, differs from exact arithmetic | not reported | 26 |

Two queries were added, drawdown above 0 and wealth below 1, because a flat path meets
both thresholds exactly. Over all ten, 131,930 available values lie within 1e-12 of
their threshold and 158 are classified differently from exact arithmetic. In all 158
the event occurs although exact arithmetic says it does not: 111 `Negative_Alpha`, 17
`Negative_Return`, 16 `Negative_Excess`, 12 drawdown above 0 and 2
`Relative_Below_One`. The largest error among them is 5.1e-18. The oracle reports a
difference farther than 1e-12 from its threshold as a mismatch.

The number of rounded differences belongs to this processor and library. Only the
agreement of every count with its own replicates is required.

**The original discrepancy.** Case 701 has a constant strategy and passive session
equities of 9,641,933,266 and 11,462,382,740 ticks in alternation. Paths 4, 3, 3, 4 and
4, 3, 3, 2 undo their own changes, so relative wealth is exactly 1 and excess return
exactly 0. The engine accumulates logarithms. Here it computes 1 - 2^-64, the neighbor of
1, which is strictly below one, so `Relative_Below_One` occurs in both paths and 20 of 32
is right. Where it computes 1, 18 of 32 is right. The engine is unchanged.

**The supplemental region.** The campaign reaches relative wealths between 1 - 2^-60 and 1
only through such rounding. Six synthetic fixtures reach it by construction, with and
without retained replicates: a loss of 8 ticks in 2^64, whose relative wealth of 1 - 2^-61
is eight representable values from either end; the same loss in one of two sessions; and a
gain of 16 ticks. They are read, validated and reported apart from the 1,326 cases:

| Supplemental fixtures | Count |
|---|---|
| Fixtures / replicates / replicates in the region | 6 / 96 / 42 |
| Event classifications / independently verified / unchecked | 960 / 960 / 0 |

Directed controls cover the same fixtures; exact zero return, excess and drawdown; wealth
of exactly 1 and its two neighbors; 1e-17 on either side of the 17% drawdown and 87%
wealth thresholds; a loss of 1e-24; an active mean that cancels to 0; all 32 paths of case
701; zero strategy, benchmark and both equities; unavailable alpha; a negative alpha, and a
relative wealth below 1, in 5 of 5 valid paths out of 16; and empty denominators. With
constant equal equities no strict event occurs. A count is stated only where rounding
cannot change it. Everywhere else it must equal the recount of the retained values.

**Evidence rules.** A record is validated against the admitted plan before any
comparison. Invalid evidence ends the reading and earns no credit. These rules are exact
and come before any tolerance: a ratio must be representable, including the subnormal
range; extrema must lie in their statistic's domain and be ordered; coverage must equal that
of the retained replicates, or of the retained twin; and ruin must agree with zero wealth.
Extrema, median, percentiles and interval endpoints are judged together as quantiles of one
sample. Their ranks come from the configured levels: 0, 500, 501, 10,000, 19,000, 19,499 and
20,000 of 20,000. A lower rank may not have a larger value, one rank has one value, and each
value must lie between the two retained replicates that its rank interpolates. Equal
neighbors therefore allow one value only. The engine's interpolation keeps these rules
under rounding, so they need no tolerance. A summary is accepted only
with the captures, bootstraps, replicates and classifications that the admitted plans
require, derived without the program's output. The supplemental summary must also report the event
fields that its fixtures imply: 90 frequencies with four fields each, and a fraction for the
81 that have a denominator, 441 in all. A reported change of availability moves that number
by what it adds or removes.
`test_minute_statistics_detection.py` runs the real oracle against its own
prediction, six possible wrong values, twenty-six corruptions, four of them again
beside a genuine discrepancy, failing exit statuses and a short campaign. The
corruptions include nonfinite, rounded-decimal, short, out-of-range and missing
replicates. For events it also changes an occurrence count by one each way, moves a
replicate between valid and unavailable each way, and changes a fraction in its last
bit. It moves a relative wealth from 1 to its lower neighbor without its count, and
the count without the value. Each must be reported as exactly the affected fields.
Sixteen impossible distributions are rejected for their named reason, alone and beside a
genuine event discrepancy. Nine kinds of crossed or split quantiles are rejected in retained,
unretained and twin reports of the campaign, and seven of them, each a change of one unit in
the last place, in the supplemental fixtures too. Each is tried alone and beside a genuine
event discrepancy, which alone stays detectable. Ties, missing intervals and insufficient
coverage stay accepted. Altered summaries are rejected as clean controls and as detections.

## Mutations

`make mutate-validation-minute-statistics` compiles 40 faults, each expected to fail
for one named reason. Results are in `VALIDATION-014-mutations.txt`. Eleven faults alter
event accounting. Each of those must be caught twice: by the directed recount's named
assertion, and by the oracle reporting exactly the affected events and fields. The other 29
are 28 named exceptions and one changed golden with its identity reconstruction. Until R2 the
percentile taken at half its rank was detected by the oracle alone. It turns the 100%
percentile into the median, below the interval's upper endpoint, which is now invalid evidence
and no detection. The fault is unchanged; the directed check `percentile ranks` compares five
percentiles of Case A3 with exact fractions and must name it. Three
prescribed defects cannot be written as compiling faults:

- **Another portfolio execution, active or passive, and a replay read.** The capture
  units receive only completed results. No replay, factory or strategy is in
  scope. The counters above are asserted unchanged instead.
- **Training or active warm-up observations.** The continuous ledger holds held-out
  valuations only. The passive ledger's warm-up offset is mutated, and source
  counts and funding times are asserted.

## Performance

Full rows are in `VALIDATION-014-benchmark.txt`. Paired captures, 1,000 replicates:

| Sessions x minutes | Capture | Bootstrap | Source bytes |
|---|---|---|---|
| 250 x 5 | 0.96 ms | 126 ms | 72,376 |
| 250 x 60 | 6.5 ms | 126 ms | 72,376 |
| 250 x 240 | 25 ms | 125 ms | 72,376 |
| 1,000 x 60 | 26 ms | 496 ms | 288,376 |

Capture time follows releases; bootstrap time and retained bytes follow sessions. A
standalone capture also hashes the ledger trace and takes 437 ms at 250 x 240.

## Self-review

- **Oracle model.** Its active ledger subclasses VALIDATION-013's. All 1,326
  per-release equity paths and session endpoints equal that oracle's own results,
  and the product of the session factors equals final over original equity wherever
  every denominator is positive.
- **Failure cleanup.** A temporary probe repeated captures rejected at their last
  of 64 sessions, after 63 rows were built, alternating with accepted ones. Heap in
  use was identical after 5, 105, 205 and 305 failures, standalone and paired.
- **Retention check.** The benchmark first required equal heap growth at every
  release density and failed on a 240-byte difference in a paired row; a fixed
  512-byte allowance then failed on a 944-byte difference at 1,000 sessions.
  `Retained_Bytes` was equal each time, and at 1,000 sessions growth went up and
  down between 5 and 60 releases per session, which points to reused allocator
  chunks. The check now requires equal source bytes and under one byte of heap
  difference per added release.
- **Mutation reasons.** The original-funding fault was first caught by a later check
  than the one named, so the campaign refused it and the equity check was moved
  earlier. The dropped-observation fault was first expected as a generic container
  index error; the driver now names the missing row. Both were rerun.
- **Order of the boundary checks.** The campaign at `d4ae04a` stopped at its fifteenth
  fault, the dropped zero-equity observation. The new boundary checks ran before the
  simulated zero-equity cases and met the missing row first, with an unnamed index
  error. They now run after those cases. The fault that counts unavailable replicates as
  valid was moved to the event faults, so the recount and the oracle must both name it.
- **Event accounting.** Independent review found that the oracle excused event
  classifications near a threshold. The section on event accounting above describes the
  correction. The generated program now asserts nothing about event counts, so the
  oracle judges them alone; the directed checks recount them separately.
- **Second recount.** A one-off script, not kept in the repository, recounted the
  generated program's output at `d4ae04a` with integer cross-multiplication and none of
  the oracle's reading or comparison code. At O0 and O2 it agreed on all 631,520
  classifications and all 34,180 printed frequencies.
- **Rounding dependence (R1).** On the first hosted runs, the Debian job of the pull request
  run and the Alire job of the push run stopped at `case 701 value`. The Debian job of the
  push run installed the same compiler and C library versions and passed. The
  assertion required one rounding of an exact tie. The failure was reproduced by replacing
  the C library's `logl` and `expl` with correctly rounded results, moved by a chosen number
  of units in the last place. That also exposed the assertions on the neighbors of 1. The
  directed checks now pass at O0 and O2 under all 81 combinations of -4 to 4 units.
- **Near-one fault under other roundings (R1).** With the logarithm moved up by one unit,
  no replicate of the campaign fell in the region and the campaign alone accepted the
  fault. The directed check and the supplemental fixtures each still detected it.
- **Impossible evidence (R1).** Review showed that a ruin maximum of -2^-60 above a minimum
  of 0, and a summary claiming one classification, were both accepted. Both are now
  negative controls.
- **Trace identity (R1).** The guide named the ordinary ledger trace for a validation. The
  ledger is segmented, and the directed capture now asserts the trace's first field.
- **Crossed quantiles (R2).** Review raised the 2.5% percentile of a variance, zero in 9 of 32
  replicates, to 2^-65 and left the interval's lower endpoint, one rank higher, at zero. The
  oracle exited 0, and beside a genuine event discrepancy it exited 3 and gave credit.
  One unit in the last place of a supplemental wealth was accepted too. The order of percentiles
  and of endpoints was checked separately. All three now exit 4, and the event discrepancy
  alone still exits 3.
- **Supplemental event fields (R2).** A clean supplemental summary was accepted with
  `event_fields` missing, 0, 440, 442 or true. All are now rejected.
- **Corrections during R2.** The first run of the controls rejected an old one: it moved a
  retained replicate past a printed quantile, which is now a contradiction. The control now moves
  a replicate that no quantile interpolates. The second run looked for a campaign record with
  replicates of a statistic whose historical value is missing. In all 202
  such distributions the horizon is a scenario or coverage is insufficient, so the control
  constructs one. A first qualification, at the unpublished `ad32711`, was stopped before any
  test finished, because a comment in that control misdescribed this. Only the comment changed.
- **Other roundings (R2).** The unmodified engine passed the directed checks and the new
  rules at O2 under eight combinations of -4 to 4 units in `logl` and `expl`.
- **Reuse in the controls.** To keep the negative controls short, runs inside one
  process reuse the result of a record whose lines are identical to one already judged
  clean. A test compares three of these reports, clean, wrong and truncated, with the
  oracle run as a command without reuse. They must be equal.
- **Guide title.** The first documentation gate failed because the new guide's
  title differed from its registered label. It was corrected and all gates rerun.

## Qualification

Every gate ran in a clean detached worktree and left it clean. The R2 lanes ran at `1bfd4ab`,
which contains the first merge of `main`. No production source, project or compiled example
changed after `3cc1d95`. Since then this task changed its own tests, its guide, the guide
evidence and `docs/tasks/`. No target outside this task uses these tests. The targets that were
not rerun therefore have the same inputs as at `3cc1d95` and keep that result. The results at
`022c1bc` and `1bb8f42` are superseded.

The second merge, `e999b7f`, changes the workflow, the OpenBao example and its targets, and
`test-optimization-minute`, which can now run its two oracles concurrently. `make -n` prints the
same commands before and after it for the test targets in the table and for this task's
mutations and benchmark, and none of their sources changed. Their results are kept. Only the
affected gates ran at `e999b7f`: `test-openbao-example` with system Python, and with the pinned
tools `test-openbao-provisioning` and `test-optimization-minute` with
`PARALLEL_MINUTE_ORACLES=1`, as in CI. All passed.

| Lane | Rerun at `1bfd4ab` (R2) | Kept from `3cc1d95` |
|---|---|---|
| System GNAT 14.2.0 | 9 targets | 21 targets |
| Pinned Alire | 7 targets | 7 targets |
| Mutations | this task's 40 faults | daily statistics, overfitting |
| Benchmark | none | all rows |

- **Rerun, both toolchains.** `test-validation-minute-statistics` (O0 and O2: golden,
  identities, oracle, controls) and its external consumer, `test-validation-statistics`,
  and the VALIDATION-011, 012 and 013 minute targets. System only:
  `test-external-validation-statistics`, `test-validation-overfitting` and
  `test-examples`. Alire only: `test-validation-minute-statistics-sqlite`.
- **OpenBao.** The tests ran offline, with synthetic values and without an OpenBao server. The
  opt-in `qualify-openbao` was not run.
- **Pinned compilers.** `gnat_native_14.2.1_06bb3def/bin/gnat`, reporting GNAT 14.2.0, and
  `gprbuild_25.0.1_9a2e6cfb/bin/gprbuild`, reporting GPRBUILD 25.0.0.
- **Checks.** The library and the tests are compiled with `-gnata -gnato` at O0 and O2.
- **Failed runs.** At `3cc1d95`, `test-docs`, `docs-check` and `docs-browser` failed: the
  guide title was wrong, so no site was built for the browser. They pass from `2174b11`
  on. At `d4ae04a` the mutation campaign stopped as described under self-review. The first
  published candidate, `6768ee0`, passed locally and failed in hosted CI at case 701. At
  `1bfd4ab`, `test-openbao-provisioning` failed with the system compiler, because the Ada service
  needs the Sparrow library, which only Alire supplies. CI runs it only through Alire, where it
  passed. It was wrongly planned for the system lane, and no source was changed for it.
- **Documentation.** The six gates run on the final commit, which cannot contain its own
  results. They are listed in the pull request.

## CI

The focused targets are one more step in the parallel `minute-cost-sensitivity` and
`minute-cost-sensitivity-debian` jobs. For VALIDATION-013 those took 7m44s of 30
minutes and 5m53s of 20. On the first hosted runs of this task the serial `alire` job took
27m34s once, and once was cancelled at its limit of 30 minutes after 8 minutes of package
installation. That is separate from case 701. PR #85 has since split that job and the Debian one
into parallel lanes, which this task leaves as they are on `main`.
Mutations and the benchmark stay local.

## Limitations

- Only sessions are resampled. Release-level and hierarchical designs are deferred.
- A paired capture reads the passive side from the comparison, so it inherits that
  engine's price-return assumptions.
- `Minimum_Carried` cannot tell a session without any fresh observation from one
  whose remaining instruments never had a close.
