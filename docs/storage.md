# Offline historical storage

## Ada interfaces and dependencies

| Project | Interface and dependencies |
| --- | --- |
| `market_framework.gpr`, `market_cli.gpr` | Core bars/fixtures and inspector, independent of SQLite, HTTP and JSON. |
| `market_storage_interface.gpr` | Backend-independent `Market.Storage` contract; depends only on the core. |
| `market_storage.gpr` | `Market.Storage.Database` limited interface; `Market.Storage.SQLite.Connection` implementation. Depends on the core, shared filesystem, and Alire `sparrow_sqlite=1.0.0` (`sparrow_core=1.0.0`, MIT), linked to system SQLite (public domain). |
| `market_storage_alpaca.gpr` | `Alpaca.Storage_Import.Import_Run` over a `Database'Class`. Uses the collector's offline v1 request parser and page decoder (Sparrow JSON 1.0.0), not transport or authentication. |
| `market_storage_cli.gpr` | `market-storage`, composed from the above; no Python or libcurl at runtime. |

Build with the [README Alire toolchain](../README.md#build-with-alire-recommended)
and Linux/glibc with `libsqlite3-dev` **3.37+**. SQLite 3.46.1 was tested on Debian
13. [Dependency evaluation and probe instructions](tasks/STORAGE-001.md) explain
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

## Schema v1

SQLite identifies the database with `application_id=0x4D4B5453` (`MKTS`) and
`user_version=1`. Opening checks the exact schema definitions and rejects
other versions, unrelated databases and unsupported journal modes without
changing them. Foreign-key enforcement and the busy timeout are verified per
connection. The v1 DDL lives in [`Market.Storage.SQLite.Schema`](../storage/sqlite/src/market-storage-sqlite-schema.ads).

| Table | Identity and contents |
| --- | --- |
| `datasets` | Primary key: lowercase SHA-256 of the exact manifest bytes. Stores original run ID, provider/parser/build/manifest schema, start/retrieval timestamps, page/row counts, and the exact manifest BLOB. The BLOB retains request parameters and bounds, requested/returned/missing symbols, per-symbol summaries, and all original CSV and response hashes. Short run IDs are not unique. |
| `bars` | Integer row ID and unique key `(provider, symbol, feed, adjustment, timeframe, currency, asof, timestamp)`. Stores OHLC and volume as signed 64-bit integers in units of 0.00000001. |
| `dataset_bars` | Composite primary key `(digest, bar_id)` and foreign keys to both parent tables. Stores each dataset/observation association exactly once. |

Tables are `STRICT`. Numeric checks enforce positive OHLC, nonnegative volume,
the core maximum `999999999999999999` scaled units, and the OHLC envelope.
The unique observation index serves series and UTC timestamp range scans in
chronological order. `bars_by_symbol` serves symbol listing;
`dataset_bars_by_bar` serves observation-to-dataset lookup. UTC strings use
canonical whole-second `YYYY-MM-DDTHH:MM:SSZ`, ordered bytewise. The fixed-point
coefficient is transferred exactly using GNAT's `Integer_Value`/`Fixed_Value`
attributes with the declared decimal `Small` checked at compile time and the
reverse integer range checked at runtime. For example `123.45678912` is stored
as `12345678912`, and `0.00000001` as `1`. There is no binary floating-point
intermediate. Each queried bar is reconstructed through `Market.Bars.Create`.

The bar timestamp, mapping `asof`, and download retrieval time are separate.
Selecting a full series key is mandatory; the library never merges or selects
among variants automatically. A symbol is not a stable instrument identifier.

## Import and conflict policy

Only completed v1 `run-*` layouts from the current daily/SIP/raw/USD Alpaca
collector are supported. Symbols, inclusive request range and `asof` are not
tied to the qualification example. The adapter validates the exact inventory,
request configuration, timestamps, page termination and distinct continuation
tokens, counts, currency, symbol summaries, and all recorded hashes. Each file
is read once; the checked buffer is also the buffer parsed. The existing decoder
validates raw observations, and every CSV row must match the corresponding
decoded bar exactly. Manifest and CSV input and raw decoder workspace are
bounded; collector limits include 20 pages, 1 MiB per page and 10,000 bars per run.

### v1 manifest byte budget

The collector and importer share a **48 KiB (49,152-byte)** manifest limit,
including the final newline. The compact v1 writer fits in a conservative
44,324-byte budget:

| Component | Budget |
| --- | ---: |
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

`market-sync` can publish a fully received, valid **zero-row** archive. The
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
  `fork`/`waitpid` cannot open existing databases via this backend. If a crash
  leaves a hot rollback journal, SQLite can refuse read-only access until it
  is recovered; do not delete journals blindly. A failed initialization may
  leave an empty private file; confirm its identity before choosing a new path.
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
`summary`, `series`, and `query` do not create a missing database. `--help`
shows syntax. Exit statuses: `0` success (including empty queries and repeat
imports), `1` database/path/dataset failure, `2` invalid arguments, `3` conflict,
and `4` busy. Import summaries and failure categories omit source paths,
payloads, manifest text, prices, and tokens.