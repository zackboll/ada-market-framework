# MARKET-DOC-005A — Document the storage contract

Documents `Market.Storage` (`storage/interface/market-storage.ads`) to the
[documentation standard](../documentation-standard.md), with no change to
its code or to any abstract interface. The package stays measured only: its
publication is blocked by enhancer finding U1 (MARKET-DOC-005B). Campaign
status and findings:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-005a-storage-contract).

## Identities

| Item | Value |
| --- | --- |
| Branch | `docs/market-doc-005a-storage` |
| Parent | `main` at commit `698a5ae8d58e7260e07e0826c7a08957ebff711c`, tree `39f3b8fe2b0f8ea1562868497b7d18ca07ed82f6` (MARKET-DOC-003, PR #28, merged) |
| Parent before restack 2 | `docs/market-doc-003-indicators` at `927b72e768488e06e2b899942a14c4fb334baa38`, the same tree; that commit is now in `main` |
| Original parent, before restack 1 | `docs/market-doc-003-indicators` at `f87f71d70f4d268046bd688fef2ab3d514c896ba` on `main` `7b2aace` |
| GNATdoc, enhancer, compiler | As MARKET-DOC-003 |
| Final commit and tree | Recorded in the PR, with hosted CI |
| Merged (recorded by MARKET-DOC-008) | PR #29 as merge commit `eba341bfd8a169c6ee100bfa4c547b76aac96127` (parents `35a654c`, BACKTEST-002 on `main`, and the PR head `e76ebcf`), 2026-12-13 UTC; its tree equals the PR head's tree. `e76ebcf` is the owner's merge of `35a654c` into `84ac38e`. The `main` push run 49069948514 deployed it; `verify-live` reported the site serving `eba341b` (23 URLs byte-identical) |

## Changes

| File | Change |
| --- | --- |
| `storage/interface/market-storage.ads` | Comments and layout only; two enumerations use the `type T is (` layout |
| `docs/gnatdoc/coverage-baseline.txt` | 115 resolved lines removed (283 → 168), none added |
| `docs/documentation-standard.md` | Shared exception declarations; tag names end at `.` |
| `docs/api-documentation.md` | The SPDX-header limitation now names two packages |
| `docs/gnatdoc-campaign-progress.md` | MARKET-DOC-005A coverage, attribution findings, behavior findings, backlog |

## Interface and SQLite

The specification declares two interfaces, and the only implementation is
`Market.Storage.SQLite.Connection` (`storage/sqlite/src`, project
`market_storage`, which needs Sparrow through Alire). The test double in
`services/market_history/tests/test_analysis.adb` implements
`Bounded_Reader` in memory. Each comment therefore states either an
interface requirement, which every backend must meet, or a property of the
SQLite backend, which is marked "SQLite". Interface requirements come only
from the original specification comments, the declarations and
`market-storage.adb`; nothing from the SQLite backend was promoted to the
interface.

| Topic | Documented | Classification | Evidence |
| --- | --- | --- | --- |
| Callbacks | Synchronous, one result at a time; an exception stops iteration and propagates; no reentry; no concurrent use of one connection | Interface (original comment above `List_Series`) | `market-storage.ads` (base); `test_storage.adb` ("callback exception swallowed"; empty `Query` must not call back) |
| Bounded reads | At most `Limit` results, bytewise key order, timestamp order for bars, one statement snapshot, exclusive cursors that need not exist, one extra result for continuation | Interface (original comments) | `market-storage.ads` (base); SQLite `LIMIT`/keyset predicates (`market-storage-sqlite.adb:307–361`); `docs/storage.md` |
| Import | Atomic; conflict rolls back; rows from a verified dataset, unique (symbol, timestamp), agreeing with provider, feed and adjustment | Interface (original comment) | `market-storage.ads` (base) |
| Import identity | SHA-256 of `Manifest`; an existing digest writes nothing and compares no rows; identical bars reused | Interface for the identity (`Manifest` comment: "hashed for dataset identity"; `SHA256` component); the rest as observed in SQLite | `Import_Dataset` (`market-storage-sqlite.adb:523–645`); `test_storage.py` (`already_imported`, conflict exit 3) |
| `Validate` | Symbol rule; provider/feed pairs; timeframe 1–16 letters and digits; currency 3 uppercase letters; `Asof` a valid date; adjustment unchecked; message `invalid_series` | Interface (body of this package) | `market-storage.adb:8–25` |
| `Validate_Range` | Both canonical; `Start_At <= End_At`; message `invalid_timestamp_range` | Interface | `market-storage.adb:27–36`; `test_storage.adb` (reversed range) |
| Exceptions | `Invalid_Input` and `Conflict` at interface level; `Unsafe_Path`, `Busy` and the listed causes of the others are SQLite | Mixed, marked per item | `Reraise_SQLite`, `Open`, `Prepare`, `Import_Dataset`; `market-storage-sqlite-files.adb:18–67`; storage CLI exit codes (`market_storage_cli.adb:232–243`); `test_storage.py` (busy exit 4, unsafe paths) |
| `Open` | Modes; private-file policy; read-only inspection before a writer; closed after a failure except "already open" | Mode names: interface; the rest SQLite | `Open` (`market-storage-sqlite.adb:174–236`); `Files.Prepare_Path`; `docs/storage.md`; `test_storage.py` (`test_paths`) |
| `Close` | Idempotent; rollback; finalization closes | SQLite | `Close`, `Finalize`, comments in `With_Read_Snapshot` and `Import_Dataset` |
| Order of `Database` reads | Not fixed by the interface; SQLite orders keys, symbols, timestamps and digests ascending | SQLite | `ORDER BY` clauses (`market-storage-sqlite.adb:290`, `300`, `392`, `500`) |
| `Statistics`, `Availability` | Same selection as `Query`; empty → 0 and empty texts; whole-series count; whole UTC days, earliest start within `Limit`, empty if the last day alone exceeds it | Interface (original comments); day-bound text forms as SQLite returns them | `Read_Statistics`, `Availability` (`:430–491`); `test_storage.adb` (`Availability (Default_Key, 1)`) |
| `Summary` | Datasets, bars (each once), series and symbols | Interface meaning; SQLite counts | `Summary` (`:363–373`); `test_storage.adb` (`(7, 8, 7, 1)`) |
| Metadata limits | Run ID, parser and build 1–256 characters; manifest 1 B–1 MiB; `Rows` equals the row count; `Started_At <= Retrieved_At` | SQLite | `Import_Dataset` checks (`:606–617`), `Blob_At` |
| Field meanings | Run ID, parser, build, schema version, times, pages, rows | Interface | Adapters `alpaca-storage_import.adb:384–390`, `market-data_access-storage_import.adb:10–18`; `docs/storage.md` (`datasets` table) |

Not claimed: how a backend other than SQLite reports a broken precondition,
the order of `Database` reads for other backends, retry behavior beyond
"not retried" (SQLite), and anything about availability or completeness of
provider data.

## Semantics preservation

- `storage/interface/` is identical on `main` `7b2aace` and `a53ec94`, so the
  comparisons below, made before restack 1, still apply.
- `make docs-tokens` (base `docs/market-doc-003-indicators`):
  `storage/interface/market-storage.ads` has 630 code tokens, unchanged;
  comment lines went from 24 to 310.
- **GNAT checksums.** GNAT 14.2 compiled `market-storage.adb` at the parent
  and on this branch with `-gnat2022 -gnata -gnato -gnatf -O0`; the ALI
  source checksums are identical (56 U/D lines).
- **Object code.** 62 disassembly lines differ, all `mov $N,%esi`
  immediates. They are source line numbers of the five records whose
  components are controlled (`Unbounded_String` directly or inside another
  record) and of those component declarations (for example 19 → 125 for
  `type Series is record`), passed by the compiler-generated
  initialization and finalization procedures.
- `gprbuild -P gpr/market_storage_interface.gpr` builds.

## Qualification

| Check | Result |
| --- | --- |
| `make test-docs` | 32 tests passed |
| `make docs-check` | Published site unchanged from the parent; figures in the PR |
| `make docs-coverage` | 168 gaps = baseline; `make docs-coverage-baseline` reported 0 added, 115 removed |
| `make docs-inventory` | Unchanged classification |
| `make docs-tokens` | 1 file, code tokens unchanged |
| Rendering | GNATdoc coverage page of `Market.Storage` read in full: every declaration, parameter, field and literal has its own text, except that the six exceptions share one list by design |
| Storage, SQLite and replay tests | Not run locally: they need Sparrow through Alire. Hosted CI (`alire`) runs them; results in the PR |
| `git diff --check` | Clean |

## Limitations

- The SQLite statements in the comments can drift from the backend. They
  cite behavior that `docs/storage.md` and the storage tests also describe.
  A test that pins each one is not part of this comment-only change.
- The three behavior findings in the ledger are not fixed here.
