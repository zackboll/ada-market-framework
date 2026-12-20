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

## R1 — committed-tree correction and requalification

Reviewed PR 79 at `feb7633f0fbea845894a6d36af54cb9e9b75564b`, tree
`5c8cdaf4aab8e61ba8ca2380905fa8056c81a14d`. R1 code and tests:
`9990f1a75a7a8b81d015016d145db1a750fed84b`, tree
`abc717b85a1df9bd4412266643a6d48d355396a6`. Delivery and trial-merge
identities are in the PR, not self-references in this record.

### What failed and why the original record did not catch it

The earlier local results are **not** a pass for the committed revision.
Both [Alire PR](https://github.com/zackboll/ada-market-framework/actions/runs/50589267375/job/156099348508)
and [push](https://github.com/zackboll/ada-market-framework/actions/runs/50589263679/job/156099337103)
jobs failed at Makefile:396: the Python ownership audit asserted a direct
`return execute (input, self, settings, notify'access);`. Reproduced with
`alr -n exec -- make test-portfolio-minute` on the reviewed commit. The
Ada settings tests passed first; a core run cannot qualify this full target.
The wrapper actually calls Standalone. R1 checks the exact fixed, account
and segmented paths including the bound closures, nested declarations and
factories, validation before copy and owned reads afterward. Fourteen
negative source controls exercise caller reads even under by-copy passing.

Both [GNATdoc PR](https://github.com/zackboll/ada-market-framework/actions/runs/50589267382/job/156099348479)
and [push](https://github.com/zackboll/ada-market-framework/actions/runs/50589263742/job/156099337104)
jobs failed at Makefile:843. Reproduced with `make test-docs`: one of 113
failed. The exact measured set lacked the new Continuous child. The old
154/278 counts were pre-staging: `git ls-files` excluded the then-untracked
continuous specification, its body, the example body and the test driver.
The reviewed and R1 trees both contain **155 specifications and 281 bodies**.
The exact-set test now includes `Market.Validation.Intraday.Holdouts.Continuous`
as measured under `gpr/market_validation.gpr`. No scope or exclusion change.

### Chronology and financial evidence

A disposable direct caller against the reviewed commit observed these second
factory arguments *before Start* for the same preceding history:

| Last observation | Prior factory digest | Initial present/missing |
|---|---|---|
| $12.10 | `8795484f39c6cfaf962287abad13c307c49da20ee98a9a3e99453836c58a0791` | 10/0 |
| $9.00 | `664beb9a582ddc068a50d17880a684037c1c751f1c7c30cfdae5c18fa153e726` | 10/0 |
| absent | `1ab7379a4c661c576665455df833ff49fafa00bb0c7234b4f4cb7b103843b28f` | 9/1 |

The first exit also said $0 profit and zero pending despite $110 equity.
Re-running this caller against R1 showed identical initial 0/0, first
exit 5/0 and replacement entry 5/0 in all three variants. The three IDs
above matched the respective second exits byte-for-byte; terminal equity was
$121, $90 and $110 respectively. Both factories take only the ordinal.
Entry ID is empty; a successful exit supplies the completed slice digest.
A dedicated boundary reports zero
slots initially, then released slots less missing openings. At every boundary
the two cursors agree; no scan of past releases or future bars is required.
Count pending holdings locally without touching EOF counters. The extra work
is linear in slots per boundary. The existing settlement, training ranking,
selection framing and final financial serialization are unchanged.

Paired fixed and account probes vary final close, final presence, release-eight
close and release-eight presence separately. They compare prepare and factory
ordinals, slot inspections, lifecycle order, complete visible batches, account
snapshots and accepted decisions before divergence. The changed release and
completed lifecycle and ledger digests differ. Separate plan executions test
initial equality, invalid initial overlap, live equality, live overlap with
valid initial handoff and strict separation. Empty and duplicate objectives
and wrong-kind filters reject before candidate construction or dispatch.

| Fixture | Initial | First exit | Cumulative profit | Pending exit → entry | Final |
|---|---:|---:|---:|---:|---:|
| A | $100 | $110 | $10 | 1 → 0 | $121 |
| B | $100 | $130.60 | $30.60 | 2 → 0 | $99.36 |

Both direct inspection and detached fold evidence verify these boundaries.
Retirement clears desired targets and refusals without changing cash, basis,
positions, marks or profit. The original A/B checks above remain in force,
including A's terminal zero intention and B's ten exact equities, costs and
cross-fold drawdowns. No 009/010/011 golden, tolerance or oracle size changed.

The segmented callback profile is intentionally source-incompatible with the
unmerged version of this new API. Existing standalone and holdout callers
need no changes. As before, callbacks must not consult unrelated outside
state; the engine controls only the information it passes to them.

### Reproduction environment

System GNAT 14.2.0 and `/usr/bin/gprbuild`; Alire 2.1.1 with local
`gnat_native=14.2.1` and `gprbuild=25.0.1` (resolved executable paths checked;
these package binaries print GNAT 14.2.0 and GPRBUILD 25.0.0). Toolchain
selection was local to detached worktrees; no host-wide default changed.
The workflow command blocks below run from separate clean committed roots,
using the unchanged workflow at the R1 commit. They include every command
from the two build/test steps rather than substituting core-only tests.

```sh
make test-strategies-minute-core test-external-strategies-minute
make test-backtest-minute-core test-external-backtest-minute
make test-portfolio-minute-core test-external-portfolio-minute
make test-account-minute-core test-external-account-minute
make test-allocation-minute-core test-external-allocation-minute
make test-performance-minute-core test-external-performance-minute
make test-benchmarks-minute-core test-external-benchmarks-minute
make test-optimization-minute-core test-external-optimization-minute test-optimization-minute-parallel test-external-optimization-minute-parallel
make test-optimization-minute-analysis test-external-optimization-minute-analysis
make test-validation-minute-core test-external-validation-minute test-minute-walk test-external-minute-walk test-validation-minute-continuous test-external-validation-minute-continuous
make test test-indicators test-replay test-strategies test-backtest test-portfolio test-reference-strategies test-examples test-optimization test-external-optimization test-validation test-external-validation test-validation-sensitivity test-external-validation-sensitivity test-validation-continuous test-external-validation-continuous test-validation-benchmarks test-external-validation-benchmarks
make test-validation-statistics test-external-validation-statistics
make test-validation-continuous-sensitivity test-external-validation-continuous-sensitivity
make test-validation-stability test-validation-regimes test-external-validation-regimes
make test-validation-inference test-validation-multiple-testing test-validation-overfitting test-external-validation-overfitting

# Separate Alire worktree
alr --version
alr -n toolchain --select --local gnat_native=14.2.1 gprbuild=25.0.1
alr -n update
alr -n exec -- which gnat gprbuild
alr -n exec -- gnat --version
alr -n exec -- gprbuild --version
alr -n build
alr -n exec -- make test
alr -n exec -- make test-indicators
alr -n exec -- make test-replay
alr -n exec -- make test-replay-sqlite
alr -n exec -- make test-replay-minute
alr -n exec -- make test-strategies
alr -n exec -- make test-strategies-minute
alr -n exec -- make test-backtest-minute
alr -n exec -- make test-portfolio-minute
alr -n exec -- make test-account-minute
alr -n exec -- make test-allocation-minute
alr -n exec -- make test-performance-minute
alr -n exec -- make test-benchmarks-minute
alr -n exec -- make OPTIMIZATION_FAULT_RUNTIME=pinned test-optimization-minute test-optimization-minute-parallel test-external-optimization-minute-parallel
alr -n exec -- make test-optimization-minute-analysis test-external-optimization-minute-analysis
alr -n exec -- make test-validation-minute-core test-external-validation-minute test-minute-walk test-external-minute-walk test-validation-minute-continuous test-external-validation-minute-continuous
alr -n exec -- make test-backtest
alr -n exec -- make test-portfolio
alr -n exec -- make OPTIMIZATION_FAULT_RUNTIME=pinned test-optimization test-external-optimization
alr -n exec -- make test-validation test-external-validation test-validation-sensitivity test-external-validation-sensitivity test-validation-continuous test-external-validation-continuous
alr -n exec -- make test-validation-benchmarks test-external-validation-benchmarks
alr -n exec -- make test-validation-statistics test-external-validation-statistics
alr -n exec -- make test-validation-continuous-sensitivity test-external-validation-continuous-sensitivity
alr -n exec -- make test-validation-stability test-validation-regimes test-external-validation-regimes
alr -n exec -- make test-validation-inference test-validation-multiple-testing test-validation-overfitting test-external-validation-overfitting
alr -n exec -- make test-reference-strategies
alr -n exec -- make test-backtest-cli
alr -n exec -- make test-examples
alr -n exec -- make test-examples-storage
TZ=America/New_York alr -n exec -- make test-alpaca
alr -n exec -- make test-intraday
alr -n exec -- make test-intraday-sync
alr -n exec -- make test-storage
TZ=America/New_York alr -n exec -- make test-sync
alr -n exec -- make test-web
alr -n exec -- make test-history-web
alr -n exec -- make test-indicator-web
alr -n exec -- make test-https
alr -n exec -- make test-filesystem
alr -n exec -- make test-data-access
alr -n exec -- make test-export-import
alr -n run market --args="inspect tests/fixtures/synthetic_bars.csv"
alr -n exec -- make test-validation-minute-continuous-sqlite
alr -n exec -- make test-portfolio-minute test-account-minute test-allocation-minute test-validation-minute-continuous test-external-validation-minute-continuous test-validation-minute-continuous-sqlite
make test-validation-minute-continuous test-external-validation-minute-continuous
make test-validation-minute-core test-external-validation-minute test-minute-walk test-external-minute-walk test-examples
alr -n exec -- make test-validation-minute-continuous test-external-validation-minute-continuous test-validation-minute-continuous-sqlite
alr -n exec -- make mutate-portfolio-minute
alr -n exec -- make mutate-account-minute
alr -n exec -- make mutate-allocation-minute
alr -n exec -- make benchmark-portfolio-minute benchmark-account-minute
make mutate-validation-minute-continuous
make benchmark-validation-minute-continuous
make mutate-optimization-minute-parallel
alr -n exec -- make demo-validation-minute-continuous
alr -n exec -- make mutate-validation-minute-continuous benchmark-validation-minute-continuous

# Extra native system runs: from a clean checkout copy the three configured
# Sparrow source projects from the local Alire GPR_PROJECT_PATH, without
# their object/library directories or generated binary files.
export GPR_PROJECT_PATH="$PWD/build/deps/sparrow_core:$PWD/build/deps/sparrow_json:$PWD/build/deps/sparrow_sqlite:$PWD/gpr"
make test-portfolio-minute test-account-minute test-allocation-minute test-validation-minute-continuous-sqlite
make mutate-portfolio-minute
make mutate-account-minute
make mutate-allocation-minute
make benchmark-portfolio-minute benchmark-account-minute
unset GPR_PROJECT_PATH

export GNATDOC="$HOME/.local/share/alire/releases/gnatdoc_bin_26.0.0_a3a91ecf/bin/gnatdoc"
# PLAYWRIGHT_MODULE resolves the existing frontend @playwright/test install.
make test-docs docs-guard docs-check docs-inventory
alr -n exec -- make docs-coverage
make docs-browser
make docs-pages docs-source-pin
```

For an additional split replay of the Alire sequence, one local selection
attempt stopped during Alire setup (`file "alire" not found`), before a test
ran. Retrying the local selection and update resolved the configured paths.
The first additional system-GNAT storage build tried to bind cached Alire
Sparrow objects from a different runtime and failed (`s-parame.ads` and
`a-calend.ads` changed). The isolated source rebuild above avoids mixing
those runtimes. It does not change compiler switches in the repository.
With rebuilt dependencies all three full native targets and SQLite
continuous validation passed on `9990f1a`, matching the pinned portfolio,
account and allocation results and both O0/O2 continuous identities.

### Documentation qualification

All six gates passed on `9990f1a` from a clean detached checkout, including
113 tests and exact measured-set equality, no guard regression, 155 specs
and 281 bodies, 110/110 package comments and zero coverage gaps. Release
GNATdoc 26.0.0 (20260415) verified byte-identical regeneration, 10 published
packages, 111 files, 9,118 links and 155 search records. Browser checks passed
on 19 source pages and 71 guides including 36 highlighted examples. Pages
staging verified 111 files plus the publication record; no deployment.
All 111 staged file SHA-256 values were independently rechecked against
`publication.json` (`modified: false`); site SHA-256:
`bc9ec7a7a87df036f8dd746ac19ede0baeee5e490418cd10d0d5f51a9fbfef20`.
`make docs-source-pin-adopt` updated only existing rendered inputs
`docs/intraday-continuous.md` and `docs/intraday-portfolio.md` relative to
reviewed HEAD. No additional authorization in R1. Independent source-pin
recomputation matched the committed native and authored manifests:

```text
046b900477d9eb4ff9df20c509a0bc602e28795252a4241ba6ec07750aa160fb
64d710cb71ddea6cb112021d90f6c3f4b8d1894e493a7a430ea2d2397d868f48
```

### Instrumentation and performance

The portfolio mutation suite covers 19 ledger faults, two caller-setting
faults and two late injected failures. Account covers 30 faults plus a
construction failure; allocation covers 29 faults. These passed on committed
`a33094b` with clean controls on both sides. All three export the committed
source. The account clock mutants freeze balances before opening or valuation;
mark freshness is label-based. The benchmark probes time the actual
`Value_Release (Data, Batch, Released)` call and account construction from
before the local snapshot declaration until immediately before `Notify`.
Every injection must have one anchor. Separate missing and duplicated
anchor controls rejected all three measurement sites. The account-free
control alone must record zero construction; every active instrumented sample must be positive.
Two ordinary runs guard each instrumented identity. Parallel optimization's
separate portfolio lifetime probe also checks all three anchors.

During R1 the new guard rejected an ambiguous timer declaration (two aliases);
it was scoped to Execute. The mutation driver also stopped on earlier, valid
assertions for retained buys and wrong winners. Neither was counted as a pass.
Running the original fixture checks before the new dependent assertions keeps
the original diagnostics without relaxing the match or removing any check.

Continuous checked O2, system, 60 fresh processes at `9b1f980`. The benchmark
and production files are byte-identical to the R1 candidate. Same units,
phase definitions and host-specific limitations as the original table;
other qualification jobs ran concurrently. Paired financial identities agree.
The two extra boundary snapshots add 448 estimated bytes per fold here;
at 64 folds 5,857,456 bytes versus 5,828,784, with unchanged 151,728 journal
bytes. No historical account snapshot stream is retained by the engine.

```text
mode folds raw width workers plan train select warm live trace analysis total slots journal retained peak_KiB
Rolling 4 64 1 0 0.0220 47.9721 15.3118 0.0194 1.2687 0.1731 0.0797 69.8334 2600 10128 366736 13716
Rolling 4 64 1 4 0.0267 45.0447 9.6889 0.0191 0.5418 0.1715 0.0899 55.1261 2600 10128 366736 13716
Rolling 16 64 1 0 0.0379 144.8925 45.6366 0.0673 1.8700 0.5765 0.1068 193.1687 10400 38448 1464880 13716
Rolling 16 64 1 4 0.0340 202.6145 29.2353 0.0695 1.9193 0.6160 0.1139 234.5954 10400 38448 1464880 13716
Rolling 64 64 1 0 0.0599 426.4523 103.7242 0.2693 6.8383 2.3016 0.2146 539.7699 41600 151728 5857456 13752
Rolling 64 64 1 4 0.0571 225.8418 98.9476 0.2294 6.6175 2.1227 0.2268 334.5646 41600 151728 5857456 13716
Rolling 16 64 2 0 0.0342 122.0325 24.0062 0.0820 2.2307 0.6015 0.1158 149.6346 20800 56016 1497296 13716
Rolling 16 64 2 4 0.0361 143.4495 27.8731 0.0901 2.4361 0.6113 0.1094 173.0823 20800 56016 1497296 13716
Rolling 4 4096 2 0 0.0295 2904.8756 639.5342 0.0305 2.9491 0.1741 0.1152 3547.7046 327760 14736 21180176 47620
Rolling 4 4096 2 4 0.0262 1481.3644 616.1291 0.0293 3.1080 0.1686 0.1188 2100.4910 327760 14736 21180176 48016
Expanding 4 64 1 0 0.0229 52.5587 7.4006 0.0168 0.5460 0.1893 0.0970 60.8262 4520 10128 366736 13716
Expanding 4 64 1 4 0.0233 51.4232 9.3845 0.0192 0.5194 0.1708 0.0880 66.7311 4520 10128 366736 13716
Expanding 16 64 1 0 0.0485 385.5759 26.7606 0.0645 1.7443 0.4832 0.1002 412.9094 48800 38448 1464880 13716
Expanding 16 64 1 4 0.0284 138.9124 23.5913 0.0579 1.7414 0.5357 0.1223 163.5481 48800 38448 1464880 13716
Expanding 64 64 1 0 0.0584 5177.5349 103.6379 0.2552 8.8594 1.9918 0.1892 5291.1870 686720 151728 5857456 13716
Expanding 64 64 1 4 0.0553 3708.4211 114.8791 0.3190 10.1611 2.2897 0.2610 3836.4191 686720 151728 5857456 13716
Expanding 16 64 2 0 0.0326 522.3174 32.8216 0.0919 2.7693 0.6443 0.1127 558.7931 97600 56016 1497296 13716
Expanding 16 64 2 4 0.0339 430.7866 32.8384 0.1005 2.8498 0.5823 0.1169 461.7594 97600 56016 1497296 13716
Expanding 4 4096 2 0 0.0299 3591.5914 391.1874 0.0304 3.2554 0.1598 0.1138 4045.7076 573520 14736 21180176 48028
Expanding 4 4096 2 4 0.0255 1285.8674 401.6559 0.0322 2.8285 0.1908 0.1042 1691.1881 573520 14736 21180176 47972
```

Pinned portfolio and account O2 timing samples (`9b1f980`, with the same
instrumentation as the final candidate), in milliseconds. N is release count,
K series count, stride 20 means sparse observations. Valuation is the plain
portfolio path. Other columns are construction only with different clients;
retention is exercised only for dense single-series inputs. All 40 cases
matched two uninstrumented runs apiece, including the nine no-account controls.

```text
N K stride valuation feedback dynamic retain
390 1 1 0.040918 0.034646 0.050244 0.056266
1950 1 1 0.217053 0.233706 0.261595 0.288961
9750 1 1 1.078855 0.951434 1.547688 1.012767
100000 1 1 10.286765 9.855436 24.521081 14.315557
100000 1 20 56.867202 14.493194 10.252662 -
100000 10 1 42.751515 116.08673 130.392318 -
100000 10 20 42.083383 110.108616 126.234125 -
31250 32 1 58.28157 182.882973 75.425378 -
31250 32 20 57.197799 107.603926 81.932894 -
```

System GNAT `9990f1a`, same instrumentation and units. All 40 corresponding
financial digests also agreed between toolchains.

```text
N K stride valuation feedback dynamic retain
390 1 1 0.059796 0.075166 0.074445 0.070091
1950 1 1 0.334564 0.408045 0.354655 0.386043
9750 1 1 1.491492 1.63733 1.252908 1.644831
100000 1 1 24.443717 12.045997 19.115228 17.481303
100000 1 20 14.176662 19.847512 18.624665 -
100000 10 1 443.894401 76.133879 100.442241 -
100000 10 20 49.356247 71.92397 73.003192 -
31250 32 1 119.99711 67.118184 68.726162 -
31250 32 20 95.33802 70.487546 66.363333 -
```

### Checked financial campaigns

`9990f1a` passed system and pinned continuous validation and external
consumer at checked O0 and O2, including direct prefix comparisons. All
four builds matched the four golden lines above and the independently
framed Case A bytes. Per build: 1,400 cases = 1,095 valid + 235 invalid +
70 selection failures, 256,807 exact and 2,190 ratio checks, zero mismatches.
Pinned memory/SQLite output, validation digest and trace digest agreed at
both optimization levels. The rolling IDs were `8d8ed296…f38f` and
`99c98002…a1e8` respectively (full values in the original table).

Both system and pinned continuous mutations passed 22/22 with restored
controls: the
original 17 and five additional faults (entry digest, future presence,
zeroed prefix profit, missing unresolved count and doubled EOF unresolved
count). Separate settlement and reconciliation injections verified cleanup,
reuse and restoration. The original pre-Start digest argument cannot be
reintroduced without breaking the public factory types; the digest mutant
instead leaks the full input digest through the entry inspection.

The complete acceptance output with trace enabled (9,272 bytes) was identical
across all four builds. Both Ada trace writers also compare byte-for-byte
with the reviewed revision. The independent holdout and walk-forward tests
retain these exact assertions:

```text
cce70e2420a1c93cdd7434033b5b6649beb86c954d2fa5a7302dcfec7261fd01
6c02759eaf6c7dc9edd960ba86fda1e5be91c71a47188514c75a279912314f74
06b2ef8ab1005847e5721b4677197f1b21fdd4ccf2c4ac979933fa8db6b7b9e1
```

Pinned O2 continuous timings on `9990f1a` (same column units and
three-sample policy; concurrent host load). All 20 workload, journal and
retained-size rows agree with the system run. The parallel optimization
mutation target also passed, including the lifetime instrumentation.

```text
mode folds raw width workers plan train select warm live trace analysis total slots journal retained peak_KiB
Rolling 4 64 1 0 0.0247 42.9171 6.2598 0.0146 0.4318 0.1464 0.0726 49.7542 2600 10128 366736 14216
Rolling 4 64 1 4 0.0250 32.0900 5.5590 0.0129 0.4235 0.1426 0.0742 38.1560 2600 10128 366736 14216
Rolling 16 64 1 0 0.0303 102.8383 28.1211 0.0528 1.5551 0.5174 0.0897 132.3901 10400 38448 1464880 14216
Rolling 16 64 1 4 0.0280 98.1636 25.4128 0.0587 1.5701 0.5581 0.1060 126.7649 10400 38448 1464880 14216
Rolling 64 64 1 0 0.0443 426.9518 98.9552 0.2060 6.4515 1.9474 0.1785 535.3791 41600 151728 5857456 14216
Rolling 64 64 1 4 0.0465 336.8612 93.3177 0.2157 6.1211 1.9055 0.1912 437.2856 41600 151728 5857456 14216
Rolling 16 64 2 0 0.0329 116.1248 23.8134 0.0746 2.0953 0.6072 0.0959 142.6909 20800 56016 1497296 14216
Rolling 16 64 2 4 0.0255 76.3877 22.9305 0.0718 2.0030 0.5670 0.0916 102.0793 20800 56016 1497296 14216
Rolling 4 4096 2 0 0.0285 1427.5946 299.3629 0.0239 2.3741 0.1128 0.0889 1746.2818 327760 14736 21180176 44956
Rolling 4 4096 2 4 0.0215 507.4872 265.9856 0.0216 2.1034 0.1042 0.0724 759.1863 327760 14736 21180176 45244
Expanding 4 64 1 0 0.0164 32.1423 5.4893 0.0108 0.3463 0.1502 0.0682 38.4089 4520 10128 366736 14216
Expanding 4 64 1 4 0.0210 11.9235 5.4808 0.0129 0.3689 0.1586 0.0714 18.2193 4520 10128 366736 14216
Expanding 16 64 1 0 0.0262 230.9791 17.4636 0.0374 1.2965 0.3227 0.0617 250.1638 48800 38448 1464880 14216
Expanding 16 64 1 4 0.0254 117.0177 21.7518 0.0588 1.5280 0.5051 0.0904 140.6819 48800 38448 1464880 14216
Expanding 64 64 1 0 0.0405 3223.9042 72.4359 0.1610 5.5147 1.0770 0.1106 3303.3637 686720 151728 5857456 14216
Expanding 64 64 1 4 0.0345 2126.5522 86.2711 0.2065 7.1081 1.9127 0.2125 2216.4595 686720 151728 5857456 14216
Expanding 16 64 2 0 0.0249 266.1096 19.6171 0.0557 1.8695 0.5060 0.0907 287.7101 97600 56016 1497296 14216
Expanding 16 64 2 4 0.0311 521.8373 20.2266 0.0831 2.3533 0.4524 0.0930 544.2226 97600 56016 1497296 14216
Expanding 4 4096 2 0 0.0247 2205.2105 328.1163 0.0276 2.4643 0.1646 0.0990 2536.3269 573520 14736 21180176 45608
Expanding 4 4096 2 4 0.0185 917.2885 327.1419 0.0232 3.0472 0.1522 0.0893 1248.4760 573520 14736 21180176 45092
```

### Regression record

System and pinned runs of all three archive-based mutation targets on
`9990f1a` passed again, with the named runtime discrepancies and pre/post
controls. The standalone full Alire portfolio/account/allocation plus
continuous/external/SQLite group passed on `9b1f980`. Portfolio and account
both reported 2,000 scenarios per backend; allocation reported 240 boundary
scenarios, 13,500 enumerated pairs and 2,000 seeded scenarios per backend.
Full aggregate digests for portfolio and account respectively:

```text
b7d8af6f1efa144bf962d59fb978a034e5004ec5c2b3b62831c7e4b884fdcd44
1aefbc506b81969ce80b798b41f8767f1b8db4af6c12d271b1b6979639213a58
```

The separate `9990f1a` holdout and independent walk tests passed (200
chronological perturbations and 1,102 valid / 498 invalid per build), as
did their external tests, all 31 compiled examples twice and the pinned
zero-argument demo. The unchanged Debian build/test command sequence
passed all 15 invocations on `a33094b` and again on `b728a3e`. The latter
differs from `9990f1a` only by moving one existing assertion call after the
winner checks in the test program. No production code or test expectations
differ. The affected target
was rerun on `9990f1a` with both toolchains. Daily portfolio, optimization,
validation, continuous and downstream analytics, external consumers, minute
parallel/analysis (1,200 oracle scenarios per build) and both performance
clocks are included. These are local executions, not hosted results.

The full pinned performance and benchmark suites on the same production
code checked 13,383 and 49,594 numeric fields respectively at each level,
with zero discrepancies. Performance including cancellation controls checked
1,301,006 fields. Benchmark scenarios including controls checked 1,445,708
fields across the memory and SQLite backends. No workflow or timeout changed
in R1. Local timings reflect concurrent builds, not the hosted time budget.

The Alire workflow's first 15 steps (through the pinned minute optimization
and parallel targets) passed in order on `a33094b` and `b728a3e`. Both
checked levels
reported 2,044 optimization memory/SQLite cases and 1,301,620 fields each;
24 parallel stress executions passed. The separately checked `9990f1a`
CLI and examples steps included the three compiled storage examples.

Steps 16–27 passed on `9990f1a` in a fresh Alire worktree: analysis,
holdout, independent and continuous minute validation including their
external consumers, daily backtest, portfolio, optimization, validation,
sensitivity, statistics, regimes, inference and reference strategies.

Steps 28–43 of the pinned sequence passed independently in a fresh
`9990f1a` checkout: backtest CLI, compiled examples, synthetic Alpaca,
intraday and sync, storage, web, HTTPS, filesystem, data access, export/import
and final synthetic inspect (four bars, two symbols). The unmodified
export/import suite reported one optional skip: `test_actual_previous_client_and_service`
requires separate reviewed baseline binaries (`MARKET_TEST_LEGACY_BIN`).
That comparison was unavailable;
it is not counted as a pass. No broker or private application was used.

### Local disposition

All requested local gates passed. The 43 pinned build/test commands were
checked against the unchanged workflow in three contiguous groups (1–15,
16–27, 28–43 above) with the same production files, including full Alire
rather than core-only targets. This is not a claim about hosted duration or
status. The optional previous-binary comparison was the only unavailable
check in these groups. No unresolved local failure. The earlier failed runs
are recorded above rather than included in successful counts. Delivery adds
only this ledger to the code candidate. Hosted checks and trial merge are
separate, revision-specific evidence.
