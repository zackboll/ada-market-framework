# MARKET-DOC-018A — Internal documentation standard, private units and private parts

First part of MARKET-DOC-018 (internal implementation documentation).
Defines a lightweight internal documentation standard, separate from public
API coverage, and applies it to every private unit of the measured
projects and to every private-part declaration that GNATdoc reports there,
except those of `Market.Backtest.Portfolios`. The comments record
invariants, numerical methods, ownership, transaction and locking
assumptions, error recovery and the reasons behind non-obvious choices.
Ada changes are comments only. Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-018a-internal-documentation-standard-private-units-and-private-parts).

## Identities

| Item | Value |
| --- | --- |
| Branch | `docs/market-doc-018-internals` |
| Parent (stack position 9) | `docs/market-doc-017b-terminals` at `b590cef72d30339a699264de296d45904b388396` |
| GNATdoc, enhancer, Sparrow | 26.0.0, 0.1.9 and 1.0.0, unchanged |
| Final commit and tree | Recorded in the PR, with hosted CI |

## Standard

`docs/documentation-standard.md` gains
[Internal implementation documentation](../documentation-standard.md#internal-implementation-documentation):
the topics a maintainer needs (invariants, algorithms, state transitions,
ownership, transactions and atomicity, concurrency, design decisions, error
recovery and ordering, performance), the rule to explain why rather than
translate code, where comments go, and that annotation-only changes must
pass `make docs-tokens`. GNATdoc's private warnings are reported as an
indicator and are not gated. `make docs-guard` lists the standard for
independent review.

## Scope

| Unit | Kind | Warnings before → after |
| --- | --- | --- |
| `Market.Filesystem.Native` | private unit | 34 → 0 |
| `Market.Indicators.Rolling` | private unit | 28 → 0 |
| `Market.Indicators.Smoothing` | private unit | 20 → 0 |
| `Alpaca.HTTPS_Credentials` | private unit | 23 → 0 |
| `Alpaca.HTTPS_Destination` | private unit | 6 → 0 |
| `Market.Storage.SQLite.Exact`, `.Schema`, `.Files` | private units | 14, 13, 6 → 0 |
| `Market.Indicators` | private part | 23 → 0 |
| `Market.Backtest` | private part | 6 → 0 |
| `Market.Strategies`, `Market.Replay`, `Market.Storage.SQLite`, `Alpaca.Datasets` | private parts | 2 each → 0 |
| `Market.Backtest.Portfolios` | private part | 11, deferred |

Totals in the coverage build: private-unit warnings 144 → 0, private-part
warnings 48 → 11. The publication build (`market_framework`,
`market_indicators`) now reports no warnings at all. Public coverage is
unchanged: 54 packages, 508 declarations, 1114 elements, 0 gaps.
`docs/api-documentation.md` gives the new counts.

`Market.Backtest.Portfolios` is deferred because open pull request #38
(PORTFOLIO-001) changes its specification and body; documenting it now
would compete with that change ("If a feature agent is developing a package
concurrently, coordinate or defer that package").

Privacy boundary: only source code, tests and guides were read. The
credential unit is documented from its code; no credential, environment
value, local path or dataset was read or written.

## What is documented

| Unit | Topics |
| --- | --- |
| `Market.Filesystem.Native` | Which operations follow symbolic links; non-atomic inspect-then-act and the no-replace creation rules; fixed error messages that never carry `errno` text or paths; the C bounds; `ENOENT` as the only "missing"; mode repair without touching the umask; `RENAME_NOREPLACE`. |
| `Market.Indicators.Rolling` | Exact integer window sums (no drift); compute-then-`Push` ordering that leaves state unchanged on exceptions; the centered variance that avoids cancellation; buffer ownership. |
| `Market.Indicators.Smoothing` | Seeding with the simple average, the recurrence, Kahan compensation and its sign convention; why callers push into a copy; reliance on unreassociated floating-point arithmetic. |
| `Market.Indicators` (private part) | Stream identity and ordering checks, textual timestamp order, overflow to infinities or NaN and its detection, exact price units. |
| `Alpaca.HTTPS_Credentials` | One immutable snapshot per client; exact substring checks and their limits; one percent-decoding pass; `SSLKEYLOGFILE` refusal; buffers not erased (finding 2). |
| `Alpaca.HTTPS_Destination` | Production endpoint and trust store, and the test body replacement. |
| `Market.Storage.SQLite.Exact` | Integer coefficients for exact round trips; range-only checks on read. |
| `Market.Storage.SQLite.Schema` | Exact-text schema validation, so any statement edit needs a new version; `CHECK` and `UNIQUE` roles; the duplicated `application_id` literal. |
| `Market.Storage.SQLite.Files` | Private-path and WAL rules, the hot-journal exception, the concurrent-creator rule, and why the header is read in a forked child (POSIX record locks). |
| Other private parts | The poisoned decision set of `Market.Strategies`; replay snapshots attached only when complete and batches that never look valid after a failed `Advance`; backtest configuration checks and result layout; rollback on finalization of SQLite connections; cleanup of unpublished Alpaca runs. |

Every statement was checked against the bodies (Ada and C), their callers
and the tests.

## Findings

1. **Tag-only comments are not descriptions.** GNATdoc 26.0.0 still
   reported an entity as undocumented when its comment consisted only of
   `@param`/`@return` tags. Each now starts with a sentence, as the public
   standard already requires ("Write the description first, then the
   tags").
2. **Credential buffers are not erased.** `Alpaca.HTTPS_Credentials.Snapshot`
   is limited but not controlled, so the key and secret stay in memory until
   it is overwritten, and the header strings are built as temporaries. This
   is now documented; zeroizing would be a hardening change to the provider.
3. **`Market.Backtest.Portfolios` is deferred** while PR #38 changes it (11
   private-part warnings remain, all there).
4. **GNATdoc's private-part warnings are not a complete inventory.**
   (Found during the current-main reconciliation.) GNATdoc 26.0.0 does not
   warn about undocumented types and subtypes in a private part, including
   the full declarations of private types and their components, so a
   warning count of 0 does not mean every private declaration has a
   comment. A lexical scan of the measured specifications on the
   integrated tree finds 53 private-part declarations without a comment or
   with unnamed elements, in 22 files: 30 in the portfolio, strategy
   runner, allocation and optimization packages (MARKET-DOC-018C) and 23
   older declarations in 17 files, among them the indicator `State`
   records, `Market.Bars.Bar`,
   `Market.Collection.Session_Calendar`, the Alpaca request, JSON,
   collector and HTTPS client types, `Market.Data_Access.Exports.Dataset`
   and the reference strategies (MARKET-DOC-018D).

## Qualification

Recorded in the PR. Locally: the documentation targets as in the workflow,
coverage under `alr exec` with the isolated settings of MARKET-DOC-013,
`make docs-tokens` and `make docs-guard` against the parent branch, and the
functional suites of the annotated components under `alr exec`.

## Limitations

- Bodies are not covered beyond what the specification comments explain;
  MARKET-DOC-018B covers complex implementation bodies, and
  MARKET-DOC-018C `Market.Backtest.Portfolios`.
- Private types and subtypes that GNATdoc does not report were not all
  reviewed (finding 4); MARKET-DOC-018C and 018D cover them.
- Only private parts and private units in the measured projects produce
  GNATdoc warnings; application-internal units are reviewed, not counted.

## Current-main reconciliation

PR #38 (PORTFOLIO-001) merged before this candidate, followed by
PORTFOLIO-002 (#43), OPTIMIZATION-001 (#44) and MARKET-DOC-011R1, and `main`
reached `ead7284`. The parent was reconciled with that main and opened as
PR #47. This candidate merges the reconciled parent (`b7fe358`) into the
prepared branch (`c83acc6`) with a merge commit, so no prepared commit is
rewritten. The campaign ledger and the warning-count paragraph were
resolved by hand.

Measured on the integrated tree: 58 packages, 0 gaps; warnings 0 public,
0 private-unit, 11 private-part and 8 package-renaming lines. The private
parts and private units added by main (`Market.Backtest.Sizing`,
`Market.Backtest.Allocation`, `Market.Optimization` and
`Market.Optimization.Sweeps`) produce no warning, and all 11 private-part
warnings are still in `Market.Backtest.Portfolios`. With PR #38 merged,
that package is no longer blocked: MARKET-DOC-018C documents its current
private part.

OPTIMIZATION-001 added a `Digest` component to the private
`Market.Replay.Snapshot_Data` record (the content digest is now computed
once by `Admit`). The merge kept this task's record comment, whose field
list did not name the new component; a follow-up comment-only commit adds
it. GNATdoc does not warn about undocumented components of a private
record that has a description, so only review finds such omissions.
Commit, tree and hosted CI identities are in the PR.

Main then advanced to `466c314` with OPTIMIZATION-002 (#49), which adds an
execution policy to the private part of `Market.Optimization` and a
component to `Market.Optimization.Sweeps.Experiment`. The parent merged it
without conflict, and this branch merges the parent again. Remeasured:
private-unit warnings 0, private-part 11 (all in
`Market.Backtest.Portfolios`); the lexical scan of finding 4 now counts 53
declarations (30 for MARKET-DOC-018C).

Main then advanced to `14e7fe6` with OPTIMIZATION-003 (#51), which adds
`Market.Optimization.Analysis` with ten uncommented private declarations
and adds `Fields` and `Axis_List` to the private part of
`Market.Optimization.Sweeps`. The parent merged it, and this branch merges
the parent again, resolving only the warning-count paragraph. Remeasured:
60 packages, 0 gaps; private-unit warnings 0, private-part 11 (all in
`Market.Backtest.Portfolios`); the lexical scan of finding 4 now counts 65
declarations in 23 files (42 for MARKET-DOC-018C).
