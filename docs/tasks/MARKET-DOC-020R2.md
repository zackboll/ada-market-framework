# MARKET-DOC-020R2 — Validation implementation comments and VALIDATION-004 review

Two follow-ups of [MARKET-DOC-020R1](MARKET-DOC-020R1.md) and
[MARKET-DOC-024](MARKET-DOC-024.md) waited for VALIDATION-003 (#55): the
walk-forward body comments and the `Market.Validation` package description.
#55 and VALIDATION-004 (#57) have merged, so both are written against the
merged code, and the documentation VALIDATION-004 added was reviewed for
accuracy. Only comments and Markdown changed in production sources (`make
docs-tokens`: every changed `.ads`/`.adb` under `backtest/` and
`validation/` has unchanged code tokens). Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-campaign-005).

## Walk-forward and training bodies

VALIDATION-003 moved ranking and selection evidence into the private package
`Market.Validation.Training`. The four invariants recorded by 020R1 still
hold and are now annotated where they are implemented:

| Where | Comment |
| --- | --- |
| `Walk_Forward` `Execute` | Shared by `Run_Fixed` and `Run_Account`, which differ only in the strategy class their factory builds. |
| Preflight | Policy, configuration and every fold's workload are checked before any factory, sweep or simulation runs; each fold costs up to `Raw + 1` evaluations and retained rows; testing work includes warm-up releases. `Charge_Work` divides to avoid overflow. |
| `Run_Fold` declarations | Elaboration order: training slice, sweep, ranking, evidence and winner are complete before any testing bar is copied; the sweep's budget is exactly what preflight charged. A fold without an eligible candidate is reported and runs no test. A testing failure names fold and candidate and leaves the extended return. |
| The extended return | Folds run sequentially, each releasing its sweep and test run before the next; no partial result reaches the caller; `Data` index I is fold ordinal I. |
| `Training.Policy_Hash` | Ranking an empty set applies a real ranking's checks, so an invalid policy fails before training. |
| `Training.Selection.Rank` | A row count other than `Raw` means an unstable `Shape` callback. |
| `Training.Selection.Evidence` | What the v1 evidence commits to (training window only, sweep result, policy, every candidate's status and metrics, ranked order) and that its fields are versioned. |

The `Market.Validation` description now names all five parts (windows,
walk-forward, continuous capital, benchmarks, cost sensitivity) and the
analysis children.

## VALIDATION-004 review

A separate read-only review pass read `Market.Backtest.Benchmarks`,
`Market.Backtest.Performance.Relative`, `Market.Validation.Benchmarks`, the
benchmark guide and its example against the code and found no contradiction
but nine gaps. Each was checked against the bodies:

| # | Finding | Verdict | Change |
| --- | --- | --- | --- |
| 1 | `Relative.Report`: when the statistics are available is not stated | Confirmed: at least one release, no undefined period, finite result; sample moments need two releases; correlation, beta, information ratio and captures have their own conditions | Report description and the affected components |
| 2 | `Terminal_Wealth` and `Relative_Return` are absent when the final benchmark equity is zero | Confirmed | Both components and the guide |
| 3 | `Benchmarks.Compare` funds both curves at the first evaluation opening, or at the sentinel `0001-01-01T00:00:00Z` with no evaluation release, which then labels the drawdown endpoints | Confirmed | `Compare` description, a body comment on the sentinel, the guide |
| 4 | The benchmark sign counts include only releases with both returns defined | Confirmed | Three components |
| 5 | `Either_Stale` counts releases, not valuations | Confirmed | Component and guide |
| 6 | `Relative.Analyze` also raises `Invalid_Series` for nonpositive capital | Confirmed (through `Performance.Analyze`); annualization mismatch was already documented | Exception text |
| 7 | `Timings.Alignment` wording | Accurate as written | None |
| 8 | The benchmark example guide's introduction is split into three paragraphs by stray blank lines | Confirmed | Rejoined |
| 9 | Unexplained implementation details: the baseline sentinel, the ordering of the recovery test in the relative drawdown, the fold contiguity check in `Validation.Benchmarks` | Confirmed | Three body comments |

## Verification

`make docs-tokens` (comment-only production changes), `make docs-coverage`
(74 packages, 836 declarations and 2,185 elements, 0 gaps), `make
docs-inventory` (113 specifications and 181 bodies classified) and `make
docs-guard`.

## VALIDATION-005 reconciliation

Main advanced to `fbe78d718c13f3e29bd3e260d67128080c0a9b2c` with PR #58.
Its hosted documentation run reported 79 measured packages, 903 declarations,
2,396 elements, zero gaps, and 118 specifications and 189 bodies classified.
Those figures are main-side qualification, not a rerun of this consolidated
candidate. The authored delivery preserves the statistical robustness guide,
example, benchmark additions and new functional checks. Fresh integrated CI
must confirm the final coverage and publication counts.
