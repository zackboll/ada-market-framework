# BACKTEST-004 — Causal execution on completed one-minute bars

## Admission and chronology

Base `ee9839ca1fdc1c5d576e4cf98fe472c03da70079` includes reviewed strategy
head `086cf394469605d64dcd7e268c2d1d5444fe9fe9` as second parent and has tree
`6f6dcce3f9580563283d552a15f5381239ad9841`. The baseline passed, including
the replay and decision identities, daily execution, portfolio (5009-byte
trace) and independent research checks. A fresh Alire workspace resolved
GNAT 16 by default; the baseline was repeated with explicit local CI pins.

See [execution and wire contract](../intraday-backtest.md) and the
[standalone application](../example-minute-backtest.md). The runner owns
validation and cleanup. A private forwarding strategy drains a second cursor
through each release, including ties, before dispatch. The only transition
that changes desired shares is consumption of a validated proposal. Thus an
opening can see no proposal published at or after that instant. The strict
inequality is checked again before recording a pending origin. The last
release drains the schedule even with no accepted targets. No data access,
calendar inference, daily contract change or account settlement is involved.

## Reproduction

Use clean trees and check `which gnat gcc gprbuild` both directly and under
`alr -n exec --`. Select `alr -n toolchain --select --local gnat_native=14.2.1
gprbuild=25.0.1` then `alr -n update`. For system GNAT 14.2.0 (Debian 13,
gprbuild package 2025.0.0-4), only the storage-dependent checks need private
build copies of pinned Sparrow sources/configs on `GPR_PROJECT_PATH`.
Use the following matrix directly or via `alr -n exec -- make` with
`OPTIMIZATION_FAULT_RUNTIME=pinned` for the pinned optimization fault test.

```sh
make build-backtest-minute test-backtest-minute-core test-external-backtest-minute
make test test-indicators test-replay test-replay-sqlite test-replay-minute
make test-strategies test-strategy-clock test-strategies-minute test-external-strategies-minute test-reference-strategies
make test-backtest test-backtest-minute test-portfolio test-backtest-cli test-external-research
make test-optimization test-optimization-analysis test-validation test-validation-continuous
make test-validation-sensitivity test-validation-benchmarks test-validation-statistics
make test-validation-stability test-validation-regimes test-validation-overfitting
make test-examples test-examples-storage test-intraday
```

`make test-docs docs-guard`, `make docs-check docs-inventory`,
`alr -n exec -- make docs-coverage` and `make docs-browser` use the
[documentation toolchain](../api-documentation.md). The new specification
is measured under the existing library, not added to native published sources.

## Synthetic evidence

- The worked test has 10 callbacks, 1 warm-up, 9 publications, 9 intentions,
  18 of 20 observations, 3 buys, 1 sell and 2 missing events. A ends at 0
  wanting 1.25000001 and B at 3 wanting 0. Golden decoded-calendar trace:
  2362 bytes, `cd1233c0474ac4b9e1e315850f3e59655c0e744fd7b5c4d918ed490bc4f567c9`.
- Python seed 4004 selects the maximum eligible decision from complete
  histories separately at every opening, with integer coefficients and UTC
  datetimes. Independently sort wire records including ties. Compare complete
  bytes and SHA-256, callbacks and indexed evidence, not just final balances.
  Per backend: 2000 generated cases, 29973 releases, 30053 targets, 52833
  events, 11542 fills, zero discrepancies. Concatenated trace SHA-256:
  `794995f6da074b0c866bc590451628ffa1cc14eeb08da054b5791223d81bf4d1`.
  SQLite simulation waits on a pipe until the existing audit reports close;
  reopens and prepares without the reader abort. Its shifted real clock and
  memory's normal clock agree. Perturbations compare records independently
  of the snapshot-wide digest. Dedicated cases cover lag through seven days,
  exact ties, maximum shares, simultaneous fills, missing and clipped spans,
  leap midnight and weekend carry, cancellations and replacement in a break.
- Core checks include four concurrent tasks, detached results, bad indexes,
  initialization, decision, callback, cleanup and sink failures. A system
  build linked with `-largs -fsanitize=leak` also passed without a leak report.
  Zero is an admissible ceiling; negative ceilings and unsupported model
  literals are excluded by the parameter types. Replay itself rejects wrong
  timeframes, incomplete strict snapshots and oversized geometry. Empty-bar
  stress runs reserve all million events at 10 and 32 keys.
- `make mutate-backtest-minute` exports committed HEAD for each trial, builds
  from scratch, and checks the exact runtime exception text. Both clean
  controls passed, as did separate injected reconciliation and decision
  consumer failures with failed cleanup outcome. All 20 mutations compiled
  and were detected: inclusive eligibility, originating opening, ignored and
  doubled lag, premature replacement, release-first trace tie, close pricing,
  stale close at a gap, dropped intent, omission as zero, ignored zero,
  redundant fill, interval reset, forced sale, one-tick quantity error,
  lost label, reversed simultaneous events, missing wire price and pending
  intent, and masked exception. For the 60-second contiguous fixture, ignoring
  lag and accepting equality advance the same opening; one mutant changes the
  derived horizon, one the comparator. Reversing slot traversal reproduces
  proposal order for the simultaneous reverse-submission fixture.

## Performance

`alr -n exec -- make benchmark-backtest-minute JOBS=8` on Debian 13 x86-64,
Linux 6.12.121, Ryzen 9 7945HX, Alire 2.1.1 with the above pins. Compiler
switches `-gnat2022 -gnata -gnato -gnatf -g -O0 -O2` (last wins). One sample
per synthetic SQLite workload, not a timing gate. Daily 390-minute intervals
with overnight gaps. Dense lag 120 seconds, sparse every twentieth observation
with seven days of lag. Flat 390 case; otherwise frequent zero/one changes.
Runner is STRATEGY-003 on the same admitted input and rule with counting
consumer; full includes validation/allocation through strategy finish. Init
measures entry to Start and is part of full. Encode is a separate counting
sink. Delta is full minus runner. Rates use full time. Peak is process VmHWM;
arrays are retained capacities from GNAT representation sizes, excluding
fixed headers, alignment and owned key strings. See the guide for bounds.

| N | K | Stride | Admit ms | Runner ms | Init ms | Full ms | Delta ms | Encode ms | Peak KiB |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 390 | 1 | 1 | 1.2448 | 0.0995 | 0.0038 | 0.1495 | 0.0500 | 0.1413 | 4848 |
| 1950 | 1 | 1 | 4.9302 | 0.5761 | 0.0891 | 1.0284 | 0.4520 | 2.3265 | 5668 |
| 9750 | 1 | 1 | 18.7260 | 2.7405 | 0.2677 | 4.1026 | 1.3620 | 8.9191 | 9936 |
| 100000 | 1 | 1 | 181.6813 | 26.9836 | 0.7987 | 40.0034 | 13.0200 | 92.1848 | 41204 |
| 100000 | 1 | 20 | 63.3451 | 6.2227 | 0.8610 | 15.3807 | 9.1580 | 56.0073 | 24624 |
| 100000 | 10 | 1 | 1366.2520 | 238.0643 | 1.2950 | 365.0842 | 127.0200 | 650.6863 | 227972 |
| 100000 | 10 | 20 | 211.9677 | 37.8506 | 1.2922 | 77.2546 | 39.4040 | 291.5794 | 72244 |
| 31250 | 32 | 1 | 1378.7438 | 258.6091 | 1.4424 | 390.8393 | 132.2300 | 618.2669 | 218244 |

| N | K | Stride | Releases/s | Slots/s | Fills/s | Fills | Trace bytes | Arrays bytes |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 390 | 1 | 1 | 2609551 | 2609551 | 0 | 0 | 45334 | 43840 |
| 1950 | 1 | 1 | 1896068 | 1896068 | 1786194 | 1837 | 468716 | 218560 |
| 9750 | 1 | 1 | 2376538 | 2376538 | 2239308 | 9187 | 2361881 | 1092160 |
| 100000 | 1 | 1 | 2499788 | 2499788 | 2355525 | 94229 | 24610923 | 11200160 |
| 100000 | 1 | 20 | 6501645 | 6501645 | 316175 | 4863 | 15606850 | 11200160 |
| 100000 | 10 | 1 | 273909 | 2739094 | 2581021 | 942290 | 148680918 | 47201600 |
| 100000 | 10 | 20 | 1294421 | 12944212 | 629477 | 48630 | 58645822 | 47201600 |
| 31250 | 32 | 1 | 79956 | 2558596 | 2410730 | 942208 | 141538935 | 42255120 |
