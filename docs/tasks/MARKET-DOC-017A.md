# MARKET-DOC-017A — HTTP server and indicator analysis

First part of MARKET-DOC-017 (HTTP and terminal engineering interfaces).
Documents the loopback HTTP server (`gpr/market_http.gpr`), its bearer-token
checks (`gpr/market_web_private.gpr`) and the daily indicator analysis
(`gpr/market_analysis.gpr`), and promotes the three projects from deferred to
measured as internal components. No repository project is deferred
afterwards. Ada changes are comments only. MARKET-DOC-017B covers the
history, collection and research compositions and the application entry
points. Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-017a-http-server-and-indicator-analysis).

## Identities

| Item | Value |
| --- | --- |
| Branch | `docs/market-doc-017-http-analysis` |
| Parent (stack position 7) | `docs/market-doc-016-filesystem-data-access` at `bf615c27ada9c6929dd2e35b5c5f9a5593bd4d85` |
| GNATdoc, enhancer, Sparrow | 26.0.0, 0.1.9 and 1.0.0, unchanged |
| Final commit and tree | Recorded in the PR, with hosted CI |

## Scope

| Project | Units | Before | After | Imported by |
| --- | --- | --- | --- | --- |
| `gpr/market_http.gpr` | `Market.Web`, `Market.Web.Server`, `Sparrow.Http.Requests.Market_Local`; private units `Market.Web.API`, `.Assets`, `.Chart_Data`, `.Demo`, `.Queries`, `.Terminal_Assets` | deferred | measured | `market_server.gpr`, `market_history_server.gpr`, `market_backtest_terminal.gpr`, `market_web_private.gpr`, web fault tests |
| `gpr/market_web_private.gpr` | private unit `Market.Web.Server.Local_Auth` | deferred | measured | `market_history_server.gpr`, `market_backtest_terminal.gpr` |
| `gpr/market_analysis.gpr` | `Market.Analysis` | deferred | measured | `market_history_server.gpr` (and so the collection terminal), analysis tests |

All three are internal components of the server executables, not a
supported API ("Do not automatically classify service-internal packages as
stable external interfaces"). The private children are not rendered, but
every declaration in them, and in the private part of `Market.Web.Server`,
now has a comment, so they add no GNATdoc warnings. A unit test keeps the
seven private units private. `market_http` imports Sparrow HTTP and JSON,
which the measurement environment of MARKET-DOC-013 already provides; the
excluded closure is still only the Sparrow projects.

Privacy boundary: only source code, tests, the asset generator and the
repository guides were read. The comments describe routes, limits, synthetic
fixtures and token-file rules that are already public in the source and the
guides; they contain no token, local path, configuration or dataset.

## Coverage

| Measure | Before (DOC-016) | After |
| --- | --- | --- |
| Measured and published packages | 50 | 54 |
| Declarations | 489 | 508 |
| Elements | 1083 | 1114 |
| Gaps | 0 | 0 |
| Gaps when first measured | — | 51 (3 package descriptions, 17 declarations, 31 elements) |
| Specification files: measured / deferred | 46 / 11 | 57 / 0 |
| Warnings: private unit / private part | 144 / 48 | 144 / 48 (208 / 56 when first measured) |

## What is documented

| Unit | Topics |
| --- | --- |
| `Market.Analysis` | Purpose and consumers; the read and display limits and which exception wins; `Kind` literals with their column counts; `Configuration` fields; every rule of `Validate`; the 13-column layout of `Samples`; `Snapshot` fields; how `Evaluate` reads once, replays and displays, and each exception. |
| `Market.Web` | Structure of the server packages; internal status. |
| `Market.Web.Server` | Compositions; the request checks applied before any handler; error encoding; response protections; `Listening_Port`, `Default_Port`, `Startup_Failure`, `Run`. Private part: each route literal with its method and path, which task runs each handler kind, response budgets, `Max_Operation_Body`, `History_Program_Name`, and how `Run_Server` selects routes and rejects inconsistent compositions. |
| `Sparrow.Http.Requests.Market_Local` | Why it exists, its coupling to Sparrow's private parse state, and both functions. |
| `Market.Web.API` | Health, demo and chart-data responses with their query rules and limits; the bar, completion and error writers. |
| `Market.Web.Queries` | Pair splitting, decoding and rejection; `Limit_Value`. |
| `Market.Web.Demo`, `.Chart_Data`, `.Assets` | The synthetic fixtures and bundled demo assets. |
| `Market.Web.Terminal_Assets` | Stub and generated bodies, asset literals and routes, size bounds, profiles. |
| `Market.Web.Server.Local_Auth` | Token-file rules and the exact bearer comparison. |

Every statement was checked against the bodies, the asset generator
(`web/frontend/scripts/embed_assets.py`), the tests and the guides.
`docs/web-architecture.md` now names `Market.Web.Queries`, the private
composition part and the measurement status; it and `docs/frontend.md`
now give the implemented content security policy (finding 1).
`docs/api-documentation.md` lists the new measured projects and counts.

## Findings

1. **`/research` HTML also allows `img-src data:`.** The server relaxes the
   content security policy for every successful terminal page, because the
   research page uses the same terminal route. The research page has no
   favicon, and no test covers its policy; the guides said only `/charts`
   and `/history`. The guides now describe the implemented behavior;
   narrowing the policy is a feature decision.
2. **A comment before `private package` was not attached.** For
   `Market.Web.Queries`, `Market.Web.Terminal_Assets` and
   `Market.Web.Server.Local_Auth` (no context clause, a blank line after
   `is`), GNATdoc 26.0.0 warned that the package was undocumented although
   a comment preceded `private package`. Putting the description first
   after `is`, as `docs/documentation-standard.md` prescribes, works; all
   package descriptions of this task use that position.
3. **No deferred project remains.** The exclusion unit test used
   `market_analysis.gpr` as its deferred example; it now uses the excluded
   application `market_server.gpr`.

## Qualification

Recorded in the PR. Locally: the documentation targets as in the workflow,
coverage under `alr exec` with the isolated settings of MARKET-DOC-013,
`make docs-tokens` and `make docs-guard` against the parent branch, and the
functional suites `test-web` (8 tests), `test-indicator-web` (the Ada
analysis tests and 3 tests) and `test-history-web` (10 tests) under
`alr exec`.

## Limitations

- The three projects are measured, not published (Sparrow, and not a
  supported API).
- The terminal compositions in `services/market_history/src`,
  `services/market_collection/src` and `services/market_research/web`
  belong to application projects; MARKET-DOC-017B documents them.

## Current-main reconciliation

The parent was reconciled with `main` `ead7284` (PORTFOLIO-001 and -002,
OPTIMIZATION-001 and the MARKET-DOC-011R1 guard corrections; see the
MARKET-DOC-016 record) and opened as PR #45. This candidate merges that
reconciled parent (`78ea640`) into the prepared branch (`714b7c5`) with a
merge commit, so no prepared commit is rewritten. Scope, coverage GPR and
tests merged without conflict. The campaign ledger and the warning-count
paragraph in `api-documentation.md` were resolved by hand, with counts
remeasured.

The tables above describe the historical stack. Measured on the integrated
tree: 58 measured and published packages, 593/593 declarations and
1342/1342 elements, 0 gaps; warnings 0 public, 144 private-unit, 48
private-part and 8 package-renaming lines. Commit, tree and hosted CI
identities are in the PR.

Main then advanced to `466c314` with OPTIMIZATION-002 (#49). The parent
merged it without conflict, and this branch merges the parent again.
Remeasured: 58 packages, 604/604 declarations and 1374/1374 elements, 0
gaps; warnings unchanged.

Main then advanced to `14e7fe6` with OPTIMIZATION-003 (#51), which adds
`Market.Optimization.Analysis` and `.From_Sweeps`. The parent merged it
without conflict; this branch merges the parent again, resolving only the
ledger's stack table and the warning-count paragraph. Remeasured: 60
packages, 669/669 declarations and 1562/1562 elements, 0 gaps; warnings
unchanged.
