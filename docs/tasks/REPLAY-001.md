# REPLAY-001 — Provider-independent historical market replay

Starting point: `origin/main` including WEB-006 PR #21, commit
`26d7045e1017eee3dac5265c09526d5883b0ba76`, tree
`08cc10d2e7c8a02bb5a5df2f463b5f27cfcd1982`.

## Implementation and qualification

- `Market.Replay` validates a bounded daily snapshot, then advances independent
  cursors in modeled-release order on an immutable in-memory copy. The release
  envelope has a sequence, session date, modeled time and warm-up/evaluation
  phase. An ordered slot for each full key records present/absent explicitly;
  only present slots contain the original bar. Nothing is emitted before its
  release as modeled by the operator's calendar.
- `Market.Replay.SQLite` uses read-only v1 path/schema admission and a single
  scoped `BEGIN DEFERRED` read transaction. A separate compatible rollback
  writer attempts a commit at the start of the second query. A test-only
  interposer verifies that the first query has already finalized, the reader
  is still in `SQLITE_TXN_READ`, and the single read-only handle closes with no
  live statements. The writer gets `SQLITE_BUSY`, then can acquire an exclusive
  transaction and commit before the first advance. That commit is visible to a
  new capture, not to the already admitted snapshot. Additional cases cover
  busy admission, invalid/malformed/off-calendar rows, bounded overflow,
  cleanup and unchanged bytes without a writer.
- The standalone Ada tests exercise same-symbol key variants, key permutation,
  empty schedules and empty series, missing slots, cutoff equality and rejection,
  scheduled-only/whole-day range validation, failure atomicity, clock transitions,
  reset, independent cursors and the exact hard workload ceiling. Replay SMA 20,
  EMA 50 and RSI 14 match direct incremental updates through missing and
  warm-up periods. Adding later rows or changing later prices leaves the tested
  early batches and indicator values unchanged.
- An independent framing and SHA-256 oracle checks exact SQLite output and
  content identity over reversed insertion order, another private file location,
  consumer delay and a process-local wall-clock perturbation. Tests check
  content/configuration changes including byte-only calendar changes and that
  tighter ceilings that admit the same snapshot leave its identity unchanged.
- `test-replay` needs no database backend or Python. Hosted Debian checks run
  that target and hosted Alire checks also run `test-replay-sqlite` using only
  private temporary synthetic v1 databases. No pins were changed.

See the [replay contract and canonical representation](../replay.md).

## Performance

Run `alr exec -- make benchmark-replay` from the root. One representative local
run on x86-64 AMD Ryzen 9 7945HX, Debian 13, GNAT Native 14.2.1, GPRbuild 25.0.1,
system SQLite 3.46.1 (with enabled assertions and overflow checking, Ada `-O2`
in separate `replay-opt` directories):

| Phase | 10 × 2,609 (26,090 rows) | 32 × 4,096 (131,072 rows) |
| --- | ---: | ---: |
| SQLite capture end to end (includes validation) | 18.95 ms | 93.10 ms |
| Separate SQLite bounded read/decode only | 13.27 ms | 69.34 ms |
| Validation/copy of prebuilt rows in memory | 3.37 ms | 17.49 ms |
| Snapshot digest | 17.08 ms | 100.33 ms |
| Delivery and presence enumeration | 1.89 ms | 22.97 ms |
| Delivery with SMA 20, EMA 50, RSI 14 | 5.93 ms | 46.32 ms |
| Whole benchmark child peak RSS | 23,360 KiB | 68,308 KiB |

The ten-year fixture uses invented weekdays in 2000–2009 inclusive; no
historical holiday schedule is assumed. The maximum uses 4,096 consecutive
invented dates. Each run verifies all rows are delivered and the independently
generated in-memory snapshot has the same digest as SQLite. Timings use a
monotonic benchmark clock outside the library and exclude fixture generation,
calendar decoding, and indicator setup. The read-only control is a separate
timing, not subtracted to infer validation. Peak RSS (`wait4`) includes runtime,
SQLite/decoder activity and the benchmark's extra prebuilt rows and second
snapshot for comparison; it is not the memory cost of one snapshot alone.
No wall-clock threshold runs in CI.

## Limitations

Completed daily observations only. No strategies, execution events, same-close
fills, portfolio logic or live streaming. A supplied calendar can be wrong or
incomplete; exact snapshot replay does not eliminate survivorship or revision
bias or establish an acquisition vintage. Actual market data and operational
paths were not used in qualification.