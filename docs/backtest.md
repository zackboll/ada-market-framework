# Deterministic daily-bar simulated execution

Import `market_backtest.gpr` and use [`Market.Backtest`](api:Market.Backtest). The library is exposed
through Alire and builds directly with GNAT. It imports the strategy runner,
replay, the backend-independent storage contract and the market domain. It does
not use SQLite, a provider, brokerage, credentials, HTTP, JSON or browser code.
Use a caller-selected source to admit an immutable [`Market.Replay.Snapshot`](api:Market.Replay.Snapshot)
before invoking the engine. No source is accessed during simulation.

For completed `1Min` snapshots use [minute execution](intraday-backtest.md).
It shares the project and exact quantity types, not the daily schedule or
alternating opening and release assumption.

This page describes the idealized BACKTEST-001 API and unchanged v1 trace.
For capital, costs and actual cash-constrained holdings, use the separate
[`Market.Backtest.Portfolios` model](portfolio-accounting.md) and its
[performance analytics](backtest-performance.md).

## Public Ada interface

- Supply the admitted snapshot, caller-owned [`Market.Strategies.Strategy`](api:Market.Strategies.Strategy), an
  `Execution_Schedule`, an exact inclusive per-instrument share ceiling and the
  explicit `Next_Session_Open` model to [`Market.Backtest.Run`](api:Market.Backtest.Run).
- `Session_At` reports both clocks, the original bar label and the release
  phase. `Decision_At` recovers each accepted evaluation batch by canonical
  slot, including omissions; `Position_At` and `Unfulfilled` report the ledger.
- `Event_At` visits fills (`Simulated_Fill`) and `Missing_Opening` dispositions
  in session order, then canonical series order. A present opening with no
  outstanding delta is not recorded as a disposition. The validated schedule
  is retained for every session, including those with no events.
- `Write_Trace` streams the canonical bytes to a synchronous caller-owned sink.
  Copyable records returned by the accessors are independent of the result.

Admission requires raw daily USD bars and one complete selected data identity
per exact symbol. This is a US-equity-style model, not an exchange or security
master: selection and the interpretation of the symbol as a separate long
position are the caller's responsibility. It does not link symbols across
renames, distinguish renamed/reused tickers over time, model historical splits
or dividends, or convert adjusted prices into executable prices. Raw data does
not solve corporate-action accounting. An `asof` mapping date is not a data
vintage, and causal execution does not eliminate revision or survivorship bias.

## Typed opening schedule and chronology

Provide one `Session_Opening` for each scoped replay release, in exact date
order, including warm-up and all-missing sessions. Opening timestamps must be
valid whole-second canonical UTC, on the session date, at or after the exact
daily label and strictly before that session's completed-bar release. Each
prior scoped release must be strictly before the next opening; equal times and
delayed releases that overlap the next opening are rejected. No holiday,
opening time, early close or DST rule is inferred; the calendar file schema is
unchanged. For example (invented):

| Date | Stored label | Opening | Completed release |
| --- | --- | --- | --- |
| 2024-01-02 | 2024-01-02T05:00:00Z | 2024-01-02T14:30:00Z | 2024-01-02T21:15:00Z |

After admission, the existing runner calls `Start`, then for each session:

1. Its trusted pre-release hook reconciles earlier accepted targets at the
   modeled opening. Only observation presence and the exact `Open_Price` are
   used to decide and price a fill; the label is already established by replay
   admission. High, low, close and volume do not determine execution.
2. The runner passes the whole existing completed-bar batch to `On_Release`.
   A strategy updates its own indicators for present bars only. Warm-up may
   update state but may not emit targets. The strategy receives no hook,
   snapshot, cursor, future bars, or simulated position/account feedback.
3. The runner validates the whole evaluation decision batch, then the driver
   stages accepted targets. A decision can never affect its own opening or any
   opening at or before its completed-bar availability timestamp.

## Reconciliation and missing data

Positions start at zero. An accepted target replaces the prior desired target
for that slot. Omission leaves it unchanged; explicit zero requests flat. In
v1 a new target also requires a present completed bar, so an outstanding delta
normally reconciles at that bar's opening before its new decision can replace
the target. At a present eligible open, buy `target - position` if positive,
or sell its absolute value if negative, then set the position to the target.
Equality never produces a fill, even for a newly repeated target. The
direction is separate from the positive exact quantity. Positions and targets
use the same exact eight-place decimal grid as
[`Market.Strategies.Target_Quantity`](api:Market.Strategies.Target_Quantity); the difference of two nonnegative bounded
targets fits in [`Market.Strategies.Quantity`](api:Market.Strategies.Quantity), and its magnitude fits too. Fill
prices use [`Market.Bars.Price`](api:Market.Bars.Price) without floating
point. Checks are enabled; there is no wrapping or truncation.

`Require_Complete` rejects missing data during replay admission. With
`Allow_Missing`, an absent observation at a scheduled open records
`Missing_Opening`, with the unresolved target if any. No previous close is
substituted and no position changes; the target survives until a present
eligible opening. The scheduled completed release still runs. Absence in the
snapshot does not model a historical halt or actual order rejection.

At EOF, open positions remain open and unsatisfied targets are reported with
their latest origin. There is no final-close liquidation or extra session.
No scheduled releases means an empty schedule, one `Start`, one
`Finish (Completed)`, and no decisions or fills. An all-missing replay with
scheduled releases is not empty: all callbacks and missing dispositions remain.

Idealized immediate full fills at the stored opening price are assumptions,
not guarantees of actual exchange opening prices. There are no cash or
purchasing-power limits. Long-only positions are not proof of financial
feasibility. Liquidity, market impact, commissions, slippage, partial fills,
position valuation and financial performance are outside this model.

## Canonical trace v1

Each field is `N:value`, where `N` is the unsigned byte length (no padding or
leading zeros), followed by `:` and exactly `N` bytes. Counts and indices use
unsigned ASCII decimal; prices and quantities have exactly eight fractional
digits, no sign or padding. There is no newline. The ordered fields are:

1. `market-backtest-v1`, replay SHA-256, `next-session-open`, version, ceiling,
   instrument count; for each canonical slot, the seven replay key fields and
   initial shares.
2. Scheduled session count; for each session:
   - `opening`, sequence, date, UTC opening and observation label.
   - In canonical slot order, zero or more records: `fill`, slot, origin/target,
     `buy` or `sell`, quantity, price, before and after; or `missing`, slot and
     pending origin/target. An origin/target is the origin sequence, its UTC
     availability and target shares; sequence zero alone denotes absence.
   - `release`, UTC availability, `warm-up` or `evaluation`, then one target
     per canonical slot, with an empty field for omission. An explicit zero is
     `0.00000000`. The release marker terminates the opening records.
3. `final`, warm-up count, evaluation count; for each slot, final shares,
   latest origin/target and unfulfilled origin/target using the same encoding.

The simulator has no wall-clock input or background scheduler. For a
deterministic strategy, repeating a run with identical replay content,
configuration and strategy initial state yields identical trace bytes across
admission key order and execution speeds. This trace is not a complete research
manifest: it does not identify strategy implementation or parameters or model
financial accounting. A sink failure can leave a prefix with that sink; it does
not invalidate the completed result.

## Ownership, failures and bounds

The limited result is constructed privately and published only after the
runner completes successfully and the driver verifies release and batch
counts. Invalid configuration fails before `Start`; a processing failure
triggers the existing `Finish (Failed)` cleanup. Cleanup cannot replace the
original exception. A failing `Finish (Completed)` is not called again. No
partial output or diagnostic trace is published on failure; the original
exception and any strategy-owned diagnostics remain. No rollback of arbitrary
strategy state is implied and there is no retry or resume cursor. Every
explicit `Run` starts with new simulation state. Serialize use of each strategy
and do not finalize the snapshot while a run reads it. Independent runs can
share an admitted immutable snapshot.

For `K ≤ 32` keys and `D ≤ 4,096` scheduled releases, the result owns copies of
the keys and timing, a `D × K` target grid, and space for at most `D × K` opening
records (one fill or one missing disposition per slot/session). Origin and
key references are internal indices; the result keeps neither bars nor
references to the replay or strategy. There are at most 32 intentions and 32
fills in a session. On qualified x86-64 GNAT, the 16-byte decision cells and
40-byte event rows use at most 2 MiB and 5 MiB respectively; timings and keys
keep the result under 8 MiB, excluding input, caller state and allocator
overhead. Work is bounded by `O(K² + D*K)` plus the replay digest (which also
reads the admitted observations and entire calendar) and strategy work. The
streaming encoder does not materialize a trace-sized string.

## Example and qualification

`make demo-backtest` runs the public Ada example on invented bars. It admits an
in-memory two-symbol snapshot, runs the example moving-average strategy, and
prints the canonical decision, opening and final position trace (with a console
newline outside the trace). It is not evidence of profitability.
`make test-backtest` runs direct Ada tests and
compares the example's full trace with a separate Python integer oracle.
`alr exec -- make benchmark-backtest` compares isolated runner and full-engine
workloads with and without fills. See [BACKTEST-001](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/BACKTEST-001.md) for
results and qualification boundaries.