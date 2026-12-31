# Provider-independent Ada strategy interfaces

This guide defines what a strategy may see and do, and how it is run. The [daily tutorial](tutorial-daily.md)
builds one in step 6, and [extending the framework](extending.md) lists the rules in short form.

For completed one-minute bars use [intraday strategies](intraday-strategies.md)
and the [compiled minute example](example-minute-strategy.md). The rest of
this guide describes daily strategies and their optional daily account hooks.

Use [`Market.Strategies`](api:Market.Strategies) to implement a concrete strategy and
[`Market.Strategies.Runner`](api:Market.Strategies.Runner) to run it against an admitted [`Market.Replay.Session`](api:Market.Replay.Session).
The reusable GPR imports replay, the storage *interface*, the session calendar
type and the domain core. It does not import SQLite, indicators, provider code,
HTTP, JSON, browser code, broker credentials or the installed data service.
An application can choose how to admit replay data separately.

## Implement and consume a strategy

Extend the limited [`Market.Strategies.Strategy`](api:Market.Strategies.Strategy) interface in an ordinary Ada
package. Own configuration in a typed record, and own all mutable state in each
concrete instance. Implement `Start`, `On_Release` and `Finish`. The runner uses
normal Ada dispatch. There is no registry, dynamic plugin loading or JSON
configuration.

The [synthetic example](https://github.com/zackboll/ada-market-framework/blob/main/strategies/examples/example_averages.ads) is compiled
as a [separate GPR consumer](https://github.com/zackboll/ada-market-framework/blob/main/strategies/examples/strategy_example.gpr) of the
public strategy and indicator libraries. It initializes two SMA states per slot,
updates them only for present bars, then compares the readings after all updates
in the batch. `Parameters` controls the two periods and invented long target;
the reverse-proposal option demonstrates that insertion order does not matter.
The example is not investment advice or evidence of profitability.

```sh
make build-strategies
make test-strategies          # direct, Ada-only build and synthetic qualification
make test-strategy-clock      # optional Linux C test of wall-clock independence
alr exec -- make benchmark-strategies
```

For a private project, pin the public framework to a reviewed commit. Add a
dependency and a Git pin in the private project's `alire.toml` (replace
`<reviewed-commit>` with its full hash):

```text
[[depends-on]]
market_framework = "*"

[[pins]]
market_framework = { url = "https://github.com/zackboll/ada-market-framework.git", commit = "<reviewed-commit>" }
```

Import with `with "market_strategies.gpr";` and optionally
`with "market_indicators.gpr";`. The full Alire crate resolves dependencies for
its other projects even when the strategy executable links none of them. For a
toolchain-only offline build, use a separate checkout at the same commit and
put its absolute `gpr/` directory on `GPR_PROJECT_PATH`. Neither method publishes
your source or parameters. Keep those in the private repository and actual
market data, logs and credentials out of Git and public CI. See [privacy](privacy.md).

## Releases and validated targets

`On_Release` receives only the current complete `Replay.Batch`. It includes
the original bar labels and exact OHLCV, modeled UTC availability time, release
sequence and phase, stable full series slots and explicit presence flags. Use
`Replay.Available` before `Replay.Observation`; do not update an indicator for
an absent bar. Every scheduled release is dispatched, even if no bars are
present. The callback is free to retain previously released values. It receives
no cursor, snapshot, future query, database handle or credential. This is an
API-level causality boundary, not a sandbox for arbitrary Ada code that accesses
external resources or holds other references.

Each callback gets a new empty, limited `Decision_Set`. On evaluation releases,
call `Set_Target` with the slot, the full key from `Replay.Key_At`, and the
desired share quantity. The validator requires a selected slot, matching
seven-field identity, a present bar in the *current* release, and a quantity
between zero and the inclusive per-run ceiling. There can be at most one
intention per slot and at most 32 per batch. Warm-up calls can initialize state
but cannot publish targets: any proposal during warm-up raises `Invalid_Decision`
and invalidates the batch. Even catching `Invalid_Decision` in the strategy does
not clear that failure. Evaluation begins without calling `Start` again.

`Quantity` is a distinct exact decimal type on the eight-place grid used by
[`Market.Bars.Volume`](api:Market.Bars.Volume); it can represent signed
proposals so the validator can reject negative values. `Target_Quantity` is
the nonnegative subtype. No floating point is needed to express `0.00000001`,
`100.12345678`, or the maximum `9_999_999_999.99999999`. Omission leaves the
existing target unchanged, whereas explicit zero requests flat. Neither
assumes a change in holdings. Intention keys identify *data series*, not
economic instruments. The separate [offline backtest](backtest.md) restricts
them to one raw USD daily identity per symbol and reconciles against simulated
holdings, not brokerage orders. The base strategy interface does not model
execution, leverage, cash or fills.

## Opt into simulated account feedback

For a cash-constrained backtest, derive your concrete type from
[`Market.Backtest.Portfolios.Account_Strategy`](api:Market.Backtest.Portfolios.Account_Strategy) instead of directly from
`Market.Strategies.Strategy`. Implement `Start`, `On_Account_Release` and
`Finish`, then pass the instance to [`Market.Backtest.Portfolios.Run_With_Account`](api:Market.Backtest.Portfolios.Run_With_Account). The
strategy receives the original completed batch and a read-only account value
after current opening settlement and closing valuation, but before any new
target is accepted. The same `Set_Target` validation applies. A proposed target
does not reserve cash or change the account seen by other slot calculations.
Warm-up supplies starting balances and only known marks; it never accepts a
target. An all-missing release still invokes the callback.

In an external private project, use the same pin or offline checkout described
above, and import `with "market_backtest.gpr";`. Implement the type in that
project and link it directly. Use the canonical slot and full seven-field key
from the snapshot (or the batch). Call `Portfolios.Position_At` to distinguish
actual shares from the last accepted `Desired` target and the `Unresolved`
target, if any. No live account is consulted. The plain runner and idealized
backtest and the original `Portfolios.Run` do not supply snapshots: the default
inherited `On_Release` raises `Account_Feedback_Required` if called there.

See [account semantics and sizing](portfolio-accounting.md#strategy-account-feedback)
and the [compiled example](https://github.com/zackboll/ada-market-framework/blob/main/examples/ada/example_account_feedback.adb), run by
`make demo-account-feedback`. The dynamic example is a public Ada consumer,
not a new strategy kind in the research CLI or REST contracts.

To coordinate several instruments in that private project, also use
[`Market.Backtest.Allocation`](api:Market.Backtest.Allocation) from the same `market_backtest.gpr`. In
`On_Account_Release`, compute desired shares (for example via `Sizing`), build
one `Request_List` with the selected slots, full keys and explicit ranks, and
call `Plan` once against the callback's batch and account. Inspect each row's
diagnostics and pass only present `Publish` targets to `Strategies.Set_Target`
using the corresponding batch key. An empty list or omitted slot retains
outstanding targets. If a strategy publishes a subset of a plan's approved
replacements, the planner's estimates need not hold: omitted cancellations
can leave the very commitments that the plan assumed would be replaced.
See [allocation semantics](portfolio-accounting.md#portfolio-wide-assessment-and-allocation)
and `make demo-portfolio-allocation` for a complete compiled consumer.

## Runner lifecycle and failure

`Runner.Run` requires a cursor that has not advanced (new or explicitly reset).
It calls `Start` once, delivers batches in replay order, and calls the consumer
once for every validated **evaluation** release, including empty sets. The
consumer sees intentions in canonical replay slot order, not proposal order.
It may keep an owned copy of a `Decision_Batch`. The runner retains no published
decision history, uses no workers, and does no I/O or wall-clock waiting.

The overload with `Before_Release` also invokes a trusted synchronous driver
after each replay advance, before `On_Release`, including warm-up and
all-missing batches. The hook is not passed to the strategy. A hook exception
prevents delivery of that release and triggers failure cleanup; the replay
cursor has already advanced. The original overload does not call a hook.
The overload with `Before_Completion` also supports a trusted synchronous EOF
check inside processing (even for empty replay). A failure there keeps the
same cleanup and original-exception guarantees before any successful finish.
The driver overload with `Dispatch_Release` can replace `On_Release` inside
that lifecycle, after `Before_Release` and before validation. The portfolio
engine uses it only for an opt-in account strategy.

| Situation | Result |
| --- | --- |
| Session already advanced | Raise `Session_Not_Fresh` before invoking any hooks. |
| EOF (including empty replay) | Call `Finish (Completed)` once. |
| `Start`, replay, pre-release hook, `On_Release`, validation or consumer fails | Stop and call `Finish (Failed)` once, even if initialization only partly succeeded. Propagate the original exception even if cleanup raises. |
| `Finish (Completed)` fails | Propagate its exception; do not call `Finish` again. |

Validation completes before the consumer sees any intention from a release.
An invalid proposal or an exception from `On_Release` prevents that entire
release from being published. A failing consumer *has* received its batch and
may already have side effects. Prior publications remain valid; neither the
strategy's state nor consumer effects are rolled back. There is no automatic
retry. The session remains at its last successful advance (the failing current
release if it was already delivered to the strategy). Reset the session or use
a new one for another run; `Start` must explicitly reinitialize all strategy
run state from configuration. A failure before any advance leaves a fresh
cursor; any later `Run` still calls `Start`, never resumes midway.

Serialize access to each strategy, session and callback-owned context during
`Run`; do not reenter them or retain a reference to the decision set. Independent
instances and sessions can run simultaneously, including over a shared immutable
admitted snapshot that outlives them. Synchronize any caller-owned shared state
separately.

## Canonical decision traces

`Runner.Canonical_Image` encodes each delivered batch as consecutive `N:value`
fields, where `N` is the unsigned decimal byte count with no padding or leading
zeros, `:` is literal and `value` is exactly `N` bytes. There is no newline or
separator between fields. In order:

1. `market-decisions-v1`, release sequence in unsigned decimal, canonical UTC
   availability (`YYYY-MM-DDTHH:MM:SSZ`), and unsigned intention count.
2. For each intention in slot order: provider, symbol, feed, adjustment,
   timeframe, currency, `asof`, and the unsigned decimal quantity with exactly
   eight fractional digits. The first seven fields match replay's wire names.

An empty evaluation batch has a header and count zero. For a deterministic
strategy with the same snapshot, initial state, configuration and implementation,
the runner adds no dependence on wall time, pacing, insertion order, or task
scheduling. This does not guarantee reproducibility for arbitrary strategy
code. A future backtest manifest can add inputs, implementation identity,
parameters and execution assumptions; these trace bytes are not that manifest.

See [STRATEGY-001](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/STRATEGY-001.md) for qualification and performance.
