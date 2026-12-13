# BACKTEST-001 — Deterministic daily-bar simulated execution

## Scope and baseline

Starts at merge of STRATEGY-001 (PR #24): commit
`260d8e216c4b8cbf6dd1e3f336d9d634070eb402`, tree
`f01b4afaeae1418500cfa2883038230437bb1f51`. No dependency pins or compiler
selections changed. Public entry point: `Market.Backtest`, independently
buildable using `gpr/market_backtest.gpr`. The strategy runner gained a trusted
synchronous pre-release hook overload; replay exposes scoped calendar/key
metadata to holders of the snapshot. The strategy context is unchanged.

See [the contract](../backtest.md) for schedule validation, chronology, exact
quantity and price semantics, trace framing, memory and failure ownership, and
scope limitations. No provider, credentials, actual market data, order
submission, cash or valuation is used.

## Qualification

- Two-series hand-calculated cases: after a day-one close of `100.00`, the next
  opening fills the `100`-share target at `103.00`, not at that close. Repeating
  `100` produces no fill; `150` buys `50`; `40` sells `110`; omission leaves
  the target alone; explicit zero allows a later sale of `40`. An exact
  `0.00000001` fill remains in the ledger and the last target is unresolved.
  Maximum representable quantity is also bought and sold exactly.
- Changing non-open OHLCV, including zeroing volume, preserves opening fills;
  changing a later open changes only that fill. Each fill's UTC opening is
  after its originating availability. The ordinary runner and backtest
  callbacks see the same complete batches and accepted targets. Warm-up
  decisions are rejected; missing sessions remain explicit and do not advance
  the example indicators.
- Empty replay, all-missing releases, multiple consecutive missing openings,
  out-of-scope calendar entries, schedule ordering, invalid dates/times,
  overlapping and equal clocks, duplicate symbol, adjusted data, non-USD, and
  the maximum 131,072 observations and 131,040 fills are covered.
- Failures in `Start`, `On_Release`, target validation and successful `Finish`
  return no result; a new run starts fresh. A synthetic failed opening hook
  exercises the exact runner cleanup path and preserves the original
  exception when cleanup raises. Public inputs cannot deliberately violate
  the internal execution invariants; there is no production fault switch.
- Repeated runs, independent strategies and snapshots, reversed selected keys
  and proposal order, and delayed callbacks produce identical trace bytes.
  `make demo-backtest` runs a public-API-only two-symbol moving-average
  example. A separate Python test uses integer ticks and integer SMA
  comparisons to reconstruct the full canonical trace (using the replay
  digest from the header), including opening/decision timing and missing data.

## Performance

`alr exec -- make benchmark-backtest JOBS=4`, Debian 13 x86-64 on an AMD Ryzen
9 7945HX with Alire 2.1.1, `gnat_native=14.2.1`, `gprbuild=25.0.1`. Switches:
`-gnat2022 -gnata -gnato -gnatf -g -O0 -O2` (last optimization level wins).
The representative ten-year-sized workload has 2,520 invented sessions,
not an exchange calendar; maximum has 4,096. All observations are present.
Each strategy evaluates a target per series on every day. The flat probe uses
zero throughout; the fill probe alternates nonzero and zero. Measurements
below are one run per probe, in milliseconds, with no timing gate:

| Series × sessions | Probe | Snapshot admission | Backtest validation, allocation + replay digest | Runner / reconciliation and fill recording | Trace generation | Peak RSS (KiB) |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 10 × 2,520 | Runner only | 6.86 | 16.40 (digest only) | 5.37 | — | 11,544 |
| 10 × 2,520 | Flat | 6.87 | 17.89 | 7.59 | 2.06 | 11,860 |
| 10 × 2,520 | 25,190 fills | 7.64 | 20.69 | 9.68 | 21.53 | 11,860 |
| 32 × 4,096 | Runner only | 40.05 | 89.48 (digest only) | 34.25 | — | 26,732 |
| 32 × 4,096 | Flat | 35.59 | 81.64 | 37.14 | 9.22 | 34,164 |
| 32 × 4,096 | 131,040 fills | 36.96 | 90.98 | 43.02 | 84.44 | 34,276 |

Opening schedule construction took under 0.06 ms; result admission is timed
from entering `Run` to `Start`, including the replay digest. Flat and fill
probes exercise the same validation and dispatch; the difference in processing
time (about 2.1 and 5.9 ms respectively) combines fill arithmetic, open
retrieval, recording and measurement noise, not isolated component timings.
Trace encoding uses a counting sink (3,529,144 and 17,389,806 bytes in the
fill workloads), without filesystem writes. RSS is `wait4` process peak,
including runtime, snapshot and result, not the size of the result alone.

## Regression and documentation

All commands in the requested serial matrix passed after updating the
documentation inventory's expected measured package set and rerunning the
documentation group. The optional previous-client/service compatibility case
in `test-export-import` skipped because reviewed baseline binaries were not
provided. No other cases reported a skip. The pinned GNATdoc checks verified
byte-identical site regeneration, inventory of 70 specifications, and no new
coverage gaps. The accepted 513-entry baseline and publication gates are
unchanged; `Market.Backtest` is fully documented in measured coverage.