# VALIDATION-008 — Selection-bias diagnostics qualification ledger

## Scope and baseline

Initial clean checkout `2a936f9dbd1655a27ee58ab1c27eebd9ed0bd218`.
Fetched origin/main and verified PR #61 MERGED at
`124fe47dd21a11496bece4f691b09c048ebda1c4`, tree
`36029f91f719cad5b2f21299092ff63525936158` (same content).
Before edits, system GNAT passed `make test-validation-statistics
test-validation-stability test-validation-regimes test-optimization test-docs
docs-guard` including the parallel controls, identity oracles and 113 doc tests.
The delivery commit cannot contain its own hash. The PR ledger continuation
records exact delivered HEAD, qualified tree, trial merge parents/tree and
local and hosted outcomes against that revision. Do not infer hosted success
or independent review from local checks.

The audit covered AGENTS, the PR #59 authored guide contract and documentation
standard, typed sweep and summary ownership, performance optionality, reset
and continuous validation, stability, statistical source and bootstrap admission.
No original ledger could be obtained from a historical sweep summary.
No provider, brokerage, live data or trading interfaces were used.

## References and conventions

- [Bailey and López de Prado, The Deflated Sharpe Ratio](https://ssrn.com/abstract=2460551)
  ([author PDF](https://www.davidhbailey.com/dhbpapers/deflated-sharpe.pdf)).
- [Bailey, Borwein, López de Prado and Zhu, The Probability of Backtest Overfitting](https://escholarship.org/uc/item/4w1110bb)
  ([author PDF](https://www.davidhbailey.com/dhbpapers/backtest-prob.pdf)).
- [R stats p.adjust](https://stat.ethz.ch/R-manual/R-devel/library/stats/html/p.adjust.html).

The first two landing pages refused retrieval (403); consulted the author
PDFs and R documentation. See the [guide](../overfitting-diagnostics.md)
for formulas and the [worked example](../example-overfitting.md). Choices:
empirical standardized central moments, sample deviation, period units, no
serial correction, zero-mean independent normal Sharpe maximum, no inferred
trial count or variance override. A prespecified N=1 uses zero. Partial
history or missing trial Sharpe makes DSR conditional. Active returns mean
information-ratio inference, not an absolute DSR. Missing p-values stay
unrejected and count fully, including declared unobserved tests. No historical
loss frequency, PBO or adjusted p-value is a forecast.

`Trials` charges scheduled plus historical rows and every supplied curve.
The campaign keeps execution and exclusion separate; no deduplication.
New sequential sweeps charge all scheduled releases per admitted candidate
before factories. Both runners retain actual evaluation equity, UTC clock
and stale counts, not positions. Summary-only and excluded rows remain.
Capture and import are all-or-nothing. Existing hashes are unchanged; source
comparison metadata is separate from bootstrap identity. The new family,
matrix and diagnostics bind ordered exact evidence and policies; CSCV
includes discrete split results, not display ratios or clocks measuring work.

## Numerical controls

The Python oracle uses rational returns, central powers and corrections,
stdlib erfc, NormalDist, sample variance and exhaustive combinations.
System GNAT passed central and extreme normal vectors, inverse round trips,
nonfinite rejection, positive, zero and negative ratios, empirical Pearson
moments, near-constant exact evidence and invalid representable denominator.
The selected period Sharpe is 0.4582964383, PSR against 0.02 is 0.8890628390.
Three Sharpes (one negative), one exclusion and seven prior tests yield
conditional DSR 0.8992519209, 0.7676975702 and 0.6060932142 for N=1,3,10.
The oracle checks signed pair covariance/correlation, and exact prefix or
suffix extrema for unsorted tied, missing, zero and unit p-values, all four
methods. Ada assertions cover unavailable dispersion and duplicate paths.

Four blocks generate masks 3,5,9,6,10,12. The mean winners are 3,1,1,3,3,1.
Worst-first test ranks 2,2,2,1,1,2 give two below and four exactly at the
median, hence inclusive PBO 1. Exact training ties prefer raw ordinal;
test ties use midranks. Fully tied evidence is flagged. Any undefined half
invalidates the split and suppresses qualified PBO. The synthetic contrast
has persistent complementary ranks and PBO 0. These are dependent splits.

`validation/tests/mutate_overfitting.py` builds tracked disposable copies,
checks the compiler log for the changed unit, requires the named runtime
assertion and removes the copies. All thirteen compiled and were rejected:
annualized S, excess kurtosis, profitable-only DSR sample, charging excluded
rows, wrong expected maximum, reduced hypothesis burden, absent Holm maximum,
absent BH minimum, test-based winner, missing complement, reversed rank,
undefined score as zero, and second factory execution. The exclusion control
initially hit a hypothesis limit; separating that ceiling from the accounting
assertion allowed the full harness to verify the intended failures.

## Linux characterization

Development measurements (seconds, not thresholds) from two independent
runs per case, matching composite identities. `make benchmark-validation-overfitting`
profiles both packed and summary-only pairs, blocks 4 and 6 (6 and 20 splits),
plus BY on 4,096 hypotheses. Capture includes synthetic array formation and
admission; inference includes the cross-trial scan. Sort is part of CSCV.
Payload estimates include inline report fields and logical vector elements,
not capacity, allocator overhead or the source family. Peak RSS is child KiB.

| N | T | Blocks | Packed | Cells | Pairs | Splits | Scores | Capture | Inference | Pairs s | CSCV | Sort | BY | Total | Bytes | RSS |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 16 | 252 | 4 | FALSE | 4032 | 120 | 6 | 192 | 0.0057389 | 0.0013221 | 0.0025891 | 0.00037486 | 2.335e-06 | 0.0053051 | 0.01533 | 336048 | 10836 |
| 16 | 252 | 4 | TRUE | 4032 | 120 | 6 | 192 | 0.0063299 | 0.0012929 | 0.0027425 | 0.00044373 | 2.505e-06 | 0.0061803 | 0.016989 | 345768 | 11812 |
| 16 | 252 | 6 | FALSE | 4032 | 120 | 20 | 640 | 0.005712 | 0.0011872 | 0.0024792 | 0.00043279 | 8.476e-06 | 0.0055345 | 0.015346 | 337616 | 11188 |
| 16 | 252 | 6 | TRUE | 4032 | 120 | 20 | 640 | 0.0056819 | 0.0011938 | 0.0024226 | 0.00043096 | 8.245e-06 | 0.0051516 | 0.014881 | 347336 | 11224 |
| 64 | 252 | 4 | FALSE | 16128 | 2016 | 6 | 768 | 0.025162 | 0.0054871 | 0.046529 | 0.0013771 | 2.435e-06 | 0.0059149 | 0.084471 | 336234 | 11444 |
| 64 | 252 | 4 | TRUE | 16128 | 2016 | 6 | 768 | 0.022375 | 0.0044427 | 0.040773 | 0.0012468 | 2.224e-06 | 0.0050579 | 0.073895 | 499530 | 11812 |
| 64 | 252 | 6 | FALSE | 16128 | 2016 | 20 | 2560 | 0.021218 | 0.0041448 | 0.041837 | 0.0017239 | 8.225e-06 | 0.0051653 | 0.074089 | 337802 | 11424 |
| 64 | 252 | 6 | TRUE | 16128 | 2016 | 20 | 2560 | 0.020518 | 0.0041364 | 0.041297 | 0.0015329 | 8.666e-06 | 0.0051488 | 0.072633 | 501098 | 11704 |
| 256 | 252 | 4 | FALSE | 64512 | 32640 | 6 | 3072 | 0.080597 | 0.015315 | 0.67336 | 0.0047944 | 2.435e-06 | 0.0050627 | 0.77913 | 336978 | 19652 |
| 256 | 252 | 4 | TRUE | 64512 | 32640 | 6 | 3072 | 0.085362 | 0.015096 | 0.63401 | 0.0048923 | 2.345e-06 | 0.0050719 | 0.74443 | 2980818 | 22664 |
| 256 | 252 | 6 | FALSE | 64512 | 32640 | 20 | 10240 | 0.085446 | 0.015166 | 0.82428 | 0.0057738 | 8.738e-06 | 0.0049678 | 0.93563 | 338546 | 19888 |
| 256 | 252 | 6 | TRUE | 64512 | 32640 | 20 | 10240 | 0.086041 | 0.015783 | 0.64109 | 0.0057754 | 8.626e-06 | 0.0049206 | 0.75361 | 2982386 | 22532 |
| 16 | 1260 | 4 | FALSE | 20160 | 120 | 6 | 192 | 0.024932 | 0.0050043 | 0.011575 | 0.0014344 | 2.215e-06 | 0.0060245 | 0.04897 | 336048 | 12248 |
| 16 | 1260 | 4 | TRUE | 20160 | 120 | 6 | 192 | 0.025298 | 0.0053464 | 0.011181 | 0.0013839 | 2.193e-06 | 0.0050009 | 0.04821 | 345768 | 11948 |
| 16 | 1260 | 6 | FALSE | 20160 | 120 | 20 | 640 | 0.025435 | 0.0050245 | 0.013885 | 0.0016721 | 7.865e-06 | 0.0053702 | 0.051386 | 337616 | 11892 |
| 16 | 1260 | 6 | TRUE | 20160 | 120 | 20 | 640 | 0.025087 | 0.0049471 | 0.01226 | 0.0015914 | 8.215e-06 | 0.0052843 | 0.049169 | 347336 | 11824 |
| 64 | 1260 | 4 | FALSE | 80640 | 2016 | 6 | 768 | 0.1025 | 0.018811 | 0.19896 | 0.0057741 | 2.193e-06 | 0.0048622 | 0.3309 | 336234 | 22448 |
| 64 | 1260 | 4 | TRUE | 80640 | 2016 | 6 | 768 | 0.10129 | 0.019283 | 0.22784 | 0.0057661 | 2.526e-06 | 0.005381 | 0.35957 | 499530 | 22824 |
| 64 | 1260 | 6 | FALSE | 80640 | 2016 | 20 | 2560 | 0.097878 | 0.018758 | 0.19853 | 0.0060889 | 8.076e-06 | 0.004908 | 0.32616 | 337802 | 22432 |
| 64 | 1260 | 6 | TRUE | 80640 | 2016 | 20 | 2560 | 0.10177 | 0.019571 | 0.19643 | 0.0059799 | 8.945e-06 | 0.0051928 | 0.32894 | 501098 | 22740 |
| 256 | 1260 | 4 | FALSE | 322560 | 32640 | 6 | 3072 | 0.39855 | 0.075881 | 3.4616 | 0.023212 | 3.157e-06 | 0.0050949 | 3.9643 | 336978 | 66264 |
| 256 | 1260 | 4 | TRUE | 322560 | 32640 | 6 | 3072 | 0.40929 | 0.077033 | 3.2161 | 0.022512 | 2.656e-06 | 0.0049092 | 3.7299 | 2980818 | 69288 |
| 256 | 1260 | 6 | FALSE | 322560 | 32640 | 20 | 10240 | 0.3978 | 0.075906 | 3.2083 | 0.024648 | 9.117e-06 | 0.0051124 | 3.7117 | 338546 | 66400 |
| 256 | 1260 | 6 | TRUE | 322560 | 32640 | 20 | 10240 | 0.40289 | 0.075403 | 3.3719 | 0.024256 | 8.736e-06 | 0.0049409 | 3.8794 | 2982386 | 69604 |

Separately, two admitted candidates and one exclusion at 252 / 1,260 sessions
cost 0.00257 / 0.01146 seconds fixed and 0.00636 / 0.03203 account-aware,
including execution with capture. Disabled-capture control identities match.
Tests reject underfunded and parallel capture with zero factory calls, verify
one call per admitted row, import after portfolio finalization and score after
experiment finalization without additional calls. Pair, split, evaluation,
observation, record and workspace ceilings reject before scoring.

## Publication and review

New rendered inputs: `docs/example-overfitting.md`, `docs/overfitting-diagnostics.md`,
`examples/ada/example_overfitting.adb`. Changed: `docs/architecture.md`,
`docs/index.html`, `docs/optimization-analysis.md`, `docs/optimization.md`,
`docs/parameter-stability.md`, `docs/statistical-robustness.md`,
`docs/validation-continuous.md`, `docs/validation.md`. The authored pin is
`c4d5a641718e64e77bb297bb3053124e3f35f4919e2dbc1fb4ccc705c07e0555`.
Native/source evidence is unchanged. Use the pinned Alire GNATdoc binary,
not the unversioned local alternative. No new CLI, HTTP or UI contract.

Limitations: caller-supplied history, intent, assumptions, stability linkage
and completeness cannot be independently established. Floating comparisons
near ties are target-sensitive. No bootstrap hypothesis test, serial correction,
causal retraining, automatic effective count or recommendation. Independent
ChatGPT technical review is requested against the exact delivered HEAD in
the PR continuation. Do not self-approve, merge or enable auto-merge.

## R1 — independent review corrections

Fetched `main` at `124fe47dd21a11496bece4f691b09c048ebda1c4` and PR #62
at `3b45037eb0a590028b3d48a256f733f412635ffa`. The reviewed trial merge
`109fbedcb6342616e7cb704fe3688d1225125126` had those parents in that order
and tree `1c38991d0bd4fd3b75d7b8efd291582214e7fd17`, identical to reviewed
HEAD. Debian, Alire, Chromium, GNATdoc and documentation browser had all
passed on that revision. The following controls were missing.

### Reproduce first, then correct

In two disposable detached checkouts of the reviewed revision, changed only
`validation/tests/test_overfitting.adb` and `validation/tests/overfitting_oracle.py`.
Built the driver with `validation/tests/validation_tests.gpr` and ran the
`tie`, `tiny`, `stale` and `drawdown` arguments separately so one failure
could not hide another. Both compilers reproduced all four assertion failures
before production changes. Repeated the isolated runs with the final tests.

| Linux x86-64 toolchain | Reviewed tie | Reviewed tiny | Reviewed stale / drawdown | R1 |
| --- | --- | --- | --- | --- |
| System GNAT 14.2.0 | 6 above, PBO 0 | 4 valid, no PBO | mixed policies accepted / trough IDs collide | all four pass |
| Alire GNAT Native 14.2.1, GPRbuild 25.0.1 | 6 above, PBO 0 | 4 valid, no PBO | mixed policies accepted / trough IDs collide | all four pass |

The baseline lost masks 3 and 12 for the first tiny path, but when only the
first close changed it recovered six valid splits. For the tie path both
masks originally gave winner 2, no tie and rank 2. After R1:

| Mask | Winner | Training ties | Test ties | Test rank |
| --- | --- | --- | --- | --- |
| 3 | 2 | 1 | 2 | 1.5 |
| 5 | 1 | 1 | 1 | 2 |
| 9 | 1 | 1 | 1 | 2 |
| 6 | 1 | 1 | 1 | 2 |
| 10 | 1 | 1 | 1 | 2 |
| 12 | 1 | 2 | 1 | 1 |

The corrected figures are one below, one median and four above, inclusive
PBO 1/3. Both tiny paths give six valid orientations, PBO 1 and identical
mask-12 training Sharpe 1.55494425598844455e12. Mask 12 starts at the
unchanged second close. Training scores, multiplicities and winners also
remain exactly equal on perturbing the first close of the tied fixture.
The isolated corrected outputs were byte-identical across compilers.

The Python oracle ranks `mean * abs(mean) / sample_variance` using exact
fractions (strictly increasing in Sharpe), taking square roots only to check
emitted scores. It checks 72 orientations: original and perturbed ties,
two tiny paths, wide monetary products and two-session blocks, each with
absolute returns and active returns against a constant benchmark. The
average-score controls remain. Genuinely constant halves still invalidate
their orientations. No tie tolerance, variance floor or effective count.

CSCV caches local shifted moments. Each aggregate keeps the first included
session as its origin; block merges translate means with exact-before-rounding
anchor differences. Full-sample PSR and dependence retain their own cache.
Sharpe now charges one workspace cell per block and candidate in addition to
distribution storage. The two-candidate four-block control accepts 14 cells,
rejects 13 before scoring, and still permits mean scoring with six.

The first recorded source establishes the stale policy after excluded and
summary-only positions. Both clean mixed orders raise `Invalid_Source` on
both bases; matching policies pass, differing strategy stale counts remain
valid with `Allow_Stale`, and prohibited marks still raise `Stale_Source`.
For present summaries the corrected `market-trials-v1` frames append the
loss Boolean after stale valuations, then UTC peak and trough only for a loss.
The tests compare summary-only families with the same metadata and totals,
different trough or peak, no loss, repeat input and changed approximate
magnitude. Independent SHA-256 vectors pin frame order and the no-loss case.
This changes IDs downstream of summaries, not portfolio, optimization or
bootstrap identities. Equal paths still retain distinct ordinals.

### Qualification and cost

Both toolchains passed the new oracle, external consumer and fixed/account
factory checks. System GNAT and pinned Alire passed the Debian job targets,
including optimization, parallel sweeps, statistics, continuous and independent
validation, both sensitivities, benchmarks, stability, regimes and examples.
Pinned Alire also passed SQLite replay and the compiled storage example.
All 18 isolated mutations recompiled and failed their intended runtime
assertions: the original 13 plus full-path centering, mixed policies and
independent omissions of trough, peak and loss discriminant.

Repeated the Linux profile on reviewed and corrected Ada code. All 24
geometries matched within-run identities and these particular benchmark
paths also preserved their composite digests across revisions. Median of
per-case R1/baseline times: 3.26 for CSCV, 1.02 overall. Exact anchor
differences add work, especially during block preparation. For 256 trials,
1,260 sessions, six blocks and retained pairs, CSCV changed from 0.02320 to
0.07529 s; total 3.62835 to 3.64082 s, peak RSS 68,792 to 69,400 KiB.
Retained payload stayed 2,982,386 bytes. These are noisy measurements with
other local work running, not timing requirements or a general speed claim.

`make test-docs docs-guard`, `make docs-check docs-inventory docs-browser`
and `alr -n exec -- make docs-coverage` passed with pinned GNATdoc: 113 tests,
48 guides, 21 highlighted blocks, zero measured or accepted gaps. Reviewed
and refreshed only `docs/overfitting-diagnostics.md` among publication inputs;
no new authorizations. Authored SHA-256
`a93fd098b91d3127c20833dab37dca27f2d57a4a2827923d6053d439a1f361bb`.
Native/source pins and the gap baseline are unchanged. No CLI or HTTP change.
The R1 PR ledger continuation records the corrective commit, exact tested
tree, GitHub trial parents/tree, individual hosted outcomes and skips without
embedding a self-referential commit hash. Fresh independent review is required.
