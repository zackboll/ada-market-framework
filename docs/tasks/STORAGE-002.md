# STORAGE-002 — Incremental historical data collection

Baseline: `02ff93069d3e20b9c8b86a757f9854982e743e46` (main, merged PR #5).
See [the operator guide](../incremental-collection.md) for commands, format,
bounds, recovery, and limitations.

## Public Ada interfaces

- `Market.Collection`: `Create_Calendar`, `Build`, `Includes`, `Count_Missing`,
  and session/identity accessors. `market_collection.gpr` imports only the
  storage contract and core; `Market.Storage` and the SQLite schema are unchanged.
- `Alpaca.Sync`: `Load`, `Plan`, `Request_For`, `Synchronize` and typed results.
  `market_sync.gpr` remains transport- and backend-agnostic at link time.
- `Alpaca.Collector`: optional shared `Work_Budget`, `Allow_Empty`, and
  a completed run's bar count. Standalone collection policy is unchanged.
- `Alpaca.Storage_Import.Import_Run`: optional pre-write validation of verified
  request/rows and a distinct zero-observation result. The write transaction
  is still owned exclusively by the storage backend.

## Offline qualification

The synthetic tests use the provider suite's shared fake transport and clock,
real raw archives, the production importer, and the production SQLite backend.
Python queries SQLite independently and exercises CLI read-only behavior,
strict file validation, empty-archive recovery, and sanitized output. No
authenticated collection or real market data is used.

```sh
make test
make demo
make clean   # separate the Debian and Alire compiler environments
alr build
alr exec -- make test
TZ=America/New_York alr exec -- make test-alpaca
alr exec -- make test-storage
alr exec -- make test-sync
git diff --check
```

All checks passed locally on Debian 13 with Alire 2.1.1, GNAT Native
14.2.1/GPRbuild 25.0.1, and SQLite 3.46.1. The synchronization suite passed 77
Ada checks in seven scenarios plus the Python CLI and SQLite oracles, both
with the default timezone and with `TZ=America/New_York`.

The empty SQLite example plans four eligible sessions in one window including
the shortened July week. In the synthetic partial-response test, that window
returns two bars (`new_bars=2`, `remaining=2`, `incomplete`). A second sync
plans two one-session windows, inserts only the two missing bars, and reports
`remaining=0`. The tests also verify that a conflict rolls back one archive
without erasing previously committed observations and that an offline import
can recover an archive that could not initially be written to SQLite.