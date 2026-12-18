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
