# Intraday account feedback

In [continuous validation](intraday-continuous.md), warm-up uses a synthetic
account. Fresh marks match the local callback clock; stale live marks retain
ledger coordinates. Compare labels across lifetimes, not sequence numbers.

An accepted target is not a fill. In the [compiled example](example-minute-account-feedback.md),
two purchases compete for $100. A fills, but the account cannot pay for B.
The next decision sees six A, no B, $39 cash and an outstanding request for
three B. `Cash_Deferred (Account, 2)` tells the strategy that settlement
actually refused that request. A missing opening alone would not justify
the same conclusion.
For simultaneous buys, use [intraday allocation](intraday-allocation.md)
instead of spending the same cash independently on every instrument.

After `Run_With_Account`, pass the completed result to [intraday performance](intraday-performance.md).
It measures the actual equity path including deferrals, not the proposed purchases.

## Connect a private Ada strategy

1. Pin the framework revision, add its `gpr` directory to `GPR_PROJECT_PATH`
   and import `market_backtest.gpr`. The [external consumer project](https://github.com/zackboll/ada-market-framework/blob/main/backtest/tests/external_account_minute.gpr)
   builds with only this import. Run `make test-external-account-minute` to
   check both the example and the [cash refusal regression](https://github.com/zackboll/ada-market-framework/blob/main/backtest/tests/test_cash_deferral.adb)
   from a temporary directory. No database or network is required.
2. Derive from [`Market.Backtest.Intraday.Portfolios.Account_Strategy`](api:Market.Backtest.Intraday.Portfolios.Account_Strategy).
   Implement `Start`, `On_Account_Release` and `Finish`. Reset rule state in
   `Start`. Use a separate instance for each concurrent simulation. Do not
   reenter a running instance. Leave `On_Release` inherited: it raises
   `Account_Feedback_Required` if a plain runner calls it.
3. Pass the aliased [minute replay](replay.md) snapshot, instance and
   [portfolio configuration](intraday-portfolio.md) to `Run_With_Account`.
   The engine owns the admitted settings before `Start`, even for
   `Run_With_Account (Input'Access, Instance, Instance.Config)`. Changing
   `Instance.Config` cannot change this run's financial inputs. Read
   `Settings_Of (Account)` for costs, model, starting capital and ceiling.
4. Use the original completed batch for observations and the supplied
   `Account_Snapshot` for financial state. Propose absolute shares with
   [`Market.Strategies.Intraday.Set_Target`](api:Market.Strategies.Intraday.Set_Target) on the callback's `Decision_Set`.
   The [minute runner](intraday-strategies.md) validates the entire set.
   Catching an invalid proposal inside the callback cannot rescue the run.
   Failures after starting, including snapshot or callback failure, attempt
   `Finish (Failed)` without masking the original exception. A failing
   completed finish is not retried. Only a successful run returns a result.

## What the decision knows

`Information` gives this release's sequence, trading day, interval ordinal,
original UTC label, modeled availability and phase. The engine first drains
all scheduled openings through availability. Previously accepted targets
settle in full when possible, sales before buys, with actual fees and adverse
slippage. Then it applies **only newly released closes**, carries earlier
marks across gaps and reconciles equity. The callback runs once, even when
all slots are missing. It gets no opening cursor, future bars, future gaps,
coverage totals or replay digest. Realized effects of later labels can
already be visible: the 14:34 opening affects the account before the 14:32
label is delivered at 14:34. The 14:34 close is not yet known.

`Balances_Of` returns USD coefficients in units of $0.00000001. Cash is
settled cash, not spending capacity net of intentions. The ledger includes
remaining acquisition basis, realized and unrealized profit, market value,
equity, charged commissions, embedded slippage and gross buy and sell
notionals. In warm-up cash and equity equal `Starting_Capital`, other
balances and holdings are zero and no target has been accepted. Completed
marks still advance. Proposals in warm-up or on missing slots are invalid.

Iterate from one through `Instrument_Count` in canonical batch order.
`Position_At` includes the full seven-field series key, settled shares,
basis, realized profit, marked value and unrealized profit. `Mark_At` is
absent until a close has been released. A present mark retains its original
release timing. Count present stale marks with positive shares as stale held,
and those with zero shares as stale flat. An absent mark counts as neither.

`Desired.Present` distinguishes no prior instruction from an explicit zero.
The last accepted target keeps its origin even after satisfaction.
`Unresolved` is present only when that target differs from actual shares:
a larger quantity requests a purchase, a smaller one a sale, zero while
held a liquidation. A missing opening or cash deferral keeps it pending.
Omit a slot to leave its intent alone; target actual shares to cancel a
difference. No proposal changes this snapshot, reserves cash or credits a
sale. Only validated targets take effect, and only an opening with
`Decision.Available_At < Opening.Label` can settle them. EOF never forces a fill.

### Has settlement refused the target?

For a pending purchase, first check `Position.Unresolved.Present` and
`Position.Unresolved.Target > Position.Shares`. Then use
`Cash_Deferred (Account, Slot)` to tell whether **that accepted origin**
has already received an `Insufficient_Cash` outcome. This is historical
evidence, not an estimate from current cash or the last close. It applies
to sales too: a commission larger than proceeds plus cash can block a sale.
Use the same one-based slot as `Position_At`; an invalid index raises
`Constraint_Error`.

| State at the callback | Cash_Deferred |
| --- | --- |
| Warm-up, no intent, satisfied target or cancelled difference | False |
| New origin with no cash refusal yet | False |
| One or more refused attempts, still outstanding | True |
| Omission, missing opening or calendar gap | Unchanged for the same origin |
| Successful retry | False |

Every explicit accepted target starts a new origin, even a repetition of
the same quantity. The new origin starts clear but can itself encounter a
refusal before the next callback. `Set_Target` cannot change the evidence
in this callback or in a retained copy. No refusal count, attempt time,
unreleased price, missing-slot flag or future schedule is supplied.

For example, request only three B at 14:33 with $100 cash and a $1 fee.
At 14:34 the account still has $100, no B and a released $21 close whether
the purchase was refused at a $50 opening, the opening was missing or the
calendar was on break. Only the first case reports true: $151 would have
been needed. False cannot distinguish either of the other two cases.

The snapshot is an owned indefinite Ada value. Initialize a constant from
it or append it to an indefinite vector. It outlives the callback, strategy,
result, replay and storage connection. Do not retain the decision set.
The engine copies one row per account callback, proportional to instrument
count, with no snapshot history. Retained copies are your memory cost.
Plain `Run` makes no such copy. Both use the same `market-portfolio-minute-v1`
trace: with the same replay, settings and accepted decisions, the bytes and
SHA-256 match. No strategy identity or callback metadata enters that trace.

## Sizing with the completed close

Use [`Market.Backtest.Sizing`](api:Market.Backtest.Sizing) directly. `Fixed_Notional` and
`Percent_Of_Equity` return absolute targets, rounding down to the
0.00000001-share grid. The latter applies the basis-point fraction before
the single downward rounding. Check targets against `Target_Ceiling`.
`Cash_Budget` instead returns an **additional** purchase. Supply settled
cash, a buy reference adjusted with [`Market.Backtest.Costs.Execution_Price`](api:Market.Backtest.Costs.Execution_Price),
the admitted commission and a limit of ceiling minus actual shares. Add the
result to actual shares, not desired shares. Each simultaneous estimate sees
the same cash. The next eligible opening is unknown: a gap or competing buy
can still cause full deferral. Settlement, not the estimate, is authoritative.

### Worked timeline

Use the [fixed-share observations](intraday-portfolio.md) on 2024-01-02 UTC,
14:30 inclusive to 14:40 exclusive. Warm up at 14:30, evaluate 14:31–14:39,
allow missing slots, lag 60 seconds after completion and cut off at 14:41.
Start with $100, a ten-share ceiling, $1 fixed per fill and zero proportional
commission and slippage. Times below are availability, not decision labels.
An asterisk denotes a stale close. Cash and equity precede the new proposals.

| UTC | Label | Opening effect | A/B closes | Cash | Equity | New target |
| --- | --- | --- | --- | --- | --- | --- |
| 14:32 | 14:30 | No trades | 10 / 20 | 100.00000000 | 100.00000000 | Warm-up |
| 14:33 | 14:31 | None | 11 / 20 | 100.00000000 | 100.00000000 | B 3, A 6 |
| 14:34 | 14:32 | Buy 6 A at 10, defer B | 11\* / 21 | 39.00000000 | 105.00000000 | B 1.80952380 |
| 14:35 | 14:33 | Buy 1.80952380 B at 20 | 12 / 21 | 1.80952400 | 111.80952380 | A 2 |
| 14:36 | 14:34 | Sell 4 A at 12 | 13 / 22 | 48.80952400 | 114.61904760 | B 0 |
| 14:37 | 14:35 | B opening missing | 12 / 19 | 48.80952400 | 107.19047620 | Omit |
| 14:38 | 14:36 | Sell 1.80952380 B at 22 | 12 / 18 | 87.61904760 | 111.61904760 | Omit |
| 14:39 | 14:37 | None | 13 / 18\* | 87.61904760 | 113.61904760 | Omit |
| 14:40 | 14:38 | No opening | 13 / 22 | 87.61904760 | 113.61904760 | Omit |
| 14:41 | 14:39 | No opening | 13 / 22 | 87.61904760 | 113.61904760 | A 0 |

At 14:33, $66 / $11 gives six A and 60% of $100 / $20 gives three B.
Submission order does not override canonical purchase priority. The $61
A basis leaves $39. At 14:34 the full B purchase was refused, so the rule
resizes it. With B missing at that opening, the rule instead leaves the
three-share request alone. At the released $21 reference, 1.80952380 B costs
$38.99999980 including the fee; one more share tick costs $39.00000001.
The actual $20 open gives B basis $37.19047600. At $23 the same estimate
would be deferred. Because B filled, the $24 allocation at $12 reduces A
to two. Selling four releases $40.66666667 of basis, realizing $6.33333333.
That positive gain triggers the B exit. It realizes $1.61904760 and clears
B basis. At 14:39 the stale B mark is flat. The final A exit stays unresolved.

| USD except shares | Fixed targets | Dynamic, $1 fee | Dynamic, $2 fee |
| --- | --- | --- | --- |
| B shares bought | 3 | 1.80952380 | 1.71428571 |
| Buy notional | 120 | 96.19047600 | 94.28571420 |
| Sell notional | 114 | 87.80952360 | 85.71428562 |
| Commission | 4 | 4 | 8 |
| Cash | 90 | 87.61904760 | 83.42857142 |
| Remaining basis | 20.33333333 | 20.33333333 | 20.66666667 |
| Market value | 26 | 26 | 26 |
| Realized profit | 10.33333333 | 7.95238093 | 4.09523809 |
| Unrealized profit | 5.66666667 | 5.66666667 | 5.33333333 |
| Equity | 116 | 113.61904760 | 109.42857142 |
| Net profit | 16 | 13.61904760 | 9.42857142 |

Without resizing, the original B purchase waits until the A sale funds it.
With a $2 commission the same dynamic rule sees $38 after A and has only
$36 before the B fee at $21 per share. All three finish with two A and no B.
Use `make demo-account-minute` for the $1 run and `alr -n exec -- make
test-account-minute` for the independent memory and SQLite checks.