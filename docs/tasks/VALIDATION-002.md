# VALIDATION-002 — Transaction cost and execution sensitivity

## Base and design audit

- Refreshed `origin/main`: `b1de501d55a0a81ae141f93ecc27ae8aba9af59d`
  (merge of PR #53); tree `f8ecd44c5f4864c2af25f6f25bd251f94de54364`.
  The initial checkout was `3616d7d330d3c27d40dfdbb68ea375ed74f43f0d`,
  with the same tree and no working changes.
- The only other open PR during the audit was documentation campaign #52
  (head `0f46fcd9e1be594da6908f0e834bed0d798a31a7` when audited).
  Relevant overlap: optimization sweep comments, documentation scope and
  documentation inventory tests. A local trial merge exposed two conflicts
  where helper bodies met the campaign's new comments. The helper bodies now
  sit at the end so the campaign comments retain their attachment. The
  subsequent combined trial merge completed without conflicts.
  PR #52 is not included in the delivered history; requalify if the base changes.
- Clean base export: `test-validation` and `test-external-validation` passed.
  The first attempt in the original checkout mixed build artifacts from
  different toolchains (PIE link errors). The default `gnatdoc` on `PATH`
  lacked the pinned build suffix; measurements use the Alire release
  `GNATdoc 26.0.0 (20260415)` explicitly.
- Use `market_validation.gpr` with no new dependencies. Scenario settings
  use the exact portfolio fee and rate types. Replay, fills, warm-up,
  accounting, optional analytics and trace encoding use the original engines.
  The only optimization changes expose the existing canonical assumption,
  schedule and typed parameter encodings without changing their formats.
- Preserve the owned baseline validation and ranking, reuse baseline test
  summaries and run only frozen winners under nonbaseline costs. Sequential
  stress runs discard full traces after digesting them. Per-row/report
  identities and comparison semantics are specified in the
  [cost sensitivity guide](../cost-sensitivity.md).

The review request records the exact delivered HEAD, committed tree and
GitHub trial merge commit/tree. A file in the same commit cannot embed its
own content-addressed commit or tree ID without changing it.

## Independent financial and chronological oracles

For one share acquired at an admitted open of $10.00000001 and sold at
$10.40000001, zero-cost P&L is $0.40000000. At $0.25 fixed, 5 bp proportional
and 5 bp adverse slippage, independently applying decimal ceiling on the
buy, floor on the sell and ties-to-even on fee quanta gives:

| Quantity | Exact USD |
| --- | ---: |
| Buy notional | 10.00500002 |
| Sell notional | 10.39480000 |
| Buy / sell fees (individually) | 0.25500250 / 0.25519740 |
| Actual total commission | 0.51019990 |
| Modeled slippage | 0.01020002 |
| P&L / final equity | −0.12039992 / 19.87960008 |
| Scenario minus baseline equity | −0.52039992 |

A $0.20 flat fee gives exact break-even. With only 5 bp proportional fee,
the explicitly nonzero baseline pays $0.01020000 and earns $0.38980000.
On the losing fixture, zero, $0.20 and $1 fixed give −$0.60, −$1.00 and
$0.00. The last scenario defers the purchase and pays nothing; the
account-aware factory instead buys a smaller fraction for $9.40000001 and
pays $2.00 for its two fills. Missing-open, deferred and unresolved counts
are checked separately. The tests compare zero-cost output to the direct
engine trace, and check widening at opposite `Money.Amount` endpoints.

In the three-fold rolling fixture, selected parameters are `1, 2, 1`.
The combined scenario gives `−1.11940017, 0.00000000, −0.12039992` USD,
including two folds where wrongly reselecting on stress could choose cash.
All scenarios preserve the fold parameter/replay/schedule IDs. Changing
later observations changes the held-out trace, not earlier selection evidence.
Four scenarios charge 6 training evaluations, 3 baseline tests, 9 additional
simulations, 84 slot releases and 21 retained rows. Factory counters agree;
one-less evaluation, release and row budgets fail before factory invocation.
An empty grid preserves three explicit no-winner folds and still charges 72
releases. Optional metrics remain absent where unavailable. A failing stress
invokes `Finish (Failed)`, finalizes its owned resource and publishes no report.

Serial/parallel and repeated training produce identical chronological
identities in both factory modes. Regression digests (pinned toolchain):

- Standalone: `29ca639acab7e3d7e0db4391e17d233ce0ac94d769b5c4da09a6ec326abe0dd1`.
- Chronological: `d0539d584f6aecec19cdebdb761f88658e64a0c7a3671955c146270dc5be9b8f`.

The disposable mutation harness compiled and rejected all four controls:
hypothetical fee deduction without simulating and double application of
slippage (combined financial oracle); held-out reselection (frozen-winner
P&L oracle); and strategy instance reuse (fresh-state check on initialization).

## Benchmark

Pinned Alire GNAT 14.2.1 / GPRbuild 25.0.1, Linux, optimized build. Times
are measurements, not acceptance thresholds. Each mode executed 24 baseline
held-out tests in addition to the shown training and stress counts.

| Mode | Scenarios × folds | Training | Stress | Slot releases | Training s | Stress s | Total s | Evaluations/s | Peak RSS KiB |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Baseline only | 1 × 24 | 576 | 0 | 16,272 | 0.0499 | 0 | 0.0586 | 10,241 | 12,152 |
| Sequential | 36 × 24 | 576 | 840 | 21,312 | 0.0496 | 0.0204 | 0.0792 | 18,191 | 11,660 |
| Parallel training (4) | 36 × 24 | 576 | 840 | 21,312 | 0.0225 | 0.0208 | 0.0532 | 27,086 | 12,152 |

Baseline identity agreed across all three modes:
`3bd91df97c0d6008acaf87c095838d5e5188012abfb355c100af0dc455b500d0`.
Full sequential and parallel result identity:
`2844867618514899583a4d068d321e8f7b3a955e67556b3b7d8f189eccf7be48`.
Additional scenarios add no training work.

## Regression and documentation

- Local pinned-toolchain matrix: core, indicators, replay and replay SQLite,
  strategy interfaces and reference strategies, backtest and portfolio
  sizing/allocation, optimization including worker fault and identity tests,
  validation, sensitivity, external Ada consumers, CLI and research terminal,
  examples, SQLite/storage/sync, HTTP/history/indicator web, filesystem, TLS,
  synthetic data-access and export/import. Chromium suites: 2 frontend,
  6 history, 10 collection, 2 synchronization and 1 research. Initial
  example-output failures were a missing final newline; both example targets
  and the external sensitivity consumer passed on rerun. Initial benchmark
  lacked `/usr/bin/time`; the final runner uses the Python resource module.
- `test-docs`: 76 tests; `docs-guard`: no regression;
  `docs-check`: byte-identical regeneration; `docs-inventory`: 105 specs;
  `docs-coverage`: 56 measured/published units, zero gaps, zero baseline additions.
- Existing financial trace, example and experiment identity fixtures were not
  edited. No CLI/HTTP/GUI behavior changed, no private service or actual market
  data was used, and no real-world execution claims are made.
- Hosted CI and independent ChatGPT review are delivery checks; see the PR
  for their status against the exact review commit. No self-approval, merge or
  auto-merge is requested.