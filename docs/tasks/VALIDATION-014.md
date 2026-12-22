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
| Replicates sampled / compared one by one | 63,152 / 42,072 |
| Exact values / ratios / digests compared | 1,910,224 / 1,029,878 / 15,362 |
| Mismatches / evidence errors | 0 / 0 |

Thirty-five behaviors must each appear in the program's own validated records, or
the run is invalid. In 748 bootstraps the replicates exhaust the resampling space,
and the extrema equal those of the enumerated space. 436 of them have one session
and so a single path; the other 312 enumerate 2 to 64 paths.

**Tolerance.** Ratios must agree within 1e-12 of the larger of one and the expected
value. A strict event comparison can be decided by rounding when the exact value is
within that tolerance of its threshold. The retained replicate then decides which
way. 32,440 event values were not retained, or print as the threshold itself, and
there either classification is accepted. The first run reported one such case as a
mismatch: an exact relative wealth of 1 printed as 1.0 but was just below one. That
is the engine's documented behavior, so the oracle was corrected, not the engine.

**Evidence rules.** A record is validated against the admitted plan before any
comparison. Invalid evidence ends the reading and earns no credit.
`test_minute_statistics_detection.py` runs the real oracle against its own
prediction, six possible wrong values, twenty corruptions, four of them again beside
a genuine discrepancy, failing exit statuses and a short campaign.

## Mutations

`make mutate-validation-minute-statistics` compiles 30 faults, each expected to fail
for one named reason. Results are in `VALIDATION-014-mutations.txt`. Three
prescribed defects cannot be written as compiling faults:

- **Another portfolio execution, active or passive, and a replay read.** The capture
  units receive only completed results. No replay, factory or strategy is in
  scope. The counters above are asserted unchanged instead.
- **Training or active warm-up observations.** The continuous ledger holds held-out
  valuations only. The passive ledger's warm-up offset is mutated, and source
  counts and funding times are asserted.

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
- **Guide title.** The first documentation gate failed because the new guide's
  title differed from its registered label. It was corrected and all gates rerun.

## CI

The focused targets are one more step in the parallel `minute-cost-sensitivity` and
`minute-cost-sensitivity-debian` jobs. For VALIDATION-013 those took 7m44s of 30
minutes and 5m53s of 20. The serial `alire` job, at 24m30s of 30, is unchanged.
Mutations and the benchmark stay local.

## Limitations

- Only sessions are resampled. Release-level and hierarchical designs are deferred.
- A paired capture reads the passive side from the comparison, so it inherits that
  engine's price-return assumptions.
- `Minimum_Carried` cannot tell a session without any fresh observation from one
  whose remaining instruments never had a close.
