# VALIDATION-010 — intraday walk-forward qualification

## Integration

PR 77 merged as `64b4a49391f81202e7115b597c9e477207832d1b`, tree
`e4b3b82e1dde5ad0832cb7262f0be0f901565b69`. Relative to reviewed
`ce86375d74145fa565af8710161a1d8616e0a6fb`, the merge already includes the
Debian timeout change. This branch only adds the new core and outside-tree
consumer to each Ada lane. Debian stays at 20 minutes, Alire at 30.
Implementation `e6c70fb260508719812d0ac06360dce930a054ae`, tree
`e2ab68ab1342f51d4fb0c2fe959cf46694c99263`; enclosing delivery and trial
merge hashes belong in the PR, not this self-referential ledger.

[Guide and compiled example](../intraday-walk-forward.md). The generic child
of Holdouts shares its parent's private executor and v2 encoder, rather than
copying the selection path or introducing an additional financial engine.
The new clock-only planner reuses daily configuration and policy types.
There is no new data provider, endpoint, command or continuous account.

## Independent calculation and simulator results

The first publication ties the second opening, so the buy fills at opening
three. The third publication ties opening four; sale fills at five. The
standalone portfolio check inspects both event sequences and 12 fills.
With a flat start, $10 entry, $10 plus change exit and zero costs, active
profit is the integer sum of changes; cash profit is zero. Break equal
profits in favor of ordinal one. The following dollar results are asserted
against real sweep and test settlements, not manufactured summaries.

| Mode | Train | Active profit | Winner | Train equity | Test | Test equity | Test return |
|---|---|---:|---:|---:|---:|---:|---:|
| Rolling | 1–2 | 8 | 1 | 108 | 3 | 95 | -0.05 |
| Rolling | 2–3 | -3 | 2 | 100 | 4 | 100 | 0 |
| Rolling | 3–4 | -4 | 2 | 100 | 5 | 100 | 0 |
| Rolling | 4–5 | 4 | 1 | 104 | 6 | 98 | -0.02 |
| Expanding | 1–2 | 8 | 1 | 108 | 3 | 95 | -0.05 |
| Expanding | 1–3 | 3 | 1 | 103 | 4 | 101 | 0.01 |
| Expanding | 1–4 | 4 | 1 | 104 | 5 | 103 | 0.03 |
| Expanding | 1–5 | 7 | 1 | 107 | 6 | 98 | -0.02 |

Divide totals by four times $100: rolling tests sum to -7, paired losses
of performance to 19; expanding to -3 and 25. Mean, median, best, worst,
profit fraction, mean degradation are respectively -0.0175, -0.01, 0,
-0.05, 0/4, 0.0475 and -0.0075, -0.005, 0.03, -0.05, 2/4, 0.0625.
Both have worst drawdown 0.05 on both clocks. Frequencies 2/2 versus 4/0;
changes 2/3 versus 0/3 comparable pairs. Each has eight training simulations
and four tests. Requiring $1 training profit removes both middle rolling
winners: ten factories, two tests, zero comparable pairs, no bridged change.

The two-instrument allocation case runs two rolling folds with 60 seconds of
lag, missing openings, stale held marks and $1 commissions. The first test
ends at $117.16363635. A $35 opening in the second causes cash refusal.
Each initial account check inspects balances, positions, pending targets and
mark origins. No equity, funding or pending state is transferred.

## Isolation, budgets and repeatability

- Changed or missing session six preserves all selections and previous fold
  IDs. Changing session three changes the next rolling winner; rolling fold
  four forgets it and expanding fold four retains it. Neither gap-only nor
  unused suffix edits change the fixed fold ID. A split overnight session
  with no bars exercises source warm-up and exact versus one-second-late
  publication. Illegal warm-up targets abort. Failures in the second fold's
  training and testing factories propagate; a new run recovers after each.
- Grid, storage, factory, release and lifecycle counters remain unchanged
  during detached analysis and visits. Empty, excluded and filtered grids
  produce absent aggregates. A callback mutating caller configuration,
  provenance, limits, policy, objectives and filters cannot change the run.
- Exact rolling limits: four folds, 12 evaluations, 12 records, 100 slots
  (4 × (2 × 10 + 5)), per-fold 3/3/25, parallel workspace 10. One short on
  each fails before a factory. Expanding uses 160 slots (10 × 14 + 20);
  159 or final workspace 24 fails up front. Even no candidates costs 60
  rolling slots. Maximum gap input is rejected without overflow.
- First-fold ranking, typed winner and testing outcome match the single
  holdout. The original Case A v2 golden stays
  `cce70e2420a1c93cdd7434033b5b6649beb86c954d2fa5a7302dcfec7261fd01`.
  Rolling run `6c02759eaf6c7dc9edd960ba86fda1e5be91c71a47188514c75a279912314f74`
  and expanding `06b2ef8ab1005847e5721b4677197f1b21fdd4ccf2c4ac979933fa8db6b7b9e1`.
  Sequential, Parallel(1/2/4/32) and capacity-limited rolling identities
  agree. The two-row grid caps native workers at two; larger benchmark
  grids exercise four. SQLite is a test-only admission adapter.

## Linux benchmark

`make benchmark-minute-walk` instruments a disposable checked O2 copy.
Three fresh system GNAT processes per row, median phase milliseconds,
maximum `wait4` RSS (KiB), workers zero for sequential. Planning is a
separate Generate call. Slicing includes both snapshots. Training includes
sweep construction and settlement. Selection includes projection, ranking
and v2 hashing. Test times just the fresh portfolio call, not trace hashing.
Analysis is Describe. These are not additive wall times. Bytes sum inline
reports and analysis Retained_Bytes, not allocator overhead or the vector
header. Slots include the reserved tests. Folds and grids vary separately
to bound runtime. Local measurements are descriptive, not thresholds.

```text
mode folds raw workers plan_ms slice_ms train_ms selection_ms test_ms analysis_ms slots bytes peak_KiB
Rolling 4 64 0 0.0047 0.1133 15.8164 3.8865 0.0359 0.0060 2580 356288 14116
Rolling 4 64 4 0.0048 0.1080 8.6976 3.7998 0.0484 0.0067 2580 356288 14116
Rolling 16 64 0 0.0091 0.4348 63.1503 14.7327 0.1434 0.0095 10320 1425152 14116
Rolling 16 64 4 0.0093 0.5717 30.2730 18.0378 0.2393 0.0091 10320 1425152 14116
Rolling 64 64 0 0.0254 1.7458 237.8525 56.1909 0.6761 0.0220 41280 5700608 14116
Rolling 64 64 4 0.0249 1.8166 112.1440 59.0439 0.7182 0.0206 41280 5700608 14116
Rolling 4 4096 0 0.0049 0.1326 929.8208 206.8750 0.1480 0.0075 163860 21161408 51092
Rolling 4 4096 4 0.0050 0.1168 301.7529 192.9983 0.1328 0.0065 163860 21161408 50572
Expanding 4 64 0 0.0052 0.1775 22.4796 3.5643 0.0340 0.0058 4500 356288 14116
Expanding 4 64 4 0.0045 0.1551 9.7475 3.5058 0.0508 0.0051 4500 356288 14116
Expanding 16 64 0 0.0093 1.2086 184.4613 13.5593 0.1500 0.0087 48720 1425152 14116
Expanding 16 64 4 0.0085 1.1801 58.2078 13.9071 0.1775 0.0084 48720 1425152 14116
Expanding 64 64 0 0.0234 14.8464 2324.2641 52.0016 0.6685 0.0222 686400 5700608 14116
Expanding 64 64 4 0.0238 15.3487 777.0049 54.2409 0.7971 0.0201 686400 5700608 14116
Expanding 4 4096 0 0.0045 0.1582 1186.4203 187.0328 0.1077 0.0066 286740 21161408 50796
Expanding 4 4096 4 0.0047 0.1799 488.8272 214.6303 0.1401 0.0068 286740 21161408 50480
```

At 64 candidates, retained report storage is 89,072 bytes per fold in
both modes; expanding costs more replay work, not more trace storage.
At 4096 rows it reaches 5,290,352 bytes per fold. Do not infer a portable
process limit from these numbers or assume parallel speedup for small runs.

## Reproduction and gates

- `make test-minute-walk test-external-minute-walk`: passed with system
  GNAT 14.2.0 and via `alr -n exec -- make` in a separate build with
  gnat_native 14.2.1 and gprbuild 25.0.1. Both targets exercise checked
  O0 and O2. In each build the Python oracle seeded with 10009 checked
  1,102 valid and 498 invalid schedules. It uses varying release counts,
  integer profits, sorted eligible ordinals and Python statistics; it does
  not call the planner to derive expected boundaries. A separate 250-case
  comparison produced byte-identical streams across all four binaries.
- `alr -n exec -- make test-minute-walk-sqlite`: memory and SQLite agreed
  on both complete IDs and expected financial output at O0 and O2. Plain
  system GPR paths lacked Sparrow; storage-dependent checks were run in
  Alire instead. No dependency was added to the validation project.
- `make mutate-minute-walk`: ten individually compiled faults, each detected
  by its required assertion with clean restoration controls. Faults changed
  publication equality, full-source leakage, rolling movement, last-ranked
  selection (caught by the first account settlement), test capital, absent
  mean, workload reservation, objective evidence, mean and adjacency.
- Regression passes: minute replay, strategies, backtest, portfolio,
  account, allocation, performance and optimization including the SQLite
  paths via Alire; minute optimization core, parallel and analysis with
  external consumers, daily validation and its external consumer, single
  minute holdout and its external consumer, and 30 compiled examples.
  Existing minute analysis checked 1,200 scenarios; sweep admission checked
  2,044 memory/SQLite cases per optimization level. Holdout Case A/B and
  200 chronological perturbations passed with unchanged expectations.
- GNATdoc 26.0.0 (20260415): `make test-docs docs-guard docs-check
  docs-inventory`, `alr -n exec -- make docs-coverage` and `make docs-browser`
  passed. 113 documentation tests, 109 measured packages, zero coverage
  gaps, 70 guides and 35 highlighted blocks. Inventory tests require both
  new specifications. Source-pin adoption newly authorizes
  `docs/intraday-walk-forward.md` and `examples/ada/example_minute_walk.adb`;
  changed inputs are `docs/index.html`, `docs/architecture.md` and
  `docs/intraday-validation.md`. No new publication of measured Ada sources.

The oracle covers the two fixed rules, not arbitrary strategy code. The
account and lag cases are focused Ada fixtures. No security boundary prevents
callbacks from consulting external state. Repeated optimization can bias
research; these independently funded metrics do not estimate continuous
capital performance or future returns.
