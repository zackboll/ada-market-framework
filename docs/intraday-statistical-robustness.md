# Session statistics of intraday validation

Import `market_validation.gpr`. This guide takes a completed
[continuous intraday validation](intraday-continuous.md), a
[passive comparison](intraday-continuous-benchmarks.md) or a
[cost scenario](intraday-continuous-cost-sensitivity.md) and resamples its
trading sessions with the existing
[bootstrap](statistical-robustness.md). There is no second sampler, metric or
quantile implementation, and no command, endpoint or storage. See the
[compiled synthetic example](example-minute-statistics.md).

## Capture completed evidence

| Evidence | Instantiate | Call |
|---|---|---|
| Continuous validation | `Continuous.Sources` | `Capture (Run, Policy, Max_Source)` |
| Passive comparison | `Continuous.Benchmarks.Sources` | `Capture (Comparison, Policy, Max_Source)` |
| Cost scenario | `Continuous.Sources` | the same call inside `Sensitivity.Visit` |
| Comparison of a scenario | `Continuous.Benchmarks.Sources` | the same call on that comparison |

Each returns a [`Market.Validation.Statistics.Source`](api:Market.Validation.Statistics.Source), so every bootstrap
function applies unchanged. [`Market.Validation.Statistics.Intraday`](api:Market.Validation.Statistics.Intraday) offers the
same capture for a standalone minute ledger or benchmark result.

Capture reads finished ledgers. It never calls a factory or strategy, trains,
starts a portfolio, reads a replay or database, or reruns a scenario. The source
owns its rows and stays valid after everything it was read from is finalized.

## Sessions, not releases

One observation is the last evaluated valuation of one represented trading day.
Membership is `Timing.Day`. It is never the UTC date, so split intervals and an
evening that crosses midnight stay one session. Clipped sessions, missing bars and
all-missing releases follow the
[session clock](intraday-performance.md#two-clocks): the last scheduled
evaluation counts even without a fresh bar.

Minute observations are not independent daily returns. This library does not
resample releases, resample within sessions or annualize release statistics. Those
designs are deferred.

The funding baseline is the first evaluation's opening label and the original
capital. It is not an observation. Each session starts at the previous
session's ending equity, including across fold boundaries: the portfolio was
funded once, and a replacement does not refund it. A fold is not a session. A
fold with three trading days contributes three rows. Training and warm-up
contribute none.

`At_Ordinal` returns the exact before and after equity in USD ticks, the trading
day and the modeled UTC availability. `Sequence` is the endpoint's evaluation
ordinal, without warm-up. `Session_At` adds the first evaluation, the endpoint's
opening label, and each side's own ledger sequence and interval ordinal, which may
differ between the two sides.

## Stale endpoints

`Reject_Stale` raises `Stale_Source` when an instrument **held** at a session
endpoint, on either captured side, is marked at a carried close. `Allow_Stale`
keeps that marked equity exactly; nothing is dropped, filled or replaced. The
other cases never reject a source and are reported by `Session_At`:

| Situation | `Stale_Held` | `Stale_Flat` | `Held_Releases` |
|---|---|---|---|
| Held instrument stale at the endpoint | positive | any | positive |
| Only a flat instrument stale at the endpoint | 0 | positive | any |
| Held instrument stale earlier, fresh at the endpoint | 0 | any | positive |

`Minimum_Carried` is the fewest carried closes at any release of the session. It
equals the instrument count only when the session had no fresh observation at all.
An instrument that never had a close is not counted. These diagnostics are not
part of the source identity; the parent ledger or comparison identity already
binds the evidence they summarize.

## Zero equity

A return into zero from positive equity is exactly -100% and is defined. A return
from zero is not defined, including zero to zero and a recovery. Capture keeps
such a row, but `Bootstrap.Run` raises `Undefined_Return` for the whole source, even
for a horizon that could avoid the row.

| Session endpoints, ticks | Eligible | Historical result |
|---|---|---|
| 0, then 100 | no | second return undefined |
| 0, then 0 | no | second return undefined |
| 100, then 100, zero only inside a session | yes | release returns are undefined, session returns are not |
| 100, then 0 at the final observation | yes | return -100% |

Strategy ruin and benchmark ruin are different. `Ruin` describes the strategy
only. When the benchmark is ruined, terminal relative wealth, relative return and
relative drawdown are unavailable, while arithmetic excess return, mean active
return and the other independent statistics remain. Event frequencies report the
matching, valid and excluded replicates, so an excluded path is never counted
as a success. A tiny positive equity can round to a -100% return without being
ruin.

## Paired analysis

A paired source holds both continuously funded portfolios of one comparison. The
bootstrap draws one session ordinal and applies it to both sides, which keeps
their relationship within the session. Capture checks that both sides' session
groups agree and cover every evaluation. It never joins, sorts, truncates or
fills.

For equal order, the historical mean active return, tracking error, information
ratio, relative wealth and relative drawdown equal the comparison's **session**
statistics. Tracking error and information ratio are annualized by the bootstrap,
so compare them with `Annualized_Tracking_Error` and
`Annualized_Information_Ratio`. The release-level relative drawdown, which can be
larger, never enters.

## Events at a threshold

Event comparisons are strict and use the statistic as computed, not its exact
value. With constant equal equities on both sides no loss, drawdown or
underperformance event occurs, because equality is neither below nor above.

Rounding can still decide a path that returns exactly to its threshold. For
example, a path whose exact relative wealth is 1 can compute as 1 - 2^-64. It then
counts as `Relative_Below_One`, although ordinary decimal output shows 1. The same
path can compute as exactly 1 on another processor or mathematics library, and then
does not count. Every frequency agrees with the replicates of its own run. To see
why a path was counted, retain the replicates and compare `Replicate` values
directly instead of their printed digits. Do not read a frequency made only of
such paths as evidence of underperformance.

## Horizons and annualization

The periods per year are the original sessions-per-year assumption. A bootstrap
configuration with another value, or another stale policy, is rejected.

A horizon equal to the session count describes the historical length and may
request confidence intervals. Any other horizon is a scenario distribution and
must request none. Variance, volatility and tracking error need two sessions.
Sharpe and information ratio also need nonzero dispersion, and beta and alpha need
benchmark variance. An unavailable statistic is reported as unavailable, never as
zero, and every distribution states its available count.

Choose the block length before looking at results. A circular block keeps
consecutive sessions together, wraps from the last session to the first and
truncates only the final block.

## Identity

The source identity is the existing `market-bootstrap-source-v1` framing
([bounds and reproducibility](statistical-robustness.md#bounds-reproducibility-and-ownership)):
each field is its decimal byte length, a colon and its bytes. For intraday
sources the fields are:

1. the version, then the parent and origin digests:
   - validation or scenario: SHA-256 of its ledger trace, which begins with
     `market-portfolio-minute-segmented-v1`, and the validation's `Identity`;
   - comparison: `Financial_ID` and `Identity`;
   - standalone minute ledger: SHA-256 of its ledger trace, which begins with
     `market-portfolio-minute-v1` when it comes from an ordinary run, and the
     optional `Origin`;
   - standalone benchmark result: its comparison identity and the optional
     `Origin`;
2. the funding label, sessions per year, stale policy, whether paired, session
   count and both funding amounts;
3. per session: ordinal, endpoint evaluation ordinal, trading day, availability,
   strategy equity and stale-held count, then for a pair the benchmark's.

The ledger trace digest is not the validation's `Trace_ID`. `Trace_ID` hashes the
enclosing `market-continuous-minute-trace-v1` bytes: the folds and selections,
followed by that same ledger trace. `Identity` in turn binds `Trace_ID`, the replay
and the plan ([continuous validation](intraday-continuous.md)). A source therefore
names the ledger through its parent and the whole validation through its origin.

The parents keep sources apart when their equity paths are equal. Two benchmark
policies, or two cost scenarios, that produce the same equities still have
different identities.

Every source also carries alignment evidence, which
[overfitting diagnostics](overfitting-diagnostics.md) compare before treating two
sources as one campaign. Intraday sources use their own domain,
`market-comparison-contract-minute-v1`, followed by the execution model, slippage,
fixed and proportional commission, sessions per year, evaluation count, session
count, and the day, opening label and availability of **every** evaluation. A
minute source therefore never aligns with a daily one, nor with a minute source
that has other costs or another release schedule, even when all session endpoints
agree.

Returns, metrics, distributions, session diagnostics, share ceilings, timings,
worker counts, addresses and spare capacity are in neither digest. All earlier
identity versions are unchanged.

## Resource budgets

`Max_Source` limits sessions and is checked before any row is allocated; zero
admits nothing. Capture scans the completed releases once or twice and hashes the
ledger trace, so its time is linear in releases. What it keeps is linear in
sessions: `Retained_Bytes` reports it, and 5 or 240 releases per session give the
same value. No per-release report is copied.

Bootstrap work has its own ceilings, documented in the
[bootstrap guide](statistical-robustness.md#bounds-reproducibility-and-ownership).
No replicate-by-horizon matrix is kept.

## Interpretation and limitations

Resampling completed returns shows how much a result depends on which sessions
happened and in what order. It does not:

- reconstruct alternative market paths;
- rerun strategy decisions, position sizing, fills or costs;
- correct the bias of choosing parameters or a benchmark after seeing results;
- establish future profitability.

Few sessions give few distinct paths. Two sessions allow four independent
samples, whatever the replicate count. Independent sampling removes serial
dependence; blocks keep only part of it. An interval is conditional on the
historical sample and the simulated execution model.

[Intraday regime attribution](intraday-market-regimes.md) also uses session
capture, without resampling. To compare the parameters selected across
training windows, use [intraday parameter stability](intraday-parameter-stability.md).

Release-level and hierarchical resampling, automatic import of minute sweeps
into the overfitting register and stored results are not implemented.
`Trials.From_Sweeps` takes daily sweeps only. Register captured minute sources
individually with `Trials.Admit`.
