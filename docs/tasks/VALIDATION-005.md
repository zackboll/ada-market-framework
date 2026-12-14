# VALIDATION-005 qualification ledger

## Baseline and architecture

- Refreshed `origin/main`: `5904c7dbe0d21a2fc9f6a8f0b2c650c076a5c8d9`, tree
  `90560db6e5619345734cd466ba886c5a2e90cfc3`. GitHub reported PR #57 merged
  at that commit; corrective commit `b329ad0` is an ancestor. The starting
  local checkout was at that corrective commit and had the same tree.
- No active feature or documentation PRs at the initial audit. The baseline
  benchmark and external consumer targets passed; the baseline documentation
  unit tests and guard passed. Baseline docs build/check/inventory and coverage
  passed with the pinned GNATdoc 26.0.0 (20260415), with zero accepted gaps.
  The baseline browser check also passed after pointing it at the installed
  locked Playwright dependency. The unpinned GNATdoc on PATH was not accepted.
- `Statistics` captures exact dated equity and diagnostics, `Statistics.Continuous`
  borrows the real held-out ledger, `Random` owns the versioned SplitMix64
  stream, `Bootstrap` admits work and builds metric columns one path at a
  time, and `Distributions` implements type-7 quantiles and coverage.
  Inference and scenario contracts, formulas and limitations are described in
  the [robustness guide](../statistical-robustness.md).
- Reused existing `Performance.Ratio`, `Metric`, `Period_Return`, completed
  portfolio valuation/time access, comparison pairs and trace encoders. No
  prior shared deterministic RNG was found. New SHA-256 identities do not
  modify the original trace or other financial encoders.

## Evidence and independent qualification

`statistics_oracle.py` derives source returns and drawdowns from Python
`Fraction`, moments and normalized paths from exact rationals and 80-digit
`Decimal` for roots/quantiles. It independently checks above/below event
counts, all 20 path metrics, distribution coverage, empirical endpoints and
interpolation, including odd-confidence tails. Four seeds/designs qualify
128 paired replicates; seed 33 covers all four length-two IID samples. Exact
source and stream evidence are asserted using SHA-256, not tolerances.
SplitMix64 seed zero begins with words `16294208416658607535`,
`7960286522194355700`, `487617019471545679`, `17909611376780542444`;
the oracle checks eight words and ten bounded outputs with a bound above
`2**63` to exercise rejection. Ada admission assertions cover undefined
periods, stale policy, malformed chronology and pairing, invalid confidence,
resource ceilings, zero wealth, underflow/overflow, and owned reports.

The benchmark regression additionally checks fixed-share and account-aware
capture. The compiled benchmark example checks that continuous source rows
carry exact fold-one exit equity into fold two and that capture does not call
the strategy or factory. External consumers compile from named public GPRs.

## Clean-checkout procedure and benchmark

Use detached worktrees carved from the committed integration candidate, check
`git status --porcelain`, and compare `git merge-tree --write-tree origin/main
HEAD` with `HEAD^{tree}`. `git ls-files` must contain all five production
statistical specifications and their bodies. No accepted documentation gaps
are added; neither published source root (`src/`, `indicators/src/`) changes.
The only new expected-output file is the synthetic statistical demo. The
existing canonical financial fixtures are not edited.

The initial clean checkout exposed a GNAT 16.1.0 big-integer validity failure
in an unnecessary GCD reduction of exact return coordinates. The delivery
uses unreduced rational coordinates and cross-products for close differences,
so it does not need GCD. Mutation qualification also requires each changed
source to recompile rather than reusing an ALI on a same-second timestamp.

The benchmark uses the system GNAT, sequential sampling and the library's
default zero-optimization build. Source count equals horizon in all rows.
Report bytes exclude transient workspace and the benchmark does not retain
per-replicate rows. Preliminary committed-candidate timings (s) and memory
(KiB), superseded by final qualification in the PR:

| Source | Replicates | Samples | Paired | Block | Sample | Analyze | Sort | Total | Peak RSS |
|---:|---:|---:|:---:|---:|---:|---:|---:|---:|---:|
| 252 | 1,000 | 252,000 | no | 1 | .0044 | .0438 | .0016 | .0502 | 6,468 |
| 252 | 10,000 | 2,520,000 | no | 5 | .0327 | .4259 | .0268 | .4893 | 7,324 |
| 1,260 | 10,000 | 12,600,000 | no | 20 | .1534 | 2.2493 | .0233 | 2.4298 | 9,776 |
| 252 | 10,000 | 2,520,000 | yes | 5 | .0341 | 1.2409 | .0493 | 1.3304 | 8,436 |
| 1,260 | 10,000 | 12,600,000 | yes | 60 | .1451 | 5.9122 | .0447 | 6.1079 | 9,976 |

Each case ran twice with identical sample and experiment hashes, retained
8,928 bytes of result payload, and applied no timing threshold.

Final commit and GitHub trial merge evidence belong in the PR qualification
comment: a commit/tree cannot include its own hash. Independence requires
review by another ChatGPT instance against the exact delivered HEAD.