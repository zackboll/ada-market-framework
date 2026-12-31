# Cash-constrained minute portfolios

This guide defines how a minute strategy's targets become fills, cash and equity. The [minute tutorial](tutorial-minute.md)
introduces the rules with one small account.

`Run_Segmented` drives [continuous validation](intraday-continuous.md) with
one opening cursor and ledger. It retires targets, not holdings, between
strategy lifetimes. Factories receive only the lifetime ordinal. `Inspect`
receives a `Boundary` per slot with cumulative released counts (zero before
any opening), current unresolved count and equity less original funding.
Its replay ID is empty at entry and identifies the local slice only after
successful Finish. EOF keeps the last targets and full evaluation coverage.

Compare the completed result against cash or a passive holding with
[intraday benchmarks](intraday-benchmarks.md), without another active run.

[`Market.Backtest.Intraday.Portfolios`](api:Market.Backtest.Intraday.Portfolios) answers a different question from
[idealized minute execution](intraday-backtest.md): which whole target changes
can one cash account actually fund? An unaffordable purchase leaves shares
unchanged, so the next trade cannot be computed from idealized fills.
Use [account feedback](intraday-account-feedback.md) to size subsequent
targets from the resulting balances rather than inferring them from requests.
The [minute allocation example](example-minute-allocation.md) applies shared
limits before publication. Estimates do not change opening priority or
reserve cash in this engine.

The [research terminal](https://github.com/zackboll/ada-market-framework/blob/main/docs/research-terminal.md#intraday-mode)
runs this engine once per request on stored minutes and shows each event with its
originating decision. It allows at most 4096 releases and 131072 slots per run;
the limits of this package are unchanged.

## Run and inspect

Import `market_backtest.gpr` with the framework's `gpr` directory on
`GPR_PROJECT_PATH`. Follow the [compiled example](example-minute-portfolio.md)
or build its [standalone project](https://github.com/zackboll/ada-market-framework/blob/main/backtest/tests/external_portfolio_minute.gpr)
with `make test-external-portfolio-minute`. Neither requires SQLite.

1. Supply one aliased immutable [minute snapshot](replay.md), admitted in
   memory or captured separately with [`Market.Replay.Intraday.SQLite`](api:Market.Replay.Intraday.SQLite).
   Replay validates the seven-field identifiers. Select distinct economic
   symbols, raw USD `1Min` only, even across different feeds or mapping dates.
2. Set `Configuration` explicitly. Capital is 1 through 10^35 ticks of
   $0.00000001. `Ceiling` is inclusive per symbol, from zero through
   9999999999.99999999 shares. Set fixed commission (0 through 10^28 ticks),
   proportional commission (0 through 10000 basis points), slippage (0 through
   9999 basis points), and `Cash_Constrained_Next_Eligible_Minute_Open`.
3. `Check_Configuration` can preflight the inputs. `Run` checks them and
   reserves the result before starting the [minute strategy](intraday-strategies.md).
   Each call copies the admitted configuration before `Start`. You may pass
   a configuration stored on the strategy itself. Callbacks may change that
   state and use it to choose future targets, but they cannot retroactively
   change this run's starting capital, ceiling, commissions or slippage.
   `Settings_Of` returns the admitted values. A subsequent `Run` validates
   and uses the values supplied to that call.
   Pass a distinct mutable instance to each concurrent run, not a strategy
   already run to obtain idealized fills. The runner calls `Start` once,
   `On_Release` once per scheduled batch on success, then `Finish` once.
   `Run_With_Account` substitutes `On_Account_Release` after valuation, with
   the same admission, decision validation, settlement and trace contract.
   A rejected proposal poisons its release even if the callback catches the
   error. A run failure, including during settlement or EOF checks, triggers
   failed cleanup without masking the original error. A failing completed
   finish is not retried. No failing call publishes a result.
4. Keep the limited `Result` for as long as needed. It owns its evidence,
   supports concurrent readers until finalization and needs no surviving
   strategy, snapshot, file, connection or service. `Replay_Digest`,
   `Settings_Of` and `Initial_Balances` identify the inputs and cash-only
   starting state. `Summary` includes coverage, activity and net profit.
5. Index from one. `Minute_At`, `Mark_At` and `Decision_At` use scheduled
   sequences across both phases. `Valuation_At` uses **evaluation index**;
   its `Timing.Sequence` resolves the corresponding marks. `Release_Count`
   counts by phase. `Event_At` uses journal order, not release number.
   Iterate to `Instrument_Count`, `Event_Count` or `Valuation_Count` as
   appropriate. `Position_At` gives the key, actual shares and final basis,
   gains, desired and unresolved targets. Bad indexes raise `Constraint_Error`.

## Ordering and settlement

For a label T the replay supplies availability at T + 60 seconds + lag.
Do not add lag again. Drain all unprocessed scheduled openings through that
instant **before** marking, valuing and dispatching this release. An opening
can therefore act only on targets whose availability is strictly earlier.
Gaps have no openings. Several releases during a break can replace a target
without a trade. Trading day and interval ordinal come from replay even
across UTC midnight. The opening cursor uses only presence and open price.

At each opening record all missing slots (including warm-up and flat slots),
then attempt sales, then purchases. Each group follows canonical series order,
not proposal order. A later symbol's sale can fund an earlier symbol's buy.
Omission retains desired shares; repeating a target updates its origin;
zero requests liquidation. Only validated targets on present evaluation slots
replace prior intent. Reconcile desired minus actual shares exactly once per
opening. Satisfied targets do nothing. Never use a close as a missing open.

Use the [daily accounting primitives](portfolio-accounting.md) on integer
coefficients. Multiply the raw price by one plus buy slippage or one minus
sell slippage, rounding adverse to the next price tick (up for buys, down for
sales). Reject nonpositive or out-of-range adjusted prices **before** testing
cash. Round price times quantity to nearest USD tick, ties to even. Add the
fixed fee to the likewise rounded proportional fee on this executed notional.
A positive quantity can round to zero notional and still incur the fixed fee.
The absolute difference of rounded raw and adjusted notionals measures
slippage; the execution price already includes it.

- Buy: debit notional plus commission and add both to acquisition basis.
- Sell: credit notional less commission. Release the nearest even-rounded
  tick of old basis times sold shares divided by old shares. A full sale
  releases the entire residue. Realized profit is net proceeds less released
  basis. Buy fees thus enter realized profit only as shares are sold.
- If either cash flow would overdraw cash, record `Insufficient_Cash` with
  proposed costs but no charges or change to cash, holdings, basis or profit.
  This includes sales with negative net proceeds. Retry at later present opens
  until replaced or satisfied. No partial fills or borrowing. In an
  [account callback](intraday-account-feedback.md), `Cash_Deferred` identifies
  a refusal for the still-pending origin, not a missing opening or a new target.

## Causal valuation

Only the completed cursor supplies marks. A newly released close is fresh,
even for shares bought at a later label. A missing close carries the last
known close with its original label, sequence and availability, or remains
absent. Warm-up establishes marks but no valuations or trades. Every evaluation
release, even an empty one, values before decisions. Count stale held and
stale flat marks separately, not absences. A holding without a valid mark or
a flat position with nonzero basis fails the run.

Sum individually rounded shares times close. Unrealized profit equals this
market value less total remaining basis. Verify nonnegative cash, equity as
cash plus market value against initial capital plus realized and unrealized
profit, and cash against capital plus sale notionals less purchase notionals
and charged fees. Arithmetic is checked, not saturated. EOF adds no trades,
marks or points. There is no interest, external cash flow, shorting, leverage,
liquidity model, corporate action adjustment, portfolio-wide allocation, annualization,
exchange connection or live order path in the ledger. For repeated simulations
use [intraday optimization](intraday-optimization.md). A bounded parallel
sweep shares the admitted snapshot only, not funding, pending targets,
account observations or marks.

## Worked example

The [program](example-minute-portfolio.md) uses synthetic A and B on
2024-01-02 UTC, `[14:30,14:40)`, one warm-up minute, 60 seconds of lag and
cutoff 14:41. It allows gaps, starts with $100, caps each target at ten shares
and charges $1 per fill with no proportional costs or slippage. B is submitted
first. At 14:32 A's opening is absent, with no target yet. The table shows
settlement **before** each release and decisions **after** valuation.

| UTC | Opening action | Available label | A/B marks | Cash | Equity | New targets |
| --- | --- | --- | --- | --- | --- | --- |
| 14:33 | None | 14:31 | 11 / 20 | 100 | 100 | B 3, A 6 |
| 14:34 | Buy 6 A at 10; defer B | 14:32 | 11 stale / 21 | 39 | 105 | None |
| 14:35 | Defer B | 14:33 | 12 / 21 | 39 | 111 | A 2 |
| 14:36 | Sell 4 A at 12; buy 3 B at 20 | 14:34 | 13 / 22 | 25 | 117 | B 0 |
| 14:37 | Missing B with sale pending | 14:35 | 12 / 19 | 25 | 106 | None |
| 14:38 | Sell 3 B at 22 | 14:36 | 12 / 18 | 90 | 114 | None |
| 14:39 | None | 14:37 | 13 / 18 stale | 90 | 116 | None |
| 14:40 | No opening | 14:38 | 13 / 22 | 90 | 116 | None |
| 14:41 | No opening | 14:39 | 13 / 22 | 90 | 116 | A 0 |

At 14:34 only the 14:31 A close is known, not the 14:34 close. At 14:36
cash goes from $39 to $86 to $25. The B zero target arrives exactly then,
too late to prevent the purchase. The A sale releases $40.66666667 of $61;
the B sale releases all $61 of B basis. Across 18 present slots out of 20,
five intentions produce four fills, two deferrals and two missing events.
Purchases total $120, sales $114 and fees $4. Two A shares remain worth $26,
basis $20.33333333, with one unresolved liquidation. Realized $10.33333333
plus unrealized $5.66666667 gives $16 net profit. Only one stale mark was held.

[Intraday performance](intraday-performance.md) analyzes these nine evaluations
without replaying the decisions. The $11 decline from $117 is invisible in
the single-session return of 16%.

## Financial identity

`Write_Trace` sends consecutive ASCII fields to a synchronous sink. Each
field is the decimal byte length, colon, then exactly that many bytes. There
is no outer delimiter, padding or trailing newline. Integers have no leading
zeros except zero itself. Prices, USD and shares always have eight fractional
digits; only negatives have a sign. Timestamps are UTC `YYYY-MM-DDThh:mm:ssZ`.
An absent mark or intent is encoded as integer `0`; a present intent is a positive
origin sequence and target. Resolve any origin's label and availability via
its opening and release records. Slot lists use canonical order. One account
is ten USD fields: cash, basis, realized, unrealized, market value, equity,
commissions, slippage, buy notional, sell notional.

1. `market-portfolio-minute-v1` (`market-portfolio-minute-segmented-v1` for a
   `Run_Segmented` result), replay SHA-256 hex,
   `CASH_CONSTRAINED_NEXT_ELIGIBLE_MINUTE_OPEN`, `weighted-average-usd-v1`,
   starting capital, ceiling, fixed fee, proportional and slippage basis
   points, instrument count K. For each instrument: provider, symbol, feed,
   adjustment, timeframe, currency, as-of date. Then scheduled count N.
2. Interleave N openings and N releases in timestamp order, openings first
   on ties. `opening`, sequence, trading day, interval ordinal, label. Append
   zero or more events, ending at the next opening or release.
3. Event: `MISSING_OPENING`, `INSUFFICIENT_CASH` or `FILLED`, slot, pending
   intent. Unless missing, add `BUY` or `SELL`, quantity, raw and execution
   prices, proposed executed notional, proposed commission and slippage,
   charged commission and slippage. For every event add shares before and
   after, cash before and after, slot basis before and after, basis released
   and incremental realized profit.
4. `release`, sequence, availability, `WARM_UP` or `EVALUATION`. For each
   of K slots write mark origin sequence or zero. When positive, append
   price and `fresh` or `stale`. For evaluation only, append account, held
   and flat stale counts, then K decisions: empty field `0:` for omission,
   otherwise shares (including `10:0.00000000` for liquidation).
5. `final`, then for each slot shares, basis, realized, market value,
   unrealized, desired intent and unresolved intent. Append warm-up and
   valuation counts, scheduled and present slots, intentions, buys, sells,
   deferrals, missing openings, event count, unresolved count, held and flat
   stale totals, final account and net profit.

The [golden bytes](https://github.com/zackboll/ada-market-framework/blob/main/backtest/tests/minute_portfolio.golden)
use the decoded synthetic calendar, not the programmatically constructed
schedule in the example. Calendar bytes affect the replay digest. The trace
is 5358 bytes, SHA-256
`85fc351754ed5f321398688fd28fbeeba7faa199097878b30c1ade35205d049e`.
Sink failures can leave an output prefix, but not a changed result.

## Bounds and developer checks

Replay admits at most 32 keys, 100000 scheduled minutes and 1000000 slots,
including warm-up. After a bounded pairwise symbol check, time and owned
space are linear in scheduled slots, not elapsed seconds. The heap record
reserves one position and identity per key, a step per minute, and one
mark/decision cell and at most one journal row per slot. Sequence references
use `Natural` or `Positive`, not 16-bit counters. `Retained_Bytes` includes
unused capacity but excludes separately allocated text and allocator overhead.
Streaming uses bounded scratch; the caller decides how much output to retain.

Run `make build-portfolio-minute test-portfolio-minute-core` for local core
checks. In the pinned Alire environment use `alr -n exec -- make test-portfolio-minute`
for the external example, generated oracle and SQLite comparison. Use the
same wrapper for `benchmark-portfolio-minute` (Linux timings, no speed gate)
and `mutate-portfolio-minute` (compiled disposable exports of committed HEAD).
