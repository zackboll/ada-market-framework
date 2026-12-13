# MARKET-DOC-015 — Synchronization, Alpaca storage import and export import

Documents `Alpaca.Sync` (`sync/alpaca`), `Alpaca.Storage_Import`
(`storage/alpaca/src`) and `Market.Data_Access.Storage_Import`
(`storage/export/src`), and promotes their three projects from deferred to
measured as internal components. Ada changes are comments only. Campaign
status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-015-synchronization-and-storage-import).

## Identities

| Item | Value |
| --- | --- |
| Branch | `docs/market-doc-015-sync-import` |
| Parent (stack position 5) | `docs/market-doc-014-alpaca` at `fa6bc7627da76db4c44906a933b3ba90a92b8d88` (PR #41) |
| GNATdoc, enhancer, Sparrow | 26.0.0, 0.1.9 and 1.0.0, unchanged |
| Final commit and tree | Recorded in the PR, with hosted CI |

## Scope

| Project | Unit | Before | After | Imported by |
| --- | --- | --- | --- | --- |
| `gpr/market_sync.gpr` | `Alpaca.Sync` (body subunit `Load`) | deferred | measured | `market_sync_cli.gpr` (`market-sync`), sync tests |
| `gpr/market_storage_alpaca.gpr` | `Alpaca.Storage_Import` | deferred | measured | `market_storage_cli.gpr` (`market-storage import`), `market_sync.gpr`, `market_data_service.gpr`, service TLS tests |
| `gpr/market_storage_export.gpr` | `Market.Data_Access.Storage_Import` | deferred | measured | `market_storage_cli.gpr` (`market-storage import-export`), `market_collection_terminal.gpr` |

All three are internal components, not a supported API. They import Sparrow
through the Alpaca provider, the calendar decoder or the local data-access
project, so they are measured under `alr exec`. `market_data_access.gpr`
(`Market.Data_Access.Exports` and its siblings) stays deferred for
MARKET-DOC-016 and joins the excluded closure, with `market_filesystem.gpr`
and the Sparrow projects. `Market.Data_Access.Storage_Import` is measured
although its parent `Market.Data_Access` is not yet.

Security boundary: as in MARKET-DOC-014, only source code, specifications
and repository guides were read; no credential, session, account, service
configuration or dataset was used.

## Coverage

| Measure | Before (DOC-014) | After |
| --- | --- | --- |
| Measured and published packages | 39 | 42 |
| Declarations | 420 | 438 |
| Elements | 927 | 1000 |
| Gaps | 0 | 0 |
| Gaps when first measured | — | 88 (3 package descriptions, 12 declarations, 73 elements) |
| Specification files: measured / deferred | 34 / 23 | 37 / 20 |
| Warnings: package renaming | 5 | 7 (`Alpaca.Sync.Planning` and `.Storage`, both commented) |

## What is documented

| Unit | Topics |
| --- | --- |
| `Alpaca.Sync` | Role and guide; the version 1 configuration (the nine members, `series` and `bounds` members, path and calendar rules, the window-size constraints); `Settings` fields; `Plan` and `Request_For`; the `Disposition` and `Failure_Kind` literals as `Synchronize` assigns them; `Result` fields; `Synchronize`'s order of work, shared budget, no-repeat rule, stop on first failure, and which exceptions propagate (planning) versus which are reported (windows). |
| `Alpaca.Storage_Import` | What is verified and in what form (inventory, manifest, pages, pagination, CSV equality, links and non-regular files), the message categories of `Invalid_Dataset`, `Result` and its discriminant, the dataset identity written by `Import_Run`, `Check`'s exception handling, `Verify_Run`, the `Acquisition` fields, and the ownership and mode rules of `Verify_Private_Run`. |
| `Market.Data_Access.Storage_Import` | The mapping of a verified export to a dataset (run ID, export parser, source build and times, provenance document as manifest) and why an export and its archive are different datasets of the same bars. |

Every statement was checked against `alpaca-sync.adb`,
`alpaca-sync-load.adb`, `alpaca-storage_import.adb`,
`market-data_access-storage_import.adb`, the `Market.Collection`,
`Market.Storage`, `Market.Filesystem.Privacy` and
`Market.Data_Access.Exports` contracts, the callers (`market_sync_cli.adb`,
`market_storage_cli.adb`, the market-data worker and the collection
coordinator), and `docs/incremental-collection.md`, `docs/storage.md` and
`docs/data-access.md`, which agree with the code.

## Findings

1. **Exceptions from `Synchronize`.** The existing comment said failures
   stop further collection, but not that only failures inside a window are
   reported in `Result`. Budget exhaustion while planning is reported
   (`Budget_Exhausted`, `Remaining_Known` false); every other planning
   exception, including storage and `Market.Collection` exceptions,
   propagates, as does `Invalid_Configuration` from `Request_For`, which is
   evaluated in a block's declarative part. Documented as implemented.
2. **`Verify_Private_Run` can raise `Market.Filesystem.Unsafe_Path`.** A run
   or `raw` directory that is not private raises the filesystem exception,
   while a file that is not private raises `Invalid_Dataset`
   (`invalid_run_file`). The only caller, the market-data worker, reports
   any exception as `run_unavailable`. Documented as implemented.
3. **Consumers.** `Alpaca.Sync` is used only by `market-sync` and its
   tests. The collection terminal uses the export importer, not
   synchronization; the scope evidence and comments say so.

## Qualification

Recorded in the PR. Locally, coverage ran under `alr exec` with the
isolated settings of MARKET-DOC-013, the documentation targets ran as in
the workflow, and `make docs-tokens` and `make docs-guard` ran against the
parent branch. `test-sync`, `test-storage`, `test-export-import` and
`test-data-access` compile and run Sparrow code, so they run in the hosted
Alire job.

## Limitations

- The three projects are measured, not published (Sparrow, and not a
  supported API).
- `Market.Data_Access.Exports`, which defines the opaque `Dataset`, is
  documented in MARKET-DOC-016.

## Current-main reconciliation

PR #41 merged into main as `947028fa0227b96b08d926d8e8349c6586e1a036`.
Main advanced to `87ad7c77f839b9752d1c59ffc72630912cdd44e0` with OPTIMIZATION-001 (#44), in
addition to PORTFOLIO-001 and PORTFOLIO-002. This candidate retains the
corrected documentation regression guard and its tests, portfolio and
optimization packages, tests and examples, generic formal coverage, and
the synchronization and importer coverage expansion. Shared tooling and
documentation files were reconciled by base-relative line edits; the one
overlapping warning-count paragraph was explicitly reconciled. The
campaign ledger and this record were updated. All three annotated Ada
specifications have unchanged non-comment tokens relative to main.
Original coverage counts and qualification above refer to the historical
stack. Fresh hosted CI must establish the integrated results. No local
compiler or GNATdoc rerun was performed by the reconciliation reviewer.
