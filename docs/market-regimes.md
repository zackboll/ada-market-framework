# Market regimes

Use [intraday market regimes](intraday-market-regimes.md) for minute replays.

Use [`Market.Validation.Regimes`](api:Market.Validation.Regimes) and its `Analysis` child through
`market_validation.gpr`. This is offline historical description, not a
signal or a test that a market condition caused a profit. See the
[synthetic example](example-regimes.md) and [parameter stability](parameter-stability.md).

## Classify before the opening

Supply an admitted [reference replay](replay.md), canonical slot, explicit
opening schedule covering that calendar, first evaluation sequence and fixed
policy. `Reference` retains provider, symbol, feed, adjustment, timeframe,
currency and as-of mapping. The proxy need not be traded. Only raw USD daily
bars qualify. Slice the reference first if evaluation ends earlier; keep
enough preceding history. No source or threshold is inferred or fitted.

At opening I the newest permitted close is I−1. A lag L needs the L+1
consecutive scheduled closes ending there. `Eligible_UTC` must precede the
opening strictly. Each row gives the evaluation date, original UTC cutoff,
completion time and independent readings with contributing endpoints when
ready. `Insufficient_History`, `Not_Released` and `Missing_Bar` distinguish
short history, a late release and an absent bar, in that priority. The joint
label is Unknown if either reading is absent. Count affected sessions with
`Frequency`; different reasons can overlap. Invalid keys or clocks raise
`Invalid_Reference`. Never forward-fill, skip a gap, shorten the window or
include the current close. Readiness returns when the gap leaves the window.

Direction compares ending minus starting price against the starting price
times an exact positive basis-point threshold. Cross products use integer
[`Price`](api:Market.Bars.Price) quanta. Equality on the positive or negative
boundary is Rising or Falling respectively; the open interval is Sideways.
Volatility uses at least two daily simple returns: divide each exact price
change by the preceding close, accumulate centered squares with Welford's
update, divide by N−1, take the square root and scale by the square root of
`Periods`. Choose one for daily or an explicit periods-per-year for annualized
values. `Performance.Ratio` uses `Long_Long_Float`; equality of the computed
value with `Volatility_Bps / 10000` is High. Rounding near a boundary can
matter. These six combinations do not describe every market condition.

`Summary` counts scheduled sessions, fraction of all sessions, first and last
ordinals, contiguous episodes and adjacent transitions including self edges.
Unknown splits runs and has its own row. Mean episode length divides sessions
by episodes, absent if none. A single occurrence does not establish stability.

## Attribute a completed result

Call `Attribute` on the ledger returned by either portfolio runner or passed
to `Visit_Portfolio`, including inside a [cost scenario visitor](continuous-cost-sensitivity.md).
For a [matched benchmark](benchmark-analytics.md), pass the completed result
or its validation wrapper's `Whole`. The entire evaluation count, dates,
openings and modeled availability must agree. A different reference replay is
allowed. An independently reset summary cannot provide daily attribution.

The first difference uses original funding. Later differences use prior
scheduled marked equity, including stale marks. Every period belongs to its
pre-opening label. `Periods` retains the assignments in evaluation order,
including classification evidence and exact before and after equity.
`By_Label` sums signed changes as arbitrary-precision
integers in USD quanta of 1e-8. The seven totals must reconcile exactly to
whole-run net profit for each side. Ledger reports also difference cumulative
realized profit, commissions and slippage. A comparison retains stale flags
and equity, not those daily cost components. Stale counts then count sessions,
not holdings. Neither diagnostic describes missing reference observations.

Return means, extrema and unannualized sample deviations use defined periods
only. A zero prior equity makes that return undefined. Paired statistics use
only jointly defined periods; active signs use exact cross products before
rounding. Matched funding permits exact excess profit. Do not compound active
returns or disconnected sessions. CAGR, Sharpe and relative drawdown belong
to the original chronological portfolios.

The strategy's high-water mark starts at funding, assigned the first opening's
label. Strictly higher equity advances its timestamp. Each underwater interval
ends at the first recovery to that peak or higher. Duration counts underwater
releases; `Decline` counts labels from onset through the first deepest point.
Equal peaks keep their earliest time even after recovery. `Maximum` compares
exact loss fractions, retaining the first tie. Zero means no drawdown.

## Admission and reproducibility

Bound source and evaluation sessions, retained rows, seven summaries and 49
transition cells before classification. A rolling buffer needs one plus the
larger lookback. Work is linear in source sessions plus evaluation count times
the volatility window; output is linear in evaluation count. Attribution
checks session and bucket limits before capture and rejects each excess
episode at onset rather than truncating. Work includes hashing the ledger
trace and a linear scan of evaluation pairs. Temporary storage is linear in
sessions; financial reports retain one assignment per evaluation session,
seven summaries and the bounded episodes.
Serialize access to each copy. Results own no borrowed input handles.

`market-regimes-prior-open-v1` frames the full replay digest, reference slot,
first sequence, policy, opening times and ordered component readiness and
labels. Changing later data changes the digest, not earlier classifications.
`market-regime-attribution-v1` binds that timeline, exact statistical source,
parent trace or comparison, ordered monetary buckets and missing/stale counts.
Approximate readings and statistical coordinates are excluded; classification
decisions are included. Neither digest includes timings, worker scheduling,
paths or display labels. For qualification run `make test-validation-regimes
test-external-validation-regimes` and `make benchmark-validation-regimes`.
