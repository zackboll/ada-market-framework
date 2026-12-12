# INDICATOR-001 — Provider-independent Ada indicators

Baseline: merged REPO-001 PR #19 on `origin/main`, commit
`7a107d36340e5ef33d1eecbdd4cbee325c49b76b`, tree
`66368a45675e025e08c8a566d0fb23795d26f3d0`.

The standalone GPR, public packages, reproducible formulas, API example and
stream contract are in the [indicator guide](../indicators.md). Scope is
limited to reusable streaming numerics; no service, storage format, strategy,
broker, browser or live composition changed. GPR inspection shows only the
market core import. `readelf -d build/bin/indicator_probe` showed only the
standard Ada/compiler, math and C runtime dependencies on Debian (the Alire
build linked its Ada runtime statically). No dependency or toolchain pin changed.

## Independent numerical qualification

`make test-indicators` runs the Ada contract/replay program, then the Python
standard-library Decimal oracle over 15 cases (78,272 invented bars, including
a 50,000-bar mixed sequence). It checks every output's readiness and timestamp
as well as its value. The oracle uses 75 decimal digits and canonical weighted
recurrences; it computes SMA and Bollinger moments from unbounded exact
integer prefix totals and differences, not the Ada ring or centered scan.
The Ada checks exercise hand values, invalid settings, transactional rejection,
ordering and each identity field, reset/reinitialization, a long RSI flat tail,
simultaneous maximum configurations, and identical snapshots for a full pass,
consecutive chunks, individual updates, and independently processed prefixes.

Tolerances are qualification budgets for the tested sequences, not universal
forward-error bounds. Let `u = 2^-p` for an Ada significand of `p` bits, and
`M` be the largest observed high in a test case. For price-valued means,
MACD outputs, and ATR, use `32*u*M`: a modest multiple of unit roundoff at
operand scale, including cancellation against an absolute rather than relative
budget. The compensated recurrence guards against long seed sums and repeated
rounding during smoothing. Near the price limit, the small-motion tests tighten
the MACD and ATR operands' scale to their exact 18-tick span instead of the
absolute price. RSI uses `32*u*100`. For dispersion, `(N+8)*u*σ` accounts for a
sum of `N` nonnegative squared deviations and ensuing scaling and square root;
zero volatility must be exact. Bounds for the upper/lower bands add
`8*u*M` to `K` times the dispersion budget to allow for the middle and final
arithmetic. The test checks these budgets separately for every ready value.

Measured on direct Debian and the pinned Alire toolchain, both with a 64-bit
significand; values below are identical for both builds. Errors are absolute
in output units (RSI in points), not percentages of the value.

| Output | Maximum absolute error | Largest fraction of its test tolerance |
| --- | ---: | ---: |
| SMA | `9.45480000e-10` | 5.450% |
| EMA | `8.91549524e-10` | 5.139% |
| RSI | `1.08754209e-17` | 6.269% |
| MACD line | `5.53047213e-10` | 3.188% |
| Signal | `2.26449754e-10` | 2.076% |
| Histogram | `4.63083002e-10` | 2.669% |
| Bollinger middle | `9.45480000e-10` | 5.450% |
| Upper | `1.38176983e-7` | 27.115% |
| Lower | `1.37244649e-7` | 32.520% |
| Population standard deviation | `6.87389878e-8` | 12.539% |
| ATR | `4.77868634e-10` | 2.755% |

For the nearly constant maximum-price cases (at most 18 ticks of movement),
maximum absolute errors were `7.44773009e-27` for the line,
`2.89575545e-27` for signal, `6.18154726e-27` for histogram,
`6.38696040e-27` for dispersion, and `4.81750612e-27` for ATR. Much larger
absolute errors in the full table come from observations spanning a much
larger range, including windows with values near both price limits.

## Performance and memory

Command: `alr exec -- taskset -c 4 make benchmark-indicators`, Debian 13 x86-64
on an AMD Ryzen 9 7945HX (16 cores, 32 threads; one logical CPU used, performance
governor). Alire 2.1.1 selected `gnat_native=14.2.1` and `gprbuild=25.0.1`.
Effective Ada switches included `-O2 -gnat2022 -gnata -gnato -gnatf -g`.
Each row is the median elapsed time of three 100,000-bar passes, including
warm-up, over preconstructed synthetic bars. The timer excludes construction,
initialization, resets, and output; it includes traversal and stream validation.
In the six-indicator case, one bar update means six indicator calls.

| Workload | Representative periods | Seconds | Bars/s | Maximum periods | Seconds | Bars/s |
| --- | --- | ---: | ---: | --- | ---: | ---: |
| SMA | 20 | 0.003380 | 29,583,970 | 4096 | 0.003340 | 29,939,824 |
| EMA | 20 | 0.003921 | 25,502,625 | 4096 | 0.003918 | 25,522,705 |
| RSI | 14 | 0.006384 | 15,663,321 | 4096 | 0.006330 | 15,798,163 |
| MACD | 12, 26, 9 | 0.007958 | 12,565,943 | 4095, 4096, 4096 | 0.007772 | 12,866,090 |
| Bollinger (`K=2`) | 20 | 0.010801 | 9,258,017 | 4096 | 0.488402 | 204,750 |
| ATR | 14 | 0.004222 | 23,685,738 | 4096 | 0.004155 | 24,069,103 |
| All six | As above | 0.036798 | 2,717,535 | As above | 0.514822 | 194,242 |

All six translates to approximately 16.3 million individual indicator calls/s
at representative periods, or 1.17 million calls/s at maximum periods.
The large-window Bollinger scan dominates the stress case; it is the priority
for any future optimization, not the constant-time kernels. No wall-clock
threshold is applied in CI.

Inline state sizes on this target were 176 bytes SMA, 144 EMA, 272 RSI,
480 MACD, 240 Bollinger and 160 ATR (1,472 bytes together). The SMA and
Bollinger rings each add 160 payload bytes at period 20 or 32,768 at period
4096, plus array bounds and allocator overhead; the other indicators allocate
no heap. The six-indicator payload plus inline state totals 1,792 or 67,008
bytes respectively, excluding allocator metadata and temporary call frames.

## Local regression matrix

All requested commands ran serially and passed on synthetic fixtures and
isolated services; none were skipped. No installed data service or provider was
used, and no deployment was made.

| Environment | Passed |
| --- | --- |
| Direct Debian GNAT/GPRbuild | `make test`, `make demo`, `make test-indicators` |
| Pinned Alire | `alr build`, `alr exec -- make test`, `alr exec -- make test-indicators` |
| Pinned Alire, `TZ=America/New_York` | `test-alpaca`, `test-sync` |
| Pinned Alire, native offline/loopback | `test-storage`, `test-web`, `test-https`, `test-filesystem`, `test-data-access`, `test-export-import`, `test-history-web` |
| Pinned Alire, Node 22.23.5 / npm 10.9.9 / locked Chromium | `test-frontend`, `test-history-terminal`, `test-collection-terminal`, `test-synchronization-terminal` |
| Whitespace | `git diff --check` |

The focused indicator checks are in both hosted Ada jobs. Hosted check status
and independent technical review are tracked on the pull request.