# VALIDATION-007 qualification ledger

## Integration boundary

The initial checkout was `a6553f3344082e3f1e81afbe593a35ea86464576`, tree
`6e85dd8ed0a8f59b2d84169bd3784e8082bac884`. Fetched and branched from
`0264ddcb4d7445d0ccfcf749821afb9c5d464c34`, tree
`a13cd7bc661329327bf16d7e659818ca47c59042` (merged #60, including #59
at `e73e82ca548cf6b2e2ffc56ad778f72ed68d1cfd`). GitHub reported both
merged. Baseline `make test-docs docs-guard test-validation-continuous-sensitivity`
passed. Reviewed the refreshed repository and authored documentation rules.

Implementation HEAD `5918c2867041b85073a06d195f4c00c7d390e712`, tree
`d6d7ea0b61d4805b862e1a335729369b97e76a18`. The delivery ledger continues
in the PR with the exact post-ledger HEAD, locally tested tree, clean-checkout
results, hosted status and GitHub trial merge tree. Embedding this file's own
commit and tree hashes inside it would invalidate those hashes.

## Design and independent evidence

- `Market.Validation.Stability` consumes completed independent or continuous
  results. A baseline visitor analyzes the shared schedule; no candidate or
  strategy callbacks. Preserve no-winner folds and break streaks at them.
  Compare effective parameter digests even when ordered axis fields, shape
  or the full ordinal-to-parameter mapping preclude coordinate comparisons.
  Raw-count accessors admit work before copying rankings. `Assessed`,
  `Neighborhood`, `Along` and `Slice` supply local evidence; `Neighbors`
  remains available through the retained assessment. No second optimizer.
- In the two-session reset oracle profit equals shares times the last close
  minus the opening price per share. Tests exercise changing and permuted
  grids, identical parameters at different positions, negative held-out P&L,
  no selection, ties, filtered ranks, unequal and disjoint top sets, edges,
  excluded positions, absent Sharpe and one-quantum threshold perturbation.
  Sequential and two-worker stability identities agree. Empty validation
  plans are rejected by the existing window generator.
- `Regimes` accepts an explicit admitted raw USD daily slot. The newest
  contributing release must precede the modeled open strictly. Read today's
  close only after classification. Do not fill holes. Test every future/current
  perturbation against preceding rows, not whole replay hashes. Include
  irregular dates, equal opening and prior release times, missing bars,
  readiness recovery, exact positive and negative trend boundaries and exact
  sample deviation equality. The Python Fraction/Decimal oracle computes
  sample variance by pair distances and independently orders training rows.
  Indicator price bands do not measure sample dispersion of simple returns.
- `Regimes.Analysis` uses `Statistics.Capture`, including stale observations,
  and `Drawdown_Step`. A matched comparison now retains every common opening
  for exact alignment. No preexisting canonical identity encoding changed.
  Exact integer quanta and paired cross products use arbitrary precision.
  Undefined periods at zero equity are neither wins nor zeros. The account
  and fixed-share ruin fixture loses $11 including $2 fees. A later reference
  perturbation leaves earlier financial assignments equal. Tests read owned
  results after replay, validation and portfolio finalization.
- The independent synthetic ledger oracle reconstructs all seven buckets for
  the continuously funded strategy ($9), matched passive ($6) and second cost
  scenario ($7). Unknown contributes $7, $14 and $7 respectively; paired active
  signs there are one win, one loss and one tie. The first drawdown loses $6
  across multiple labels; the ruin case remains unrecovered. Excess episodes,
  cumulative row/query limits and a one-second opening mismatch are rejected.
  Disconnected returns are not compounded, annualized or used to select.

## Mutation controls

`python3 -B validation/tests/mutate_regimes.py` builds temporary tracked-file
copies. Each named error below compiled and failed its required runtime check;
no build failure counts. Mutated application sources are not retained.

| Deliberate error | Runtime diagnostic |
| --- | --- |
| Own close | direction boundary |
| Future volatility observation | prior volatility |
| Forward-fill | missing prior |
| Unknown treated as classified | unknown and recovery |
| Population variance | sample volatility |
| Compare incompatible ordinals | incompatible grids |
| Bridge no winner | selection gap |
| Accept excluded neighbor | excluded neighbor |
| Omit Unknown profit | regime reconciliation |
| Reset peak on label transition | uninterrupted drawdown |
| Rerank after held-out loss | training winner mismatch |

## Linux synthetic sample

`make benchmark-validation-regimes`: two instruments, 21 training sessions,
63-session test blocks, two continuous scenarios, one matched benchmark.
Each analysis repeats for identity and factory-count checks. Times in seconds
are observations, not gates. Wall includes setup, execution and repeat checks.
Payload sums inline objects, assignments, episodes, slices and ranking vector
estimates across reports, not allocator overhead, map nodes, dynamic text or
big integer limbs. Peak RSS measures the whole child in KiB.

| Sessions | Folds | Grid | Classify | Stability | Both scenarios | Paired | Wall | Payload bytes | RSS |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 252 | 4 | 4 | .000641 | .000111 | .003502 | .001563 | .032874 | 603688 | 11216 |
| 252 | 4 | 64 | .000467 | .000289 | .003992 | .001679 | .075521 | 794728 | 11396 |
| 1260 | 20 | 4 | .002382 | .000364 | .018095 | .008051 | .160655 | 2949032 | 14316 |
| 1260 | 20 | 64 | .002543 | .001677 | .019263 | .009247 | .387157 | 3904232 | 17536 |

## Publication and local checks

`make docs-source-pin-adopt` retained the native/source pins and changed
only authored evidence and its manifest pin. New authorized inputs:
`docs/example-regimes.md`, `docs/market-regimes.md`, `docs/parameter-stability.md`,
`examples/ada/example_regimes.adb`. Changed inputs: `docs/architecture.md`,
`docs/benchmark-analytics.md`, `docs/continuous-cost-sensitivity.md`,
`docs/index.html`, `docs/optimization-analysis.md`, `docs/statistical-robustness.md`,
`docs/validation-continuous.md`, `docs/validation.md`. Authored SHA-256:
`23768ab5b0fe0e596c5b2604e7a5206daedff5bd0cebede82f4ea0ef4218a378`.

Local development runs passed the new tests and external consumer, optimization,
portfolio/accounting, validation, costs, benchmark and bootstrap regressions,
external consumers, compiled examples, CLI and research terminal including
Chromium. A cached non-PIE C object required a forced optimization rebuild;
the tracked-spec inventory needed the new sources staged. Both reruns passed.
The default GNATdoc executable did not match the pin; select the verified
Alire `gnatdoc_bin=26.0.0` binary explicitly. Documentation runs passed 113
tests, guard, byte-identical regeneration, inventory, highlighted example
copying in Chromium and zero accepted gaps. See the PR continuation for final
results against the committed delivery tree, not just development samples.

No live data, private strategies or broker access. Ratios and volatility
classifications near thresholds are subject to floating-point precision.
The scenario comparison is descriptive; no independent reset ledger is
inferred. Hosted results and independent ChatGPT review must be confirmed
separately against the exact delivered HEAD. No merge or approval authorized.
