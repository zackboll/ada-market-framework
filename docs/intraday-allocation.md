# Intraday portfolio allocation

When several instruments compete for one cash balance, size the purchases
**together**. [`Market.Backtest.Intraday.Allocation`](api:Market.Backtest.Intraday.Allocation) is an offline, long-only
planner. It reads the completed [minute account](intraday-account-feedback.md)
and suggests absolute targets. It does not stage instructions or earmark funds.
Run `make demo-allocation-minute` for the [compiled example](example-minute-allocation.md).

Measure [intraday performance](intraday-performance.md) from the completed
portfolio result, not from projected exposure or estimated costs.

## Use the callback boundary

Import `market_backtest.gpr` and derive from [`Market.Backtest.Intraday.Portfolios.Account_Strategy`](api:Market.Backtest.Intraday.Portfolios.Account_Strategy).
In `On_Account_Release`, supply all four `Configuration` fields: individual and
aggregate exposure and cash reserve in whole basis points (0 through 10000),
and a nonnegative per-instrument ceiling in shares. `Settings_Of` supplies the
admitted commissions and adverse slippage. The smaller share ceiling wins.

1. `Assess (Account, Limits)` returns `Summary` and one `Risk_At` per slot.
   `Information` preserves the sequence, trading day, interval ordinal, UTC
   minute label, modeled availability and phase. Earlier instructions may
   already have settled through that availability, including a tied opening.
   Only released closes from [`Market.Bars.Close_Price`](api:Market.Bars.Close_Price) value holdings.
2. `Plan (Account, Batch, Limits, Requests)` validates the same metadata,
   width and complete canonical keys. Each current mark must have the same
   origin and close as the present observation. A missing observation requires
   an absent or stale mark. These checks establish observable correspondence,
   not identity of earlier history, non-close fields or a future replay. Use
   the actual callback pair. There is no clock, digest, coverage or database
   lookup. The planner does not advance replay.
3. Supply at most one request per slot: one-based slot, exact seven-field key,
   nonnegative absolute quantity and explicit `Natural` rank. Arrays may be
   empty or start at any positive index. Excess count, invalid slot, duplicate,
   negative target, incorrect key or batch mismatch raises `Invalid_Request`
   before returning any plan. Out-of-range result access raises `Constraint_Error`.
4. Compare `Before` with `Projected`. Read `Allocation_At` for slots one through
   `Instrument_Count`. `Original` retains both the last accepted `Desired` and
   the `Unresolved` target with origin. The complete key is in `Mark.Key` even
   without a price. Inspect `Requested`, `Rank` (only for requests), `Outcome`,
   `Reasons`, `Publish`, `Final_Target` and `Estimated_Cost`.
5. Only if `Publish.Present`, the strategy may call [`Market.Strategies.Intraday.Set_Target`](api:Market.Strategies.Intraday.Set_Target)
   with that slot, key and `Publish.Shares`. Skipping a recommended cancellation
   or reduction can invalidate the joint projection. Replan with the actual
   selection. The decision validator and [settlement engine](intraday-portfolio.md)
   remain authoritative. Discarding a plan has no effect.

## Exact capacity

Prices and shares have eight places. Amounts count USD ticks of 0.00000001.
For marked equity E, each exposure cap is `floor(E * rate / 10000)`; the
reserve is `ceil(E * rate / 10000)`. Dividing E into quotient and remainder
before multiplying avoids overflow without losing the residual. Actual
weight uses ledger market value divided by equity in whole basis points,
rounded down. It is undefined at zero equity or for an unvalued holding.

For a held quantity H and proposed or retained target Q, value the **whole**
position `max(H,Q)` at its last completed close. Round up once per position,
then sum. This can exceed ledger market value, which rounds ties to even.
Never release exposure or credit cash from an unsettled sale. Settled cash
minus reserve and other estimated purchases, floored at zero, is the buy
budget. A zero budget or exhausted exposure headroom permits no increase,
even if one more share tick would leave a rounded value unchanged.

For a positive delta only, `Costs.Execution_Price` rounds adverse buy slippage
up on the [`Market.Bars.Price`](api:Market.Bars.Price) grid. Round adjusted notional to
nearest, ties even, then add one fixed fee and the proportional fee rounded
the same way. `Sizing.Cash_Budget` finds the greatest affordable delta within
the share and exposure limits. There is no estimated fee on a zero increase.

`Retained` means omitted. `Blocked` has no publication, including during
warm-up and missing observations. Both preserve old targets. Reserve all
retained purchases, attempted or not, **before** allocating eligible increases
by ascending rank then ascending canonical slot. An eligible replacement
removes the old purchase first. `Accepted` publishes the request unchanged;
`Reduced` publishes less, possibly actual holdings to cancel an outstanding
instruction. Explicit zero means liquidation, not omission. Eligible reductions
are allowed during breaches. No breach forces a sale.

Reasons can coexist. `Purchase_Budget` tests affordability before reserve;
`Cash_Reserve_Limit` means the reserve reduces the cash-only allowance.
`Individual_Limit`, `Aggregate_Limit` and `Share_Ceiling` compare the original
request rather than just the winning constraint. `Pending_Commitments` flags
retention or pressure from retained purchases. `Existing_Breach` refers to
actual holdings or balances. See also the [daily rules](portfolio-accounting.md).

A completed close can establish `Individual_Limit` even if slippage makes
an estimated purchase price unrepresentable. With known projected exposure,
`Aggregate_Limit` also includes retained purchases and earlier approvals.
For example, a $100 request at the aggregate cap fits alone but not with
a retained $1 purchase. In that case `Pending_Commitments` can accompany
both `Aggregate_Limit` and `Unusable_Execution_Price`. Unknown purchase
cost blocks spending, not these exposure checks. It does not by itself
establish `Purchase_Budget` or `Cash_Reserve_Limit`. If a required mark is
absent, `Missing_Valuation` prevents an unsupported aggregate comparison;
a separately marked request still gets its individual check.

Stale usable prices keep their original label and availability through gaps,
breaks and overnight. `Uses_Stale_Marks` identifies dependence on these prices.
An unmarked flat slot alone does not consume capacity. Unknown exposure or
unknown retained buy cost (including unrepresentable adjusted prices) blocks
new spending. Unknown totals are sums of known terms only: check `Exposure_Known`,
`Held_Exposure_Known` and `Cost_Known` before interpreting breach flags.

## Four synthetic runs

Use the [account example's observations](intraday-account-feedback.md) for
2024-01-02 UTC, 14:30 through 14:39, first minute warm-up, gaps allowed,
60 seconds of lag after completion and cutoff 14:41. Start with $100, both
ceilings ten shares, $1 fixed fee per fill, no proportional fee or slippage.
At 14:33 the 14:31 closes are A $11 and B $20. Limits 6000, 9000 and 1000
basis points give caps $60 and $90, reserve $10 and buy budget $90.

| Request | Rank | Recommended shares | Exposure USD | Cost USD | Outcome |
| --- | --- | --- | --- | --- | --- |
| B 3 | 1 | 3.00000000 | 60.00000000 | 61.00000000 | Accepted |
| A 6 | 2 | 2.54545454 | 27.99999994 | 28.99999994 | Reduced |

Total exposure is $87.99999994 and cost $89.99999994, leaving $10.00000006.
One more A tick costs `2.54545455 * 11 + 1 = 29.00000005`, over the remaining
$29. At 14:34 settlement processes **A first** at $10, then B at $20. Cash is
$12.54545460. The stale A $11 and current B $21 give equity $103.54545454.
With equal ranks A instead receives 5.45454545 and B 1.40000000 in either
request order.

| Run | B at 14:34 | Deferred at 14:34 | Action | Final equity USD |
| --- | --- | --- | --- | --- |
| Ranked | $20 | False | None | 111.63636362 |
| Equal | $20 | False | None | 117.16363635 |
| Refused | $25 | True | Replace with two | 109.63636362 |
| Missing | Absent | False | Keep three | 111.63636362 |

The $25 gap changes only B's opening, not the earlier plan. The $76 purchase
fails. The missing opening leaves the same cash $73.54545460 and equity
$101.54545454 but no refusal. Both still commit $64 for three B at $21 and
$90.99999994 total exposure. B's $63 exceeds its $60.92727272 cap; $64 plus
the $10.15454546 reserve exceeds cash. Only the refused strategy replaces B:
$43 instead of $64, projected exposure $69.99999994. Planning cannot reset
`Cash_Deferred`. At 14:35 the replacement settles at $20, leaving $32.54545460
cash, two B, equity $105.09090908 and no deferral. In the missing case the
original three settle. No subsequent decisions or forced liquidation occur.

## Ownership and cost

Assessments and plans own their evidence, including series strings, after
callback, strategy, result, replay and SQLite lifetimes end. Independent calls
share no mutable planner state. Use a separate strategy per concurrent run;
do not write inputs during a call. For N at most 32, assessment takes linear
time. Planning scans at most 32 by 32 candidates and makes at most three
binary searches of at most 60 cost probes per buy. Workspace is linear:
one scalar input, calculation, work and result table of at most 32 entries
each, plus bounded copies. No history or quantity-sized buffer is retained.
Keeping a plan every minute adds caller-owned storage. Financial serialization
remains `market-portfolio-minute-v1`, without priorities or allocation evidence.

Run `make test-allocation-minute-core test-external-allocation-minute` without
storage. Use `alr -n exec -- make test-allocation-minute` for the SQLite and
memory oracle, `benchmark-allocation-minute` for repeated Linux measurements
and `mutate-allocation-minute` for isolated builds from committed HEAD.
