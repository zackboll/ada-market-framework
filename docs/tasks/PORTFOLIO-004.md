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

## R1 — distinguish a processed cash refusal from an unattempted intent

Reviewed HEAD `65e723bc884052a6e5449f9bbd6ae6d7f2b6ebba` on the original
main recorded above. The baseline account and fixed suites passed, including
the original aggregate checks. Commit `a3318c9` adds the external reproducer
alone against the unchanged library. To repeat the before test in that
checkout, copy `backtest/tests/test_cash_deferral.adb` and
`backtest/tests/external_account_minute.gpr` to a scratch directory, set
`GPR_PROJECT_PATH` to the checkout's `gpr` directory, build the named main
`test_cash_deferral.adb` with that project and run `bin/test_cash_deferral`.
Use separate build directories with `-cargs:Ada -gnata -gnato` and `-O0`
or `-O2`. Both Debian GNAT 14.2.0 and the pinned Alire toolchain reproduced
the P2 at both levels. The relevant tools are the Alire releases
`gnat_native=14.2.1` and `gprbuild=25.0.1`, not their upstream banner strings.

At 14:34 the callback saw label 14:32, B close $21, zero B and desired and
unresolved three B from 14:31 in all five independent admissions. The
external consumer checked completed B events only through 14:34, not EOF
statistics. Before R1 the first three entire snapshots compared equal;
the last two also compared equal. The table shows the corrected result.

| Scenario | Cash / equity | Journal prefix for B | Cash_Deferred (B) |
| --- | --- | --- | --- |
| B only, $50 open | $100 / $100 | $151 refused | True |
| B only, missing | $100 / $100 | Missing_Opening | False |
| B only, break | $100 / $100 | No event | False |
| Six A filled, B at $20 | $39 / $105 | $61 refused | True |
| Six A filled, B missing | $39 / $105 | Missing_Opening | False |

The missing and break snapshots still compare equal. Only the refused
worked purchase is resized at 14:34, to 1.80952380 shares. The missing case
keeps the original three-share intent. See the [API guide](../intraday-account-feedback.md).

### Invariant and evidence

`d446dc3` tracks one Boolean per slot local to Execute, initialized false.
Reconcile takes the actual outcome after Settle on either side; missing
openings and omissions do not write it. A fill clears the flag. Accept_Batch
clears it for each explicit new origin, including repetitions and cancellations.
No speculative changes, journal scan, historical account storage, added result
fields or extra plain-path snapshot. Dispatch copies the flags by value.

`801c8c6` extends the independent integer/Fraction oracle. For each current
unresolved origin it searches its own chronological opening prefix for a
refusal with matching slot and decision sequence. It compares each live
and retained H row with this expectation. Opening perturbations cross the
affordability boundary without changing the high, low, close or volume;
snapshots and accepted decisions agree strictly before processing. Directed
cases include a gap after refusal, overnight retry, missing first attempt,
replacement and identical resubmission, cancellation, EOF and a sale with
$1 proceeds, $2 commission and zero cash, later filled at $3.

Seed 4004 per backend: 2000 cases, 29887 releases, 37690 decisions, 59362
events (42240 missing, 12038 refusals including 102 sales, 5084 fills).
Of 91089 slot observations, 9552 report true. There are 800 sizing cases,
798 with nonzero sizing, and 300 additional paired ordinary runs. Both
backends agreed; zero discrepancies. Seed 3003 retained its original 2000
fixed cases and counts. The financial hashes above, including all three
worked fixtures and both portfolio aggregates, remain unchanged.

Only the test-only callback format changes: each H row appends one Boolean
after the mark. The generated callback SHA-256 changes from the original
`f7d02d42de5d6087ba68bb94bae81d515bb81b76386403cc56e9a21ee35a5531` to
`c17828e5b1ce18d5e0c662d06b3a2a6555f8edbd0735aaa140ba23bd9fbc564b`.
The test also strips the new field and requires the original digest.
The worked callback file changes from
`fee41313a50ae24c52d8eb756d25ef459b775f6fd3245af47f74e1a267cb3569` to
`5acedcab85b96cf3f54fe67669e48bd5f5c08abfba292df717c8569837b56b70`.
Only B on release 3 is true. No production encoding changes.

### Qualification

`make test-account-minute-core test-external-account-minute` ran the
aliasing, ownership, concurrent instances, lifecycle and P2 controls in
checked builds at both optimization levels. The complete account and fixed
targets include these controls and the audited memory/SQLite comparisons.
Use isolated source trees and separate Sparrow object directories per
compiler. The mutation targets require a checkout with committed sources.

Separate clean system and pinned builds passed the following targets:

```text
test-account-minute-core test-external-account-minute test-account-minute
test-portfolio-minute-core test-external-portfolio-minute test-portfolio-minute
test-replay test-replay-sqlite test-replay-minute test-strategies
test-strategy-clock test-strategies-minute test-reference-strategies
test-backtest test-backtest-minute test-portfolio test-backtest-cli
test-external-research test-examples test-examples-storage
```

The replay, strategy and backtest minute targets include their external
consumers. External research selects its own pinned Alire environment.
All 23 ordinary and three storage examples matched expected output twice.
The daily 5009-byte trace and ideal minute control matched. Both compilers
also passed the full account oracle with `-O2 -gnata -gnato` in addition
to the normal checked `-O0` probe. An initial optional optimized run used
the old probe source in a regression export; the oracle rejected the missing
H field. A fresh export with the R1 probe passed without changing any checks.

Pinned `mutate-account-minute` passed 30/30 at `801c8c6`, including all 20
previous faults and the construction failure injection. The new always-false,
missing-as-refused and sticky-fill mutants failed the cash-refusal assertion;
wrong-slot and live-proposal mutants failed their corresponding slot and
post-proposal checks. Pending-as-refused, forgotten gap, sticky replacement,
sticky repetition and later-refusal leakage failed independent H comparisons,
the last only on retained evidence. `mutate-portfolio-minute` detected all
21 compiled faults and preserved both late injections. Both campaigns ran
clean controls before and after. Build errors do not count.

`make test-docs docs-guard`, `make docs-check docs-inventory`,
`alr -n exec -- make docs-coverage` and `make docs-browser` passed with the
pinned GNATdoc: 113 tests, 137 specs, 236 bodies, zero measured and zero
accepted gaps. Chromium verified the new state table, timeline and example.
The authored pin covers changes to the account guide and its compiled
example (guide and source), plus the intraday portfolio guide. No new
publication inputs or changes to native/source pins.

### R1 benchmark comparison

Fresh `benchmark-account-minute` runs, same machine and pinned setup as
above. Each pair is reviewed `65e723b` / R1 `801c8c6`. D is dense, S is
stride 20. Fixed, parity, dynamic and parity snapshot construction are ms;
RSS is peak KiB in the same three execution modes. The final column is
reserved financial result bytes, identical on both revisions and for all
modes. Compared every row: execution/event counts, trace lengths, full
SHA-256 and retained payload all agree across revisions, including the
four caller-retention controls. The nine original fixed/dynamic SHA-256
pairs printed above therefore identify both revisions. Each mode ran twice
normally and once instrumented; times show the first ordinary sample and
construction from the separate instrumented process, not a speed gate.

| Minutes × slots | Fixed | Parity | Dynamic | Copy | Fixed RSS | Parity RSS | Dynamic RSS | Result |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 390 × 1 D | 0.275/0.427 | 0.290/0.506 | 0.518/0.369 | 0.025/0.029 | 5328/5344 | 5316/5296 | 5260/5264 | 184768 |
| 1950 × 1 D | 1.173/1.257 | 1.429/1.633 | 1.699/4.994 | 0.177/0.149 | 6660/6712 | 6692/6672 | 6424/6564 | 921088 |
| 9750 × 1 D | 8.114/7.441 | 6.897/7.209 | 9.779/8.618 | 0.615/0.685 | 14592/14600 | 14616/14636 | 14304/14180 | 4602688 |
| 100000 × 1 D | 59.085/65.827 | 66.696/69.452 | 87.893/189.140 | 7.275/12.304 | 76116/75980 | 75140/75292 | 67572/68396 | 47200688 |
| 100000 × 1 S | 24.870/26.190 | 35.587/39.133 | 31.623/38.273 | 7.035/8.697 | 60120/60076 | 60004/60064 | 59972/59132 | 47200688 |
| 100000 × 10 D | 476.108/488.402 | 572.739/653.723 | 692.343/796.279 | 45.692/44.667 | 363716/364172 | 364572/364104 | 282248/282596 | 241603280 |
| 100000 × 10 S | 114.481/126.972 | 168.509/164.975 | 183.980/201.482 | 45.361/45.073 | 259888/261312 | 261212/261500 | 255068/253588 | 241603280 |
| 31250 × 32 D | 450.635/500.160 | 555.428/557.810 | 1090.687/648.460 | 44.150/41.546 | 339204/339180 | 337884/338336 | 258228/258644 | 224009616 |
| 31250 × 32 S | 113.565/145.204 | 167.667/170.946 | 172.026/172.620 | 47.229/42.854 | 238124/238308 | 238684/239264 | 232092/232380 | 224009616 |

Retaining 100000 one-slot snapshots in the caller gave peak RSS of
145772/146968 KiB versus 75140/75292 without retention. That history is
optional, not an engine allocation. The extra execution state is one
Boolean per instrument, at most 32, plus a copy in the current account
snapshot. Lookup is constant time and constructing a snapshot remains
linear in width, independent of the release number and journal length.

Some first samples overlapped other builds. For execution modes differing
by more than 12%, four additional pairs alternated the two binaries on a
single database per geometry. Median ms (reviewed/R1): 390 dense fixed
0.505/0.555, parity 0.553/0.561 and dynamic 0.685/0.839; 1950 dense parity
3.322/3.444 and dynamic 3.825/3.275. For 100000 × 1 dynamic, dense was
175.048/148.930 and sparse 37.848/43.318. For 100000 × 10 dense, parity
was 1048.662/1067.626 and dynamic 1481.843/1313.162. For 31250 × 32,
dense dynamic was 795.837/806.830 and sparse fixed 206.768/206.583.
The largest apparent slowdowns did not repeat. Sparse single-key dynamic
was still 14% slower on these medians, and the shortest dynamic case 22%
slower (0.154 ms). Each callback still copies a flag even for a missing
slot. These host-sensitive samples do not isolate its cost or establish a
uniform speed change. All paired identities matched.
