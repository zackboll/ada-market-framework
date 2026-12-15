# VALIDATION-006 qualification ledger

## Starting point

- Refreshed base: `fbe78d718c13f3e29bd3e260d67128080c0a9b2c` (merged PR #58).
- Base tree: `8653dcbd612faab5149da18d309c5b3a0341c5d9`.
- Baseline: continuous exact and lifecycle check, independent sensitivity,
  benchmark oracle (54 ratios), bootstrap oracle (128 paired paths), and 95
  documentation tests and guard passed.
- PR #59 was open during the audit. Its authored guide changes overlap the
  Makefile, guide registration, scope, and developer documentation here.

## Design and exact oracle

The generic children of one `Market.Validation.Continuous` instance reuse its
ordinary baseline and the existing segmented driver. A shared owned schedule
keeps the original winning candidate, geometry, ranking and training digests.
No portfolio, replay, or strategy is borrowed after completion. Each result
owns its ledger. Existing continuous and portfolio identity formats are unchanged.

Two candidates over two folds require four training factory calls. Three
scenarios require six additional factories, not twelve. The synthetic account
starts with $100. The first purchase of four shares for $40 leaves baseline
cash $60 and stressed cash $54, with basis $40 and $46 respectively. The
second fold therefore requests three vs. two shares of the second instrument
at $20. The $6 scenario spends $46, then receives $14 net when selling two
first-instrument shares, leaving $22 cash. At the final marks it holds $48 of
equity in positions, with basis $69, realized −$9 and unrealized −$21.
Baseline ends at $83, the $6 scenario at $70, and the $95 scenario at $100.
Fees alone do not explain the $13 equity difference. The highest cost has
no fills, retires one unfilled target and does not have a Sharpe ratio.
Valuations and exact modeled dates are checked release by release, including
two stale releases and a peak and trough on opposite sides of a replacement.

The completed stressed scenario is borrowed for a matched-cost cash benchmark
and standalone / paired statistical capture. A factory counter checks that
the benchmark and bootstrap do not rerun active strategies. The bootstrap
replicate cap is independent. Separate analysis uses only aligned equity
observations, not a benchmark with intentionally mismatched costs.

Admission counts complete ledgers and boundary snapshots before strategy
factory execution. The synthetic oracle rejects one fewer financial cell than
needed with no factory calls. The Linux profiler estimates retained exact
financial bytes by streaming canonical traces and reports ranking rows and the
inline size of the ranking descriptors (not the allocator-owned ranking heap).

The Linux benchmark used six instruments, eight candidates, 63 training
sessions per fold, and 12 warm-up releases per lifecycle. Across 1/4/36
scenarios, the 315-session workload retained 36 ranking rows and executed 32
training candidates; the 1,323-session workload retained 180 ranking rows and
executed 160 training candidates. Sequential and four-worker execution
produced identical baseline and experiment identities for every tested grid.
In the initial timing sample, the 1,260-evaluation-session, 36-scenario run
used 720 lifecycles and 51,840 warm-up / 272,160 evaluation slot-releases. It
serialized 22,918,682 financial evidence bytes, used about 72 MiB peak RSS,
and took about 1.09 s sequential (0.10 s training, 0.02 s baseline, 0.69 s
additional execution, 0.28 s other evidence processing). The endpoint is
illustrative, not a performance gate. Exact delivered commit and integration
tree identities are verified externally against the PR head and trial merge;
recording those self-identities in this file would change them.

## Reproduce

From the root, run `make test-validation-continuous-sensitivity
test-external-validation-continuous-sensitivity`,
`python3 -B validation/tests/mutate_continuous_sensitivity.py`, and
`make benchmark-validation-continuous-sensitivity`, then the existing offline
regressions, compiled examples and documentation checks. Mutation sources are
written only in a temporary copy and a build failure never counts as detection.

## R1: Integration with the merged authored documentation campaign

Reconciled against `main` `e73e82ca548cf6b2e2ffc56ad778f72ed68d1cfd` (merged PR #59) while
preserving the previously reviewed feature source from `a6553f3344082e3f1e81afbe593a35ea86464576`.
The legacy site map is intentionally not restored. The continuous cost guide
and its compiled example are registered in the authored guide contract and
landing page. The example moved to `docs/example-continuous-sensitivity.md`;
its source comment and final newline match the published Ada fence, and the
output fence matches the existing expected output. The measured-package test
includes both new sensitivity packages. The 10 changed/new authored input
hashes and the manifest hash were recomputed against the composed bytes; the
native/source publication pins and all previous guide registrations remain
unchanged. No production Ada code changes are introduced by reconciliation.
The previous qualification applies only to the original integration tree;
new hosted checks must qualify this merge. The reconciliation environment
cannot run GNAT or the local repository build, so no new local build pass
is claimed.
