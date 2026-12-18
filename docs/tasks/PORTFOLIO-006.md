# PORTFOLIO-006 — Intraday performance and trading-session returns

## Baseline and design

Fetched main `54c474ac9c71d9f658fa1d6fbc1c272e1704fcbe`, confirmed merged PR
#71 and second parent `1f1db6cdb781389131797243e444f18e531d37a7`. Both have
tree `117323f23fccd93400cb8c6097e413ae37d7d3f1`. The PR records delivery
and trial-merge identities to avoid a self-referential hash.

Before production edits a clean system export passed `test-portfolio`,
`test-portfolio-minute-core`, `test-account-minute-core` and
`test-allocation-minute-core`. Recorded the daily trace and original minute
goldens. A separate pinned baseline export also ran the full memory/SQLite
minute portfolio, account and allocation controls and daily oracle.

See the [API guide](../intraday-performance.md) and [executable case B](../example-minute-performance.md).
The existing library GPR includes the new sources by directory. The private
`Return_Math` unit moves the daily ordinal, exact quotient/remainder comparison
and growth functions without relaxing daily admission. Both minute paths
use the daily period calculation and one scan with two independent peaks,
centered accumulators and pending session endpoint. No per-period annualizer
on releases, unbounded history in a summary or approximate financial fields.

## Independent controls

`performance_minute_oracle.py` takes the independent Python ledger's
chronological cash and individually rounded holdings, including refusals,
partial sales, slippage and changing commissions. It uses Python allocation
plans, not observed Ada decisions. Each comparison retains the complete
existing callback, decision and financial byte checks on both admissions.
The additional output is test-only. Exact ticks, indexes, flags, digest,
clocks, availability and counts compare exactly. Fraction returns and an
exhaustive ordering of peak/trough pairs feed a separate two-pass variance
and 90-digit Decimal derivatives. Relative tolerance 2e-12 with **no**
absolute floor, including the small nonzero controls. For each small case the
probe compares the full and summary-only results, reconciles source profit
and equity and cross-checks real session endpoints with the daily analyzer.

Seed 6006 per backend: 334 fixed, 334 account-resizing and 334 allocation
scenarios. Split and midnight intervals, clipped scopes, lags 0/1/59/60/61/
120/604800 seconds, missing slots and empty releases. Fifteen other runs per
backend include both worked examples, two fees, strategy parity and final
bar removal or replacement. Combined per campaign: 2034 runs, 34330
release rows, 6054 session rows, 1299034 analytics fields, 8488 stale-held
instrument occurrences, 5632 deferrals and 1354 partial sales. The last two
perturbations preserve the first six releases and two completed sessions
byte for byte; global identities and recovery are deliberately not prefixes.

- A: $100 to $116, nine defined returns, 11/117 from 14:36 to 14:37 UTC,
  unrecovered. One stale-held and one stale-flat-only release. One fresh
  endpoint, 16% with no session loss, dispersion, Sharpe or CAGR.
- B: only fill at sequence 3 ($100), not the tied $50 opening. Endpoints
  110/99/121. Returns 1/10, -1/10, 2/9; mean 2/27, sample variance
  643/24300. Losses 32/120 and 11/110 both recover at evaluation seven.
  365 elapsed days; 21% total and CAGR.
- Account example: $113.61904760 and $109.42857142 with $1 and $2 fees;
  ranked, equal, refused and missing allocation runs end at $111.63636362,
  $117.16363635, $109.63636362 and $111.63636362. Fixed targets matching
  each plan give identical analytics, as do plain and account parity A.

Core controls include zero and zero-to-zero, baseline peak, equal extrema,
first recovery, rising constant returns, a one-tick move on 10^34 ticks and
nonzero deviation near 7.07107e-69. At M = 10^34 the M/2, M+1, M/2 curve
selects evaluations two and three even though both loss ratios round to 0.5.
Four readers share one report after source finalization. Checked both index
limits and late rejection without publication. One all-absent portfolio
simultaneously reaches 100000 evaluations, 4096 days and 1000000 slots.

## Compiled faults

`alr -n exec -- make mutate-performance-minute`: 15/15 compiled detections,
clean before and after. Each variant replaces a unique expression in a
scratch copy and forces recompilation. Only the named runtime diagnostic
counts. One initial trough mutant failed the peak assertion first; the
campaign rejected it. Checking the trough first isolates those tie controls.

Clock, UTC grouping, warm-up, dropped empty evaluations, missing baseline,
flat staleness, boundary reset, rounded ordering, peak and trough ties,
zero prior, population variance, automatic release scaling, late recovery
and wrong endpoint each failed their specific control.

## Linux characterization

`alr -n exec -- make benchmark-performance-minute`, pinned GNAT 14.2.1,
checked -O2, one fresh process per cell, ten symbols. Dense = every bar;
sparse = every twentieth. Each pair is summary / detailed. Milliseconds
measure only analysis, excluding capture, simulation, printing and finalization.
Peak process RSS includes replay and the portfolio. Retained bytes are the
summary or report including reserved capacity, not the source. Concurrent
builds and scheduling affect these samples; no performance gate.

| Releases | Data | Elapsed ms | Peak KiB | Retained bytes |
| --- | --- | --- | --- | --- |
| 390 | dense | 0.071 / 0.212 | 6972 / 7160 | 1392 / 263504 |
| 390 | sparse | 0.058 / 0.190 | 6028 / 6404 | 1392 / 263504 |
| 9750 | dense | 2.936 / 3.656 | 37964 / 41552 | 1392 / 4653680 |
| 9750 | sparse | 1.570 / 3.005 | 30532 / 35648 | 1392 / 4653680 |
| 100000 | dense | 11.712 / 18.177 | 309084 / 342920 | 1392 / 34977680 |
| 100000 | sparse | 10.797 / 17.641 | 258268 / 292944 | 1392 / 34977680 |

The earlier sparse run spent time forming exact products for two zero
returns with different denominators. The final fast path recognizes that
equality without forming either product. Results above are from the repeat.

## Financial controls

No golden file or financial writer changed. SHA-256 identities:

| Control | Digest |
| --- | --- |
| Daily 5009 bytes excluding LF | `ae6a5c6d8b391000904853789d6d0131f41b15a908b9362aedaad4e6aa42e89e` |
| Ideal minute | `cd1233c0474ac4b9e1e315850f3e59655c0e744fd7b5c4d918ed490bc4f567c9` |
| Fixed and account parity 5358 bytes | `85fc351754ed5f321398688fd28fbeeba7faa199097878b30c1ade35205d049e` |
| Dynamic B | `8120ce614d7e1ececb344e0ab26e6ca39b549deb72d8fdec466de65df15b2fb5` |
| Dynamic C | `6f8a13a97a23d8a605192696f235ff4f5447881b571c07d566eb2716d78a5e39` |
| Fixed aggregate | `b7d8af6f1efa144bf962d59fb978a034e5004ec5c2b3b62831c7e4b884fdcd44` |
| Account aggregate | `1aefbc506b81969ce80b798b41f8767f1b8db4af6c12d271b1b6979639213a58` |
| Account callbacks | `c17828e5b1ce18d5e0c662d06b3a2a6555f8edbd0735aaa140ba23bd9fbc564b` |
| Allocation callbacks | `199a7b16f7a408c320acf35c2569821665b170907b90e542c48df5389b8e5277` |
| Allocation financial | `4402f52ab868b85bb96b9eba14f4e7135f1c3794dcb1193d4d0334aa3e26d74c` |
| R1 seed 50051 financial | `e7d86ad59551783296627844c6443df9fa8721c3acff8177ea3800bda6a4f359` |

The R1 digest hashes the concatenated independent ledger traces after each
memory and audited SQLite comparison, once per case. See also the unchanged
[four allocation identities](../../backtest/tests/minute_allocation.golden).

## Reproduction and documentation

Use separate clean exports. System GNAT 14.2.0 used copies of the resolved
Sparrow projects (GPR, config and sources only) on `GPR_PROJECT_PATH` for
SQLite. Pinned builds used `alr -n exec -- make`, checking the effective
GNAT 14.2.1 and GPRbuild 25.0.1 paths. `test-performance-minute` includes
checked -O0 and -O2 core and external tests; the standalone client imports
only `market_backtest.gpr` by name. For the optimized oracle in each export:

```sh
gprbuild -p -P backtest/tests/portfolio_minute_probe.gpr --subdirs=performance-minute-opt -cargs:Ada -O2 -gnata -gnato
cp build/bin/performance-minute-opt/minute_portfolio_probe build/bin/
python3 -B backtest/tests/performance_minute_oracle.py
```

Use `alr -n exec --` before GPRbuild for the pinned repeat. Independent
checks also covered daily and minute replay, SQLite, strategies and shifted
clock, reference strategies, backtests, portfolio, account, allocation
(including R1, 13500 grid pairs and 2000 generated allocation runs per
backend), research CLI, external consumer and Chromium terminal. Optimization
included pinned fault runtime, parallel stress, analysis and external
consumers. Validation covered sensitivity, continuous and combined costs,
benchmarks, statistics, stability, regimes, overfitting and external targets.
25 ordinary and three storage examples matched twice. No changes to CLI,
HTTP, optimization or validation contracts.

GNATdoc 26.0.0 (20260415): `make test-docs docs-guard`, `make docs-check
docs-inventory`, `alr -n exec -- make docs-coverage` and `make docs-browser`.
113 tests, 142 specifications and 248 bodies classified, 7752 links, 62
guides, 30 highlighted examples, 12 example API journeys. Initial missing
accessor descriptions were corrected; 100 measured package descriptions,
zero measured or accepted gaps. The backtest project remains measured.
Reviewed rendered inputs before `make docs-source-pin-adopt`; only authored
inputs and their digest changed. New: intraday performance guide, minute
performance example guide and program. Changed: landing page, architecture,
daily performance, minute portfolio, account and allocation guides. No
native or source-view pin changes.

## R1 — Return cancellation and ACT/365 precision

### Reproduction before production edits

Reviewed PR #72 HEAD `72c445e2a716238962582bc7b6720d67811c167c`, main
`54c474ac9c71d9f658fa1d6fbc1c272e1704fcbe`. Two detached worktrees used
that reviewed commit with only the new tests and benchmark overlaid. System
GNAT 14.2.0 and Alire GNAT 14.2.1 produced identical failures. The compiled
suite stopped at `PROGRAM_ERROR : performance:exact zero`. The separate
`--stream` harness continued across 1487 paths and showed 5658 mismatched
fields out of 13383. Both memory and audited SQLite reproduced the A–D
means and Sharpes below. First regression commit `1e28047` precedes the
arithmetic change `2b66aab`.

| Case | Reviewed mean | R1 mean | Reviewed Sharpe | R1 Sharpe |
| --- | --- | --- | --- | --- |
| A | -9.513052624933749e-22 | 1.673239150029947e-23 | -6.227754820551036e-21 | 1.095392151539400e-22 |
| B | -1.355252715606881e-21 | 0 | -7.244130477565612e-21 | 0 |
| C | 2.499999999549897e-21 | 2.499999999750000e-21 | 3.061862178080804e-11 | 3.061862178325880e-11 |
| D | 0 | 1.666666666555556e-21 | 0 | 4.082482903549968e-21 |
| E | 0 | 5e-69 | 0 | 3.535533905932738e-35 |

A and B cancel +10%, +20%, -30%. A then goes up and back one tick on
92400000000 ticks. B has positive dispersion and available zero Sharpe.
C makes a one-tick round trip on 10000000000 ticks; D uses opposing moves
to 15000000001 and 7499999999 ticks. In A–D one synthetic share fills at
the third opening, not the tied second, at starting cash without costs.
E uses the typed path for a one-tick round trip on 10^34 ticks.

Daily and intraday CAGR, starting from 10000000000 ticks:

| Change | Days | Reviewed | R1 |
| --- | --- | --- | --- |
| +100 | 365 | 1.00000000000490322e-8 | 1.00000000000000000e-8 |
| +5 | 10 | 1.82500001619147895e-8 | 1.82500001619687509e-8 |

### Arithmetic and bounds

Compensating addition could not restore digits lost in division. Now each
view divides the signed **tick change** by prior ticks using quotient and
signed remainder. Four integral and nine fractional base-10^12 columns
hold the sum without carrying. Each column is strictly below 10^17 in
magnitude at 100000 observations. Shifts use 128-bit intermediates; above
the safe block limit, each digit shift is below 10^38, less than 2^127.
The two totals occupy 2 × 13 × 8 = 208 bytes. Per update, three working
128-bit integers suffice. At finish, a fixed 13-step integer reconstruction
uses the existing Ada Big_Integers support. Magnitudes stay below 10^150
(499 bits, at most 150 decimal digits plus sign); temporary allocator and
runtime overhead are implementation-dependent. The existing close-return
difference needs at most two 37-digit factors. No cumulative denominator,
second scan or history-sized arithmetic storage. The benchmark measures
retained output separately from these temporaries.

Each quotient truncates toward zero with absolute error below 10^-108.
Dividing the summed error by count gives the same bound on the mean before
floating conversion. For E this contributes under 2e-40 relative error.
The final conversion, scaling and centered dispersion still round. This
is bounded precision, not exact rational algebra: arbitrarily small sums
can lose relative accuracy and repeating fractions may leave a final-place
residue. No epsilon forces a result to zero. Undefined periods still
suppress the whole view's statistics. Session Sharpe scales only after
forming the corrected mean and the unchanged shifted sample deviation.

The shared ACT/365 helper uses separate degree-seven series in Horner form
for `log(1+x)` (x from exact change) and `exp(x)-1` (x the annualized log).
Each switches independently at magnitude 0.001 instead of 1e-8. With
`t = 0.001`, relative truncation bounds are `t^7*(1+t)/(8*(1-t))` for
log and `exp(2*t)*t^7/8!` for exp, below 1.3e-22 and 2.5e-26 before
floating rounding. Outside the cutoffs subtraction near one loses at most
about three decimal digits. The direct log still handles near-total losses;
no-duration, zero wealth and range guards remain. Daily CAGR benefits from
both changes. Daily dates must still increase and the limit is still 4096.
Daily Welford Sharpe has not been changed; it is not a precision reference
for near-cancellation. Ordinary daily parity checks remain in the probe.

### Independent checks and compatibility

`make test-performance-minute-core` now runs both checked binaries against
`performance_minute_oracle.py --numerical`: one observation per date,
Fraction means, two-pass rational sample variance and 120-digit Decimal
square roots, annualization and powers. Exact zero and unavailable metrics
are checked separately. Nonzero values retain the 2e-12 relative limit
without an absolute floor. All 13383 fields passed, including 105 exact-zero
means. The 1487 paths comprise A–E, constant, flat and mixed extremes,
1200 seed-60061 opposing/reordered/reversed and negative-residual paths,
and 279 growth cases. The latter straddle both old and new cutoffs with
both signs (including 99/100/101/103 ticks) at 1, 3, 10, 30, 365 and 1095
days. Each path checks both views, annual Sharpe at 250 and both CAGRs.

Separate system and pinned exports, checked -O0 and -O2, passed the core,
external client and memory/SQLite campaigns. The original 1002 generated
and 15 controls per backend plus four new portfolios per backend give
2042 runs, 34370 releases, 6062 endpoints and 1301006 compared fields per
campaign, zero discrepancies. The combined 100000-release, 4096-session,
1000000-slot test passed. Every financial digest in the table above matched,
including the 5009-byte daily trace, `market-portfolio-minute-v1`, allocation
and R1 seed 50051. No golden files, financial writers or public signatures
changed. Repeated replay, shifted-clock strategies, backtest, portfolio,
account, allocation, optimization, validation and external regressions;
25 ordinary and three storage examples and the research browser passed.

`make mutate-performance-minute` passed on both toolchains: 20/20 with
clean controls before and after, a fresh tree per build. In addition to the
15 original faults, the reviewed Neumaier total failed B, cutting to four
fractional columns and forcing tiny means to zero each failed E, losing a
small residual's sign failed the negative control and restoring the reviewed
CAGR formulas failed +100 ticks. An exploratory broad sign mutation hit
daily parity first and was rejected, not counted. The final sign fault only
alters small means. Compiler failures, timeouts and unrelated diagnostics
are fatal to the campaign.

`make test-docs docs-guard`, `make docs-check docs-inventory`,
`alr -n exec -- make docs-coverage` and `make docs-browser` passed: 113 tests,
7754 links, 62 guides, 142 specs, 248 bodies, zero measured or accepted gaps.
Adoption touched only the two performance guide hashes and the authored
manifest digest. No native or source-view pin changed.

### R1 performance comparison

Same Linux host, ten instruments, pinned checked -O2, identical extended
`benchmark-performance-minute` driver on both revisions. Three alternating
reviewed/R1 pairs after an initial characterization. Median analysis time
in ms; ratio R1/reviewed (above one is slower); largest process peak RSS
in KiB including the source, reviewed / R1. Retained output bytes match in
every pair. Dense and sparse are as above. Cancel holds two shares in slot
three at flat openings, alternating closes by one tick; other marks are flat.
Each measurement runs in a fresh process. No timing gates. Concurrent work
and scheduling affect these short samples; apparent speedups are not a
performance claim. The 100000 cancellation-heavy summary costs about 67%
more, consistent with extra division work on every change. Sparse paths
skip fractional division on unchanged valuations.

| Releases | Input | Mode | Reviewed ms | R1 ms | Ratio | Peak KiB | Bytes |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 390 | dense | summary | 0.0398 | 0.0829 | 2.08 | 6976 / 7004 | 1392 |
| 390 | dense | detail | 0.1596 | 0.2366 | 1.48 | 7296 / 7248 | 263504 |
| 390 | sparse | summary | 0.0500 | 0.0705 | 1.41 | 6124 / 6140 | 1392 |
| 390 | sparse | detail | 0.1202 | 0.1393 | 1.16 | 6376 / 6372 | 263504 |
| 390 | cancel | summary | 0.0370 | 0.0829 | 2.24 | 7012 / 6996 | 1392 |
| 390 | cancel | detail | 0.1159 | 0.2009 | 1.73 | 7284 / 7252 | 263504 |
| 9750 | dense | summary | 1.1957 | 1.2716 | 1.06 | 38284 / 38400 | 1392 |
| 9750 | dense | detail | 2.1260 | 2.1700 | 1.02 | 43260 / 42708 | 4653680 |
| 9750 | sparse | summary | 0.7320 | 0.7340 | 1.00 | 30972 / 30628 | 1392 |
| 9750 | sparse | detail | 2.3948 | 2.3155 | 0.97 | 35372 / 35176 | 4653680 |
| 9750 | cancel | summary | 1.7414 | 1.1930 | 0.69 | 38084 / 38384 | 1392 |
| 9750 | cancel | detail | 3.1227 | 2.4890 | 0.80 | 42196 / 42792 | 4653680 |
| 100000 | dense | summary | 12.5368 | 13.2548 | 1.06 | 308348 / 308660 | 1392 |
| 100000 | dense | detail | 12.2615 | 15.3450 | 1.25 | 343472 / 342624 | 34977680 |
| 100000 | sparse | summary | 7.8809 | 7.1052 | 0.90 | 259072 / 259200 | 1392 |
| 100000 | sparse | detail | 14.0590 | 11.7514 | 0.84 | 293020 / 292496 | 34977680 |
| 100000 | cancel | summary | 8.2465 | 13.7760 | 1.67 | 309140 / 308112 | 1392 |
| 100000 | cancel | detail | 12.0159 | 15.3933 | 1.28 | 343496 / 342720 | 34977680 |

### R1 growth boundary evidence

Both analyzers, in fractions. The two primary reproductions are above.

| Days | Ticks | Reviewed | R1 |
| --- | --- | --- | --- |
| 1 | -103 | -3.75949295244594169E-06 | -3.75949295245008336E-06 |
| 1 | -101 | -3.68649322347473557E-06 | -3.68649322348398158E-06 |
| 1 | -100 | -3.64999335700612673E-06 | -3.64999335700803802E-06 |
| 1 | -99 | -3.61349348920351554E-06 | -3.61349348920349929E-06 |
| 1 | +99 | 3.61350651081210079E-06 | 3.61350651081209930E-06 |
| 1 | +100 | 3.65000664302598046E-06 | 3.65000664300803804E-06 |
| 1 | +101 | 3.68650677652333867E-06 | 3.68650677653258160E-06 |
| 1 | +103 | 3.75950704758316271E-06 | 3.75950704756748338E-06 |
| 3 | -103 | -1.25316588790605563E-06 | -1.25316588790744774E-06 |
| 3 | -101 | -1.22883258452046069E-06 | -1.22883258452356279E-06 |
| 3 | -100 | -1.21666593261076858E-06 | -1.21666593261140392E-06 |
| 3 | -99 | -1.20449928055243235E-06 | -1.20449928055243411E-06 |
| 3 | +99 | 1.20450071944809296E-06 | 1.20450071944813411E-06 |
| 3 | +100 | 1.21666740072849666E-06 | 1.21666740072251503E-06 |
| 3 | +101 | 1.22883408214063093E-06 | 1.22883408214370723E-06 |
| 3 | +103 | 1.25316744543175693E-06 | 1.25316744542652551E-06 |
| 10 | -103 | -3.75949931266563852E-07 | -3.75949931266949391E-07 |
| 10 | -101 | -3.68649933909365179E-07 | -3.68649933910278926E-07 |
| 10 | -100 | -3.64999935212307301E-07 | -3.64999935212507451E-07 |
| 10 | -99 | -3.61349936501805316E-07 | -3.61349936501778479E-07 |
| 10 | +99 | 3.61350063498200487E-07 | 3.61350063498235979E-07 |
| 10 | +100 | 3.65000064789320483E-07 | 3.65000064787507451E-07 |
| 10 | +101 | 3.68650066088788836E-07 | 3.68650066089736426E-07 |
| 10 | +103 | 3.75950068734671496E-07 | 3.75950068733066891E-07 |
| 30 | -103 | -1.25316659459792212E-07 | -1.25316659459914279E-07 |
| 30 | -101 | -1.22883326403419764E-07 | -1.22883326403737598E-07 |
| 30 | -100 | -1.21666659873525922E-07 | -1.21666659873611341E-07 |
| 30 | -99 | -1.20449993342114196E-07 | -1.20449993342126473E-07 |
| 30 | +99 | 1.20450006657851598E-07 | 1.20450006657873973E-07 |
| 30 | +100 | 1.21666673460313866E-07 | 1.21666673459722452E-07 |
| 30 | +101 | 1.22883340262667715E-07 | 1.22883340262929543E-07 |
| 30 | +103 | 1.25316673873989044E-07 | 1.25316673873419557E-07 |
| 365 | -103 | -1.02999999999887036E-08 | -1.03000000000000000E-08 |
| 365 | -101 | -1.00999999999747125E-08 | -1.01000000000000000E-08 |
| 365 | -100 | -9.99999999999482206E-09 | -1.00000000000000000E-08 |
| 365 | -99 | -9.90000000000000000E-09 | -9.90000000000000000E-09 |
| 365 | +99 | 9.90000000000000000E-09 | 9.90000000000000000E-09 |
| 365 | +100 | 1.00000000000490322E-08 | 1.00000000000000000E-08 |
| 365 | +101 | 1.00999999999747125E-08 | 1.01000000000000000E-08 |
| 365 | +103 | 1.03000000000429137E-08 | 1.03000000000000000E-08 |
| 1095 | -103 | -3.43333334511734571E-09 | -3.43333334512111118E-09 |
| 1095 | -101 | -3.36666667799268202E-09 | -3.36666667800111117E-09 |
| 1095 | -100 | -3.33333334444271853E-09 | -3.33333334444444451E-09 |
| 1095 | -99 | -3.30000001089000006E-09 | -3.30000001089000006E-09 |
| 1095 | +99 | 3.29999998911000006E-09 | 3.29999998911000006E-09 |
| 1095 | +100 | 3.33333332223856634E-09 | 3.33333332222222228E-09 |
| 1095 | +101 | 3.36666665532379313E-09 | 3.36666665533222229E-09 |
| 1095 | +103 | 3.43333332155986020E-09 | 3.43333332154555562E-09 |
