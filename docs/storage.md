# Offline historical storage

This guide describes how bars are stored, imported and queried, and what the `market-storage`
command does. The [daily tutorial](tutorial-daily.md) imports and queries a small dataset step by step. For
recovery after a crash see [operating local services](operations.md).

## Ada interfaces and dependencies

| Project | Interface and dependencies |
| --- | --- |
| `gpr/market_framework.gpr`, `gpr/market_cli.gpr` | Core bars/fixtures and inspector, independent of SQLite, HTTP and JSON. |
| `gpr/market_storage_interface.gpr` | Backend-independent [`Market.Storage`](api:Market.Storage) contract; depends only on the core. |
| `gpr/market_storage.gpr` | [`Market.Storage.Database`](api:Market.Storage.Database) limited interface; [`Market.Storage.SQLite.Connection`](api:Market.Storage.SQLite.Connection) implementation. Depends on the core, shared filesystem, and Alire `sparrow_sqlite=1.0.0` (`sparrow_core=1.0.0`, MIT), linked to system SQLite (public domain). |
| `gpr/market_storage_alpaca.gpr` | `Alpaca.Storage_Import.Import_Run` over a `Database'Class`. Uses the collector's offline v1/v2 request parser and page decoder (Sparrow JSON 1.0.0), not transport or authentication. |
| `gpr/market_storage_export.gpr` | `Market.Data_Access.Storage_Import` over a `Database'Class`. Takes the opaque `Market.Data_Access.Exports.Dataset` produced by strict envelope and CSV validation. Does not need SQLite or the provider. |
| `gpr/market_storage_cli.gpr` | `market-storage`, composed from the above; no Python or libcurl at runtime. |

Build with the [README Alire toolchain](https://github.com/zackboll/ada-market-framework/blob/main/README.md#build-with-alire-recommended)
and Linux/glibc with `libsqlite3-dev` **3.37+**. SQLite 3.46.1 was tested on Debian
13. [Dependency evaluation and probe instructions](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/STORAGE-001.md) explain
why Sparrow was selected over GNATCOLL. No ORM or generated model is used.

Open a `Connection` with `Initialize` (create or validate), `Read_Write` (existing
only), or `Read_Only` (existing only). `Close` is idempotent; scope exit also
releases the connection. `List_Series`, `List_Symbols`, `Query`, and `Provenance`
visit results synchronously one at a time. Callbacks can stop iteration by
raising; Sparrow finalizes the statement during unwinding. Do not call back into
the same connection or share it concurrently between tasks. Use independent
connections instead. Each operation has its own read snapshot. `Statistics`
returns a count and first/last timestamp over the same inclusive range as
`Query`; an empty result returns zero with empty timestamp fields. `Summary`
returns database-wide counts. `Provenance` takes a full series key and a single
timestamp, and visits all associated datasets in digest order with the exact
manifest. `Import_Dataset` is the storage boundary for **already validated**
datasets; use the adapter for unverified collector files.

For [minute synchronization](incremental-collection.md), SQLite implements
`Market.Storage.Timestamp_Reader.Query_Timestamps` as a separate optional
interface. It streams ascending canonical labels from the existing unique
index, with all seven key fields, inclusive UTC endpoints and a positive SQL
row limit. It does not read or validate prices. Each call owns one statement;
the same callback and concurrency restrictions apply. No migration or new
operation on `Database` or `Bounded_Reader` is required.

SQLite also implements the optional backend-neutral [`Market.Storage.Bounded_Reader`](api:Market.Storage.Bounded_Reader)
interface, without changing the legacy `Database` operations. Its symbol and
symbol-filtered series reads take exclusive keyset cursors; its bar iterator
takes the same full identity and range as `Query`. Each binds an explicit SQL
limit and produces ordered results in one statement snapshot. The historical
HTTP layer fetches one extra result to detect continuation or reject overflow.
Counts are bounded, execution time is not: even indexed `DISTINCT` can visit
many observation entries for one key. `Availability (Key, Limit)` requires
the full series identity, returns `Series_Availability` (exact `Bar_Statistics`
plus optional UTC day boundaries), and reads no financial values. Unlike
`Statistics`, it counts the entire series. It may scan all matching entries in
the covering observation index; this is not constant time or hard-deadline work.
The timestamp-only reverse lookup skips `Limit` rows when the series exceeds the
limit; an ordered seek starts after the entire excluded row's UTC day. If the
latest day does not fit, the range is absent. One SQLite statement keeps count,
extent and recommendation consistent. A subsequent bar query sees an independent
snapshot. No new schema, index, cached counters, or writes are needed. See the
[query plan records](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/WEB-005A.md) and [WEB-003](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/WEB-003.md).

[`Market.Storage.Window_Reader`](api:Market.Storage.Window_Reader) is a third optional interface, also implemented
by SQLite. `Window (Key, Limit, Position, Label)` returns the count and extent of
the whole series and of at most `Limit` rows: the latest, or those nearest to an
exclusive label on its earlier or later side. The bounds are stored labels, not
whole days, so they select exactly those rows in a `Query` on the same snapshot.
One statement on the covering index reads both parts without prices; only the
total count visits every entry of the series, and at most `Limit` labels are held
in memory. Every selected label is checked to be a canonical timestamp. The
reader serves any timeframe, so a stricter rule belongs to the caller: the
optional `Visit` callback receives each selected label within the same snapshot.
The [one-minute history routes](historical-api.md#one-minute-history) use it to
refuse a window with a label that is not a whole minute.

[`Market.Storage.SQLite.With_Read_Snapshot`](api:Market.Storage.SQLite.With_Read_Snapshot) runs synchronous bounded reads on
one newly admitted read-only connection in a deferred transaction. The first
database read inside the transaction establishes the snapshot; the DELETE
journal's shared read lock prevents a compatible writer from committing until
it ends. The callback may not retain the reader or reenter SQLite from a row
visitor. Statements finalize on return or unwinding; the transaction commits
only on success and closing the connection rolls it back otherwise. Replay
uses this scope for capture only. Terminal reads still use their existing
statement boundaries. See [replay](replay.md#sqlite-capture).

## Schema v1

SQLite identifies the database with `application_id=0x4D4B5453` (`MKTS`) and
`user_version=1`. Opening checks the exact schema definitions and rejects
other versions, unrelated databases and unsupported journal modes without
changing them. Foreign-key enforcement and the busy timeout are verified per
connection. The v1 DDL lives in [`Market.Storage.SQLite.Schema`](https://github.com/zackboll/ada-market-framework/blob/main/storage/sqlite/src/market-storage-sqlite-schema.ads).

| Table | Identity and contents |
| --- | --- |
| `datasets` | Primary key: lowercase SHA-256 of the exact provenance BLOB. An archive import stores the original manifest (with request, symbol summaries and original file hashes). A normalized export import stores the canonical `market-normalized-export` document (with original manifest hash, original parser, normalized CSV hash and full profile). Columns retain original run ID, provider, collector build, acquisition times and actual page/row counts; parser and manifest schema describe the stored document. Short run IDs are not unique. |
| `bars` | Integer row ID and unique key `(provider, symbol, feed, adjustment, timeframe, currency, asof, timestamp)`. Stores OHLC and volume as signed 64-bit integers in units of 0.00000001. |
| `dataset_bars` | Composite primary key `(digest, bar_id)` and foreign keys to both parent tables. Stores each dataset/observation association exactly once. |

Tables are `STRICT`. Numeric checks enforce positive OHLC, nonnegative volume,
the core maximum `999999999999999999` scaled units, and the OHLC envelope. The
unique observation index serves series and UTC timestamp range scans in
chronological order. `bars_by_symbol` serves symbol listing;
`dataset_bars_by_bar` serves observation-to-dataset lookup. UTC strings use
canonical whole-second `YYYY-MM-DDTHH:MM:SSZ`, ordered bytewise. The
fixed-point coefficient is transferred exactly using GNAT's
`Integer_Value`/`Fixed_Value` attributes with the declared decimal `Small`
checked at compile time and the reverse integer range checked at runtime. For
example `123.45678912` is stored as `12345678912`, and `0.00000001` as `1`.
There is no binary floating-point intermediate. Each queried bar is
reconstructed through [`Market.Bars.Create`](api:Market.Bars.Create).

The bar timestamp, mapping `asof`, and download retrieval time are separate.
Selecting a full series key is mandatory; the library never merges or selects
among variants automatically. A symbol is not a stable instrument identifier.

## Import and conflict policy

Completed Alpaca `run-*` archives support daily schema 1 and minute schema 2,
both SIP/raw/USD. The admitted request profile, manifest schema and parser
identity must agree. The verified request determines timeframe for storage;
no daily default or caller override applies to these imports. Symbols,
inclusive request range and `asof` are not
tied to the qualification example. The adapter validates the exact inventory,
request configuration, timestamps, page termination and distinct continuation
tokens, counts, currency, symbol summaries, and all recorded hashes. Each file
is read once; the checked buffer is also the buffer parsed. The existing decoder
validates raw observations, and every CSV row must match the corresponding
decoded bar exactly. Manifest and CSV input and raw decoder workspace are
bounded; collector limits include 20 pages, 1 MiB per page and 10,000 bars per run.

For schema 2, the final requested minute must end at or before `started_at`,
which must not follow `retrieved_at`. See [intraday semantics](intraday-market-data.md).

### Manifest byte budget

The collector and importer share a **48 KiB (49,152-byte)** manifest limit,
including the final newline. Both versions fit in a conservative
44,324-byte budget:

| Component | Budget |
| --- | --- |
| Original request JSON, embedded verbatim including whitespace | 16,384 |
| Three symbol arrays, each budgeted for 100 names × (32 ASCII bytes + two quotes and a comma) | 10,500 |
| 100 per-symbol entries × 144 bytes (32-byte key plus punctuation, a row count up to 10,000, and two 20-byte UTC timestamps or nulls) | 14,400 |
| 20 raw-page hashes plus the CSV hash × 96 bytes (at most 20 filename bytes, a 64-character digest and JSON punctuation) | 2,016 |
| Fixed fields, field names, container punctuation and final newline | 1,024 |

The budget counts all three arrays as full even though returned and missing
symbols partition the request. Symbol names need no JSON escaping. The collector
checks the same limit before publication. The importer checks file size before
allocating the manifest parser on the heap, sized from the actual bytes; it
releases the workspace on success or exception. The storage schema is unchanged.

After validation the writer uses one `BEGIN IMMEDIATE` transaction. An already
present digest returns `already_imported`. A different digest reuses identical
observations, adds new observations, and preserves all dataset associations.
Differences in raw-only fields are retained in manifest hashes. An OHLC or
volume conflict rolls back the whole attempted import. There is no `REPLACE`,
last-writer-wins behavior, historical revision selection, or correction policy.
SQLite uses a 250 ms busy timeout per lock acquisition and `synchronous=FULL`
with the rollback journal. No indefinite retry or lock bypass is attempted.

An original archive and its normalized export have different digests. In either
import order the same full-key observations are reused, both valid provenance
associations remain, and a conflict rejects the entire attempted dataset. A
repeat export of the unchanged source archive uses the existing export digest
and adds nothing. The `manifest` column is reused as the adapter provenance
BLOB, not as a fabricated original manifest. SQLite schema remains version 1.

`market-sync` can publish a fully received, valid **zero-row** daily or minute archive.
An Ada collector caller can explicitly allow an all-empty result in either profile. The
offline importer verifies it normally, reports `no_observations`, and does not
start a transaction or register a dataset. The standalone `market-alpaca`
command still rejects all-empty runs.

Integrity checks do not authenticate the provider or prove session completeness,
entitlements, exact request lineage, or when a bar became available. The importer
cannot validate undeclared transport behavior. Stable instrument revisions and
point-in-time backtesting guarantees are deferred.

## Private files and archives

- Keep the DB in an existing, owner-only (`0700`) directory on a trusted local
  filesystem. The destination and resolved directory must be outside all Git
  checkouts. `.git` directory/file markers include ordinary and linked worktrees.
  Final-component symlinks, hard-linked DB files, and unsafe sidecars are
  refused. Newly created files are reserved `0600`; SQLite's Unix VFS creates
  the rollback journal with owner-only permissions. WAL is not supported.
  See [shared filesystem policy](filesystem.md) for lexical and resolved path
  checks, accepted aliases, and the exclusive reservation behavior.
- Keep the directory, path components and database under trusted control; do
  not rename, replace, change modes or move the DB during use. The Linux file
  guard checks for an existing WAL header in a waited-for child, so it does
  not drop POSIX locks held by SQLite in the parent. Environments that prohibit
  `fork`/`waitpid` cannot open existing databases via this backend.
- A crash can leave a rollback journal. If the crash came before the database
  file was changed, the journal is usually not needed: every command works, and the
  next import removes it. If SQLite still has to undo a change (a *hot*
  journal), every command fails with `database_operation_failed`, `import` and
  `init` included, because the backend first opens an existing database
  read-only. Never delete a journal; follow the
  [recovery steps](operations.md#a-database-with-a-leftover-journal).
- A failed initialization may leave an empty private file, which later commands
  refuse. Confirm its identity, then choose a new path.
- Source runs must stay **unchanged during import**. Do not import a partially
  published or concurrently edited run. The importer does not modify or delete
  any archive files. Keep `raw/`, `bars.csv`, and `manifest.json`: the DB retains
  normalized data and provenance, not the original bodies.
- Do not commit or upload real DBs, journals, backups, manifests, logs or CSV
  exports. Keep data and exports outside shared, synced, or public locations.

## CLI and Zack's local import

After reviewing the change and building it, run this **locally** for the
previously downloaded dataset, substituting the real local completed directory
only in a private terminal. No Alpaca credentials or network are needed.

```sh
umask 077
mkdir -p -m 700 "$HOME/private-market-data/sqlite"
db="$HOME/private-market-data/sqlite/history.sqlite3"
# Confirm both paths are trusted, private, and outside every checkout.
run_dir='/absolute/private/path/to/run-XXXXXX'
./build/bin/market-storage init --db "$db"
./build/bin/market-storage import --db "$db" --dataset "$run_dir"
./build/bin/market-storage summary --db "$db"
./build/bin/market-storage series --db "$db"
./build/bin/market-storage query --db "$db" --provider alpaca --symbol AAPL \
  --feed sip --adjustment raw --timeframe 1Day --currency USD --asof 2024-01-05 \
  --start 2024-01-02T05:00:00Z --end 2024-01-05T05:00:00Z
```

`query` returns counts and timestamps by default. Append `--csv` to explicitly
emit normalized OHLC/volume in the inspector's CSV format. An empty export is
header-only (the inspector requires at least one bar). Keep an export private
and discard it if the command reports an error after streaming partial output.
Use the complete `1Min` key to read minute bars; both query endpoints are
inclusive UTC labels. `import-export` remains for daily service exports only.
`summary`, `series`, and `query` do not create a missing database. `--help`
shows syntax. Exit statuses: `0` success (including empty queries and repeat
imports), `1` database/path/dataset failure, `2` invalid arguments, `3` conflict,
and `4` busy. Import summaries and failure categories omit source paths,
payloads, manifest text, prices, and tokens.

## Import an authorized normalized export

Only after separate authorization and service upgrade, explicitly select an
existing private development database. For a **new** destination, first create
its owner-only directory outside all Git worktrees and run `market-storage init`
yourself. Do not repurpose a service-owned database. For example:

```sh
market-storage import-export \
  --db "$HOME/private-market-data/development/history.sqlite3" --run-id ABC123
```

The command sends only the opaque run ID and operation to the approved local
socket, makes one attempt, and needs neither credentials nor raw archives. It
does not create the database or a temporary export file. `--socket PATH`
selects a different absolute local socket (e.g. a private synthetic fixture);
never point it at an untrusted peer. The entire bounded response is checked
before the database is opened. Output is aggregate only, e.g.
`disposition=imported bars=12 new_bars=12` or, on repeat,
`disposition=already_imported bars=12 new_bars=0`. A new provenance linked to
existing identical bars reports `imported` with `new_bars=0`.

| Exit | Meaning |
| --- | --- |
| 0 | Imported or already imported |
| 1 | Database/path failure (including missing, unsafe or not writable) |
| 2 | Invalid arguments |
| 3 | Conflicting observation; transaction rolled back |
| 4 | Busy database or service |
| 5 | Service unavailable or transport interrupted |
| 6 | Export disabled by administrator |
| 7 | Invalid frame or export response |
| 8 | Unsupported protocol/export schema or old service |
| 9 | Run unavailable, archive rejected, or worker unable to export |

Keep the database, journals, backups, and query output private. In-memory
transfer reduces disclosure, but an authorized agent with access to its DB can
subsequently read or transmit it. The service and digests cannot prevent that.