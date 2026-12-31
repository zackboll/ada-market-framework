# Continuous-capital walk-forward validation

This guide carries one funded account through a series of held-out tests while the strategy's
parameters are chosen again before each. The [daily tutorial](tutorial-daily.md) contrasts it with
[independent tests](validation.md).

Use `Statistics.Continuous.Capture` for the actual held-out curve or its
matched comparison before [family diagnostics](overfitting-diagnostics.md).
Do not substitute an independently reset sequence of fold returns.

`Raw_Count` reads training size by fold before allocating a
[stability report](parameter-stability.md). With a matching [regime timeline](market-regimes.md),
the report associates each frozen winner with the composition of its test
interval. Use `Visit_Portfolio` for uninterrupted drawdown attribution.

Import `market_validation.gpr` and instantiate [`Market.Validation.Continuous`](api:Market.Validation.Continuous)
with your `Market.Optimization.Sweeps` instance. `Run_Fixed` uses the existing
fixed-share factory; `Run_Account` uses the existing account-aware factory.
Both return owned Ada results. No CLI, HTTP or broker integration is provided.
See the [compiled synthetic demonstration](example-continuous.md).

## Chronology and selection

Use [`Market.Validation.Windows.Configuration`](api:Market.Validation.Windows.Configuration). `First` and `Last` are
inclusive one-based source indexes. Set initial `Training`, `Testing`, and
optional prior `Warm_Up` in scheduled sessions, not calendar days. The first
test release follows training immediately. For rolling and expanding, set
`Step = Testing`; for fixed holdout, `Step` is ignored. `Gap` must be zero.
`Drop`, `Include`, and `Reject` apply as in [independent validation](validation.md).
There are no gaps inside the evaluation ledger and no inferred sessions.
The entire supplied schedule is checked, including strict availability before
the next opening. An all-missing release still has its original calendar
position, opening time and modeled availability.

At each fold, the typed sweep sees a copied training-only replay and matching
openings, using the original explicitly supplied portfolio settings, including
research capital. Training interpretation, filters, ranking and raw-ordinal
tie-breaks are shared with independent validation. Neither held-out outcomes
nor carried account state are passed to the sweep. Previous evaluation bars may
appear as historical training data in later folds. There is no independent
held-out backtest just to obtain the winner. Factories and typed callbacks must
not close over future inputs or shared mutable strategy state; the framework
does not sandbox Ada code. Parallelism is limited to one bounded training pool
at a time, on the same policy as standalone sweeps.

An empty grid, all-excluded grid or an assessment with no ranked candidate
raises `Selection_Failure` containing the fold number, training indexes and
dates, raw and excluded counts, and category. No prior strategy is retained,
no fallback is selected, and no partial successful report is published.
Unexpected processing failures stop the run; `Run_Failure` reports the phase,
fold and exception name without including private exception message text.

## Lifecycle and warm-up

The outgoing strategy finishes before the next training selection. After
selection, the engine retires every active target before constructing and
starting the incoming strategy, even if the effective parameters are identical.
This neither sells holdings nor introduces cash. An unfulfilled instruction
is reported as a boundary cancellation; a fulfilled instruction is no longer
active but remains in the accepted decision history. A canceled sell may be an
explicit zero target. It is not a fill, cash deferral, missing opening or a new
target. No order from the outgoing strategy can fill at the new fold's opening.

Each instance has one lifecycle. Its requested warm-up calls use original
observations, bar labels and modeled availability, with no allowed targets.
Account-aware warm-up has original cash, no holdings or orders, and marks
observed causally within that warm-up interval only. It is synthetic context,
not a reconstruction of the historical live account. The first evaluation
callback sees the actual carried portfolio after marking the current batch;
isolated warm-up marks are not transferred into the ledger, even for flat
slots. In particular, an instrument absent at the first evaluation release
may have an isolated warm-up mark but no live mark. Callback sequence numbers
are local to each replacement's replay, including its warm-up; financial
records and accepted target origins use a separate one-based evaluation-only
sequence. The final analytics run inside the final lifecycle. If processing
fails after Start is attempted, Finish is called once with `Failed`, while a
failure from Finish itself is not retried. If cleanup also fails, the original
processing failure determines the diagnostic.

## Read results

The [statistical adapter](statistical-robustness.md) captures the uninterrupted
held-out ledger, including the actual equity carried across fold boundaries.
It does not rerun training, warm-up, or evaluation, and it excludes training
and warm-up from the source observations.

`Visit_Portfolio` lends the immutable full ledger synchronously. Its
`Portfolios` accessors expose original capital, exact cash, share quantities,
weighted-average basis, realized/unrealized P&L, commissions, slippage, executed
notionals, stale marks with original availability, decisions and opening
outcomes. `Valuation_At` has one point per evaluation session. After the final
release, holdings remain marked, and unmet final targets are reported, not
canceled or liquidated. `Fold_Of` maps a valuation, event or intention origin
to its fold. Add the first evaluation source index minus one to map the ledger
sequence back to source coordinates.

[Benchmark-relative analytics](benchmark-analytics.md#continuous-validation-and-ownership)
uses this visitor without rerunning training or evaluation. It executes one
passive simulation over the entire held-out calendar. Fold comparisons use
the actual carried equity on each ledger, while full-run analytics preserve
relative drawdowns that cross a fold boundary.

`Fold_At` returns an owned copy, including ranking and the selected typed
candidate. Entry is the previous fold's marked exit after target retirement
(or the original cash balance for fold one); exit is at the final valuation of
the fold, with its outgoing desired state still visible. `Cancelled_At` gives
the original unfulfilled intention retired upon entering the specified fold.
Fold equity changes telescope exactly to continuous net P&L, and commissions,
slippage and opening counters are incremental differences. Fold return uses
the entry-equity denominator and is absent when that denominator is zero.
`Continuous.Analysis.Describe` checks the exact total reconciliation and gives
descriptive counts; it does not average Sharpe, CAGR or drawdown. Read those
from the full portfolio report: [existing analytics](backtest-performance.md)
use the initial opening baseline, scheduled returns and elapsed-time
annualization. A drawdown can start in one fold and reach its trough in another.

## Evidence and compatibility

`Write_Trace` streams decimal-length-colon framed fields without a trailing
newline. `market-continuous-trace-v1` starts with the retirement and isolated
warm-up policy tags, fold and cancellation counts, then per-fold records in
order: ordinal, source warm-up start, first and last evaluation index,
lifecycle replay digest, and cancellation count. Each cancellation, in slot
order, contains slot, origin fold, origin ledger sequence, UTC availability,
and exact target shares. An embedded `market-segmented-portfolio-v1` ledger
then encodes the evaluation replay digest, financial assumptions, exact
decisions, marks, opening dispositions and accounting in the same field order
as the standalone portfolio encoding. The standalone marker and bytes do not
change. `Trace_ID` hashes the complete stream.

`market-validation-continuous-v1` binds the trace digest, requested geometry
(mode, source bounds, training/testing/step/gap/warm-up counts and incomplete
policy), training policy digest, and each fold's training opening digest,
shared training-selection identity, typed parameter and configuration digests,
and raw selected ordinal. The selection and configuration evidence binds
declared strategy provenance and modeled inputs; it is not a code hash.
Financial quantities in the trace are exact. Selection evidence includes
approximate metrics, which may differ across floating-point implementations;
approximate whole-run ratios are not in the trace. Timings, worker counts,
ceilings and process/machine metadata are excluded. Existing optimization,
independent validation, sensitivity and research-run identities are unchanged.

## Resource limits and qualification

Set all eight `Budget` fields: folds, raw training rows, total potential
simulations (including replacements), training-plus-warm-up slot-releases,
evaluation slot-releases, retained ranking and report rows, financial record
capacity, and valuation capacity. The financial charge is one slot per
evaluation session for the fixed-size log and target/mark grids, plus two
position snapshots per fold per slot. Limits are checked cumulatively before
strategy factories, including excluded rows, an empty-grid training slice,
and missing slots. Replay and per-sweep hard bounds still apply. All count
products are bounded before multiplication.

The result retains `O(slots × evaluation sessions + slots × folds + raw rows
× folds)` storage plus the valuation curve and typed winner allocations. The
engine allocates capacity for the worst-case opening log, even without fills.
It does not retain per-release account snapshots or training portfolio traces.
An evaluation-only digest slice, one lifecycle slice, and one training slice
and its bounded candidate workspaces contribute to peak memory. Callers may
retain copied reports or callback snapshots at their own cost. Counts are not
a byte bound on strategy state or typed parameters.

From the repository root, run `make test-validation-continuous
test-external-validation-continuous` and `make demo-validation-continuous`.
`make benchmark-validation-continuous` compares sequential and four-worker
training on Linux, verifying both identities. It reports canonical retained
financial evidence bytes, not allocator size or the size of typed rankings.
See the [qualification ledger](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/VALIDATION-003.md) for measured results.

This remains a long-only, cash-constrained daily-bar model. No partial fills,
margin, deposits, withdrawals or market impact are modeled. The result is only
as causal as the supplied availability clock and historically available data;
it does not correct revisions, survivorship or selection bias. Use the
[continuous cost sensitivity child](continuous-cost-sensitivity.md) to rerun
the frozen winners at different costs on independent continuous ledgers.