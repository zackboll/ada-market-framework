# MARKET-DOC-019 — Expanded API publication

Publishes every supported library that the pinned tools can render and
verify, 88 packages in 12 libraries instead of 10 in 2. It includes the
earlier tasks MARKET-DOC-005B (`Market.Storage`) and MARKET-DOC-010C
(collection, replay, strategies and their SQLite and calendar children).
Package matrix and figures:
[MARKET-DOC-CAMPAIGN-006](MARKET-DOC-CAMPAIGN-006.md).

## Result by group

| Group | Libraries | Result |
| --- | --- | --- |
| A | `market_storage_interface`, `market_collection`, `market_replay`, `market_strategies`, `market_reference_strategies` | Published |
| B | `market_storage`, `market_replay_sqlite`, `market_session_calendar` | Published |
| C | `market_backtest` | Published |
| D | `market_optimization` | Not published: enhancer finding U13 |
| E | `market_validation` | Published, without links into `market_optimization` |

Enhancer 0.1.10 resolves U1, which had blocked every group.

## Scope boundary

GNATdoc documents every project that the publication root imports. The build
now passes the projects that must not appear to GNATdoc as excluded: the
Sparrow bindings from Alire, the internal `gpr/market_filesystem.gpr` and the
unpublished `gpr/market_optimization.gpr`. `api-scope.json` records each
import of such a project with its importer (`publication_dependencies`).
`make test-docs` fails on any other one, on a machine without Sparrow too.

`make docs` and `make docs-check` therefore run in the crate's Alire
environment, as `make docs-coverage` already did. The workflow resolves
Sparrow before the check. The workflow's permissions and its deployment
conditions are unchanged.

## Blocked library

| Field | Value |
| --- | --- |
| Project and packages | `gpr/market_optimization.gpr`: `Market.Optimization`, `.Sweeps`, `.Intraday_Sweeps`, `.Analysis`, `.Intraday_Analysis`, `.Analysis.From_Sweeps`, `.Intraday_Analysis.From_Sweeps` |
| Condition | The library contains `private generic package Market.Optimization.Selection_Order` |
| Message | `public package inventory mismatch: ['market.optimization.selection_order']`, exit 2, from both the pin script and `enhance` |
| Tool | ada-gnatdoc-enhancer 0.1.10. GNATdoc 26.0.0 renders the library correctly and omits the private unit |
| Cause | The enhancer's package header pattern recognizes `private package` but not `private` before a generic declaration |
| Proposed resolution | Treat a library unit that starts with `private generic` as private |
| Effect on other groups | None. With that one unit removed in a scratch copy, all 90 packages of that time built and verified |

Making the unit public or removing it would change production code for a
tool, so it was not done.
