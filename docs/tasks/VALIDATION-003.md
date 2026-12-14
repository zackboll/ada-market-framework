# VALIDATION-003 qualification ledger

## Source and integration

- Audited base: `8ff2e936479c5e8e82ae1202d5a414790ef3d2f2`, tree
  `3205a57ce0339f53ad52bd916bdc7076882c4a5c`. PR #54 is that merge;
  documentation PR #52 merged as `26c9e058ace29f6e7dddc5faa38f303ae0c5774b`.
  GitHub reported no other open PRs at the audit or the subsequent base check.
- Implementation and regression evidence commit:
  `d85b7527bdbe2ce64d1a55766744dc959a00a37f`, tree
  `7ef1c06ad91fb576bdc544cc9294bb3b780dc786`. Its local trial merge with the
  audited base produced the identical tree. The delivery PR records the exact
  later ledger-bearing HEAD and trial-merge tree and their check results;
  this file cannot contain its own Git object ID.
- Baseline replay, SQLite replay, strategy, portfolio, optimization, validation,
  sensitivity and external validation checks passed. The baseline docs tests,
  guard, site build and inventory passed after selecting the pinned GNATdoc
  executable (the separate executable on `PATH` failed the version gate).

## Design and public surface

`Continuous` and its `Analysis` child are consumer APIs in `market_validation.gpr`.
`Backtest.Portfolios.Segmented` is a synchronous execution adapter; it does not
expose a mutable ledger. A private portfolio driver interface keeps a single
allocation, settlement and valuation implementation. The existing runner
continues to own decision validation and Start/Finish cleanup. The segmented
driver uses folded replay slices only for lifecycle progression and routes only
evaluation to the ledger. A private `Validation.Training` package extracts the
unchanged VALIDATION-001 ranking and evidence encoder. This avoids a redundant
held-out run for selection and changes no legacy financial identity format.

## Exact and chronological oracles

- Compounding: ten shares acquired at $10 with $100 original cash; the first
  fold marks them at $11 and the second at $12.10. The outgoing sell is canceled;
  no repurchase occurs. The new strategy sizes its target from the real $110
  account, while independent fold two can fund only $100 at its own opening.
  Both rolling and expanding reach $121, versus $110 for independent fold two.
- Two-instrument fee/slippage oracle: four shares bought at $10.10 plus $1
  commission leave $58.60 and $41.40 basis. At the boundary an outstanding sell
  and buy are retired; the missing first opening carries the $18 mark. Later,
  two shares sell at $11.88 less $1 commission, releasing $20.70 basis; realized
  profit is $2.06. Final cash is $81.36, two retained shares are worth $18, and
  unrealized loss is $2.70. Total equity is $99.36 with $2 fees, $0.64 slippage,
  $40.40 gross buys and $23.76 gross sells. Fold changes $30.60 and −$31.24 sum
  to −$0.64. Drawdown is `$41.24 / $138.60` with the peak in fold one and the
  trough in fold two. The test checks every scheduled valuation and every
  opening disposition, not only the final balance.
- Exact timestamps, stale-mark provenance, next-open target origins, the full
  evaluation sequence, cash-only warm-up, late-data and opening perturbations,
  fixed holdout equivalence, uninterrupted cash-strategy equivalence and result
  ownership after replay finalization are exercised. A sub-quantum mark test
  gives exact zero fold entry and verifies unavailable fold return and risk
  metrics, then recovers to one monetary quantum.
- Factory, Start, warm-up, illegal warm-up target, evaluation, training and
  Finish failures are exercised. The simultaneous callback and cleanup failure
  must name the processing exception without private text. Geometry and record
  ceilings reject before factory calls; empty grid and filtered fold two fail
  closed. This does not inject every possible allocation or analytics failure;
  shared portfolio/performance tests cover those components separately.
- Deterministic test-run identity:
  `6ff9d7629a21cc4894b0c645fe8294ff886b1a8824262149c4a5df8a49dbcf0e`;
  exact financial trace:
  `574ed6e889cfa665637edda46a7cc8713e36bd859a8094e1ee2ac2f4681bb66a`.
  Parallel training equals sequential for both, and independent validation
  returns identical training-selection evidence on the same windows.

## Deliberate mutation controls

`python3 -B validation/tests/mutate_continuous.py` ran on tracked sources copied
to a temporary directory. The unmodified control passed. Each mutation below
compiled and failed at runtime; no mutant source remains in the delivered tree.

| Mutation | Compiled | Evidence of runtime detection |
| --- | --- | --- |
| Reset cash at boundary | Yes | Accounting invariant at first new-fold valuation |
| Reset basis only | Yes | Weighted-average account identity at first new-fold valuation |
| Keep obsolete targets | Yes | First evaluation callback's carried-state assertion |
| Forward warm-up to the live ledger | Yes | Live replay schedule/phase invariant |
| Rank held-out instead of training returns | Yes | Held-out close perturbation changes prior selection evidence |
| Restrict drawdown analysis to last fold | Yes | Cross-fold peak, trough and magnitude assertion |

## Benchmark

Debian Linux x86-64, kernel `6.12.121+deb13-amd64`, GNAT 14.2.0, default
assertion-enabled build, single bounded synthetic workload per policy. 300
historical sessions, 6 instruments, 240 evaluation sessions, 12 folds, 192
training candidate runs, 96 warm-up releases. Both retained exact traces encode
100,969 bytes (serialized financial report size, not heap size or ranking bytes).

| Policy | Selection wall s | Evaluation wall s | Ada run s | Process wall s | Peak RSS KiB | Training runs/s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Sequential | 0.272 | 0.016 | 0.290 | 0.323 | 11900 | 706 |
| Four training workers | 0.194 | 0.012 | 0.209 | 0.236 | 11352 | 987 |

Both produced exact trace
`6b4dcb3b222e4e2617da06045dfa80b485e0b3c62fbfe694c5b1ac6b8573a71d` and
run identity `6a937c1c01097241b31e6eacbdb40127cd1016e52fc65869c9b11b8f10850dee`.
No speedup or RSS threshold is implied.

## Local checks, hosted checks and review

- Existing exact portfolio vectors and all 5,009 legacy trace bytes matched
  the independent Python oracle. No existing canonical fixtures changed.
- Documentation: 83 tests passed; guard checked 18 declarations with zero
  accepted gaps. Pinned GNATdoc site verified 10 packages, 34 files, 730 links,
  99 search records and byte-identical regeneration. Inventory classified
  110 specifications and 176 bodies. Alire/Sparrow coverage measured 71 packages
  with zero gaps. The compiled example is linked from the new feature guide,
  existing validation and architecture guides and README; portfolio and cost
  sensitivity guides distinguish the two modes.
- Applicable Ada, external-consumer, CLI, HTTP and browser targets are part of
  the local qualification run; the delivery PR records its exit status, hosted
  results and trial merge identity. No authenticated or live market access was
  used. No proprietary strategy, new service or CLI was introduced.
- The demonstration and local benchmark are invented and not performance or
  profitability claims about a market. Hosted timing is not qualified. Do not
  self-approve, merge or enable auto-merge. Request independent ChatGPT
  technical review against the exact delivered HEAD on the PR.