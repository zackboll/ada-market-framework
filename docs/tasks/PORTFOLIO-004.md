# PORTFOLIO-004 — Causal intraday account feedback and dynamic position sizing

## Integration and design

Fetched `main` at `e904cdedf6a646710958104e0b12f26aa0e31c5d` with second
parent `1368076c5e618ddea9ec62214d2a7af9d408aa8d` and tree
`0b5e039e40579dd232bb63fbef84bc00425ae95d`. Both daily and minute portfolio
baselines passed before editing the library. The PR records delivered and
trial merge identities separately to avoid a self-referential commit.

See the [contract and timelines](../intraday-account-feedback.md),
[external consumer](../example-minute-account-feedback.md) and
[original ledger and R1](PORTFOLIO-003.md). Only callback dispatch changes.
The ordinary path has no snapshot local. The account path binds the original
class-wide view, avoiding an interface downcast that faulted in Ada.Tags on
the initial external run. Both wrappers pass the original settings to one
engine for admission. The callback receives copies of the current holdings,
the reconciled ledger, settings and the last released mark per slot with
expanded timing. The opening cursor cannot supply a close. The runner still
owns the decision set and invokes acceptance only after validation. Neither
the result layout nor the financial writer acquires an account history.

## Independent evidence

Run `alr -n exec -- make test-account-minute test-portfolio-minute` from
the root. The Python oracle sorts openings before releases on ties and
looks back over each instrument's history. It computes exact integer and
Fraction effects, independently inverts both half-even affordability
roundings, and makes the dynamic decisions itself. The dynamic fixtures
send no intentions to Ada. Probe rows `C`/`K` contain batch metadata and
bars, `A` timing, configuration and ten balances, `H` each position, both
targets and mark provenance. Each account is checked again from an
indefinite vector after strategy, result and replay finalization. SQLite
capture closes before dispatch under the replay audit. These are test
records only. See `backtest/tests/minute_account.callbacks` and
`backtest/tests/minute_account.golden` for independent worked controls.

| Per backend | Cases | Releases | Decisions | Events | Fills | Differences |
| --- | --- | --- | --- | --- | --- | --- |
| Account, seed 4004 | 2000 | 29887 | 37690 | 59362 | 5084 | 0 |
| Fixed, seed 3003 | 2000 | 30187 | 29971 | 55926 | 5621 | 0 |

Memory and SQLite matched. Of 800 cash-sizing scenarios, 798 made nonzero
sizing decisions. The other 1200 used scripted intentions. A subset of 300
scripted cases also runs the plain path against the same inputs. Focused
controls cover split sessions, UTC crossings, seven-day lag, ties, missing
marks and all-empty releases, same-opening funding, deferral, cancellation,
repetition, replacement, zero and maximum limits, fractional holdings and
one-tick boundaries. Ninety one-field variations (18 bars times open, high,
low, close and volume) compare verified account and decision prefixes, not
digests. The opening cutoff is its label, the other cutoffs its availability.

SHA-256 controls:

- Account callback lines, LF terminated: `f7d02d42de5d6087ba68bb94bae81d515bb81b76386403cc56e9a21ee35a5531`.
- Concatenated account financial traces: `1aefbc506b81969ce80b798b41f8767f1b8db4af6c12d271b1b6979639213a58`.
- Existing fixed aggregate: `b7d8af6f1efa144bf962d59fb978a034e5004ec5c2b3b62831c7e4b884fdcd44`.
- A, both paths, 5358 bytes: `85fc351754ed5f321398688fd28fbeeba7faa199097878b30c1ade35205d049e`.
  Separate instances also compare decisions, fills and deferrals, marks,
  valuations, final holdings, balances and statistics. Cash $90, equity $116.
- B, 5091 bytes: `8120ce614d7e1ececb344e0ab26e6ca39b549deb72d8fdec466de65df15b2fb5`.
  Replacement 1.80952380; cash $87.61904760, equity $113.61904760.
- C, 5092 bytes: `6f8a13a97a23d8a605192696f235ff4f5447881b571c07d566eb2716d78a5e39`.
  Changing only the fixed fee to $2 gives 1.71428571, cash $83.42857142,
  equity $109.42857142. Separate controls apply proportional fees, adverse
  slippage and a $23 B opening that defeats the $21 sizing estimate.
- Ideal minute, 2362 bytes: `cd1233c0474ac4b9e1e315850f3e59655c0e744fd7b5c4d918ed490bc4f567c9`.
  The daily oracle still matches all 5009 bytes and its performance report.

## Failure and configuration controls

Pinned `alr -n exec -- make mutate-account-minute mutate-portfolio-minute`
on `9845163` (production unchanged since `58f2892`): 20/20 new and 21/21
original compiled detections in isolated exports, with clean runs before and
after. The two original late failures and a new failure inside construction
passed separately, including failing cleanup. Use a Git checkout for mutation
targets: they export committed HEAD, not working files or an unpacked archive.

| Injected change | Required runtime difference |
| --- | --- |
| Before settlement / before valuation | Settled cash / marked equity |
| Future closing price | Callback mark mismatch |
| Desired substituted for actual / reserved cash | Actual shares / settled cash |
| Early sale credit / live proposal | Post-Set_Target cash / position changed |
| Dropped pending / zero treated as absent | Pending intent / explicit zero |
| Fresh stale mark / changed origin | Stale state / mark provenance |
| No fixed cost / extra treated as absolute | Worked and positive-holding oracle mismatches |
| Caller capital, ceiling or commission (three builds) | Owned configuration |
| Double / plain dispatch | Release sequence / Account_Feedback_Required |
| Retained value reads later cash | Post-finalization account mismatch |
| Missing batch skipped | Release count mismatch |

`test-account-minute-core` passes the strategy's own Config component,
mutates it during Start, releases and Finish and compares with unmodified
fixed-share evidence. It also checks concurrent and repeated runs, invalid
indexes, plain and standalone rejection, sticky invalid proposals, original
exception preservation and no duplicate completed Finish. Static ownership
guards cover the engine and bound notification separately; they do not
count as runtime detections.

## Build and regression evidence

Separate clean Debian GNAT 14.2.0 and Alire `gnat_native=14.2.1`,
`gprbuild=25.0.1` builds passed account core at `-O0` and `-O2` with
`-gnata -gnato`, external import, both account and original minute portfolio
oracles, daily portfolio and ideal minute checks. Use independent dependency
builds: concurrent writes to the shared Sparrow archive failed during an
initial run, and reusing pinned objects with the system PIE linker failed.
The successful system build used isolated Sparrow sources and configuration
with fresh object and library directories. No dependency changes required.

The pinned clean regression run passed `make` with these targets (set
`OPTIMIZATION_FAULT_RUNTIME=pinned`; the portable runtime is the default):

```text
test test-indicators test-replay test-replay-sqlite test-replay-minute
test-strategies test-strategy-clock test-strategies-minute test-reference-strategies
test-backtest test-backtest-minute test-portfolio test-portfolio-minute
test-backtest-cli test-external-research test-optimization test-optimization-parallel
test-optimization-analysis test-external-optimization test-validation
test-validation-continuous test-validation-sensitivity test-validation-continuous-sensitivity
test-validation-benchmarks test-validation-statistics test-validation-stability
test-validation-regimes test-validation-overfitting test-external-validation
test-external-validation-continuous test-external-validation-sensitivity
test-external-validation-continuous-sensitivity test-external-validation-benchmarks
test-external-validation-statistics test-external-validation-regimes
test-external-validation-overfitting test-examples test-examples-storage
```

After removing unsupported Markdown column alignment and selecting the
documented GNATdoc binary (26.0.0 dated 20260415), `make test-docs docs-guard`,
`make docs-check docs-inventory`, `alr -n exec -- make docs-coverage` and
`make docs-browser` passed: 113 tests, 137 specs, 235 bodies, 58 guides,
zero measured and zero accepted gaps. Chromium also followed the new landing
page link through both financial tables to the example and a declaration.
Only the authored guide pin changed, not native source evidence.

## Linux workload measurements

AMD Ryzen 9 7945HX, checked pinned builds with `-O2` last. Run
`benchmark-portfolio-minute` on the starting merge and `benchmark-account-minute`
here, both under `alr -n exec -- make`. First ordinary sample in ms, excluding
capture, ideal control and trace writing. Stride 1 is dense (120 s lag),
20 sparse (604800 s). Old/new are plain; Same uses identical intentions
with feedback. Size uses cash sizing and periodic exits. Copy times the
snapshot scope up to dispatch in a disposable build, including clock overhead
but not finalization; it is part of feedback time, not additive. Peak process
RSS in KiB includes replay and the ideal control, in Old/New/Same/Size order.
Retained is the reserved result record in bytes, excluding string allocations.
Two ordinary and one instrumented run agreed on identities for each mode;
all nine equivalent rows also matched the original hashes and retained sizes.

| Minutes | Keys | Stride | Old | New | Same | Size | Copy | Peak KiB | Retained |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 390 | 1 | 1 | 0.215 | 0.325 | 0.265 | 0.331 | 0.035 | 5236/5400/5356/5300 | 184768 |
| 1950 | 1 | 1 | 1.045 | 1.148 | 1.313 | 1.565 | 0.143 | 6444/6680/6584/6508 | 921088 |
| 9750 | 1 | 1 | 4.653 | 5.867 | 6.768 | 7.453 | 0.588 | 14488/14536/14612/13844 | 4602688 |
| 100000 | 1 | 1 | 48.601 | 51.260 | 67.429 | 76.373 | 6.204 | 75268/75920/75552/68008 | 47200688 |
| 100000 | 1 | 20 | 19.188 | 22.370 | 30.226 | 31.055 | 5.983 | 59952/60072/60048/59212 | 47200688 |
| 100000 | 10 | 1 | 392.657 | 430.817 | 529.074 | 671.048 | 43.268 | 364880/365188/364268/283632 | 241603280 |
| 100000 | 10 | 20 | 101.308 | 117.484 | 183.335 | 177.754 | 47.882 | 259816/259764/260812/254540 | 241603280 |
| 31250 | 32 | 1 | 413.452 | 467.398 | 489.414 | 648.398 | 42.272 | 338992/338904/339732/258900 | 224009616 |
| 31250 | 32 | 20 | 100.194 | 106.231 | 170.220 | 163.286 | 40.267 | 239156/238328/238844/233040 | 224009616 |

Full SHA-256 in table order: fixed (all three equivalent paths), then dynamic.

```text
171a58fb24d8819862d0e9fe68c07cc12f552856014ec1540cca2372bf1787e9 6342e4b7fe1292cfd26cfb9a5672c5f315e60a087690586eb68f0057c6a27a9d
f9a5a96715aaabf1e01248f4c991846606611e4ac7fbc360ddf38a0c76d81ca1 7ae4db480b6b9b2b1d28cb6b06d165d73cd2829c1d633577a70ea4084ac50e77
cba83adea3d3770b3ea6d9de63dfe11a149432f45bc6b18b26e09e8cb392d70f 8e02d44fa5b373d9c2c911cfee2fb988b2feea8c549ca75e35ce00cabed7eff3
3b372af5a5d6302aca4ed545d89047d596b1e1fdf3a9ad4c184c76d998d5e4d9 d8298adb6061001082434ad77c4176f08fee7e1812499bb15cbfd0fb5102d47b
726568776a15c63f6db02804cea05b60d1f673affb83a03656148c5c0b3d879a 9f8726e51a80a01daeb855379b2c810880e4c08e330f59c46adcbc3779847179
6babadfad1df3b36da90793dfe93ab412d30cb817aa98671d51e9052de534450 e0a79ca92cbd72dfcdd83f2ca9b40096379ce53df3a0025360d156a6e5df5d76
8e7e1b238295cbbf27b842387d5538f925e377052f4accf93694cc6107dbc7e2 0653d2e5b4c22c213dfcd95df5c14b6ad0a5b5ed2c3662ddbf8889bc66c058e6
17b9c6a11ca048e2ed28bca8901d049728de171d0f870f5f6c46a5224ca09996 c92b5988528dca6c2451b3e5142ccae1ca25c1c9e067a71d8cb39ac55c65be4c
477be9210eeac21356210d72299fa3344876389e5a9e60d9603c278590fa826b 2d152bbf1e47693eeeb9faddfa538d93bb3374a2db59fee2a463a118081b93fd
```

Retaining every account in the caller's indefinite vector on the dense
single-key runs raised peak RSS to 5372, 7652, 18520 and 144876 KiB
respectively. At 100000 releases that is about 68 MiB above unretained
feedback; execution took 96.026 ms instead of 67.429. Sparse runs still
copy all keys, not just observed bars. This makes the relative feedback
cost larger when few trades settle. Dynamic runs touch a different fraction
of the reserved journal; peak RSS is not the record size.

The initial 390-minute fixed sample was 51% slower but differed by 0.11 ms.
To investigate, six pairs per selected geometry alternated old/new execution
order on the same generated database. Median old/new ms: 390 dense 0.263/0.259,
9750 dense 5.320/5.780, 100000 by one sparse 18.975/20.558, 100000 by ten
dense 411.175/397.097, 31250 by 32 dense 429.045/447.604. The large relative
outlier did not repeat. Some medians still rose by up to 9%; the comparison
includes changed probe dispatch as well as the engine and concurrent machine
load. No timing threshold or universal speed claim follows from these samples.
