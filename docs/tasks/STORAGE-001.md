# STORAGE-001: SQLite historical market data

Starting `origin/main`: `ec5d13ec2fca859c6ac22561073f2792c661fda3` (merge of
PR #4). The direct Debian core tests/demo and Alire core build/tests passed
at baseline. The Alpaca suite exposed a local-time dependency in validation
of UTC HTTP retry weekdays. The fix computes the weekday in UTC; the suite
also runs with a non-UTC timezone in CI.

The [storage guide](../storage.md) describes the public interfaces, schema,
transaction and privacy contract, and Zack's local import instructions. The
operator-reported authenticated result is recorded in [ALPACA-002](ALPACA-002.md)
with the exact-source-revision caveat. No real data or credentials were used
for this task.

## Dependency qualification

**Selected: `sparrow_sqlite=1.0.0`, linked to system SQLite 3.37+.**
No project-owned SQLite C bindings, ORM, or generated model. The native
project helper only enforces Linux filesystem policy.

### Preferred candidate: GNATCOLL SQLite 26.0.0

Evaluated the Alire `gnatcoll_sqlite` crate (GPL-3.0-or-later with GCC
Runtime Library Exception 3.1) with GNAT 14.2.1 and `GNATCOLL_SQLITE=external`.
The [project file][gnat-gpr] uses `-lsqlite3` in this mode; the compiled probe
resolved `libsqlite3.so.0` on Debian 13. `Exec.As_Bigint` and `Bigint_Value`
round-tripped `999999999999999999` exactly on Linux x86-64, and a low-level
`Open_Readonly` did not create a missing file. This is **not** a floating-point
failure. The decision rests on the following API limits:

- [`GNATCOLL.SQL.SQLite.Setup` and the builder][gnat-builder] use
  read-write/create by default (URI mode can request read-only). The builder
  also calls `Busy_Handler` after `Set_Busy_Timeout`; the two APIs replace the
  same SQLite handler. Using the low-level API would give direct open flags and
  per-connection timeout control instead.
- The [`Gnade` specification][gnat-gnade] exposes `Column_Int`, not a native
  int64 column accessor. The probe shows `Column_Int` narrows the stored value.
  The high-level `Bigint_Value` uses [`Long_Long_Integer'Value`][gnat-exec] over
  the [SQLite builder's `Column_Text`][gnat-builder]. `Gnade.Bind_Int64` uses
  `Interfaces.C.long` (64 bits on tested Linux x86-64, not on all targets).
- [`Gnade.Bind_Int64` and `Bind_Text`][gnat-bind] import the C functions as
  procedures, discarding bind status. The compiled probe deliberately binds
  an invalid slot: the call completes and the unbound parameter reads as NULL.
  Neither the high-level parameter API nor Gnade exposes native BLOB binding
  and retrieval for the exact manifest. Encoding the manifest as text and
  parsing native integers as text, or expanding the bindings, were unnecessary
  given the fallback.

To reproduce, with Alire and the [native build prerequisites](../storage.md#ada-interfaces-and-dependencies):

```sh
repo=$(pwd -P) # Start at this repository's root.
(
  set -eu
  umask 077
  scratch=$(mktemp -d /tmp/gnatcoll-probe.XXXXXX)
  trap 'rm -rf "$scratch"' EXIT
  cd "$scratch"
  alr -n get --only gnatcoll_sqlite=26.0.0
  cd gnatcoll_sqlite_26.0.0_*
  alr -n toolchain --select --local gnat_native=14.2.1 gprbuild=25.0.1
  alr -n update
  mkdir probe
  cp "$repo"/storage/sqlite/tests/gnatcoll_probe.adb \
     "$repo"/storage/sqlite/tests/gnatcoll_probe.gpr probe/
  export GNATCOLL_SQLITE=external
  alr -n exec -- gprbuild -p -P probe/gnatcoll_probe.gpr
  cd probe
  ./obj/gnatcoll_probe
  ldd ./obj/gnatcoll_probe
)
```

### Selected fallback: Sparrow SQLite 1.0.0

[Sparrow's published source][sparrow] uses native `sqlite3_bind_int64` and
`sqlite3_column_int64`, supports BLOB binding/reading with explicit lengths,
checks bind errors, and finalizes statements and DBs on scope exit. Alire
resolves the same `sparrow_core` 1.0.0 already used by Sparrow JSON; `libsqlite3`
is a system crate. [`test_sqlite_dependency.adb`](../../storage/sqlite/tests/test_sqlite_dependency.adb)
is compiled and run by `alr exec -- make test-storage`. With SQLite 3.46.1 it
verified full signed-64-bit extrema, the supported scaled bounds, values above
32 bits and 2^53, exact BLOB bytes, prepare/bind/reuse, explicit commit and
rollback, FK/STRICT rejection, read-only refusal of writes and missing paths,
bounded busy timeout, and release of an active statement/transaction on exception.
The Ada storage test and Python SQLite oracle independently qualify the
fixed-point conversion, distinct series keys, persisted integer values,
provenance, import validation, locking and rollback policies.

Remaining library limitations: Sparrow exposes `Constraint_Violation`, but
not primary SQLite result codes for other errors or a public column-type
accessor. The backend classifies a small set of known SQLite lock/corruption
messages and maps other errors to a sanitized generic category. Exact schema
validation and `STRICT` columns enforce types; returned market bars are checked
again by `Market.Bars`. Sparrow opens with URI support; the backend passes only
an absolute, validated filesystem path, not a caller-supplied SQLite URI.

## Verification

Debian 13, SQLite 3.46.1, Alire 2.1.1, Alire GNAT Native 14.2.1/GPRbuild 25.0.1:

```sh
make clean && make test && make demo
make clean # when switching compiler environments
alr build
alr exec -- make test
TZ=America/New_York alr exec -- make test-alpaca
alr exec -- make test-storage
```

All runtime checks use invented examples or fake transport. Python 3 is only
a test oracle. The Debian core job has no provider/SQLite packages; Alire CI
runs all three suites. Keep the database and original run archive private.

### R1: collector/importer manifest compatibility

The original importer at `134551b4bdcbd7b6713232bc55055135e88f2e01` rejected a
valid 38,827-byte v1 manifest as `invalid_dataset_file_size` (exit 1) before
writing anything. To generate the case, build `providers/alpaca/tests/alpaca_tests.gpr`
in the Alire environment and run `build/bin/test_alpaca PRIVATE_TEMP_DIR --large-manifest`
with a private temporary directory outside Git. The real collector's fake
transport drives 20 pages and 200 invented bars, with a 16,384-byte request and
100 unique 32-character symbols.

The [shared v1 manifest byte budget](../storage.md#v1-manifest-byte-budget)
replaces the 32 KiB cap. `make test-storage` checks that the same fixture imports,
both bars for a selected symbol query exactly, and the associated provenance
returns the original manifest bytes and digest. A cap-plus-one manifest, a
truncated manifest, and a manifest with a corrupted raw-page hash all fail
without changing any database rows or bytes.

[gnat-gpr]: https://github.com/AdaCore/gnatcoll-db/blob/v26.0.0/sqlite/gnatcoll_sqlite.gpr#L47-L61
[gnat-builder]: https://github.com/AdaCore/gnatcoll-db/blob/v26.0.0/sqlite/gnatcoll-sql-sqlite-builder.adb
[gnat-gnade]: https://github.com/AdaCore/gnatcoll-db/blob/v26.0.0/sqlite/gnatcoll-sql-sqlite-gnade.ads#L335-L417
[gnat-exec]: https://github.com/AdaCore/gnatcoll-db/blob/v26.0.0/sql/gnatcoll-sql-exec_private.adb#L98-L110
[gnat-bind]: https://github.com/AdaCore/gnatcoll-db/blob/v26.0.0/sqlite/gnatcoll-sql-sqlite-gnade.adb#L547-L598
[sparrow]: https://github.com/michael-hardeman/sparrow/blob/0ae415dade34b1ae5e9a932459a958f530fa3a49/sparrow_sqlite/src/sparrow-sqlite.adb