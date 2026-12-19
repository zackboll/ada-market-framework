# OPTIMIZATION-004 — deterministic intraday parameter sweeps

Base: PR #73 merge `ed03dc9ee437c1d32347ee1b30955434cab0b5cf`, second parent
`f8163601e93326c9c7f1df46d2adffa92efaa8d5`, both with tree
`7f064c13f1ca0e3d74291bd3e774389291740bb5`. The minute child is discovered by
the existing optimization project. No daily production units, financial goldens,
provider or storage interfaces change. See the [contract](../intraday-optimization.md)
and [compiled consumer](../example-minute-optimization.md).

## Reproduce

From the repository root use `make test-optimization-minute-core
test-external-optimization-minute`, `make demo-optimization-minute`,
`make mutate-optimization-minute`, and under pinned Alire `alr -n exec -- make
test-optimization-minute benchmark-optimization-minute`. Keep build trees
separate when switching toolchains. Mixing earlier non-PIE objects with the
system linker caused relocation errors in a baseline attempt; a clean archive
of the base passed the system checks. No linker flags were weakened.

The fixed example runs five strategies over six raw rows, five starts, 35
release callbacks and five completed finishes. The typed relative comparison
runs after snapshot destruction and leaves these counts unchanged. Exact
financial paths, event timing, SHA-256 framing, $6 excess profit, 0.06 excess
return, 39/37 wealth and 2/37 relative return are checked by the example and
core tests. Case A identities:

- Replay `a6b5f8cc0f0a97e1b4f364cf0a5a543a8928db0c6a380b12f7c40fa0dbc2c25f`
- Definition `a9f94a87051e400010861232b04aab64e479b4622475954fb79056dde149c700`
- Completed `1750b733ff733b48fb05991c1aeaa7180bdcbe0a86a0f9d2d7e6e880bf9c8f03`
- Trace 5 `f880d0cc4bb15f6aecebc52eafc8815bb0ac8a5d231252ca5999556c3299453a`
- Trace 6 `94a1593a92b9e79f25f36f7741649226d73a482222e2a46a2e1597329afddf57`

The allocation test compares each outcome to a direct account run. Ranked and
equal priorities share one snapshot ($111.63636362 and $117.16363635).
Refusal and missing-opening snapshots end at $109.63636362 and $111.63636362.

## Evidence and limitations

System GNAT 14 and Alire gnat_native 14.2.1 / gprbuild 25.0.1 exercise checked
O0 and O2 builds. The Alire probe instruments an isolated copy of the existing
portfolio **test** driver, not production. It matches each single-candidate
sweep to the direct run (every valuation, trace hash, statistics and both
performance views), whose output the existing independent Python oracles
verify. Seed 6006 supplies 1002 generated candidates per backend split evenly
between fixed, resize and allocation; with controls there are 1021 per backend,
1301006 checked fields combined per build. Multi-row ordering and exclusion
are tested separately with Python product enumeration. The fixed example uses
an in-memory calendar without a JSON byte digest, so the settlement oracle
uses its replay ID in place of the decoded calendar replay field. The general
SQLite/memory oracle verifies decoded replay inputs independently.

The maximum-work test uses 4096 excluded rows, 16 axes, 32 instruments and
128 entirely missing minutes. One unit less budget and a 129th minute fail
before Build. This is a preflight test, not a 16-million-slot timing result.
The mutation campaign requires clean controls on both sides, successful builds
and specific runtime detections: Cartesian order, raw workload (two variants),
capture budget, once-only dispatch, funding leakage, account dispatch, clocks,
stale counts, policy, trace binding and Finish cleanup. Separate extraction
and fourth-mark faults on the second admitted candidate each run 1000 times
under a 64000000-byte Linux address-space cap. This is a bounded reuse check,
not a general leak proof for caller-defined Ada types.

## Local measurements

Checked O2 Linux, one fresh process per row, SQLite input. Stride 1 is dense;
20 keeps every twentieth observation. Times in seconds; admission precedes
the sweep. Throughput is completed candidates per sweep second. Summary and
capture are inline payload bytes, peak is whole-process VmHWM in KiB. Trace
hashing includes serialization. Capture and summary result IDs matched for
every pair. These observations are not thresholds or portable guarantees.

```text
minutes width candidates stride mode admission_s preflight_s simulation_s hash_s summary_s total_s rows/s summary_B capture_B peak_KiB
7 1 4096 1 sweep 0.000613473 0.010298977 0.027040590 0.130725747 0.093956747 0.266135955 1.53906299507708E+04 7864320 0 13908
7 1 4096 1 curve 0.000590089 0.012876354 0.032254223 0.155940068 0.113431293 0.319245336 1.28302579180045E+04 7864320 3211264 17356
7 1 4096 20 sweep 0.000639032 0.011397583 0.015535293 0.147992018 0.034198720 0.213093950 1.92215687024432E+04 7864320 0 13964
7 1 4096 20 curve 0.000903690 0.016485811 0.019828600 0.213776013 0.045828402 0.300390800 1.36355707298626E+04 7864320 3211264 17448
390 10 10 1 sweep 0.013306102 0.000068459 0.028746918 0.102651884 0.001143911 0.132672999 7.53732867680182E+01 19200 0 7788
390 10 10 1 curve 0.011916980 0.000073919 0.032630231 0.127493968 0.001708553 0.161957327 6.17446594435335E+01 19200 436800 8140
390 10 10 20 sweep 0.002825263 0.000070252 0.007921203 0.142699275 0.001131718 0.151906308 6.58300509811614E+01 19200 0 6708
390 10 10 20 curve 0.002485434 0.000071244 0.005996306 0.105351803 0.001050747 0.112505365 8.88846500786874E+01 19200 436800 7052
9750 10 10 1 sweep 0.165932773 0.000075893 0.569442856 1.857817379 0.012735481 2.440290410 4.09787292488684E+00 19200 0 44092
9750 10 10 1 curve 0.156996590 0.000054282 0.532111635 1.770148133 0.017351759 2.319880103 4.31056759660480E+00 19200 10920000 49904
9750 10 10 20 sweep 0.023456850 0.000035917 0.112234414 1.916087684 0.007748110 2.036394058 4.91064092468492E+00 19200 0 31200
9750 10 10 20 curve 0.023422425 0.000041818 0.113599220 1.918764242 0.013609062 2.046410639 4.88660477492758E+00 19200 10920000 42204
100000 10 10 1 sweep 1.591360985 0.000059362 5.979083367 19.941743137 0.126580670 26.052791537 3.83836027160393E-01 19200 0 363428
100000 10 10 1 curve 1.544059477 0.000052419 5.414844180 18.709122139 0.152704248 24.281286548 4.11839791941489E-01 19200 112000000 421952
100000 10 10 20 sweep 0.238200623 0.000050745 1.196268563 19.440465685 0.073451477 20.716733498 4.82701580389853E-01 19200 0 260632
100000 10 10 20 curve 0.231030546 0.000053912 1.185753065 18.920788764 0.101591990 20.215233752 4.94676446618415E-01 19200 112000000 366404
```

Ten summary rows occupy 19200 bytes at every tested history length. Retaining
one million evaluations adds 112000000 bytes. Temporary replay and ledger
storage still scale with history. The fixed comparison needs six points per
side; large callers should use heap-backed buffers, not history-sized local
arrays. No parallel minute executor, ranking, walk-forward, service or UI
integration is included. Selection on these paths cannot validate a strategy.

## R1 — independent review of `971653b`

1. Both hosted documentation jobs and a clean checkout failed the exact
   measured-package comparison. The original local check preceded staging:
   inventory uses `git ls-files`, so it missed the untracked minute spec.
   Added `Market.Optimization.Intraday_Sweeps` to the expected set only.
   With 145 tracked specs, all 113 tests, guard, reproducible regeneration,
   inventory and Chromium source and guide checks passed. GNATdoc 26.0.0
   (20260415) measured 103 packages with zero gaps and zero accepted gaps.
2. Neither invalid starting capital nor the seeded cases exercised a loss
   to zero. With $2, $1 bars and $1 fixed fees, buying one share at opening
   3 and selling at 5 gives USD 2, 1, 1, 0, 0, 0. Both clocks show a $2
   loss and 100% drawdown. Defined/undefined returns are 4/2 for releases
   and 1/1 for sessions. Mean, deviation, Sharpe and annualized risk metrics
   are unavailable; cumulative return and ACT/365 CAGR remain defined at
   −100%. The direct run, captured sweep and independent oracles agree.
   After 1002 generated cases, 15 initial controls and four cancellation
   paths, this adds one case per backend (1022 each). Combined per build:
   2044 cases, 34382 releases, 6066 sessions and 1301620 fields.
3. Work and capture limits alone could not detect ignoring the raw row
   limit. At exactly 42 slots and 35 cells, Case A now rejects a budget of
   five for six rows despite one exclusion. `Limit_Exceeded` precedes both
   Build and factory calls (zero each). Removing only that comparison in a
   disposable copy compiled and triggered `PROGRAM_ERROR : raw candidate budget`.
   All 13 mutations were detected between clean controls; extraction and
   partial capture each passed 1000 bounded failure iterations.

Separate system GNAT and pinned Alire builds passed checked O0/O2 core and
external tests, with memory and SQLite probes under Alire. The demo and all
27 examples passed. Case A identities and Case B equities above are unchanged.
Only tests and this record changed; no production, golden or publication
evidence changes were needed. Repeat qualification on committed checkouts so
the tracked inventory matches CI.
