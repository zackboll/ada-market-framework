# PORTFOLIO-007 — Executable intraday benchmarks and relative performance

## Baseline and boundaries

Fetched `origin/main` and verified merged PR #72 at
`f7c5b6ad15f8a1df5a6e7b06a4389d13f0821035`. Its second parent is
`a246c52ad33afbf5d5744d25b6b59b3b657d9b37` and both trees are
`f4c7cec57de1bd8d81a7640edaa7225e51049da6`. The PR records delivery and
trial merge identities to avoid self-reference.

See the [guide](../intraday-benchmarks.md) and [compiled client](../example-minute-benchmarks.md).
The library remains offline and does not depend on SQLite. There is no
active strategy argument or factory, trade API, provider, schema, CLI, HTTP,
optimizer or validation change. No existing production source was edited.
One preflight replay cursor checks all passive evaluations. One ordinary
cash portfolio executes. Two PORTFOLIO-006 reports own absolute points;
relative storage adds periodic active returns and drawdowns, not ledgers.

## Worked controls

- A: the original `worked()` ledger still earns $16. Six A shares earn
  $17. Active 100/105/111/117/106/114/116/116/116 versus passive
  100/105/111/117/111/111/117/117/117. Excess −$1, −1 percentage point,
  cumulative relative −1/117, wins/losses/ties 1/2/6, loss 5/111 from
  baseline to evaluation 5, recovery 6. Cash: +$16 excess and 11/117 loss.
- B: the tied $50 opening cannot fill; entry at 23:59 UTC for $100.
  Session endpoints 110/99/121 versus 105/99.5/110.5. Excess $10.50,
  +10.5 percentage points, relative wealth 242/221, gain 21/221.
  Release and session losses 20/141 and 10/199 both recover at evaluation
  7. Session differences 1/20, −1/21, 200/1791 give sample tracking error
  0.08031752476738928 and information ratio 0.4733313645408644; at 250
  sessions/year: 1.269931571459678 and 7.484025999722954. Release values
  0.07570853259487624 and 0.2736848278846018 are not annualized.
- C: decision 1, 9.9 shares, one cash refusal, fill 5, one $1 commission,
  $0 cash and $108.90 final equity. Release 4 has a stale held mark at
  $10 after the opening at its availability; the target was not replaced.
- D: M = 10^34 ticks. In both views, active return −1/(M(M+1)) at 2 and
  peak 1 to trough 2 loss 1/(M+1)^2 survive near ±1e−68.

## Independent qualification

`test-benchmarks-minute-core` and `test-external-benchmarks-minute` use
checked `-O0` and `-O2` (`-gnata -gnato`, Ada 2022). External builds use
only `market_backtest.gpr` and the client source in a temporary directory.
System GNAT 14.2.0 used copies of resolved Sparrow GPRs, configs and
sources for the storage checks. The pinned `alr -n exec -- make` environment
was verified by effective paths for GNAT 14.2.1 and GPRbuild 25.0.1.

`benchmarks_minute_oracle.py --numerical` reuses R1 paths against cash and
adds two-sided tick perturbations, zero denominators, restorations and
identical moves. Each checked binary passed 1619 typed paths and 49594
numeric/availability fields. Exact Fraction arithmetic, exhaustive
peak/trough pairs, two-pass variance, 150-digit Decimal square roots,
relative tolerance 2e−12 without an absolute floor. Counts, clocks, flags,
ticks, hashes and unavailable values must match exactly.

`mutate-benchmarks-minute` passed on both toolchains: 13/13 named runtime
failures per campaign, clean before and after. Each variant starts in a
separate temporary directory. The harness rejects compile failures, signals,
timeouts and unrelated exceptions. During development an early resubmission
fault hit warm-up first; the intention count now has its own earlier check.
An invalid stale-row mutation caused an index exception; the final variant
skips the scheduled pair in analytics and must fail the missing-row check.
Other controls exercise a tied opening, sizing from a peeked future open,
omitted fee, alignment bypass, UTC rather than trading date, subtraction of
rounded returns, rounded peak ordering, strict recovery, hard-coded
annualization, fabricated zero return and omitted stale-flat identity field.

Four Ada tasks read after source finalization. Other core controls cover
asymmetric warm-up, different symbols and ceilings, equal extrema,
frequency and stale identity sensitivity, off-by-one-second clocks,
additional or missing rows, bad keys and finance, all five caller ceilings,
repeated rejection and successful reuse, exceptions after allocation,
checked indexing, independent session availability and callback counts.
A deliberately off-grid slipped close also verifies preflight precedence:
a short replay fails alignment before sizing, a matching replay propagates
selection failure ten times without publishing timings, and fixed shares
on that same replay retain the unresolved target and origin.

The executable oracle extends the independent chronological settlement
ledger. It selects the first present observation and inverts the two
half-even rounding steps for allocated shares rather than calling the Ada
binary search. It builds both financial traces and all three framed streams
independently, including exact timings, staleness, day boundaries and full
policy. Repeated A, cash substitution, changed last input and backend parity
check identity scope and prefix causality. The common seed 6006 generates
1002 cases per backend, crossing all three policies with scripted,
account-resizing and allocation-driven runs. Ten additional controls per
backend include A/B/C, no selection, an EOF target and maximum funding.

`test-benchmarks-minute` passed with system and pinned toolchains: each
run compared 1012 memory and 1012 audited SQLite results, 34208 release
pairs, 6044 session pairs, 1260 passive deferrals and 3306 stale held marks
across the two backends. All 1445708 fields agreed. A's passive financial
trace is `ce3394e0e2dd9416770b36766cd7dbbd734051a86cc3ae700732f9da94894dc3`;
policy `f5329ce11a31c2c35616ef8163cb1daa64594d7437bc3d3364416af76c15b208`;
relative `f0e43a8f3c3cf7ca0e699649e9b5113b9eb8382e504c21dab2af0ac98ced3a7a`;
combined `00ff90d2749330906207877e5f4e813cbc8a2e055cba6720507e42e2e6122c80`.

The same executable oracle passed with separately built optimized probes
on both toolchains. In disposable copies after the standard target, build
`backtest/tests/portfolio_minute_probe.gpr` with
`--subdirs=benchmarks-minute-opt -cargs:Ada -O2 -gnata -gnato`, copy its
`minute_portfolio_probe` binary into `build/bin/`, then run
`python3 -B backtest/tests/benchmarks_minute_oracle.py`.

## Compatibility

The [PORTFOLIO-006 control table](PORTFOLIO-006.md) remains the reference.
The daily example's 5009 bytes without LF still hash to
`ae6a5c6d8b391000904853789d6d0131f41b15a908b9362aedaad4e6aa42e89e`.
Minute portfolio A and account parity retain 5358 bytes and
`85fc351754ed5f321398688fd28fbeeba7faa199097878b30c1ade35205d049e`.
The five tracked golden files are byte-identical to main. The separate
seed 50051 check hashes the 240 concatenated financial traces once per
case after both admissions and matches
`e7d86ad59551783296627844c6443df9fa8721c3acff8177ea3800bda6a4f359`.

## Documentation

GNATdoc 26.0.0 (20260415): `make test-docs docs-guard`, `make docs-check
docs-inventory`, `alr -n exec -- make docs-coverage`, `make docs-browser`
passed. 113 tests, 144 specifications and 253 bodies, 102 package
descriptions, zero measured or accepted gaps. Byte-identical regeneration,
8045 links, 64 guides, 31 highlighted Ada blocks and 13 example API journeys.
Both new packages are measured in the existing backtest project.
After review `make docs-source-pin-adopt` added only the two benchmark
guides and compiled client as new publication inputs. Changed authored inputs:
architecture, daily benchmarks, landing page, intraday market data, performance
and portfolio. Native bodies and source-view pins unchanged.

## Resource observations

`alr -n exec -- make benchmark-benchmarks-minute`, Linux x86-64, AMD Ryzen
9 7945HX (16 cores, 32 hardware threads), 85 GiB RAM, pinned GNAT 14.2.1,
checked `-O2`. One fresh process per row; no warm-cache assumption or speed
threshold. Wall seconds from Ada.Real_Time; the machine also ran other
checks. Input is SQLite capture after synthetic fixture generation. Check
is comparison preflight, run is just passive settlement, pair includes both
absolute reports and ledger alignment, risk is relative analytics, hash
includes both financial streams and the paired identity. Columns exclude
active execution and finalization. Bytes are reserved result storage, not
allocator overhead or separately allocated text. Linux VmHWM (KiB) includes
input and both portfolios. Sparse uses every twentieth bar. Cancellation
uses flat opens and alternating one-tick changes in the selected close.

| Releases | Keys | Data | Input | Check | Run | Pair | Risk | Hash | Bytes | KiB |
| ---: | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 390 | 1 | dense | 0.005646 | 0.000068 | 0.000279 | 0.000585 | 0.003853 | 0.015805 | 556704 | 6244 |
| 390 | 1 | sparse | 0.001639 | 0.000027 | 0.000205 | 0.000540 | 0.002494 | 0.010995 | 556704 | 6176 |
| 390 | 1 | cancel | 0.004814 | 0.000064 | 0.000265 | 0.005023 | 0.015235 | 0.007632 | 556704 | 6304 |
| 390 | 10 | dense | 0.028697 | 0.004768 | 0.001595 | 0.000650 | 0.012712 | 0.029138 | 556704 | 7968 |
| 390 | 10 | sparse | 0.003205 | 0.000165 | 0.001237 | 0.000603 | 0.006966 | 0.068874 | 556704 | 7648 |
| 390 | 10 | cancel | 0.017140 | 0.000531 | 0.001427 | 0.000564 | 0.002465 | 0.017533 | 556704 | 7912 |
| 9750 | 1 | dense | 0.051175 | 0.001791 | 0.008115 | 0.007798 | 0.110003 | 0.274892 | 9937632 | 26568 |
| 9750 | 1 | sparse | 0.022578 | 0.000829 | 0.005009 | 0.011394 | 0.084516 | 0.284212 | 9937632 | 24740 |
| 9750 | 1 | cancel | 0.063743 | 0.001767 | 0.005792 | 0.008179 | 0.101357 | 0.206254 | 9937632 | 26580 |
| 9750 | 10 | dense | 0.349894 | 0.016860 | 0.043080 | 0.009891 | 0.106725 | 0.525897 | 9937632 | 54880 |
| 9750 | 10 | sparse | 0.083573 | 0.008298 | 0.018355 | 0.037150 | 0.148713 | 1.103943 | 9937632 | 61804 |
| 9750 | 10 | cancel | 0.424715 | 0.019919 | 0.054009 | 0.022963 | 0.073597 | 0.968399 | 9937632 | 51248 |
| 100000 | 1 | dense | 0.600385 | 0.019921 | 0.081304 | 0.154049 | 1.005254 | 2.113903 | 76376480 | 177636 |
| 100000 | 1 | sparse | 0.262446 | 0.008591 | 0.041006 | 0.049157 | 0.962201 | 2.512245 | 76376480 | 179392 |
| 100000 | 1 | cancel | 0.613856 | 0.038904 | 0.114656 | 0.071998 | 0.960341 | 2.705365 | 76376480 | 179612 |
| 100000 | 10 | dense | 4.117493 | 0.190334 | 0.448717 | 0.076347 | 1.269760 | 6.240772 | 76376480 | 432420 |
| 100000 | 10 | sparse | 0.782962 | 0.046872 | 0.310890 | 0.045570 | 1.162596 | 10.905239 | 76376480 | 560040 |
| 100000 | 10 | cancel | 4.981075 | 0.174258 | 0.450220 | 0.063673 | 0.724750 | 6.947417 | 76376480 | 432388 |

Retention depends on evaluations and sessions, not width. Sparse runs can
cost more than dense runs because missing openings still create journal
entries and trace fields. The all-missing maximum (100000 releases,
4096 sessions, 1000000 slots) retained 76622176 bytes and reached 564104 KiB
in the optimized pinned process. The standard portfolio and replay suites
also reject 100001 releases, 100000 by 11 and width 33; paired admission
rejects 4097 days and even Natural'Last counts before addition.

## R1 — Exception-safe paired report construction

Independent review of `bd2ea8abc5d053807e1f2f5de1fdca479e1ad156` found
that the relative result aggregate could strand its first completed report
when the second initializer raised. The original short rejection test
checked the exception but not storage reclamation. Regression-only commit
`d1f0fa6acbd9fc640ed9755761e376f964cb754f` reproduces this on unchanged
production code.

Both Analyze overloads now default-initialize the whole limited return
object before populating either report. Private Populate procedures also
serve the standalone absolute constructors. Each allocation goes directly
into a live controlled component. Stack unwinding releases the acquired
rows without a handler, ownership transfer or copy. The existing validation,
scan, admission, clocks, final calculations and financial encoders are
unchanged. The public signatures, storage layout and published guides are
unchanged; the Ada comments clarify the ownership guarantee.

### Reproduction and cleanup

`make test-benchmarks-minute-core` runs the Linux probe separately for each
mode at checked O0 and O2. Each input contains 1000 consecutive evaluations
on 2024-02-29 starting at 00:00 UTC, sequence 1 through 1000, availability
one minute later, zero stale counts, 10000000000 ticks throughout, frequency
250 and limits (1000, 1, 1001). Only the last equity on the designated side
changes to −1. Each call has its own scope. Invalid inputs must raise
`Invalid_Series` with `invalid evaluation`; valid reuse checks 1000 ties and
ending benchmark equity. Only probe children receive RLIMIT_AS of 96000 KiB.

Valid and invalid-strategy controls passed 250 calls and reuse before and
after. The table shows completed invalid-benchmark calls before heap
exhaustion, then VmRSS in KiB after calls 5 and 150. Before-fix RSS used a
separate uncapped child to reach 150; corrected RSS is from the capped
400-call run. All corrected builds passed both 250 and 400 plus reuse.

| GNAT | Before failure after | Before RSS | Corrected RSS |
| --- | ---: | ---: | ---: |
| System 14.2.0 O0 | 128 | 10980 → 106340 | 7036 → 7036 |
| System 14.2.0 O2 | 129 | 10528 → 105892 | 6620 → 6624 |
| Alire 14.2.1 O0 | 135 | 7944 → 103304 | 4124 → 4124 |
| Alire 14.2.1 O2 | 136 | 7736 → 103096 | 4008 → 4008 |

`make mutate-benchmarks-minute` instruments disposable copies only. It
matches each row allocation by kind and address with a completed free
before each call boundary. Twenty attempts per case plus valid reuse covered
success, late rejection on either side, early benchmark rejection, strategy
warm-up phase, excessive combined stale counts, and a test-only exception
inside Complete after both reports and the derivative array exist. The
marker is a valid stale-flat observation. First-side rejection owned one
allocation, second-side rejection two, and completion failure or success
three. No unmatched or duplicate frees occurred on either compiler.
The ordinary suite also checks source finalization and concurrent readers.

### Resource repeat

Repeated the 18 synthetic workloads with the hardware and timing definitions
above (pinned checked O2). Selected ten-key results below. Construction
includes ledger alignment and both absolute analyses, not relative metrics
or identity generation. Values are observations, not pass thresholds.

| Evaluations | Data | Construction seconds | Retained bytes | Peak KiB |
| ---: | --- | ---: | ---: | ---: |
| 390 | dense | 0.000305 | 556704 | 7912 |
| 390 | sparse | 0.000272 | 556704 | 7612 |
| 9750 | dense | 0.007953 | 9937632 | 54712 |
| 9750 | sparse | 0.006707 | 9937632 | 62392 |
| 100000 | dense | 0.052664 | 76376480 | 432508 |
| 100000 | sparse | 0.035414 | 76376480 | 561812 |
| 100000 | all missing, 4096 days | 0.027065 | 76622176 | 564248 |

The maximum case has 1000000 slots. Storage agrees exactly with the
reviewed results. VmRSS and process peak include runtime and allocator
effects; they are not allocation counts. The bounded controls require Linux
and the heap-exhaustion mutant expects the tested GNAT runtime diagnostic.
The address audit covers the three owning row allocations, not all runtime
allocations. Fault injection and tracing are absent from production.

### Regression qualification

Both `make mutate-benchmarks-minute` and its pinned Alire repeat passed
14/14 compiled mutations between clean controls. Restoring the reviewed
aggregates in both overloads retained successful first-side rejection but
exhausted the heap after 128 and 135 second-side rejections respectively.
Only a non-signal failure with the expected heap diagnostic after successful
iterations counts; unrelated failures and compile errors fail the campaign.

`test-benchmarks-minute` passed on both toolchains, including external
clients. Per checked binary: 1619 typed paths, 49594 fields, no discrepancies.
Per executable oracle: 1012 comparisons per backend, 1445708 fields across
memory and SQLite, no discrepancies, also with the pinned optimized probe.
`test-performance-minute` retained 1487 typed paths and 13383 fields per
optimization level and 1301006 execution fields including cancellation.
The daily trace, five tracked golden files, and separately recomputed
seed 50051 digest match the compatibility controls above.

System and pinned `test-portfolio` passed. Pinned `test-replay-minute`,
`test-portfolio-minute`, `test-account-minute`, `test-allocation-minute`,
their external consumers, `test-examples` (26) and `test-examples-storage`
(3) passed. Allocation included 13500 enumerated pairs and 2000 generated
scenarios per backend. A concurrent Alire launch initially failed before
building allocation; its separate rerun passed.

After documenting the private helper parameters, `make test-docs docs-guard`,
`make docs-check docs-inventory`, `alr -n exec -- make docs-coverage` and
`make docs-browser` passed: 113 tests, 144 specifications, 254 bodies,
102 measured package descriptions, zero measured and accepted gaps,
byte-identical regeneration and 64 guides. R1 changes no publication pins.
