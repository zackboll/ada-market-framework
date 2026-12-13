# MARKET-DOC-013 — SQLite storage, replay capture and calendars

Adds the pinned Sparrow projects to the coverage measurement environment,
promotes the four projects that need them to `measured`, and documents
`Market.Storage.SQLite`, `Market.Replay.SQLite` and
`Market.Collection.Calendars`. The research components documented by
MARKET-DOC-012 are promoted at the same time. Ada changes are comments only.
Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-013-sqlite-storage-replay-capture-and-calendars).

## Identities

| Item | Value |
| --- | --- |
| Branch | `docs/market-doc-013-sqlite-calendars` |
| Parent (stack position 3) | `docs/market-doc-012-research` at `b69eb7ffa5766ca53cad1c59f33fd123796c7bd1` (PR #39) |
| GNATdoc, enhancer | 26.0.0 and 0.1.9, unchanged |
| Sparrow | 1.0.0 (`sparrow_core`, `sparrow_json`, `sparrow_sqlite`), MIT, pinned by `alire.toml`; Alire index origin commit `0ae415dade34b1ae5e9a932459a958f530fa3a49` |
| Final commit and tree | Recorded in the PR, with hosted CI |

## Scope

| Project | Units | Before | After | Support |
| --- | --- | --- | --- | --- |
| `gpr/market_storage.gpr` | `Market.Storage.SQLite`; private children `Exact`, `Files`, `Schema` | deferred | measured | library |
| `gpr/market_replay_sqlite.gpr` | `Market.Replay.SQLite` | deferred | measured | library |
| `gpr/market_session_calendar.gpr` | `Market.Collection.Calendars` | deferred | measured | library |
| `gpr/market_research.gpr` | `Research_Config`, `Research_Report`, `Research_Simulation` | deferred | measured | component (MARKET-DOC-012) |

`market_filesystem.gpr`, which the storage and calendar projects import,
stays deferred for MARKET-DOC-016 and is excluded from the measurement.
The private children of `Market.Storage.SQLite` are measured as private
units (33 warnings) and belong to MARKET-DOC-018. Publication is unchanged:
the enhancer still rejects the `overriding` and abstract declarations
(U1), and the publication build must not need Alire dependencies.

## Measurement environment

GNATdoc only reads project files and sources, so the environment needs the
Sparrow projects and their Alire-generated configuration projects, not a
compiled Sparrow:

- `alr -n build --stop-after=generation` in the repository root resolves the
  `alire.toml` dependencies, fetches the pinned sources, checks them against
  the Alire index and generates the configuration projects. It compiles
  nothing and writes only the ignored `alire/` directory. With
  `toolchain.assistant` off, Alire uses the Debian GNAT as `gnat_external`
  and the system SQLite, curl and OpenSSL packages; nothing is downloaded
  besides the index and the Sparrow sources. Measured locally: 0.36 s after
  the sources were fetched.
- `alr -n exec -- make docs-coverage` runs coverage with Alire's
  `GPR_PROJECT_PATH`.
- `docs.py` computes the coverage project closure from the `with` clauses
  and passes every project in it that is not measured (the three Sparrow
  projects, their three configuration projects and `market_filesystem.gpr`)
  to `Documentation'Excluded_Project_Files` through
  `MARKET_DOCS_EXCLUDED_PROJECTS`. GNATdoc 26.0.0 accepts only paths of
  projects in the closure there: project names, and paths of projects
  outside the closure, fail with "unable to resolve project file path", so
  the list cannot be written in the project file.
- Publication isolation: `make docs-check` now fails unless
  `market_api_docs.gpr` resolves inside the repository with an empty
  `GPR_PROJECT_PATH`, and the workflow builds and verifies the site before
  Alire resolves anything.
- GNATdoc 26.0.0 prints `<PackageRenamingDecl ["U"] research_config.ads:43:4-43:44>`
  for each package renaming and renders nothing for it. Coverage accepts the
  line only for a declared package renaming of a measured unit, excludes
  package renamings from the rendered-versus-visible comparison and
  requires a comment above each one.

Tests: 7 new (renaming trace and lexical rule, closure resolution beside the
importer and on the search path, exclusion selection, the missing-Sparrow
message, publication isolation, and the repository's publication closure);
69 in total.

## Coverage

| Measure | Before (DOC-012) | After |
| --- | --- | --- |
| Measured and published packages | 25 | 31 |
| Declarations | 313 | 351 |
| Elements | 663 | 777 |
| Gaps | 0 | 0 |
| Gaps when first measured | — | 86 (calendars 11, replay capture 7, SQLite storage 68; research 0) |
| Specification files: measured / deferred | 15 / 42 | 24 / 33 |

## What is documented

| Unit | Topics |
| --- | --- |
| `Market.Storage.SQLite` | Relation to the `Market.Storage` contract; private file policy; schema v1 identity, journal mode, SQLite 3.37, connection settings, 250 ms busy timeout without retries; exact integer storage at 10^-8 and its range; per-statement snapshots; message codes; tasking. For each operation: checks in order, ordering, transactions, return values and exceptions with codes. `With_Read_Snapshot`'s single deferred read transaction and its lock. |
| `Market.Replay.SQLite` | Read-only capture through one read transaction, publication of the target only after the connection closes, the unchanged target on failure, and the exceptions from admission and storage. |
| `Market.Collection.Calendars` | Version 1 format (exact members, strings, duplicates), validation through `Create_Calendar`, the 512 KiB and 4,096-session bounds, the digest of the exact bytes, the private file policy of `Read_Private`, and `Invalid_Calendar`. |

Every statement was checked against the bodies
(`market-storage-sqlite.adb`, `-files.adb`, `-exact.adb`, the schema,
`market-replay-sqlite.adb`, `market-collection-calendars.adb`), the
`Market.Storage`, `Market.Replay`, `Market.Collection` and
`Market.Filesystem.Privacy` contracts, and `docs/storage.md`,
`docs/replay.md` and `docs/incremental-collection.md`, which agree with the
code.

## Findings

1. **Invalid stored symbols.** The bounded `List_Symbols` checks each
   stored symbol with `Market.Bars.Validate_Symbol` and so raises
   `Market.Bars.Invalid_Bar` for an invalid one, where the series readers
   raise `Invalid_Database`; the unbounded `List_Symbols` does not check
   symbols. Documented as implemented; the schema limits symbols to 1..32
   characters, so only a database written by other software can contain
   one. Interface unchanged (out of scope).
2. **Exception tags in measured packages.** `Market.Backtest`,
   `Market.Backtest.Portfolios` and the three `Market.Reference` strategies
   name exceptions of other packages in `@exception` tags by qualified name
   (for example `@exception Replay.Not_Admitted`). A tag name ends at the
   first `.`, so GNATdoc lists them as `Replay`, `Costs` or `Market`.
   Coverage cannot detect this; it is MARKET-DOC-020 audit work.
3. **Guide drift.** `docs/api-documentation.md` listed 220 public warnings
   for the publication build (now 0) and omitted
   `market_reference_strategies` from the measured projects. Corrected.

## Qualification

Recorded in the PR. Locally, the Alire steps ran with an isolated settings
directory (toolchain assistant off, Debian GNAT 14.2 as `gnat_external`),
the documentation targets ran as in the workflow, and `make docs-tokens`
and `make docs-guard` ran against the parent branch. Hosted CI is the first
run of the new workflow steps in a clean Debian 13 container.

## Limitations

- The measured projects are still not published (U1, and the publication
  build's independence from Alire).
- Coverage now needs the Alire environment; plain `make docs-coverage`
  without Sparrow stops with instructions.
- The exclusion list depends on GNATdoc 26.0.0's handling of
  `Excluded_Project_Files`; a GNATdoc update must be checked against it
  (the coverage check fails if an unmeasured package is rendered).

## Current-main reconciliation

PR #39 merged into main as `294a947148b4df16efd76b58d2e33d6ff06fdd4e`. The integrated
candidate retains the corrected documentation guard and its six added tests,
PORTFOLIO-001 (including the sizing package, example and functional checks),
and MARKET-DOC-013's dependency-isolated coverage expansion. Shared tooling
files were merged by disjoint base-relative line edits. All three Ada
specifications retain their non-comment tokens relative to main. Historical
qualification and coverage counts above refer to the original stack, not the
new integration. Fresh hosted CI must establish the integrated results.
No local compiler or GNATdoc run was performed by the reconciliation reviewer.
