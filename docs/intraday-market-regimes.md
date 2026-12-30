# Intraday market regimes

Use [`Market.Validation.Intraday.Regimes`](api:Market.Validation.Intraday.Regimes) and its
[`Analysis`](api:Market.Validation.Intraday.Regimes.Analysis) child through
`market_validation.gpr`. This is a retrospective diagnostic of **completed**
financial evidence. It never trains, ranks, chooses parameters, executes a
strategy or retrieves data. A profitable Rising bucket does not show that a
rising market caused the profit, that the strategy will remain profitable or
that inspecting many proxies and thresholds avoided selection bias.

## Before each opening

Supply an admitted [one-minute replay](replay.md), canonical raw USD reference
slot and inclusive first and last evaluation sequences. The instrument need
not be traded. Keep earlier reference history in the snapshot. `Reference`
returns the full series key (including feed, adjustment and as-of mapping),
slot, policy, endpoint convention and digests. Fix these choices before
examining returns. See the [compiled example](example-minute-regimes.md).

`Classify` groups consecutive releases by trading `Day`, never by the UTC
date of a label or publication. A scheduled break or midnight does not start
a new session. Each row retains the first and last evaluated minutes, even
for a clipped day. The first opening label is the exclusive cutoff. Earlier
minutes of the same day are not prior history. The explicit `Last_Represented`
convention uses the last scheduled minute in each prior **represented** day.
A slice can clip that endpoint. This is not a claim about the official close;
for official closes, supply history through the true scheduled endpoints.
A day absent from the supplied schedule cannot be detected. A scheduled day
without any bars still occupies its position.

Use the [daily policy and enums](market-regimes.md). A lag of L needs L+1
consecutive session endpoints. The two readings are independent. Short
history takes priority, then a last `Available_At` at or after the cutoff,
then any missing endpoint, then Ready. One constant replay lag makes the
last required publication the latest; never add that lag again. Missing
minutes inside the day do not matter unless they are the endpoint. Neither
substitution nor shortening is allowed. Window endpoints are retained when
enough sessions exist, including for unavailable windows.

Direction uses exact price quanta: compare 10,000 times the price change
with the initial price times the positive threshold in basis points. Equality
on either boundary counts as Rising or Falling. Volatility uses the last N
simple returns (N at least two), sample deviation with denominator N−1,
multiplied by the square root of `Periods` (1 to 366, one for session units).
The implementation combines centered Welford moments of disjoint suffixes
and prefixes. Grouping and `Long_Long_Float` rounding can change a last bit
relative to chronological recomputation. The computed value at or above
`Volatility_Bps / 10000` is High; there is no tolerance band or fitted cutoff.

If either dimension is unavailable the joint label is Unknown. `Frequency`
counts affected sessions once per reason, so reasons may overlap. `Summary`
reports occurrence fractions over **all** sessions, first and last ordinals,
contiguous runs, longest run, optional mean length and the seven outgoing
counts. Unknown splits other runs. The 49 cells include self edges and sum
to the session count minus one.

## Attribute one funded path

Call `Analysis.Attribute` with a completed fixed-share or account-aware
portfolio and its sessions per year, or a completed passive comparison.
For [continuous validation](intraday-continuous.md) instantiate the
[`Continuous.Attribution`](api:Market.Validation.Intraday.Holdouts.Continuous.Attribution)
child; use [`Continuous.Benchmarks.Attribution`](api:Market.Validation.Intraday.Holdouts.Continuous.Benchmarks.Attribution) for
its [passive comparison](intraday-continuous-benchmarks.md). Use the same
adapters inside a [cost scenario](intraday-continuous-cost-sensitivity.md)
visitor, with the completed comparison for that scenario when paired. Each
adapter preserves its enclosing identity. For sensitivity visitors also pass
`Scenario` from the corresponding `At_Ordinal` outcome ID. This is explicit
caller provenance, not inferred from the ledger or independently authenticated;
use the same scenario for a matched comparison. Never stitch independent folds.

The evaluation clock must agree on trading day, UTC opening and modeled
availability at **every** release, even all-missing interior minutes. Local
sequence and interval numbers can differ. `Misaligned` rejects disagreement.
[Session capture](intraday-statistical-robustness.md) includes stale marks.
The first assignment starts at original funding; every other one starts at
the preceding endpoint equity, even across a fold replacement. Portfolio
warm-up earns nothing. A return into zero is −100%; a return from zero is
undefined. Zero funding is not admitted. The owned report remains readable
after the replay, timeline, ledgers and parent results are finalized.
Serialize access to each object.

`By_Label` sums disconnected marked changes in arbitrary-precision signed
USD quanta of 0.00000001. The seven buckets reconcile exactly to whole-path
profit. For ledgers, realized changes, commissions and slippage are increments
of cumulative balances, not additional deductions. On paired reports these
fields are **unavailable**, not measured zeros. Use `Paired` and the assignment
variant. Paired reports reconcile both sides and strategy minus passive profit.
`Active.Defined` counts jointly defined sessions. Active sign counts are wins,
losses and ties from exact cross-products before rounding. Mean, extremes
and sample deviation are unannualized fractions over defined observations;
empty means and deviations with fewer than two samples are absent. Do not
compound disconnected observations or infer a bucket CAGR or Sharpe ratio.

All four distributions accumulate exact return fractions, not rounded
returns. Each fraction is truncated toward zero at 168 decimal places, the
grid of the [relative session engine](intraday-performance.md), and integer
sums of the terms and their squares cancel before one conversion to
`Long_Long_Float`. Large opposite returns therefore keep a small mean, and
returns that round to the same value keep their positive deviation. A
deviation is zero only for exactly equal returns. A sum smaller than its
possible truncation error is reported as a zero mean. The mean is kept within
the rounded extremes. Integer sizes are bounded by the money range and the
session count, with no growing common denominator.
Held and flat stale counts sum instruments at endpoints, separately by side;
assignments retain per-session diagnostics. Neither measures proxy gaps.

`Drawdowns` follows strategy session endpoints from funding (ordinal zero,
first label). Strict new peaks and strict deeper losses preserve first ties.
An episode starts below the peak and ends on first equality or better.
Duration excludes recovery. `Decline` counts labels from onset through the
first deepest trough. An open final episode has no recovery. `Maximum` is
zero for no loss or the first greatest exact loss fraction, checked against
the [session performance engine](intraday-performance.md). Session endpoints
cannot recover release-level troughs. In the synthetic account case $130.60
to $99.36 loses $31.24; the release path instead lost $41.24 from $138.60.

## Reproducibility and ceilings

SHA-256 frames each field as decimal byte count, colon, then bytes. The
`market-minute-regime-clock-v1` fields are ordered day, label and availability
triples. `market-regimes-minute-prior-open-v1` binds the replay digest (including
canonical keys and missing convention), slot, inclusive bounds, endpoint policy,
clock digest, the five daily policy fields in declaration order, then each
trend and volatility status, direction, band and joint label. A future bar can
change the whole replay and timeline digest without changing earlier decisions.

`market-minute-regime-attribution-v1` binds timeline, session source and parent
digests. An explicit scenario adds its digest immediately after the parent.
The source binds funding, stale policy, origin and ordered equities.
Next come both flat counts per session and, for ledgers, realized, commission
and slippage increments. Each bucket in enum order contributes scheduled,
undefined, both stale-held counts, profit, realized, commission, slippage,
passive and excess sums. Integer images include the nonnegative leading space;
use Ada enum images. No times spent computing, paths, workers or spare capacity
enter these versions. Older identities are unchanged.

Budget for the entire reference release count, all represented days through
the last evaluation, one more close than the larger lookback, evaluation rows
and 49 transition cells. Financial limits cover ledger releases including
warm-up or compared evaluation releases, session assignments, seven buckets
and actual strategy episodes. `Limit_Exceeded` returns no partial report.
Replay ceilings still apply. Work is linear in the scanned replay slots,
ledger trace bytes and sessions; temporary window storage is linear in the
larger lag. Retained rows scale with sessions, not minute density.

Run `make test-validation-minute-regimes test-external-validation-minute-regimes`.
The SQLite admission check uses `alr -n exec -- make test-validation-minute-regimes-sqlite`.
The benchmark and mutation targets are local diagnostics, not hosted gates.
