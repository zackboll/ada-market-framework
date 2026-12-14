# MARKET-DOC-018B — Complex implementation bodies

Second part of MARKET-DOC-018 (internal implementation documentation).
Applies the [internal documentation standard](../documentation-standard.md#internal-implementation-documentation)
of MARKET-DOC-018A to the production bodies whose correctness depends most
on reasoning that the code does not state: concurrency, admission order,
transactions, budgets and validation strategy. Ada changes are comments
only. The token check needed a lexer fix to read these bodies (finding 1).
Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-018b-complex-implementation-bodies).

## Identities

| Item | Value |
| --- | --- |
| Branch | `docs/market-doc-018b-bodies` |
| Parent (stack position 10) | `docs/market-doc-018-internals` at `c83acc65bbd91a0722f88afe1e40b6d9cbca54ae` |
| GNATdoc, enhancer, Sparrow | 26.0.0, 0.1.9 and 1.0.0, unchanged |
| Final commit and tree | Recorded in the PR, with hosted CI |

## Selection

Production bodies were ranked by size and comment density (for example
`market-data_access-coordinator.adb`, 868 lines with 5 comment lines). The
selected bodies hold shared state, transactions, process supervision or the
causal and verification guarantees of the research pipeline:

| Body | What the comments explain |
| --- | --- |
| `Market.Data_Access.Coordinator` | No I/O inside the protected object; replies validated into copies and stored only after all checks pass; identity by canonical encoding; the ledger consulted before occupancy so retries are idempotent; how remaining gaps are accounted per window; budgets enforced at stage boundaries, with a worst-case attempt reservation; the work order in `Take` during shutdown; why unverifiable collection replies mean "outcome unknown"; the export checks completed before write admission; the per-window steps of a batch. |
| `Market.Data_Access.Service` | One task and one worker; polling that keeps status and `busy` answers available; the owner connection; staging owned by the worker and publication by the service; the `reply` file; the capacity, deadline and shutdown checks before publication; admission order; the startup order of the state lock (inherited by workers, so the rate ledger stays single-writer), stale staging, the socket lock and the credential check. |
| `Market.Storage.SQLite` | Every connection setting verified (version, no WAL, `trusted_schema`, foreign keys, in-memory temporary data, busy timeout); re-validation after reconnecting as a writer; the `BEGIN IMMEDIATE` import transaction, the digest check, exact read-back comparison and rollback. |
| `Market.Collection` (planner) | Binary search on strictly increasing labels; bounded presence queries that detect overflow; the planning order: deferral of unreleased sessions, deterministic series order and window splitting that fits one collection request. |
| `Market.Replay` | The cutoff rule for scheduled sessions; the linear merge of each ordered stream with the schedule, why a count proves complete coverage, and overflow detection. |
| `Market.Backtest` | The causal order per session (fill pending targets at the opening, then decide, then stage) and why the redundant checks raise `Execution_Failure`. |
| `Alpaca.Storage_Import` | Verification by reconstruction: inventory, hashes, re-validated request, re-decoded pages with unique continuation tokens, and a CSV that must equal the rebuilt bars. |
| `Market.Backtest.Performance` | The day ordinal; exact constant-return detection (why a constant series must not get a floating-point deviation and a spurious Sharpe ratio); exact drawdown selection and which peak and trough times are reported; Welford's variance update. |
| `Market.Backtest.Money` | The rounding precondition and the overflow-free tie comparison in `Round`. |
| `Market.Data_Access.Rate` | Why a stamp more than 121 s ahead makes the ledger malformed (the worker's latest reservation is 120.001 s ahead). |
| `Market.Web.Server` | What the exact `Host` and `Origin` checks refuse, the single body framing accepted, and why an over-budget response becomes a 500 error with nothing of the oversized body sent. |
| `Alpaca.Datasets` | Why the path length check covers every run file, who removes the temporary directory if recording it fails, and where the final run name comes from. |
| `Market.Data_Access.Worker` | A reservation that counts against the rate limit although its request was never sent; when `Hard_End` is taken relative to the watchdog. |
| `Alpaca.Sync` | How an `Alpaca.Error` is attributed to a step, why the window check runs in the import callback, and the arithmetic of the recount after publication. |
| `Market.Bars` | Why decimals are checked before `'Value`. |
| `Market.Web.Server.History.Collection`, `Market.Web.Server.Research` | The task-master ordering: leaving the block waits for the work task, so `Shutdown` or `Close` is called on every path; the startup database check and the release of an unacknowledged result. |

Reviewed without changes: the indicator bodies, `Research_Config`,
`Research_Report` and `Market.Web.Server.History` already explain their
non-obvious numerics and concurrency. The specifications of
`Research_Jobs`, `Alpaca.Datasets` and the worker already state the
ownership and lifecycle rules, so the bodies do not repeat them.

`Market.Backtest.Portfolios` stays deferred while PR #38 (PORTFOLIO-001)
changes it, and so does `Market.Strategies.Runner`, which that PR also
changes.

## Findings

1. **The token check could not read two bodies.** `make docs-tokens` lexed
   a tick after a reserved word as an attribute tick, so `Ch in '!' .. '~'`
   (`alpaca-storage_import.adb`) and `when '"'`
   (`market-data_access-protocol.adb`) failed with "unsupported character".
   In 22 other bodies the same literals lexed as three tokens, consistently
   on both sides of a comparison. `docs/gnatdoc/ada_specs.py` now treats
   reserved words except `all` (as in `X.all'Access`) as not starting an
   attribute, and a unit test covers both cases. All 222 tracked Ada files
   now lex; no specification's token stream changed, so the guard,
   coverage and inventory results are unaffected.
2. **Budgets are checked only at stage boundaries.** A synchronization
   batch can end up to one stage after its time budget, because a running
   collection or import is not interrupted. This is now documented; it is
   not a defect in itself.

## Qualification

Recorded in the PR. Locally: the documentation targets as in the workflow
(including `make test-docs` with the new lexer test), `make docs-tokens`
and `make docs-guard` against the parent branch, and the functional suites
of the annotated components under `alr exec`.

## Limitations

- Other bodies, including the HTTP server, research and history
  compositions and the Alpaca collector, keep their existing comments; their
  specifications were documented in MARKET-DOC-014 to 017B.
- `Market.Backtest.Portfolios` and `Market.Strategies.Runner` wait for
  PR #38.

## Current-main reconciliation

PR #38 (PORTFOLIO-001), PORTFOLIO-002 (#43), OPTIMIZATION-001 (#44) and
MARKET-DOC-011R1 have merged, and `main` reached `ead7284`. The parent was
reconciled with that main and opened as PR #48. This candidate merges the
reconciled parent (`2767ddc`) into the prepared branch (`daf8235`) with a
merge commit, so no prepared commit is rewritten; only the campaign ledger
needed a manual resolution. None of the 17 annotated bodies changed on
main except `Market.Replay`, where OPTIMIZATION-001 now computes the
content digest once in `Admit` and stores it; that change merged without
conflict beside this task's comments, none of which describes the digest.
The lexer fix still holds: all 243 tracked Ada files on the integrated
tree lex. With PR #38 merged, `Market.Backtest.Portfolios` and
`Market.Strategies.Runner` are no longer blocked; MARKET-DOC-018C
documents their current form and reviews the new sizing, allocation and
optimization bodies. Commit, tree and hosted CI identities are in the PR.

Main then advanced to `466c314` with OPTIMIZATION-002 (#49), which changes
none of the annotated bodies. The parent merged it without conflict, and
this branch merges the parent again. This task's pull request is #50.

Main then advanced to `14e7fe6` with OPTIMIZATION-003 (#51), which also
changes none of the annotated bodies. The parent merged it, and this branch
merges the parent again without conflict.
