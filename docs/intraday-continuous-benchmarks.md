# Continuous intraday passive benchmarks

[Regime attribution](intraday-market-regimes.md) separates passive and active
contributions by pre-opening conditions without another passive run.

Import `market_validation.gpr`. Instantiate [`Market.Validation.Intraday.Holdouts`](api:Market.Validation.Intraday.Holdouts)
with a typed minute sweep, then its `Continuous` child, then that child's
`Benchmarks` child. `Compare` asks one question: did a continuously funded,
walk-forward optimized strategy beat cash, or a passive investment paying the
same transaction costs? This is an offline Ada API with no command, endpoint,
broker or data client. See the
[compiled synthetic example](example-minute-continuous-benchmarks.md).

## Cash, fixed shares and allocated capital

The passive side is an executable price-return simulation run by the existing
[intraday benchmark engine](intraday-benchmarks.md) ([`Market.Backtest.Intraday.Benchmarks`](api:Market.Backtest.Intraday.Benchmarks)).
It supports three `Definition` modes:

- **`Cash`** keeps the starting capital as zero-interest cash. It never trades,
  so its equity stays at the starting capital.
- **`Fixed_Shares`** requests an exact share quantity of one complete
  seven-field instrument key, once. Fractional shares use the eight-place grid.
  The request may not exceed the passive target ceiling.
- **`Allocated_Capital`** sizes once from a basis-point share of the starting
  capital. The budget is all-in: commissions are paid from it, and the
  reference price is the adversely slipped completed close.

The passive investment selects on the first evaluation release where its
instrument has a present bar, never during warm-up. Its target fills in full
at the next present opening that is strictly later than the decision's
`Available_At`. If the purchase is unaffordable, it is deferred and retried at
later openings. A missing opening is recorded and is never a fill. Nothing is
partially filled, resized from later prices or sold at end of file. A target
that never becomes affordable stays unresolved and costs no commission.

The benchmark instrument may be outside the active universe. The passive
replay must be admitted separately and may have its own instruments, target
ceiling and warm-up history.

## Choose the benchmark before you evaluate

Name the benchmark explicitly, before looking at any held-out result.
`Compare` never chooses a favorable benchmark, and nothing in a completed
validation feeds the passive policy. A benchmark picked after inspecting
strategy results is a hidden extra optimization.

## One continuously funded passive portfolio

`Compare` is a child of `Continuous` and reads the completed validation's
ledger in place for the duration of the call. It runs no training sweep, candidate evaluation,
strategy factory or strategy callback. Exactly one passive portfolio executes
over the whole held-out interval, funded once with the same starting capital.

Active strategy replacements do not touch the passive side. Its cash,
holdings, weighted cost basis, realized and unrealized profit, closing marks
and their provenance, pending acquisition targets and deferral state all carry
across every fold boundary. An active boundary never retires a passive target.
Passive results are never rebuilt by concatenating separately funded fold
simulations.

## Costs and opening eligibility

The passive settings must use the same starting capital, commission policy,
slippage rate and execution model as the completed validation. Only the share
ceiling may differ. The passive purchase pays the fixed and proportional
commission and fills at the adversely rounded execution price, exactly like an
active fill. Sessions per year must equal the validation's own annualization
assumption, and `Rate_Of` reports it.

An opening labelled at or before the decision's `Available_At` is not eligible,
because openings at the same instant settle before that release publishes.
With delayed publication, the first eligible opening may belong to a later
release, or to the next fold.

## Chronological alignment

Before any passive start, `Compare` walks the whole passive replay. Every
evaluation release must match the active valuation at the same evaluation
index: trading day, opening label and `Available_At`, in order, with the same
count. Scheduled releases where every bar is missing count as evaluations
too. Local release sequence numbers and interval ordinals may differ. Any
other difference raises `Relative.Incompatible` (`minute_benchmark_clock`) and
starts nothing; nothing is silently joined, filled, truncated, dropped or
reordered. Split, clipped and overnight sessions and lagged publication are
compared by these canonical UTC labels.

## Whole-run statistics

`Summary_Of`, `Release_At` and `Session_At` return the existing
[`Market.Backtest.Intraday.Performance.Relative`](api:Market.Backtest.Intraday.Performance.Relative) results unchanged. Nothing is
recomputed from fold summaries. The summary includes:

- both ending equities, exact in USD ticks, and the exact excess profit
  (active minus passive);
- **arithmetic excess return**: excess profit divided by the common starting
  capital;
- **terminal relative wealth**: active ending equity divided by passive
  ending equity;
- **cumulative relative return**: relative wealth minus one. It differs from
  the arithmetic excess return because it divides by the passive ending
  equity, not the starting capital;
- release and session tracking error, information ratio and session
  annualization;
- wins, losses, ties and longest streaks of active returns;
- relative maximum drawdown, with peak, trough and recovery evaluation
  indexes;
- undefined returns, and the stale-held and stale-flat diagnostics on both
  sides.

Relative drawdown is measured on the relative wealth curve. It is not the
difference between the two absolute drawdowns. Release statistics use every
evaluation; session statistics use the last evaluation of each trading day.
The two clocks are never mixed. An unavailable metric (zero denominator, a
single observation, zero dispersion or zero passive equity) has
`Available = False` and is never zero.

Passive equity can be exactly zero while the investment still holds shares.
Position values round to the nearest USD tick of $0.00000001, so a very small
holding at a very low price can be worth zero ticks, and it recovers when the
price does. No sale is involved. Relative wealth divides by the current
passive equity, while a period return divides by the previous one, so a zero
affects them at different observations:

- **At the zero itself**, relative wealth and the cumulative relative return
  are unavailable. They are available again at the next positive value, so the
  terminal values are defined exactly when the passive side ends above zero.
- **Relative maximum drawdown** is unavailable for the whole run on every
  clock that observes a zero, because the wealth curve has a gap.
- **The next period's return** on that clock is undefined, because its
  denominator is zero. One undefined return makes that clock's mean, tracking
  error and information ratio unavailable. The return into the zero is defined.
- **Equities**, fold profits, excess profit and arithmetic excess return stay
  available.

The release and session clocks observe different points, so where the zero
falls decides what is lost:

| Passive equity is zero | Release moments | Session moments | Relative drawdown |
|---|---|---|---|
| Only inside a session | unavailable | unaffected | unavailable for releases only |
| At a session's last evaluation, with more to follow | unavailable | unavailable | unavailable for both |
| First at the final observation of the run | unaffected | unaffected | unavailable for both |

A fold that starts at zero, because the previous fold ended there, has no
passive return and no excess return. In the last row no later period divides by
the zero: it adds no undefined return, and the final period is an ordinary
passive loss of 100%. Terminal relative wealth and cumulative relative return
are unavailable. "Unaffected" means that the zero removes nothing; the usual
requirements for two observations and nonzero dispersion still apply.

## Fold attribution

`Fold_At` returns one compact owned `Fold_Report` per completed active fold.
Each report gives:

- the fold ordinal, frozen winner ordinal, and training, selection,
  parameter, configuration and lifecycle identities;
- the inclusive evaluation range, first and last trading day, and session
  count;
- for each side, the actual carried entry and exit equity, exact incremental
  profit, commissions, slippage, buys, sells, cash deferrals, missing
  openings, stale-held and stale-flat counts, and the fold return;
- the exact incremental excess profit and the difference of fold returns.
  Before `Compare` returns, every stored excess profit must equal its two
  sides' difference and their sum must equal the whole-run excess profit;
- active target cancellations at the fold exit;
- passive decision, acquisition and pending-at-entry or pending-at-exit flags.

Fold returns divide by the actual carried entry equity, not the starting
capital. A zero entry equity makes that return unavailable, and the excess
return is then unavailable too.

An opening belongs to the fold that contains its scheduled opening sequence,
even when a delayed release publishes after the boundary. A valuation belongs
to the fold of its evaluation index. Passive warm-up releases and their
missing openings are excluded from fold diagnostics. They are reported once
in `Diagnostics_Of` and remain inside the existing `Execution.Account`
counters.

Before returning, every comparison checks that:

- active fold increments match the original lifecycle evidence exactly;
- active, passive and excess increments sum to their whole-run totals;
- commissions, slippage and fills reconcile with both ledgers;
- every evaluation belongs to exactly one fold.

A failure raises `Backtest.Execution_Failure` with a
`minute_benchmark_...` message and returns no result.

Fold attribution describes where a whole-run outcome accumulated. It is not a
set of independent per-fold experiments: the passive investment in a later
fold started at its carried balance, not with new capital.

## Cost-sensitivity scenarios

To compare a [cost-sensitivity](intraday-continuous-cost-sensitivity.md)
scenario, borrow its result with `Sensitivity.Visit` and pass that scenario's
own `Outcome.Settings` as the passive settings. The passive investment then
pays exactly that scenario's costs. Admission rejects any other costs, so a
zero-cost passive run cannot be reused for a costly scenario. Nothing is
retrained or rerun, and sensitivity identities are unchanged. Comparing a
scenario with its cost **baseline** asks how costs change the same frozen
strategy. Comparing it with a **passive investment** asks whether that
strategy, at those costs, beat a simple alternative.

## Identity

`Identity` is a lowercase SHA-256 over length-framed fields. Each field is
written as its decimal byte length, a colon and its bytes. Integers have no
leading space, and money is `Money.Image` (eight decimals, `-` for negative).
The fields, in order:

1. `market-validation-minute-benchmark-comparison-v1`
2. the original continuous validation identity (`Validation_ID`)
3. its frozen schedule digest (`Schedule_ID`), which binds the source replay,
   plan, fold boundaries, winners and training and selection provenance
4. the existing `market-benchmark-comparison-minute-v1` identity
   (`Financial_ID`), which binds both ledger traces, the passive definition
   and the relative evidence
5. the passive benchmark identity (`Benchmark_ID`)
6. sessions per year, then the fold count
7. per fold: ordinal, candidate ordinal, training, selection, parameter,
   configuration and lifecycle digests, first and last evaluation, first and
   last day, session count; then for the active and then the passive side:
   entry equity, exit equity, net profit, commissions, slippage, buys, sells,
   cash deferrals, missing openings, stale held, stale flat; then excess
   profit, cancellations, and the four passive flags as one `0`/`1` string
   (decided, acquired, pending at entry, pending at exit)
8. warm-up releases, warm-up missing openings, decision fold and acquisition
   fold

Floating-point ratios, elapsed times, addresses, worker counts and spare
capacity are excluded. Identical inputs produce identical identities under
any training execution policy, from memory or SQLite replays, and at any
optimization level. All existing identity versions are unchanged.

## Admission, memory and runtime

`Limits` bounds:

- passive scheduled releases, warm-up included;
- passive releases times instrument slots;
- paired evaluation rows, paired session rows and their sum;
- retained fold reports and their bytes, `Folds * Report_Size`.

`Reserve` computes the exact charge with checked multiplication and addition
before any allocation. Overflow raises `Limit_Exceeded` with
`minute_benchmark_overflow`; an exceeded ceiling names its field. Every
admission rejection, incompatible clock or finance, and invalid key or share
ceiling is raised before the passive portfolio starts. `Passive_Executions`
counts comparisons that passed admission, so callers can verify this. It is
not a count of portfolios: [`Market.Backtest.Intraday.Benchmarks.Portfolio_Starts`](api:Market.Backtest.Intraday.Benchmarks.Portfolio_Starts)
counts every passive portfolio the engine actually starts in the process.

The work is linear in passive releases times slots, plus both opening-event
journals, plus evaluations and folds. The two ledgers are each scanned once
in a single forward pass; there is no per-fold replay and no copy of the
rankings. The retained state is:

- the standalone benchmark result: the relative analysis, which keeps
  references to neither ledger;
- the fold reports.

The passive ledger is inspected synchronously and discarded before `Compare`
returns. `Retained_Bytes` measures the owned storage. `Measure => True`
records admission, passive execution, analysis and attribution wall times in
`Timings_Of`, outside every identity.

## Ownership, concurrency and failures

A `Comparison` is limited and owns all of its evidence. It references neither
the validation, the replay nor the definition. Reads are safe from several
tasks until finalization. `Compare` borrows the validation and the passive
replay only during the call. Do not finalize either of them while a call is
running.

Execution or attribution failures propagate and publish no result:

- an invalid execution price;
- a portfolio invariant violation;
- a reconciliation failure.

The validation is unchanged and can be compared again. The standalone
[`Market.Backtest.Intraday.Benchmarks.Compare`](api:Market.Backtest.Intraday.Benchmarks.Compare) keeps its result and identity.
It also accepts an optional synchronous `Inspect` visitor, called once with
the completed passive ledger before it returns.

## Limitations

The passive investment is a price-return simulation of completed minute bars:

- no dividends, interest, borrowing or corporate actions;
- no liquidity, partial fills or market impact;
- no forced liquidation at the end;
- one acquisition decision and one instrument.

Results describe this synthetic execution model, not achievable live
performance. Fold attribution describes one path, not a statistical test.
For resampled distributions and intervals over its trading sessions use
[session statistics](intraday-statistical-robustness.md). Multiple-testing
corrections and overfitting diagnostics for these comparisons are not
implemented.
