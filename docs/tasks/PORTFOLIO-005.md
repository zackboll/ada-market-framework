# PORTFOLIO-005 — Intraday assessment and capital allocation

## Integration and public contract

Fetched `origin/main` at `425ff04a3d07873dfae4fbc4f753d115aba87381`.
Its second parent `aad118971b2f9c2bcf04e89aadb960bbb6abae2e` and the merge
both name tree `66bbd5f980c5f1ea7f9127c608ded02b8e604918`. The PR records
final integration and hosted identities rather than embedding a self hash.

The [minute guide](../intraday-allocation.md) describes the API, rounding,
correspondence checks and workspace bounds. The [compiled example](../example-minute-allocation.md)
uses only public declarations. The GPR already includes the source directory.
`0736bd4` isolates the private scalar calculation before the minute adapter
in `44ec7f7`. No synthetic daily timestamps or converted account snapshots.
Both adapters preserve their own timing and identity contracts. No changes
to settlement, financial serialization, CLI, HTTP, dependencies or schema.
`9e459da` supplies explicit plan equality: the system GNAT 14 client rejected
predefined equality of the nested discriminated private type. Both the
external reproducer and checked public comparisons now compile and run.

## Independent numerical qualification

From a clean checkout with the repository Alire toolchain selected, run
`alr -n exec -- make test-allocation-minute`. The existing chronological
Python ledger independently computes all scheduled openings, fees, basis,
refusals by origin, retained marks and released accounts. The allocation
oracle sees only those prefixes, recomputes totals from the entire hypothetical
book after each change and sorts eligible requests. It inverts both half-even
roundings algebraically. For maximum affordable rounded notional v and adjusted
price coefficient p, the share coefficient is bounded by
`((2*v+1)*10**8 - v%2) // (2*p)`. Odd v excludes the upper half-tick tie.
No expected decision comes from Ada. The Ada probe checks reverse-order
plan equality and emits separate T/R risk and recommendation records, once
live and again from owned copies after strategy, result and replay finalization.
Provenance is checked against the H rows, including the complete mark and
both target origins. SQLite admission closes before simulation.

- 13,500 small-grid cases **per backend**: 5 individual rates × 5 aggregate
  rates × 5 reserve rates × 3 fees × 36 request pairs. Exhaustively enumerate
  all candidate pairs; compare the lexicographically greatest feasible pair.
- Seed 5005: 2,000 scenarios per backend, 14 releases each, 1–32 keys,
  maximum lag, session breaks, UTC crossings, overnight, partial and total
  gaps. 4,520 callbacks had multiple outstanding purchases, 11,884 stale
  marks in at least one slot, 3,314 previous refusals, 14,040 holdings and
  277 all four conditions together. Zero discrepancies. SHA-256 of ordered
  callback lines with LF `199a7b16f7a408c320acf35c2569821665b170907b90e542c48df5389b8e5277`;
  concatenated financial bytes `4402f52ab868b85bb96b9eba14f4e7135f1c3794dcb1193d4d0334aa3e26d74c`.
- [Fixture digests](../../backtest/tests/minute_allocation.golden) are case,
  SHA-256 of T/R lines with LF, then SHA-256 of `market-portfolio-minute-v1`.
  All four traces matched submitted absolute targets without planning.
  Ranked A/B: 2.54545454 and 3; cost $89.99999994; next A tick exceeds the
  $29 remainder by five money ticks. Equal ranks: 5.45454545 and 1.40000000.
  The gap and missing runs both commit $64 at 14:34. Only the gap records a
  refusal; its replacement costs $43 before settlement. Final equities A–D:
  $111.63636362, $117.16363635, $109.63636362, $111.63636362.
- Independent perturbations of open and presence compare through 14:33;
  high, low, close and volume through 14:35. Opening effects are authorized
  at the 14:34 tie, the close only at 14:36. Full financial hashes can change
  earlier because of the replay digest; no such digest enters a plan.
- Two concurrent strategies compare daily and minute totals, projected
  commitments and row diagnostics for equivalent accounts. Changing the
  caller's requests and limits leaves prior results intact. No publication
  leaves capital unchanged. Test-only private copies exercise missing
  valuations, wrong provenance, a stale fractional holding above tighter
  limits and a sale that has not released cash or exposure.

## Financial controls

Clean daily and minute core controls preceded production work. Repeated
`test-portfolio` immediately after the private extraction, including 13,500
original daily cases, ledger oracle and the 5,009-byte trace (without LF).
The original minute and account oracles and benchmarks ran from an isolated
baseline export. The identities below are unchanged; the new evidence is
not inserted into the production format.

| Control | SHA-256 |
| --- | --- |
| Daily portfolio | `ae6a5c6d8b391000904853789d6d0131f41b15a908b9362aedaad4e6aa42e89e` |
| Fixed / account parity | `85fc351754ed5f321398688fd28fbeeba7faa199097878b30c1ade35205d049e` |
| Original dynamic B | `8120ce614d7e1ececb344e0ab26e6ca39b549deb72d8fdec466de65df15b2fb5` |
| Original dynamic C | `6f8a13a97a23d8a605192696f235ff4f5447881b571c07d566eb2716d78a5e39` |
| Fixed aggregate | `b7d8af6f1efa144bf962d59fb978a034e5004ec5c2b3b62831c7e4b884fdcd44` |
| Account aggregate | `1aefbc506b81969ce80b798b41f8767f1b8db4af6c12d271b1b6979639213a58` |
| R1 callbacks | `c17828e5b1ce18d5e0c662d06b3a2a6555f8edbd0735aaa140ba23bd9fbc564b` |
| Ideal minute | `cd1233c0474ac4b9e1e315850f3e59655c0e744fd7b5c4d918ed490bc4f567c9` |

## Compiled fault controls

`alr -n exec -- make mutate-allocation-minute` at `9e459da` (production
unchanged), isolated source exports and checked probe builds, 24/24 runtime
detections and two passing clean controls. A compile failure is fatal.
The initial sale mutant changed pre-plan cash and failed assessment equality;
the counted variant changes projected spending only. The original
`mutate-account-minute` and `mutate-portfolio-minute` campaigns also passed
at `3bf306d` (30 and 21 detections, construction and two late injections,
clean before and after). No original anchor or assertion was relaxed.

| Mutation | First detection |
| --- | --- |
| Ignore individual / aggregate (2) | Ranked A reason flags, R line 17 |
| Ignore reserve | Ranked projected cost and exposure, T line 16 |
| Floor reserve | 14:34 T line 25, last reserve digit |
| Floor exposure | Positive sub-grid projection, T line 5 |
| Drop fixed / proportional / slippage (3) | Projected total differences, T lines 16 / 7 / 5 |
| Desired as held | 14:34 held exposure, T line 25 |
| Ignore retained / double replacement (2) | $64 versus zero or $43, T line 25 |
| Credit sale | Negative projected spending, T line 11 |
| Insertion order | Reverse permutation assertion |
| Reverse ties | Equal-rank projection, T line 16 |
| Publish absent / warm (2) | Separate pre-publication assertions |
| Omit zero | Retained cost, T line 11 |
| Skip required cancellation | Blocked versus reduced to zero, R line 12 |
| Gap as refusal / drop refusal (2) | H line 24 / R line 27 |
| Spend unknown cost | Extra purchase, T line 16 |
| Wrong share ceiling | Effective limit, T line 7 |
| Over-budget tick | Spending one money tick too much, T line 5 |
| Future close | Opening cursor leaks $12 instead of stale $11, H line 23 |

## Repeated Linux characterization

`benchmark-allocation-minute`, system GNAT 14.2.0 on Linux x86-64 Ryzen 9
7945HX, checked `-O2 -gnata -gnato`. Two fresh processes per mode, 108
samples. Times below are simulation ms (both samples); capture and trace
encoding are separate. The probe includes clock reads, hashing of selected
allocation fields and callback work in simulation. D is dense, S stride 20.
First column of times is the prechange `benchmark-account-minute` control
(fixed / account-aware, Alire GNAT 16.1.0, different load; not a speed ratio).
All nine fixed hashes and retained payloads matched the baseline. Assessment
preserves account-aware decisions. Full plans rotate rank at every slot,
including 32-way competition. Mixed omits a rotating third. Keep retains
every full plan, with identical financial and allocation hashes to full.

| Minutes × keys | Base F/A | Fixed | Account | Assess | Full | Mixed | Keep |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 390 × 1 D | 0.45/0.60 | 0.64/0.61 | 0.77/1.24 | 1.17/3.34 | 1.80/5.85 | 5.88/1.62 | 6.00/2.33 |
| 1950 × 1 D | 10.12/7.04 | 3.42/3.01 | 10.95/5.75 | 6.26/14.76 | 21.53/17.85 | 12.99/16.72 | 13.84/18.70 |
| 9750 × 1 D | 14.17/25.69 | 60.95/25.04 | 17.47/68.55 | 42.83/57.18 | 70.69/288.22 | 144.25/99.93 | 144.98/53.38 |
| 100000 × 1 D | 180.80/379.36 | 155.13/151.71 | 178.60/174.79 | 320.13/315.68 | 436.85/448.88 | 448.37/346.11 | 453.59/460.31 |
| 100000 × 1 S | 38.21/58.07 | 46.74/47.47 | 91.92/75.73 | 233.76/227.57 | 568.42/413.58 | 510.89/399.09 | 454.73/502.75 |
| 100000 × 10 D | 1097.49/1214.66 | 2292.87/1863.83 | 2084.99/1626.95 | 2658.74/3322.78 | 3987.71/3823.70 | 4726.23/4655.68 | 10816.66/6602.72 |
| 100000 × 10 S | 227.50/329.56 | 661.36/630.29 | 1072.36/566.19 | 1420.94/1266.77 | 2624.35/3273.70 | 2165.25/2040.89 | 3562.93/3156.77 |
| 31250 × 32 D | 912.77/1050.74 | 1520.55/1439.65 | 1275.13/2127.41 | 3667.16/3360.29 | 3577.97/3707.72 | 3757.02/3526.23 | 4610.03/5841.45 |
| 31250 × 32 S | 399.37/464.64 | 1067.82/1284.76 | 730.27/438.84 | 1947.13/1667.71 | 3679.89/2872.36 | 2676.30/2209.64 | 2860.02/3028.85 |

Cumulative construction ms (sample one), peak process KiB (larger of two,
including replay, journal and serialization) and retained result bytes
(excludes caller-owned plans). Inline assessment/plan bytes excluding string
storage: 784/960 for one, 4960/6032 for ten and 15168/18432 for 32.

| Minutes × keys | Assess ms | Full ms | Fixed KiB | Account KiB | Assess KiB | Full KiB | Mixed KiB | Keep KiB | Result bytes |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 390 × 1 D | 0.33 | 0.80 | 8088 | 8088 | 8148 | 8112 | 8136 | 8332 | 184768 |
| 1950 × 1 D | 1.84 | 4.29 | 9540 | 9576 | 9576 | 9424 | 9248 | 10880 | 921088 |
| 9750 × 1 D | 11.04 | 36.93 | 17600 | 17468 | 17568 | 17576 | 17512 | 23384 | 4602688 |
| 100000 × 1 D | 96.38 | 192.38 | 79444 | 79448 | 79684 | 71368 | 68484 | 167192 | 47200688 |
| 100000 × 1 S | 100.74 | 269.65 | 62940 | 62852 | 62900 | 62812 | 62612 | 159564 | 47200688 |
| 100000 × 10 D | 876.51 | 1880.88 | 367444 | 366328 | 367176 | 243436 | 244512 | 837236 | 241603280 |
| 100000 × 10 S | 802.72 | 1426.72 | 263808 | 263644 | 263756 | 257480 | 257488 | 850072 | 241603280 |
| 31250 × 32 D | 1271.27 | 1773.10 | 342148 | 340820 | 342008 | 215880 | 215048 | 779640 | 224009616 |
| 31250 × 32 S | 1175.24 | 1926.46 | 241304 | 241400 | 241340 | 236124 | 236084 | 799764 | 224009616 |

The benchmark prints full SHA-256 identities. Digest of sample-one rows
(minutes, width, stride, mode, allocation hash or dash, financial hash,
single spaces and LF) in output order:
`7a35069bd6ee1d240d43be3363e7a87a958d25c876dfa45d9ee27fbbed822420`.
The benchmark allocation hash covers held exposure for assessment, projected
exposure/cost and slot outcomes/costs for plans, not all fields. The full
comparison is the oracle above. Peak memory can differ despite equal retained
size: the journal reserves capacity, whereas different decisions touch
different pages. Keeping every plan adds roughly the plan size times release
count (576 MB inline for 31,250 × 32), not engine history.

Timings varied substantially under concurrent build and test load. To check
the apparent 100,000 × 10 sparse slowdown, interleaved starting merge and
`826a81a` probes with the same database and system checked optimized compiler
(base/new/new/base). Fixed ms 460/343/285/227; account ms 459/362/329/418.
All eight runs had the same hash and payload. No consistent regression in
those controls; no timing thresholds or claim of a speedup.

## Build and documentation checks

Use separate clean build roots. An initial in-place system run lacked
Sparrow and then encountered old non-PIE objects. The isolated Debian GNAT
14.2.0 setup uses fresh objects and local copies of the resolved Sparrow
GPRs, sources and configuration via `GPR_PROJECT_PATH`. For the Alire builds
follow the README selections and update the resolution. Verify the effective
paths, not just the toolchain preference: a new export here initially selected
GNAT 16.1.0, so the pinned repeat used the repository's local resolution and
verified `gnat_native_14.2.1` and `gprbuild_25.0.1` in `alr -n exec -- which
gnat gprbuild`. Both system and pinned builds ran checked core and standalone
GPR consumers at `-O0` and `-O2` and the full memory / SQLite oracle. To
repeat the optimized oracle in a separate checkout, after the ordinary
`test-allocation-minute` build, rebuild `backtest/tests/portfolio_minute_probe.gpr`
with `--subdirs=allocation-minute-opt -cargs:Ada -O2 -gnata -gnato`, copy
that probe from the corresponding subdirectory to `build/bin`, and run
`python3 -B backtest/tests/allocation_minute_oracle.py`. Only test tooling
reads the fixture or writes allocation evidence.

Regression targets (use `alr -n exec -- make` for storage and set
`OPTIMIZATION_FAULT_RUNTIME=pinned` under Alire):

```text
test-replay test-replay-sqlite test-replay-minute test-strategies
test-strategy-clock test-strategies-minute test-backtest test-backtest-minute
test-portfolio test-portfolio-minute test-account-minute
test-external-portfolio-minute test-external-account-minute
test-allocation-minute-core test-external-allocation-minute test-allocation-minute
test-examples test-examples-storage test-reference-strategies test-backtest-cli
test-external-research test-backtest-terminal test-optimization
test-optimization-analysis test-external-optimization test-validation
test-validation-sensitivity test-validation-continuous test-validation-continuous-sensitivity
test-validation-benchmarks test-validation-statistics test-validation-regimes
test-validation-stability test-validation-overfitting test-external-validation
test-external-validation-continuous test-external-validation-sensitivity
test-external-validation-continuous-sensitivity test-external-validation-benchmarks
test-external-validation-statistics test-external-validation-regimes
test-external-validation-overfitting
```

The broader validation, external optimization, research and browser regressions
ran in an additional Alire 16.1.0 export. 24 ordinary and three storage
examples matched twice. The new external example imports `market_backtest.gpr`
by name from a scratch directory without SQLite.

With the pinned GNATdoc 26.0.0 (20260415) binary, not the undated executable
on PATH: `make test-docs docs-guard`, `make docs-check docs-inventory`,
`alr -n exec -- make docs-coverage` and `make docs-browser` passed after
extending the exact inventory and correcting API link labels. 113 tests,
140 specs and 243 bodies classified, zero measured and zero accepted gaps.
The backtest library remains measured, not published as native API pages.
Chromium verified the 60 guides, 29 highlighted examples and 11 example
API journeys. A separate local Chromium navigation checked both financial
tables, the example and its bar link. Reviewed the rendered inputs and used
`make docs-source-pin-adopt`; only the authored evidence changed. Newly
authorized: the two allocation guides and the compiled example. Changed:
architecture, landing page, account feedback, minute portfolio and daily
portfolio guides. No source-view or native pin changes.

## PORTFOLIO-005-R1 — Exposure reasons without purchase estimates

The reviewed `3977d9847c25069b44fe5ed6eb7b8b7147301298` (integration tree
`e000a680fbe0a48d6a787bb4f20557c385f07615`) required a usable adjusted price
and a known book cost before testing either cap. The Python reference did
too. The same gate existed in daily `Allocate` at `425ff04` before extraction.
R1 intentionally adds reasons to both APIs, not trades. `Exposure_Target`
still compares the whole position rounded upward and rejects increases at
exhausted headroom. Individual needs only its own mark; aggregate needs the
valued projected book. A retained purchase can consume aggregate capacity
without a usable price for the requested buy. Missing valuation still blocks
spending and any unsupported aggregate comparison. No unavailable price is
used to assert a budget or reserve failure.

### Reproduction and independent comparison

Built probes in two clean reviewed checkouts before changing production.
Overlay only the tests from `09702ff`, build as for `test-allocation-minute`
and call `diagnostics(fixture, name)` separately for each case in the
allocation oracle. The ledger runs memory and audited SQLite before comparison.
Both builds failed the following one-bp controls identically; zero slippage
passed. The added daily `High_Price` assertion also failed (line 271).
Ten one-minute labels, lag 600 s, $1 opens, $100 cash, ceiling ten, no fees
or reserve. No opening can settle these instructions. U = unusable execution
price, I = individual, G = aggregate, P = pending commitments. All listed
increases remain blocked with zero new expenditure.

| One bp; L = maximum close | Caps (%) | Reviewed | R1 |
| --- | --- | --- | --- |
| A: one share at L | 60/90 | U | U I G |
| B: retained one at L; six at $11 | 60/90 | U P | U P I G |
| C: retained one at L; one at $11 | 100/100 | U P | U P G |
| D: retained one at $1; one tick at L | 100/100 | U | U G P |
| D without retention | 100/100 | U | U |

B/C retain known exposure and unknown cost. D retains $1 exposure and
$1.00010000 known cost. The tick alone rounds upward to exactly $100.
Additional controls cover individual only, share ceiling overlap, stale A,
unmarked holdings and buys, cancellation and explicit replacement.

`adversarial` uses seed 50051, 240 scenarios × ten releases × three slots
per backend, with 1/10/500/9999 bp adverse slippage. Prices include the last
representable close, its neighbor, and both sides of the adjusted-price
boundary. The oracle values every full hypothetical target book with exact
fractions independently of affordability. To count baseline differences,
compare every emitted line with the reference, tallying only R rows whose
first 24 fields match and whose reason set is a strict subset; require all
other output identical. Per backend: 1,572 differing rows, emitted twice
(live and retained): 1,041 I+G, 277 G, 138 I+G+P, 79 I and 37 G+P missing.
R1: zero differences. Concatenated financial trace SHA-256 before and after:
`e7d86ad59551783296627844c6443df9fa8721c3acff8177ea3800bda6a4f359`.
The committed comparator rejects any difference. This is a new synthetic
corpus, not a reproduction of the reviewer's private random sequence.

### Paired performance and publication checks

Used the `benchmark-allocation-minute` workload generator and `plan` mode,
Debian checked `-O2` probes, same synthetic database in reviewed/R1/R1/reviewed
order. Construction and simulation in seconds; peak RSS in KiB. Measurements
include concurrent builds and are not thresholds.

| Minutes × slots | Revision | Construction | Simulation | Peak RSS | Payload bytes |
| --- | --- | --- | --- | ---: | ---: |
| 100000 × 10 sparse | reviewed | 1.110 / 1.158 | 2.094 / 2.170 | 256388 | 241603280 |
| 100000 × 10 sparse | R1 | 0.999 / 1.106 | 1.894 / 2.083 | 257408 | 241603280 |
| 31250 × 32 dense | reviewed | 1.222 / 1.215 | 2.544 / 2.604 | 215784 | 224009616 |
| 31250 × 32 dense | R1 | 1.360 / 1.223 | 2.811 / 2.574 | 216000 | 224009616 |

Financial and allocation hashes, object sizes and retained payload matched
for each pair. The slower first wide sample was not repeated; RSS varied by
under 0.5%. No consistent material regression in these samples. Unusable
price paths now do bounded additional exposure work; no separate latency
claim for those paths.

Reviewed both rendered guide updates. `make docs-source-pin-adopt` changed
only the authored entries for `docs/intraday-allocation.md` and
`docs/portfolio-accounting.md` and their manifest digest. Native and source
pins unchanged. GNATdoc 26: `make test-docs docs-guard`, `make docs-check
docs-inventory`, `alr -n exec -- make docs-coverage` and `make docs-browser`
passed (113 tests, 7,471 links, 60 guides, zero measured or accepted gaps).

### R1 regression and mutation results

Separate fresh Debian GNAT 14.2.0 and pinned Alire GNAT 14.2.1 / GPRbuild
25.0.1 roots passed the following Make targets (prefix `alr -n exec --`
for pinned). Production and normal oracle from `fdd81cc`; subsequent test
changes add only mutation routing and assertions.

```text
test-allocation-minute-core test-external-allocation-minute test-allocation-minute
test-portfolio test-portfolio-minute test-account-minute
test-external-portfolio-minute test-external-account-minute
test-replay test-replay-sqlite test-replay-minute test-strategies
test-strategy-clock test-strategies-minute test-backtest test-backtest-minute
```

Both checked `-O0` and `-O2` daily allocation, minute core, external consumer
and complete allocation oracle passed (optimized probe procedure above).
Per backend: 13,500 grid pairs, 2,000 seed-5005 scenarios, all four golden
fixtures, live/retained comparisons, reversed requests and the R1 controls.
No changes to existing expected hashes. Verified the 5,009-byte daily trace,
all seven minute identities above, and seed-5005 financial and callback hashes
on both compilers. No changes to settlement, serialization or public signatures.

`alr -n exec -- make mutate-allocation-minute` at `14d383e`: 29/29 isolated
builds compiled and failed at runtime, with clean controls before and after.
The initial campaign rejected an incidental cancellation trace mismatch;
the five new mutants now run the named fixtures separately and require the
exact assertion text and matching non-reason fields. No compile failure,
timeout, unrelated exception or generic trace mismatch counts for these five.

| Compiled fault | Required reason-only difference |
| --- | --- |
| Restore original cost gate | A missing I and G |
| Require usable own price for I | A missing I |
| Require known retained cost for G | B missing G |
| Require usable own price for retained exposure pressure | D missing P |
| Treat unknown retained cost as individual pressure | C extra I |
