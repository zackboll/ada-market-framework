# Strategies on completed minute bars

This guide defines strategies on one-minute bars. The [minute tutorial](tutorial-minute.md) writes one that ends each day
without a position.

Use [`Market.Strategies.Intraday`](api:Market.Strategies.Intraday) for one-minute decisions. Its `Strategy`,
`Decision_Set`, replay inputs and `Runner.Decision_Batch` are distinct from
those of the [daily interface](strategies.md). No daily bar is synthesized.
The [minute backtest](intraday-backtest.md) runs the same strategy once and
consumes validated targets at modeled availability. It never returns simulated
holdings to the callback. The [minute portfolio](intraday-portfolio.md)
uses the same interface even when settlement is deferred for lack of cash.
For [pre-decision account feedback](intraday-account-feedback.md), derive from
[`Market.Backtest.Intraday.Portfolios.Account_Strategy`](api:Market.Backtest.Intraday.Portfolios.Account_Strategy) and use `Run_With_Account`.
Its inherited plain callback raises `Account_Feedback_Required`.
For [minute parameter sweeps](intraday-optimization.md), supply a fresh instance per candidate.
Parallel workers may call different factories and strategies concurrently;
keep mutable state inside each instance and synchronize shared diagnostics.
The [minute reference strategies](reference-strategies.md#minute-versions) and
[minute walk-forward validation](intraday-walk-forward.md) use this interface,
and the research terminal can run those strategies on stored minutes. The
research CLI is daily-only. A target is not a trade or even evidence of
a holding. This runner has no broker, order, valuation or execution model.

## Link a private strategy

Keep your Ada sources, parameters and any decision traces in your own private
project. Pin the public framework revision there, or put its `gpr` directory
on `GPR_PROJECT_PATH`. Import `market_strategies.gpr`; optionally import
`market_indicators.gpr` for [streaming indicators](indicators.md). The
[external project](https://github.com/zackboll/ada-market-framework/blob/main/strategies/tests/external_strategy_minute.gpr)
and [compiled example](example-minute-strategy.md) show the complete consumer.
Run `make test-external-strategies-minute` in the framework checkout to build
them together in a temporary directory. No strategy registration, public CI
access to private files, service session or configuration upload is needed.

1. Derive a limited type from [`Market.Strategies.Intraday.Strategy`](api:Market.Strategies.Intraday.Strategy). Store
   configuration and mutable state in the instance. Override `Start`,
   `On_Release` and `Finish`. Initialize all per-run state in `Start`.
2. Admit an aliased [`Market.Replay.Intraday.Snapshot`](api:Market.Replay.Intraday.Snapshot) using `Admit` or the
   optional SQLite adapter's `Capture` (import `market_replay_sqlite.gpr`
   separately). See [minute replay](replay.md) for exact scope and bounds.
   Create a session with `Initialize`; keep its immutable snapshot alive.
3. Call [`Market.Strategies.Intraday.Runner.Run`](api:Market.Strategies.Intraday.Runner.Run) with the instance, fresh
   session, [`Market.Strategies.Target_Quantity`](api:Market.Strategies.Target_Quantity) ceiling and a non-null
   `Consume` procedure. All calls are synchronous. Do not reenter or access
   the session or instance while running it. Separate instances and sessions
   may share one admitted snapshot; synchronize any shared application state.

## What the callback sees

Each successful advance dispatches exactly once, even with no bars. Inspect
[`Market.Replay.Intraday.Information`](api:Market.Replay.Intraday.Information) on the supplied batch. Sequence starts at
one. Day and interval ordinal refer to the original calendar, even across UTC
midnight. `Label` starts the bar; `Available_At` already includes 60 seconds
for completion plus the configured delay. Do not add the delay again. The
first evaluation **label**, not availability, ends warm-up. No host clock
is consulted by the runner.

One release contains all selected keys and just this minute's presence flags
and observations. Iterate slots from one through `Series_Count`, test
`Available` before `Observation`, and use `Key_At` rather than symbol alone.
An absent observation does not advance an indicator. There is no interpolation,
forward fill, or automatic reset at evaluation, a break, midnight or a new
trading session. Update all present windows before making cross-series decisions.

The callback has no framework access through its arguments to future rows,
future presence, final coverage, snapshot digest, cursor or database. This is
not a sandbox: a strategy can consult a captured snapshot, global variables,
files, randomness or a wall clock on its own. Determinism and causality also
require disciplined application code and inputs. Modeled availability is not
a claim about when a vendor actually published a bar or revision.

## Decisions and failures

Borrow the limited `Decision_Set` only for this callback. `Set_Target` takes
that set, a selected one-based slot, its exact seven-field key and a signed
[`Market.Strategies.Quantity`](api:Market.Strategies.Quantity). Targets are exact multiples of 0.00000001 share,
from zero through the caller's inclusive per-intention ceiling (at most
9,999,999,999.99999999). Zero asks for flat; omission leaves prior intent
unchanged. The runner does not retain or reconcile that intent. Only present
evaluation slots qualify. Submit at most once per slot and at most 32 times.
Even zero is forbidden in warm-up. The first violation raises
`Market.Strategies.Invalid_Decision` and invalidates the entire release,
even if caught. A later submission cannot clear that fault.

After validation `Consume` receives one owned batch per evaluation release,
even when `Intention_Count` is zero. Use `Information` for its minute metadata
and `Intention_At` with indexes one through the count (not slot numbers).
Intentions follow canonical slot order, not submission order. Copies survive
advance, reset and destruction of the session and snapshot. The runner keeps
only current-batch scratch and output bounded by series capacity; the admitted
snapshot, strategy state and anything retained by the consumer are separate.

A used or exhausted session raises `Runner.Session_Not_Fresh` before any hook.
After one attempted `Start`, `Finish` runs exactly once: `Completed` on
exhaustion, `Failed` on any earlier exception, including failed initialization.
The original failure propagates even if cleanup fails. An independently failing
`Finish` propagates without retry. The cursor stays at its last successful
advance (before the first on start failure). Earlier deliveries stand and even
a failing consumer may have external side effects. There is no rollback or
resume. Use `Reset` explicitly or create a new session and run from `Start`.

## Minute decision bytes

Concatenate `Runner.Canonical_Image` for all evaluation releases in order,
without separators, BOM or trailing newline. Each field is an ASCII byte count
in unsigned decimal, a colon and exactly those bytes. No leading zeros on
integers except `0` itself. In order:

1. `market-decisions-minute-v1`, release sequence, trading day (`YYYY-MM-DD`),
   calendar interval ordinal, original UTC label, modeled UTC availability
   (both `YYYY-MM-DDTHH:MM:SSZ`), `EVALUATION`, intention count.
2. For each intention: provider, symbol, feed, adjustment, timeframe, currency,
   asof (the seven replay wire fields), then unsigned decimal shares with a
   period and exactly eight fractional digits. No grouping or sign.

Empty batches end immediately after `1:0`. The example's first empty batch is
`26:market-decisions-minute-v11:510:2024-01-021:120:2024-01-02T14:34:00Z20:2024-01-02T14:37:00Z10:EVALUATION1:0`.
Its [four-batch trace](https://github.com/zackboll/ada-market-framework/blob/main/strategies/tests/minute_decisions.golden)
is 708 bytes, SHA-256 `9259c5c3e24136b64cc07c68aa1aa4c1a46052274d9a2ca56325feef3cf7ad42`.
This identifies decisions, not `market-replay-minute-v1` inputs, strategy
code or configuration, or simulated execution. Record those separately.
Daily `market-decisions-v1` is unchanged.

Run `alr -n exec -- make test-strategies-minute` for the generated comparison
and focused tests. `make mutate-strategies-minute` tests **committed HEAD**;
`alr -n exec -- make benchmark-strategies-minute` measures Linux streaming
performance without timing gates.
