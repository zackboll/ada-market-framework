# VALIDATION-011 — continuous intraday validation

## Pre-implementation audit

PR 78 merged at `ca5bf813133868f0b5c8baf97bbf88de8fec8a48`, tree
`b231b81126b78609e4d073529d0e28ef3f71dc28`.

Daily segmented execution separates the ledger from the strategy lifetime.
Minutes need two clocks as well: advance the opening cursor through *all*
labels at or before publication (including ties), but mark only released
closes. Missing openings are coverage events, not missing releases. Unlike
independent holdouts, an opening processed before the outgoing final
publication could execute a retiring target. Require strict separation at
live transitions; retain inclusive initial training availability.

Use the minute runner per lifecycle, with local sequence including warm-up.
Keep evaluation-only ledger sequence for decisions and marks. Compare mark
labels, not potentially colliding local sequence numbers, for allocation.
Warm-up must have separate synthetic feedback. Retire desired quantities
and refusal bits after selection, preserving actual shares, basis and marks;
only unresolved origins are cancellations. Do not retire at EOF.

Reuse the holdout projection, ranking and selection-v2 encoder without
calling its test factory. Use minute performance on the single journal:
session closes alone cannot recover intraday peaks or troughs.

## Implementation and qualification scope

Implementation `f73649e7e813d0ef2d6b2ab5f33250bc6a5efe00`, tree
`2a8e6bce11471b77061bd213bb5d23eb3e7f7805`. The subsequent ledger commit
and GitHub integration identities belong in the PR description.

[Guide and compiled example](../intraday-continuous.md). The generic
`Market.Validation.Intraday.Holdouts.Continuous` keeps Describe with Result
and calls `Market.Backtest.Intraday.Portfolios.Run_Segmented` in the parent
so it can share the private journal and both runner paths. There is no
second settlement or performance implementation. A nested callback profile
triggered an internal compiler error in system GNAT 14.2; separate typed
factories avoid that problem and preserve account dispatch. No production
SQLite, command-line, web, live data or order dependency was introduced.

## Independent calculations and simulator checks

- A: 10 × $10 uses $100 at opening three. Final closes $11 and $12.10
  value those shares at $110 and $121, so $10/$100 and $11/$110 both
  yield 10%, compounded 21%. One buy, no sales, no cash, no costs, $100
  basis, $0 realized and $21 unrealized. The first zero target is retired;
  the last is pending. Six factory/finish pairs (four training plus two
  replacements), ten valuations. Both training selections choose ordinal
  one. The reset second test instead refuses $110 three times and ends
  with $100. Rolling and expanding select identically to the independent
  second training window in each mode.
- B: the sole winner buys four A at $10.10, paying $1. Cash $58.60 plus
  four times $20 peaks at $138.60. A $100 B open is unaffordable. Exit
  $130.60 retains the refused B buy and zero A target. Both retire and
  the B refusal bit clears. Missing A at opening six retains the $18
  release-five mark. Opening nine sells two A at $11.88; $23.76 less $1
  less half of $41.40 basis realizes $2.06. Cash $81.36 plus $18 marked
  value is $99.36. Remaining basis $20.70, unrealized −$2.70, no B,
  one missing opening, one refusal, $2 fees and $0.40 + $0.24 slippage.
  Equity: 100, 98.60, 138.60, 130.60, 130.60, 130.60, 106.60,
  105.36, 97.36, 99.36. Changes +30.60 and −31.24 reconcile to −0.64.
  Releases 3→9 lose 41.24/138.60 (29.75469%); session ends lose
  31.24/130.60 (23.92037%). Also tested with one session of warm-up.
- A separate independent walk-forward regression marks 100, 100, 98,
  100, 100: 2% release drawdown versus zero at session ends. Assertions
  retain the 009 selection-v2 and 010 rolling goldens and now also pin
  the 010 expanding digest recorded in its ledger.
- One share quantum costing one USD tick marks to zero at a one-tick
  close and recovers at $1. Actual simulation, not a fabricated report:
  the second fold has no return. Fabricated numerical vectors in older
  performance and analysis suites are not counted as continuous paths.

## Chronology, resources and failure tests

A changed last close changes the complete identity but not either training
selection or the first fold. Mutating common settings in the factory does
not change the result. Caller replays have finalized before inspection.
Tests distinguish initial equality from rejected live ties, verify a split
overnight clipped all-missing fixture and exercise fresh allocation feedback
with a carried sequence-one mark at replacement callback one. A first live
missing observation cannot import the warm-up close. Reusing a trace after
sink failure succeeds. Empty, excluded and later filtered selections fail;
parallel factory, construction, Start, warm-up, forbidden warm-up decisions,
evaluation, account, invalid targets and Finish failures exercise recovery.

The expanding admission fixture fits exactly two folds, four raw candidates,
six evaluations and rows, 30 training + 10 warm-up + 10 live slots, 25
records, ten valuations, per-fold maxima 3/3/30, concurrent capacity ten.
Each of the 13 ceiling components and capacity was reduced by one in
isolation. All failed before a factory, including last-fold growth.
Sequential, 1/2/4/32 requested workers and a capped pool agreed on both
hashes. Larger grids below actually used four workers.

## Reproduction

`make test-validation-minute-continuous` runs checked O0/O2. Seed 110011:
1,400 cases per build, 1,095 completed, 235 invalid and 70 no-winner.
Zero mismatches in 256,807 exact values and 2,190 ratios. The independent
integer/Fraction model sorts the two event streams, simulates both choices
(cash has zero gain), and compares boundaries, winners, training profits,
changes, cancellation origins and flags, event sequences, dispositions,
post-fill quantities, provenance, fold ownership, every valuation's cash,
basis, realized/unrealized, costs, notionals, equity, net result and both
maximum drawdowns. Absolute tolerance 1e-12 only for dimensionless drawdown
fractions converted to binary floating point and printed. Money uses ticks,
including ties-to-even reductions. Generated scenarios use one instrument;
the two-instrument acceptance case separately tests canonical slot behavior.

The independent Case A encoder reconstructs the replay and plan IDs, full
trace bytes and validation hash from synthetic inputs with the existing
selection-v2, parameter and configuration digests as opaque upstream values.
The fixed golden lines below are mode, validation digest, trace digest;
account rows are B without and with warm-up.

```text
ROLLING 8d8ed29635093b4a0d31a22b57d2b8bb1dc5c7b265e7b431bfe0f9552239f38f 99c980021bee604cca86c8c2a0be14331f52f13703b83881ba41024011b8a1e8
EXPANDING 2074e44b4764680a753d8238953abc01d4f01c7dbc1fde41bbabfa94478f786e 6ad5f14b66a39a110b79ca7c3974a5796da4552e236333b32cf2950daee7ed49
account 28a4e58c5010e12f6ac30cd10087a6c1ee5c73e101d6bb98b17c528c2a6f5a67 1bbb64cddddab11606cadb43129c021570caf5ffb8805c97c03a8bf1023a012f
account 72fa410ad2f70a0e9bf45926f569a15968caf9a6c282f70693435be16eccc0b1 72a657232bda1b3b08e04376949dd2901d52be60f129af32960cee3f62875fde
```

`make mutate-validation-minute-continuous`: 17 independently compiling
faults detected. Clean control before the first and after every restoration.
Boundary invariant assertions detect reset funding, lost shares or basis,
retained purchase or sale, retained refusal and lost mark. Other diagnostics
cover freshness, warm marks, ties, wrong winner, changed training funding,
missing workload, peak reset, clock substitution, cleanup masking and a
missing trace field. Separate disposable injections in settlement and EOF
reconciliation verify the expected phase, six starts and finishes, one
failed cleanup, same-process recovery and restored controls. The harness
removes objects, archives and executable to avoid same-tick stale linking;
no compilation failure, timeout or crash is counted as detection.

## Linux characterization

`make benchmark-validation-minute-continuous`: checked O2 disposable
instrumented copy, three fresh processes per row, 60 total. Five-minute
sessions, initial training two, test and warm-up one each. Times in ms are
individual medians, so need not add exactly. Plan includes admission; train
includes slicing; select includes ranking and evidence; warm includes Start;
live is residual including setup, dispatch, settlement and result ownership;
trace streams into SHA-256. Total through Describe excludes input admission
and the later retained-size probe. Workers are verified (0 = sequential).
Journal bytes use Retained_Bytes; retained is a structural estimate including
rankings, fold records and boundary elements, excluding allocator overhead,
indirect strings and spare boundary capacity. Peak RSS is maximum Linux
wait4 KiB, including process overhead, not a measure of retained Ada data.
No timing threshold. All paired validation hashes agree.

```text
mode folds raw width workers plan train select warm live trace analysis total slots journal retained peak_KiB
Rolling 4 64 1 0 0.0060 15.9942 3.9646 0.0084 0.2409 0.0981 0.0467 20.5434 2600 10128 364944 14272
Rolling 4 64 1 4 0.0118 17.1251 6.7578 0.0151 0.4692 0.1726 0.0873 24.6389 2600 10128 364944 14272
Rolling 16 64 1 0 0.0169 78.5287 18.9712 0.0448 1.1738 0.5381 0.1030 97.9888 10400 38448 1457712 14272
Rolling 16 64 1 4 0.0120 29.4138 14.0095 0.0348 0.8266 0.3102 0.0618 44.6322 10400 38448 1457712 14272
Rolling 64 64 1 0 0.0284 223.6216 53.1907 0.1101 2.6926 1.0976 0.0836 280.7670 41600 151728 5828784 14272
Rolling 64 64 1 4 0.0320 172.9526 80.0905 0.1909 4.9924 1.0861 0.1252 259.4554 41600 151728 5828784 14272
Rolling 16 64 2 0 0.0113 68.3464 14.0714 0.0444 1.0617 0.3171 0.0509 83.9059 20800 56016 1490128 14272
Rolling 16 64 2 4 0.0114 28.3099 13.3885 0.0481 1.1277 0.3275 0.0652 43.0654 20800 56016 1490128 14272
Rolling 4 4096 2 0 0.0079 1417.6806 262.7288 0.0244 2.3331 0.1130 0.0814 1676.6233 327760 14736 21178384 48024
Rolling 4 4096 2 4 0.0102 669.2552 321.5875 0.0349 2.5228 0.1995 0.1115 991.3033 327760 14736 21178384 47628
Expanding 4 64 1 0 0.0117 51.7728 6.9569 0.0173 0.5309 0.2214 0.1118 59.7633 4520 10128 364944 14272
Expanding 4 64 1 4 0.0109 17.4282 6.2596 0.0145 0.4622 0.1620 0.0859 24.6010 4520 10128 364944 14272
Expanding 16 64 1 0 0.0157 233.4215 16.9963 0.0363 1.2381 0.3331 0.0670 252.1103 48800 38448 1457712 14272
Expanding 16 64 1 4 0.0172 122.3805 24.7547 0.0606 1.7150 0.5836 0.1137 150.1501 48800 38448 1457712 14272
Expanding 64 64 1 0 0.0396 3479.7677 80.5525 0.2054 6.5835 1.3132 0.1642 3568.6056 686720 151728 5828784 14272
Expanding 64 64 1 4 0.0361 1580.7909 97.5640 0.2616 8.8306 1.9706 0.2158 1692.1211 686720 151728 5828784 14272
Expanding 16 64 2 0 0.0140 260.3475 16.1312 0.0524 1.4942 0.4040 0.0889 279.4849 97600 56016 1490128 14272
Expanding 16 64 2 4 0.0169 130.6856 19.0105 0.0654 2.0548 0.3788 0.0676 152.2796 97600 56016 1490128 14272
Expanding 4 4096 2 0 0.0077 1852.1541 292.6919 0.0284 2.6047 0.1544 0.1078 2147.7871 573520 14736 21178384 47148
Expanding 4 4096 2 4 0.0101 986.7212 291.4999 0.0257 2.2068 0.2007 0.1202 1280.7913 573520 14736 21178384 47756
```

At fixed width, increasing 4→16→64 folds grows the journal from 10,128 to
38,448 to 151,728 bytes independently of training mode. At 64 folds expanding
charges 686,720 versus rolling 41,600 slots but both retain an estimated
5,828,784 bytes. Four folds with 4,096 candidates retain more ranking data,
not more financial history. These timings characterize this host only.

## Regression and publication record

System GNAT 14.2.0 and an independent Alire copy using `gnat_native=14.2.1`
and `gprbuild=25.0.1` passed the new core and outside-tree consumer at
checked O0 and O2. The system and pinned oracles each reported the same
counts above twice. The pinned SQLite test compiles its own storage adapter
consumer: memory and SQLite produced the expected Case A output and identical
rolling trace and validation IDs at O0 and O2 (including both selections and
cancellation). The zero-argument demo compares the external program's output
to the checked file before displaying it.

Regression groups passed: minute replay and SQLite replay (Alire), strategies,
backtest, portfolio, account, allocation, performance, benchmarks, sweeps,
parallel sweeps, optimization analysis, holdout and independent walk-forward;
daily portfolio, validation and continuous validation; associated external
consumers, 31 compiled API examples and three storage examples. The existing
walk oracle still reports 1,102 valid and 498 invalid cases. The performance
and benchmark numerical checks respectively compare 13,383 and 49,594 fields
without discrepancies. Both hosted Ada lanes now run the new core and
external targets without changing their 20/30 minute budgets. Mutation and
characterization remain local.

With the release GNATdoc 26.0.0 (20260415), `make test-docs` (113 tests),
`make docs-guard`, `make docs-check`, `make docs-inventory` (154 specs, 278
bodies), `alr -n exec -- make docs-coverage` (zero gaps), and `make docs-browser`
(71 guides and 19 source pages) passed. The earlier unpinned GNATdoc lacked
the required version suffix. Source pin adoption newly authorizes
`docs/intraday-continuous.md` and `examples/ada/example_minute_continuous.adb`;
changed published inputs are `docs/architecture.md`, `docs/index.html`,
`docs/intraday-account-feedback.md`, `docs/intraday-portfolio.md` and
`docs/intraday-walk-forward.md`. No published Ada source body changed.
The measured validation project covers the new generic specification.

This is historical research only. The synthetic fixtures are not evidence
of trading profitability. No cost-sensitivity, benchmark adapter, inference,
regime, optimizer, distributed execution, persistence or live integration
extension is included.
