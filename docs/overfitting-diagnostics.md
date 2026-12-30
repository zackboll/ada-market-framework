# Multiple testing and overfitting diagnostics

When a researcher tests many candidates, a large observed Sharpe can be
unremarkable even under a zero-mean null. Start with the [synthetic
example](example-overfitting.md). It keeps the selected path fixed while
changing the declared search. Examine profitability, sampling uncertainty,
search breadth, dependence and ranking reversals separately. None is an
investment recommendation, approval rule or probability of live profit.

## Preserve the research campaign

Import `market_validation.gpr`. Children of [`Market.Validation.Statistics`](api:Market.Validation.Statistics)
work offline on owned evidence. Serialize access to each container copy.
`Trials.Admit` takes a one-based register. Position is the permanent ordinal,
including exclusions. Record implementation and version, effective parameter
and configuration digests, experiment or portfolio digest, purpose, training
and evaluation interval digests and the shared assumptions digest. Use
nonempty text and lowercase 64-digit hexadecimal digests, including an
explicit identity for no training. The caller vouches for their semantics.

- `Excluded` means never run. `Summary_Only` means executed without a retained
  curve. `Recorded` includes the original source, even with undefined returns.
  Keep the original summary if available. An unavailable metric is not an
  exclusion. Duplicate equity paths do not cancel distinct hypotheses.
- `Scheduled = Skipped + Executed`. `Declared = Executed + Additional`.
  `Aligned + Missing = Executed`. `Original` maps each aligned position to
  its raw ordinal; `Row` retrieves its evidence. Selection is specific to
  each diagnostic. No profitability or eligibility filter runs here.
- Declare `Complete`, `Subset`, `Historical` (a positive additional count
  without outcomes), or `Unknown`. Only `Historical` takes a nonzero count.
  Nothing discovers earlier experiments. Treat every result for a noncomplete
  scope as conditional on that declaration. Unknown history can understate
  the burden. A sweep alone is not proof of completeness.

For a new [optimization sweep](optimization.md), explicitly request bounded
sequential capture. Instantiate `Trials.From_Sweeps` with that sweep package.
`Capture` reads every row without rerunning any strategy. The runner copies
only evaluation marks, openings and release metadata before finalization.
Only successful experiments escape. Old summaries remain summaries: never
label a new run as the original evidence. Independent of capture, parallel
execution still uses ordinary summaries when capture is disabled.

For existing evidence use [statistical capture](statistical-robustness.md)
on completed fixed-share or account-aware portfolios, chronological arrays,
[continuous capital](validation-continuous.md) or matched comparisons.
Never concatenate independently funded [validation folds](validation.md).
`Absolute_Return` means net change divided by prior equity, zero risk-free.
`Active_Return` subtracts the matched benchmark's arithmetic period return;
Sharpe-shaped outputs then describe **information ratios**, not absolute
Sharpe. Active families must share the same benchmark equity and stale marks.
Deflation is absolute only.

Admission requires identical session counts, dates, UTC completion times,
funding time, initial strategy capital (even for arrays), annualization,
evaluation and assumptions IDs. The first recorded source establishes one
stale policy for the family, even after exclusions or summary-only rows.
Mixing policies raises `Invalid_Source` even on clean curves. A prohibited
mark still raises `Stale_Source` during capture. With `Allow_Stale`, strategy
stale counts may differ; a shared active benchmark must still agree exactly.
Ledger sources also bind evaluation openings,
execution model, slippage and fixed and proportional commission. Share caps
can vary. Arrays have no opening evidence: never mix them with ledger sources;
certify comparable costs and execution via the assumptions digest. There is
no joining, filling or dropping. Only explicit `Allow_Stale` permits retained
marks. Zero prior equity makes the affected return undefined; analysis never
shortens the sample. Missing curves prevent CSCV. Source rows retain exact
prior and current equity and approximate changes. The aligned cache forms
small differences by subtracting integer cross-products before conversion.

## Period inference

`Inference.PSR` uses the arithmetic mean of T simple returns. For k = 2, 3,
4, `mk = sum((r - mean)^k)/T`. The two-pass dispersion calculation centers
on differences from the first return. Report sample variance `T*m2/(T-1)`,
standard deviation `s` (absent below two), `g3 = m3/m2^(3/2)` and **Pearson**
`g4 = m4/m2^2`, not excess or bias-corrected moments. Use `S = mean/s`;
`S*sqrt(periods per year)` is for display only. No denominator floors.

With a caller-specified **per-period** reference `b`, compute:

- `D = 1 - g3*S + (g4-1)*S^2/4`, sampling variance `V = D/(T-1)`.
- `Z = (S-b)/sqrt(V)`, `PSR = Phi(Z)`, approximate one-sided p = `Phi(-Z)`.
- Require at least four observations (or the higher requested minimum), all
  defined, positive dispersion, finite positive D and V and representable Z.
  Inspect status and metric availability. Zero sample deviation is different
  from unavailable dispersion. PSR is not a Bayesian posterior.

`Correlation` at lag k divides the sum of centered cross-products k sessions
apart by the sum of all centered squares, using the full sample mean. Lag one
is included; constant samples and lags at least T are unavailable. Inspect
stale sessions and serial dependence. No effective-sample adjustment, HAC
estimator or null-centered bootstrap is applied. Conventional tails may be
misleading under serial dependence, overlapping holdings, nonstationarity or
adaptive selection.

`CDF` and `Survival` accept finite arguments. For nonnegative x below two,
subtract density times `x + x^3/3 + x^5/(3*5) + ...` from one half (stop at
unchanged sum or 64 updates). Otherwise divide density by Laplace's continued
fraction `x + 1/(x + 2/(x + ...))`, 256 terms. Reflect for the opposite tail.
Beyond 160 standard deviations the small tail is zero on the qualified target;
underflow can occur earlier. `Quantile` bisects the smaller tail on [0,160]
for at most 144 iterations. Reject endpoints and nonfinite inputs, never clamp.
Linux qualification compares upper tails at tenths from -10 to 10 and selected
quantiles down to 1e-300 and up to the predecessor of one against Python erfc
and NormalDist (relative tolerance 3e-13). This is a vector check, not a
uniform accuracy guarantee, especially for subnormal inputs.

`Inference.Deflate` follows Bailey and López de Prado, The Deflated Sharpe
Ratio (SSRN 2460551).
Identify the selected ordinal and supply one or more effective independent
trial counts N, each from 1 through Declared, at most Declared scenarios.
Use the sample standard deviation sigma of **all available** per-period
trial Sharpes, including losers. Under an independent, identically distributed
normal zero-mean Sharpe null, approximate the expected maximum by
`sigma*((1-gamma)*Phi_inverse(1-1/N) + gamma*Phi_inverse(1-1/(N*e)))`,
where gamma is Euler's constant (about 0.577215665). The implementation
reflects lower-tail quantiles. DSR is PSR against that maximum. This is an
extreme-value approximation, not exact even under independence. For N=1
use zero as a prespecified counterfactual; that does not undo actual search.
For N greater than one, fewer than two available Sharpes means no estimate.
Measured zero cross-trial variance is retained. No external variance or
implied independent-count estimator is used. Missing dispersion evidence or
incomplete history makes the calculation conditional. Report every assumption,
including the full independence case if relevant, not the most favorable one.

## Dependence and multiple hypotheses

`Overfitting.Compare` visits every unordered aligned pair. It uses bivariate
online centered sums, sample covariance with denominator T-1 and signed
correlation `sum(dx*dy)/sqrt(sum(dx^2)*sum(dy^2))`. Constant series have
undefined correlation. Only available pairs enter the mean, extrema and
strictly-above-threshold count. Repeat for other explicit thresholds.
Equal strategy equity paths under common funding identify identical series.
Retain the packed upper triangle for pair evidence, or only the summary.
Correlation is not independence and cannot uniquely determine N.

`Multiple_Testing.Adjust` follows the R stats manual for `p.adjust`.
Supply unique positive hypothesis IDs, raw probabilities in [0,1], explicit
family size m at least the supplied length and `0 < alpha < 1`. Missing and
additional tests consume full membership as p=1. Missing results remain
absent and unrejected. Sort ascending, breaking exact ties by caller order.
For order i, cap each result at one and restore original order:

- Bonferroni: `m*p(i)`.
- Holm: maximum of `(m-j+1)*p(j)` for j through i.
- BH: minimum of `m*p(j)/j` for j from i to m.
- `BY_Method`: multiply the BH expression by `sum(1/j, j=1..m)` before capping.

Reject at adjusted p at or below alpha. With valid underlying p-values,
Bonferroni and Holm control family-wise error under arbitrary dependence.
BH controls false discovery rate under independence or appropriate positive
regression dependence; BY addresses general dependence. Adjustment cannot
repair invalid tests. Keep PSR tails labeled approximate; neither bootstrap
loss frequencies nor PBO are formal p-values.

## Complementary rankings

`Overfitting.CSCV.Run` follows Bailey, Borwein, López de Prado and Zhu,
The Probability of Backtest Overfitting (eScholarship 4w1110bb).
See the [qualification ledger](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/VALIDATION-008.md)
for reference links. Require at least two
aligned candidates, no missing executed curve, and an even block count S
of at least four exactly dividing the T sessions. Thus each half has at
least two observations. This describes the supplied matrix, not different
training histories or a causal walk-forward test. No account traverses
disconnected blocks. There is no CAGR or drawdown score.

Cache counts and raw return sums per block. For Sharpe, center each block
on its own first return and retain that session index. When merging A then B
chronologically, translate B's centered mean into A's coordinates by adding
`return(anchorB) - return(anchorA)`. Compute that difference by exact
integer cross-products before rounding, including both sides of active
returns. With the means now in the same coordinates, add the between-block
term `(meanB-meanA)^2 * nA*nB/(nA+nB)` to their centered sums of squares.
Keep A's anchor. The numerator uses the unshifted sum. Neither half borrows
the other half's centering origin. Each period still uses its actual prior
equity, even at a block boundary. The first-return cache for full-sample
PSR and dependence is separate. No tie tolerance or variance floor applies.
Enumerate all `C(S,S/2)` in-sample block combinations lexicographically;
bit zero is the first block. Score both that subset and its complement
using arithmetic mean or nonannualized Sharpe. Both orientations count.
Any absent score invalidates that whole split. Never drop a candidate.

The highest training score wins, with exact floating ties broken by lowest
raw ordinal. Count all such ties. Rank the winner's complementary score
among all test scores, worst 1 through best N. For L smaller and E equal
(including the winner), midrank is `L+(E+1)/2`. Record `omega=rank/(N+1)`
and `logit=ln(omega/(1-omega))`. Report lower, median and higher counts.
Our explicit **inclusive** convention counts median ties: PBO is the
fraction with logit at or below zero. A completely tied matrix gives one,
not persuasive evidence; check `Uninformative` and `All_Tied`. PBO is
absent unless all attempted orientations are valid. It is neither a p-value
nor the probability of losing money live.

On valid splits only, inspect trial wins, negative test-score frequency,
training maxima, paired test scores, degradation (training minus testing),
relative ranks and logits. Negative scores are not funded ledger losses.
`Distributions` interpolates at zero-based `(n-1)*p` (type 7); requested
levels use units of 1/20,000. Inspect attempted and successful denominators.
These splits overlap. Do not compute independent-sample confidence intervals
or choose a strategy or geometry by minimizing PBO. `CSCV.Combine` checks
matrix IDs, combines DSR, dependence, CSCV and adjusted approximate PSR
tails, and accepts an optional caller-linked [stability](parameter-stability.md)
projection. A good Sharpe and poor complementary ranks can coexist.

## Work and reproducibility

Ceilings apply before analysis storage or strategy execution. Charge raw
trials plus additions, per-source sessions and cumulative retained cells;
separately charge declared hypotheses. For N aligned paths budget `N*(N-1)/2`
pairs and that count times T pair observations, plus one optional packed
cell per pair. CSCV checks the block ceiling (64-bit mask), binomial count K
against both split and retained record ceilings, `2*K*N` evaluations,
`K*N*T` logical observations, and `K + 5*number_of_levels` distribution
cells. For Sharpe add `N*S` workspace cells for block anchor indexes, checked
before cache allocation. Count products use division or bounded intermediates.
Indexes and retained counts must also fit the Ada container index type.
The workspace is not an OS memory quota. Execution is sequential.

Identities are SHA-256 over length-prefixed fields, with separate v1 domains
for trials, aligned matrix, PSR, DSR, adjustments, dependence and CSCV.
The family binds declared coverage and history, definition, order, metadata,
status, exact summary fields, source hashes and financial alignment contract.
In the corrected `market-trials-v1` framing, each present portfolio summary
ends with `Stale_Valuations`, then `Maximum_Drawdown.Has_Loss` (Ada image
`TRUE` or `FALSE`). Only for `TRUE`, append the UTC `Peak_At` then `Trough_At`
as separate frames. Magnitude and other computed ratios remain excluded.
Compared with the pre-review implementation, any retained summary therefore
changes the family ID, matrix ID and IDs derived from them. Corrected Sharpe
rankings can also change CSCV IDs without summaries. Existing financial,
optimization and bootstrap formats are unchanged.
The matrix adds complete aligned ordinals. Derived experiments bind their
matrix, selected ordinal and reference or policy as applicable, including
ordered effective counts or percentile requests. CSCV additionally frames
ordered masks, validity, winners, tie counts and smaller counts, not floating
scores. Approximate **inputs** (references, thresholds, raw p-values) use
binary exponent and significand; computed ratios are not hashed as outputs.
Adjustment IDs bind the ordered IDs, origins and probabilities, method, alpha
and family size. The same input policy on the same toolchain should repeat;
near-tie floating rankings can change across targets. Execution details,
paths, timings, worker scheduling and resource ceilings are not new policy
fields. Existing parent identities, including any original budget, remain
unchanged.

Run `make test-validation-overfitting test-external-validation-overfitting`
for synthetic oracles and the named-project consumer. `make benchmark-validation-overfitting`
reports Linux timing, payload estimates and repeated identities without a
machine threshold. `python3 -B validation/tests/mutate_overfitting.py` tests
isolated deliberate faults on tracked copies. Python is qualification-only.
