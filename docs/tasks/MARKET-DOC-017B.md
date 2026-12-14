# MARKET-DOC-017B — Terminal compositions and application entry points

Second part of MARKET-DOC-017 (HTTP and terminal engineering interfaces).
Documents the authenticated terminal compositions in
`services/market_history/src`, `services/market_collection/src` and
`services/market_research/web`, and gives every executable's main
procedure a header with its purpose, usage, defaults and exit statuses
("Application entry points should receive useful purpose and operational
documentation even when excluded from generated library API coverage").
All of these belong to application projects, so they stay excluded from
coverage and are not classified as library interfaces. Ada changes are
comments only. Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-017b-terminal-compositions-and-application-entry-points).

## Identities

| Item | Value |
| --- | --- |
| Branch | `docs/market-doc-017b-terminals` |
| Parent (stack position 8) | `docs/market-doc-017-http-analysis` at `714b7c56308c42581a16215c554f0ffcff5c3f09` |
| GNATdoc, enhancer, Sparrow | 26.0.0, 0.1.9 and 1.0.0, unchanged |
| Final commit and tree | Recorded in the PR, with hosted CI |

## Scope

| Unit | Project (class) | Executable |
| --- | --- | --- |
| `Market.Web.Server.History` | `gpr/market_history_server.gpr` (application) | `market-history-server`, `market-history-terminal` |
| `Market.Web.Server.History.Collection`, `Market.Data_Access.Coordinator` | `gpr/market_collection_terminal.gpr` (application) | `market-collection-terminal` |
| `Market.Web.Server.Research`, `Research_Jobs`, `Research_Results` | `gpr/market_backtest_terminal.gpr` (application) | `market-backtest-terminal` |
| The 11 main procedures in `app/` and `providers/alpaca/app` | Their application projects | `market`, `market-alpaca`, `market-backtest`, `market-backtest-terminal`, `market-collection-terminal`, `market-data-request`, `market-data-service`, `market-history-server`, `market-server`, `market-storage`, `market-sync` (and the profile variants of the two server mains) |

The service-internal units of `market-data-service` were documented in
MARKET-DOC-016; the HTTP server they compose was documented and measured in
MARKET-DOC-017A. `docs-tokens` against the parent reports 17 Ada files with
only comments and layout changed.

Privacy boundary: only source code, tests, GPR files and the repository
guides were read. The comments describe routes, limits, defaults and exit
statuses that are already public in the source; they contain no token,
local path, configuration, account information or dataset. No program was
run against a live service.

## Coverage

Unchanged, because no measured or published unit changed: 54 packages, 508
declarations, 1114 elements, 0 gaps; warnings 144 private-unit and 48
private-part. Inventory: 57 measured, 0 deferred, 18 excluded, 12
published specification files.

## What is documented

| Unit | Topics |
| --- | --- |
| `Market.Web.Server.History` | Read-only authenticated composition; the database is opened only by the worker; error codes; `Program_Name`, `Run` with each parameter and exception; private token helpers and `Run_With_Operations`. |
| `Market.Web.Server.History.Collection` | Second token; reactor handlers and the single work task; status mapping (202, 200, 409, 400 `outside_calendar`, 503 while stopping); every `Run` parameter with its limit, and what an invalid calendar disables. |
| `Market.Data_Access.Coordinator` | The protected coordinator as the only shared state; process-local identifier ledgers; constants; the five decoders with every rule; all 21 `Sync_Phase` and 11 `Phase` literals; record fields; `Decision` and `Action` literals; each protected operation's admission rules, including `Duplicate`, `Retired` and `Identifier_Conflict`, the shutdown rule of `Take`, and the time and attempt gates of `Admit_Stage`; the stages and failure categories of `Work`; the private part. |
| `Market.Web.Server.Research` | Routes, token, one research task and one retained run; startup steps of `Run` and its single exception. |
| `Research_Jobs` | Ownership of settings and results across the slot; every state, failure and protected operation, including that `Take` still hands out an admitted run after `Close`. |
| `Research_Results` | Capture, simulation, hashing and projection; result fields; the drawdown consistency check and the summary bound behind `Program_Error`. |
| Main procedures | Executable name (and build profile for the two server mains), guide, usage, defaults, which composition or library does the work, and exit statuses. |

Every statement was checked against the bodies, the GPR files and the
guides. `docs/web-architecture.md` now names the authenticated compositions
and their status; the `excluded` row of `docs/api-documentation.md` notes
that application sources carry maintainer comments.

## Findings

1. **`market-backtest` exits 1 for invalid arguments.** The other
   command-line programs use 2. No guide stated its exit statuses; the
   header now gives them as implemented.
2. **`market-server` always names itself `market-server`.** Its readiness
   and error lines use that name in every build profile, including
   `market-terminal`, whereas the history main uses
   `Market.Web.Server.History.Program_Name`. Cosmetic.
3. **Import-only synchronization retries stop after operation 128.**
   `Retry_Import` refuses operation numbers above `Admission_Capacity` with
   `Wrong_Job`, which the client sees as a stale-reference conflict;
   `Execute` has no such cap. A plan of up to `Max_Windows` (1,000) windows
   run with small batch budgets can exceed 128 operations. No test covers
   the limit. Whether it is intended is a feature decision; the comments
   describe the implemented behavior.
4. **Collection-terminal budgets are checked in two places.** Argument
   parsing rejects 0 or more than five digits (exit 2); other values outside
   1–3,600 seconds or 10–640 attempts fail at startup (exit 1).

## Qualification

Recorded in the PR. Locally: the documentation targets as in the workflow,
coverage under `alr exec` with the isolated settings of MARKET-DOC-013,
`make docs-tokens` and `make docs-guard` against the parent branch, and the
functional suites that build the changed executables under `alr exec`.

## Limitations

- The compositions and main procedures are not rendered or measured;
  `make docs-guard` checks them lexically.
- Exit statuses and messages were read from the source; the programs were
  not run against a live market-data service or provider.

## Current-main reconciliation

The parent was reconciled with `main` `ead7284` (PORTFOLIO-001 and -002,
OPTIMIZATION-001 and the MARKET-DOC-011R1 guard corrections) and opened as
PR #46. This candidate merges that reconciled parent (`4d2ccc5`) into the
prepared branch (`b590cef`) with a merge commit, so no prepared commit is
rewritten; only the campaign ledger needed a manual resolution. Main added
no application main procedure: its new main programs are the compiled
examples and the portfolio and optimization tests and benchmarks, which
are not application entry points. The measured scope is unchanged by this
task. The coverage figures above describe the historical stack; on the
integrated tree coverage is the parent's: 58 packages, 593/593
declarations and 1342/1342 elements, 0 gaps; warnings 144 private-unit and
48 private-part. Inventory: 61 measured, 0 deferred, 20 excluded and 12
published specification files of 93. Commit, tree and hosted CI
identities are in the PR.

Main then advanced to `466c314` with OPTIMIZATION-002 (#49), which adds
no application main procedure. The parent merged it without conflict, and
this branch merges the parent again. Coverage is again the parent's: 58
packages, 604/604 declarations and 1374/1374 elements, 0 gaps; inventory
unchanged.

Main then advanced to `14e7fe6` with OPTIMIZATION-003 (#51). Its new main
programs are an example, a test and a benchmark; it adds no application
main procedure. The parent merged it, and this branch merges the parent
again without conflict. Coverage is again the parent's: 60 packages,
669/669 declarations and 1562/1562 elements, 0 gaps. The inventory gains
the two analysis specifications (95 classified).
