# Cash-constrained daily portfolio backtest

This guide defines how a daily strategy's targets become fills, cash and equity. The [daily tutorial](tutorial-daily.md)
introduces the rules with one small account; [architecture](architecture.md) shows
their order.

For `1Min` use the [intraday portfolio](intraday-portfolio.md). It shares
exact money, basis and cost rules, but uses replay availability rather than
a daily opening schedule and does not compute daily performance metrics.
The [minute account callback](intraday-account-feedback.md) uses the same
sizing helpers with a separate release type and explicit mark provenance.

[Continuous-capital validation](validation-continuous.md) uses this same
settlement, cost and valuation engine. It replaces strategies without resetting
cash or basis and keeps a separately versioned execution trace. These standalone
portfolio contracts and their `market-portfolio-v1` bytes are unchanged.

Import `market_backtest.gpr` and use [`Market.Backtest.Portfolios`](api:Market.Backtest.Portfolios). This is a
separate execution model, result type and financial trace; the [idealized
Backtest v1](backtest.md) remains unchanged. The libraries do not link SQLite,
providers, networking or brokerage adapters. [The synthetic consumer](https://github.com/zackboll/ada-market-framework/blob/main/backtest/examples/example_portfolio.adb)
uses only public Ada interfaces; `make demo-portfolio` needs only GNAT.

For cost experiments, [transaction-cost sensitivity](cost-sensitivity.md)
uses this same ledger for each scenario. Its commission and slippage figures
are already reflected in cash and execution prices; changes in final equity
can also reflect different fills, exposures, and decisions.

## Configuration and result

Admit a replay snapshot and pass the same explicit UTC opening schedule as the
idealized model. The same raw USD daily, unique symbol, scope, opening-time and
replay workload restrictions apply. Pass a `Portfolios.Configuration` with
starting capital, maximum target shares per instrument (including zero), fixed
commission and commission basis points, slippage basis points, the
`Cash_Constrained_Next_Open` model and periods per year. No configuration is
inferred. Capital must be from $0.00000001 through $10²⁷ inclusive. One USD cash
account starts with zero holdings and earns no interest; there are no external
cash flows, shorts, margin or borrowing. Invalid configuration fails before
strategy initialization; rate/quantity subtypes can reject invalid inputs when
the configuration is built.

`Run` dispatches the existing strategy once. Its result owns the configuration,
digest, schedule, accepted decisions, events, valuations, valuation marks,
final positions and report. `Session_At` resolves timing, `Decision_At` reads
any accepted target, and `Event_At` returns actual execution or deferral data.
`Initial_Balances` is separate from `Valuation_At`; `Mark_At` resolves the
closing price and original availability known at a valuation. `Position_At`
includes an optional latest desired target and unresolved target. `Summary`
includes exact balances and counts and approximate performance metrics. The
limited result needs no live snapshot or strategy. Caller-owned strategy state
does not roll back. On a processing error, including the trusted valuation or
EOF checks, the runner calls `Finish (Failed)` once and preserves the first
exception. A failed `Finish (Completed)` also publishes no result and is not
called again. There is no implicit retry or resume.

## Settlement and exact arithmetic

[`Market.Backtest.Money.Amount`](api:Market.Backtest.Money.Amount) is a signed integer count of $0.00000001 ticks,
with coefficient magnitude at most `10**37 - 1`. `Parse` accepts ASCII USD
decimals with optional minus and up to eight fractional digits; it rejects
extra precision, malformed input and overflow. `Image` always emits eight
places and uses a minus sign only on negatives. Prices and shares keep their
original eight-place grids and 18-digit coefficients. All accounting uses
checked integers. Multiplication uses the full price × share product before
rounding. `Released_Basis` splits the basis into quotient and remainder before
multiplying by sold share ticks, so the first product fits the basis range
and the second has at most 36 digits. Proportional fee calculation similarly
splits by 10,000. Monetary arithmetic rounds to nearest with ties to even.
Nothing is silently clamped; overflow raises an exception.

For a pending target at a present open, [`Market.Backtest.Costs`](api:Market.Backtest.Costs) calculates
`open × (10_000 ± slippage_bps)/10_000` in price ticks. Buy prices round up,
sell prices down. Zero slippage preserves the stored open exactly. Valid
slippage is 0–9,999 integral bps; a nonpositive or out-of-range adjusted
price stops the run, even if the proposed fill would be unaffordable. No
subsequent OHLCV field participates. Multiply adjusted price by absolute
quantity change to get rounded notional. Commission is a fixed amount (0
through $10²⁰) plus `rounded_notional × rate/10_000`, rounded half to even;
the rate is 0–10,000 integral bps. A positive fill can have zero notional:
the minimum positive price and quantity multiply to $10⁻¹⁶ before rounding;
the share change is real and a fixed fee still applies. Minimum-price sells
with positive slippage round to an invalid zero execution price.

At each opening, record missing dispositions in canonical series order, then
attempt all eligible sells in canonical order, then buys in canonical order.
Sales can fund purchases at that same modeled opening. Later closes cannot
affect priority. Canonical buy priority can change allocations under a tight
cash constraint. Each candidate is attempted once in full: a buy requires
notional plus fee; a sale with negative net proceeds requires enough available
cash to fund the shortfall. There are no partial fills. A deferral does not
alter cash, holdings or costs; its event quotes the proposed fee, not an amount
charged. The target remains live until reached or superseded; omission changes
nothing and explicit zero requests flat. A missing opening (recorded even when
no target is pending) never uses a retained close as an execution price.

Modeled slippage cost is the absolute difference between executed rounded
notional and rounded notional at the stored open, for actual fills only. It
does not include any fee difference and is not debited again. Gross notionals,
fees and slippage are reported separately.

## Ledger and valuation

- A buy increases holdings and adds notional plus commission to acquisition
  basis. A sell releases `remaining_basis × sold / held_before` and realizes
  `notional − commission − released_basis`. Full liquidation releases all
  remaining basis exactly, even after repeated fractional partial sales.
- After opening settlement, the driver applies only completed close marks
  available at that release. Each mark stores its original modeled availability
  (not the observation label). It retains the last known close if the current
  observation is missing and fails if a holding has no valid known close.
- `market_value = round(shares × mark)`, `unrealized = market_value − basis`,
  `equity = cash + market_value`. The driver verifies at every release that
  cash is nonnegative and equity equals `capital + realized + unrealized`.
- The driver values every scheduled evaluation release, including all-missing
  ones, before delivering the original completed batch. Only then does the
  strategy stage validated targets for later opens. Warm-up may establish marks
  and strategy state, but cannot trade or appear in the performance curve.
  Empty evaluation has only the initial baseline. EOF neither invents a session
  nor liquidates; final equity includes open holdings at their last marks.

Prefer `Require_Complete` for baseline financial qualification. Under
`Allow_Missing`, stale marks retain stale prices, not fabricated observations.
`Stale_Holdings` counts held slots with older marks; cash-only valuations have
zero. Stale statistics and caveats for returns are described in
[performance](backtest-performance.md).

## Strategy account feedback

`Portfolios.Run_With_Account` calls `On_Account_Release` for an opt-in
`Account_Strategy`; `Portfolios.Run` still calls `On_Release` without snapshot construction.
For each release, the same engine settles previously accepted targets at the
opening, applies fees and slippage, marks all positions at completed closes
(or retains a previous mark), checks the ledger identities, and constructs one
account snapshot. Only then does the callback run. The runner validates the
whole decision set before the engine stages any newly accepted target. It can
execute no earlier than a subsequent eligible opening, never at this close.

The snapshot contains the release sequence, phase and UTC availability, starting
capital, target ceiling, exact balances, and one position per canonical full
series key. A position includes actual shares, remaining basis, realized and
unrealized P&L, market value and the latest known close with its original UTC
availability and staleness. A mark can be absent, or stale even when flat. A
missing release uses no newer price and performs no opening fill for missing
slots. `Desired` includes a prior accepted zero target or a target already
reached. `Unresolved` is present only when that target differs from actual
shares. `Cash` is settled cash, not net of any pending targets. All slot
calculations in a callback see the same pre-decision state; proposals change
neither the snapshot nor buying power.

Warm-up delivers initial cash and equity, zero balances other than those two,
zero holdings, no desired or unresolved targets, and only marks completed so
far. It does not trade or accept targets. No values are delivered at `Start`
or `Finish`; empty replay has no account callback. A callback exception has the
same lifecycle and cleanup as a fixed-share release exception.

The formal is read-only. Each snapshot owns at most 32 positions (including
bounded-content series keys) and contains no cursor, ledger reference, database
or broker handle. An explicit value copy, including one held by an Ada
indefinite container, may outlive the callback, result, and replay input.
Accessors return owned values; retaining copies costs the caller memory. The
engine retains no snapshot history. See [private project usage](strategies.md#opt-into-simulated-account-feedback).

### Exact sizing estimates

[`Market.Backtest.Sizing`](api:Market.Backtest.Sizing) uses the same USD, price and share ticks as settlement,
without binary floating point. With a positive supplied reference price:

| Helper | Calculation |
| --- | --- |
| `Fixed_Notional` | Divide a nonnegative USD allocation by price and floor to `0.00000001` shares. |
| `Percent_Of_Equity` | Multiply nonnegative marked equity by an explicit 0–10,000 basis-point allocation (0–100%), divide by price and floor once to the share grid. There is no intermediate USD rounding. |
| `Cash_Budget` | Find the greatest additional quantity at or below the explicit limit whose rounded notional plus commission fits the budget at the supplied execution price. Costs use settlement's ties-to-even rules. Supply a slippage-adjusted reference price if desired. |

Zero allocation or equity produces zero shares; zero budget or purchase limit
produces zero additional shares. Prices must be positive even in the zero
cases, and fee policy is validated even if no purchase is possible. Negative
amounts are rejected. Invalid rate or quantity subtype values and
unrepresentable targets raise `Constraint_Error`; the target helpers do not
clamp to the run's ceiling. Enforce that ceiling and any strategy allocation
limits when proposing a target. A positive sub-grid notional can round to
zero, just as in settlement, but any fixed fee still applies. The cash helper
does not reserve funds, combine simultaneous allocations or guarantee a later
fill. Opening gaps, costs and shared cash remain subject to the same full-fill
settlement engine and canonical priority.

`make demo-account-feedback` runs the [synthetic reference program](https://github.com/zackboll/ada-market-framework/blob/main/examples/ada/example_account_feedback.adb).
It shows one held instrument moving equity while a second instrument at a
constant closing reference price sizes up, sizes down, then requests zero.
An opening gap leaves a target unresolved until superseded. None of this adds
dynamic rules to the versioned research interfaces.

### Portfolio-wide assessment and allocation

For minute strategies use [intraday allocation](intraday-allocation.md).
It shares the financial rules below but preserves minute timing and refusal
evidence and takes its cost policy from the admitted account.

[`Market.Backtest.Allocation`](api:Market.Backtest.Allocation) is an opt-in planner, not a second execution
model. `Assess` reads one `Account_Snapshot`; `Plan` also takes the matching
completed `Replay.Batch` and the whole set of desired replacements. It
validates release metadata, slot identities, presence and current closes.
Invalid or duplicate requests raise `Invalid_Request`; valid but ineligible
requests receive diagnostics and leave the existing target untouched. A plan
and its assessment own their values; the caller may keep them after the
callback, but they do not update with the account and cannot stage decisions.

- **Actual versus prospective:** marked equity and gross invested value come
  from the settled ledger. Per-slot concentration is the ledger value divided
  by equity, floored to whole basis points, and is undefined when the ratio
  cannot be computed (including zero equity). Projected exposure includes
  actual shares plus all final positive increases. No proposed or outstanding
  reduction releases exposure or funds another buy until it actually settles.
- **Exact cap comparison:** compute each cap as `floor(equity_ticks × bps /
  10_000)` and required reserve as `ceil(equity_ticks × bps / 10_000)`. Compare
  each full projected position valued at its last completed close, rounded **up**
  once to a monetary quantum. Sum those rounded-up position values for the
  aggregate cap. The resulting planning exposure may differ from the ledger's
  ties-to-even market value. Already exhausted headroom, even when a fractional
  increase would round to the same amount, does not allow a new buy. Zero
  exposure limits prohibit buys; zero reserve sets aside nothing; a 100% reserve
  generally leaves no budget (and never increases it). Cash and exposure tests
  both apply; neither replaces the other.
- **Costs:** available buy budget is settled cash less required reserve and
  estimated commitments, floored at zero. The reference execution price is the
  completed close plus explicit adverse slippage rounded up on the price grid.
  Use settlement's rounded notional and commission (one fixed fee plus the
  rounded proportional fee per positive increase). A zero budget approves no
  increases even if a tiny purchase would have zero estimated cost. The planner
  does not assume sales fund purchases or change the equity denominator, and
  does not deduct estimated costs twice.
- **Priority and replacements:** smaller request ranks get capacity first;
  equal ranks use canonical slots, independent of insertion order. Omitted or
  ineligible requests retain their old targets, and retained buys consume
  estimated cash and exposure before any new buy. Eligible replacements remove
  the old commitment before sizing the new target. An explicit zero is flat;
  targeting actual shares cancels an outstanding increase, even if the
  allocator had to reduce the explicit request to that quantity. A constrained
  increase with no positive allowance and no unresolved target is blocked,
  without publishing a redundant target. An explicit reduction is allowed
  during a breach, but no position is implicitly reduced. New increases respect
  the lower of the allocation and execution share ceilings.
- **Missing data:** an absent slot never gets an executable target; no target
  can be published in warm-up. The last known close values actual holdings and
  estimates retained buy commitments even when stale. Assessments report mark
  quality, and plans flag when relevant estimates are stale. Missing usable
  marks on positive holdings or retained buys block new buys portfolio-wide;
  unknown cost (including an out-of-range adjusted reference price) also
  blocks new buys when a retained buy depends on it. Incomplete totals are sums
  of known terms, not evidence that unvalued exposure costs zero. A flat empty
  slot with no mark does not by itself block buys in other slots.

Reasons are typed flags, not a single winning constraint: preliminary exposure,
share and cash constraints can each reject the desired increase independently.
`Purchase_Budget` tests cash after commitments but before the reserve;
`Cash_Reserve_Limit` means the reserve lowers the cash-only allowable shares.
Consult `Before` and `Projected` to distinguish actual breaches, prior targets,
and retained or newly approved commitments. The planner may leave a pre-existing
or retained breach; it does not force trades or promise to clear breaches.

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

Run `make demo-portfolio-allocation` for the [compiled synthetic example](https://github.com/zackboll/ada-market-framework/blob/main/examples/ada/example_portfolio_allocation.adb).
Allocation priority does not alter the engine's canonical fill order. A later
opening gap, fee assumption mismatch, unavailable opening, or price move can
invalidate the estimates; neither a constraint nor a cash reserve is enforced
at execution time. This API does not add fields to the financial trace or
change research CLI or REST contracts.

## Canonical financial trace v1

`Write_Trace` emits consecutive `N:value` fields, without a trailing newline:
`N` is the unpadded ASCII byte count followed by `:` and the exact value.
Nonmonetary counts and slot/sequence indices are unpadded ASCII integers; USD,
prices and shares use eight-place exact decimal. The console example's
`--trace` mode appends a newline outside the trace. Field order:

1. `market-portfolio-v1`, replay digest, `cash-constrained-next-open`,
   execution version, `weighted-average-usd`, accounting version, capital,
   ceiling, fixed commission, commission bps, slippage bps, periods per year,
   key count and the seven replay key fields for each canonical slot.
2. Session count, then for each session: `opening`, sequence, date, UTC opening
   time, expected observation label. Each event is `fill`, `missing` or
   `insufficient-cash`, then slot and origin sequence (zero for no target).
   For nonmissing events: side, proposed quantity, shares before, shares after,
   stored open, execution price, rounded notional, proposed commission, cash
   after, basis after, released basis, realized P&L, actual slippage.
3. Each session's `release`, UTC availability and phase (`warm-up` or
   `evaluation`) terminate the events. Evaluation adds account fields (cash,
   basis, realized, unrealized, market value, equity, commission, slippage,
   buy notional, sell notional), stale held count and, per slot, mark sequence
   followed by mark price if the sequence is nonzero. Next come targets in
   slot order, empty for omission or warm-up. All origins resolve through the
   recorded schedule and accepted decision cells.
4. `final`, the same ten account fields, intention count, buys, sells, total
   notional, cash deferral count, missing count, unresolved count, net profit,
   undefined return count and stale valuation count. For each final position:
   shares, remaining basis, realized, market value, unrealized, mark sequence
   and price if nonzero, desired origin, unresolved origin.

The financial trace excludes approximate ratios deliberately. Exact inputs and
the annualization assumption are retained so ratios can be recomputed. Neither
trace is a complete research manifest; identify strategy implementation and
initial configuration separately. A sink exception can leave a prefix, but
does not change the successful result.

## Resource bounds and limits

For at most 32 slots and 4,096 sessions, there are at most 131,072 decision
cells, dispositions and mark references, and 4,096 evaluation valuations. On
qualified x86-64 GNAT, the full event capacity uses 20 MiB (160 bytes per row),
decisions 2 MiB, close and mark grids 1.25 MiB, valuations 0.625 MiB; timings,
stale counts, positions and keys keep owned result payload under 25 MiB before
allocator overhead. The EOF scratch series is at most 0.25 MiB. No input bars or
references to the input are retained: only opening and closing price ticks and
compact slot/sequence metadata. Work is linear over the slot/session grid
apart from initial key validation, the replay digest and strategy work; traces
stream with bounded field buffers. With a maximum $10²⁰ notional and less than
or equal to $2×10²⁰ commission per fill, accumulated settlement and ledger
inputs stay well within the monetary range for the bounded run. The checked
signed 128-bit intermediates need no unbounded numerical storage.

Historical results do not establish future profitability. Fills remain
idealized, with no liquidity or market-impact model and no corporate-action
accounting. Raw prices alone do not resolve splits, dividends, survivorship
or historical revisions. Weighted-average acquisition basis is research
accounting, not tax reporting. Targets do not automatically adapt to portfolio
equity; only the opt-in strategy decides whether and how to size again.