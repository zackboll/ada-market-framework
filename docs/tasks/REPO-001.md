# REPO-001 — Consolidate root-level GPR projects

Starting `origin/main`: commit `9834c8c58ebfacd07d4aa45f4d2089dcd64b2fce`,
tree `179b0aecee23be0a6acce736a85b00fcc50f69e6`. This baseline already included
the WEB-005C merge and had 22 root GPRs, rather than the 21 in the task brief.

## Relocation inventory

Moved all 22 projects with `git mv` from the root to `gpr/`:

| Area | Project files |
| --- | --- |
| Core and filesystem | `market_framework.gpr`, `market_cli.gpr`, `market_filesystem.gpr` |
| Alpaca | `market_alpaca.gpr`, `market_alpaca_http.gpr`, `market_alpaca_provider.gpr` |
| Storage | `market_storage.gpr`, `market_storage_interface.gpr`, `market_storage_alpaca.gpr`, `market_storage_export.gpr`, `market_storage_cli.gpr` |
| Collection and sync | `market_collection.gpr`, `market_session_calendar.gpr`, `market_sync.gpr`, `market_sync_cli.gpr` |
| Local data access | `market_data_access.gpr`, `market_data_request.gpr`, `market_data_service.gpr` |
| Web | `market_http.gpr`, `market_server.gpr`, `market_history_server.gpr`, `market_collection_terminal.gpr` |

Only directory paths changed in the moved GPRs. All 19 nested projects stayed
in place; ten needed import or extension path changes. Make uses `GPR_DIR`,
and Alire exposes the same 15 projects and eight executables. Workflows and
qualification scripts already call Make/Alire or use unchanged `build/` paths;
there is no tracked editor configuration. Updated active build and deployment
docs without rewriting earlier task records.

## Qualification

Passed locally, serially, using synthetic fixtures only. Ran `make clean` before
standalone checks and again before `alr build`. Alire 2.1.1 used the pinned
`gnat_native=14.2.1` and `gprbuild=25.0.1`; browser checks used Node.js 22.23.5,
npm 10.9.9, and locked Playwright Chromium.

| Scope | Passing checks |
| --- | --- |
| Standalone and Alire | `make test`, `make demo`, `alr build`, `alr exec -- make test`, and the synthetic `alr run market` demo |
| Ada and integration (`alr exec -- make`) | `test-alpaca`, `test-storage`, `test-sync`, `test-web`, `test-https`, `test-filesystem`, `test-data-access`, `test-export-import`, `test-history-web`. Alpaca and sync ran with `TZ=America/New_York`. |
| Frontend (`alr exec -- make`) | `test-frontend`, `test-history-terminal`, `test-collection-terminal`, and baseline `test-synchronization-terminal` (18 Chromium tests total) |
| Layout and diff | All moved projects and affected nested projects resolve. The `demo` profile resolves the Ada stub; `terminal`, `history_terminal`, and `collection_terminal` resolve their original generated assets. `git diff --check` passes. |

Verified executables in `build/bin/`, libraries and ALIs in `build/lib/`, objects
in `build/obj/`, and generated sources under `build/terminal/`,
`build/history-terminal/`, and `build/collection-terminal/`. No root GPRs or
`gpr/build/` remain. No dependency, lockfile, production source, or installed
service changes. See the pull request checks for hosted results on the submitted
revision.

Direct callers that name a former root project path must use `gpr/<project>.gpr`
instead. There are no forwarding files; root Make and Alire commands are unchanged.