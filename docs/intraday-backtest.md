# Causal minute execution

[`Market.Backtest.Intraday`](api:Market.Backtest.Intraday) answers a narrow question: if a completed-bar
strategy could reach each requested long position in full at a later
historical open, which shares would change hands, when and at what price?
It uses [minute replay](replay.md) and the existing [strategy
runner](intraday-strategies.md), not the [daily schedule](backtest.md).
For cash constraints, fees and valuations use the [minute portfolio](intraday-portfolio.md)
instead. It keeps this clock but settles sales before purchases and retries
unaffordable changes against actual holdings.

## Use from a private Ada application

1. Pin the framework, put its `gpr` directory on `GPR_PROJECT_PATH` and
   import `market_backtest.gpr` in the application project. See the
   [external project](https://github.com/zackboll/ada-market-framework/blob/main/backtest/tests/external_backtest_minute.gpr)
   and [compiled example](example-minute-backtest.md). The library needs
   neither SQLite nor indicators. Admit an aliased immutable snapshot once,
   from memory or separately via [`Market.Replay.Intraday.SQLite.Capture`](api:Market.Replay.Intraday.SQLite.Capture).
   Do not supply another opening calendar. Select raw USD `1Min` series with
   distinct exact symbols, even if feeds or mapping dates differ.
2. Derive a limited [`Market.Strategies.Intraday.Strategy`](api:Market.Strategies.Intraday.Strategy). Initialize state
   in `Start`, process each whole batch in `On_Release`, and clean up in
   `Finish`. Call `Set_Target` at most once per present evaluation slot with
   its complete key. A target is nonnegative shares, not a signed order.
3. Initialize a limited `Result` with [`Market.Backtest.Intraday.Run`](api:Market.Backtest.Intraday.Run), passing
   snapshot access, the strategy instance, the exact inclusive ceiling per
   instrument (zero through 9999999999.99999999 shares), and explicitly
   `Next_Eligible_Minute_Open`. Do not run the strategy separately first.
4. Inspect `Replay_Digest`, `Model_Of` and `Release_Count` by phase. Use
   `Minute_At` and `Decision_At` with one-based sequences across both phases,
   `Position_At` with canonical slots through `Instrument_Count`, and
   `Event_At` through `Event_Count`. A `Filled` event is a `Simulated_Fill`;
   check `Pending.Present` on `Missing_Opening`. `Unfulfilled` on a position
   returns its desired target and origin only if it still differs from actual
   shares. Invalid indexes raise `Constraint_Error`.

## Why strictly later?

The label T opens the observation interval `[T,T+60 seconds)`. Completion is
its right endpoint. Replay supplies modeled availability (completion plus
lag), also the simulated decision time, even if execution of the callback
itself takes time. No second delay or wall clock enters the comparison.
The model deliberately excludes an opening **at** availability: it cannot
assume a completed decision could participate at exactly that instant.

| Label UTC | Lag seconds | Available UTC | Earliest continuous open UTC |
| --- | --- | --- | --- |
| 14:30:00 | 0 | 14:31:00 | 14:32:00 |
| 14:30:00 | 1 | 14:31:01 | 14:32:00 |
| 14:30:00 | 59 | 14:31:59 | 14:32:00 |
| 14:30:00 | 60 | 14:32:00 | 14:33:00 |
| 14:30:00 | 120 | 14:33:00 | 14:34:00 |

Only scheduled openings count. Replay labels, original trading days (even
past UTC midnight) and interval ordinals are authoritative. No weekdays,
time zones, DST or holidays are inferred. A break can postpone execution.

Before dispatching release R, a private cursor processes every remaining
opening with label at or before R's availability. Only then may the runner
publish R's validated evaluation targets. Initially there are no targets.
Since releases are strictly ordered, each new opening thus sees exactly the
latest accepted target per key **strictly before** that opening. Repeating
this argument handles any number of openings per release or releases per
break. By the last release every scheduled opening has already passed.
Neither this cursor nor simulated positions reach the user callback. The
API cannot prevent a strategy consulting external state on its own.

Positions start at zero. Omission preserves desired shares; explicit zero
requests liquidation. Repetition updates provenance. At a present opening,
buy a positive difference or sell the magnitude of a negative difference at
the exact open. Equal positions produce no event. Prices and shares use
eight decimal places, without rounding. Under `Allow_Missing` every absent
slot produces a missing event, even during warm-up or an all-absent minute.
It preserves positions and outstanding intent across gaps until execution or
replacement. `Require_Complete` rejects missing slots at replay admission.
There is no last-close substitute or forced sale. A satisfied zero remains a
present desired target, unlike omission with no previous target.

## Delayed example

On 2024-01-02 the [example](example-minute-backtest.md) selects 14:30–14:39
inclusive from `[14:30,14:40)` UTC. Warm up at 14:30, evaluate from 14:31,
lag 120 seconds, cutoff 14:42, ceiling 10. B is proposed first. The table
shows openings **before** decisions released at that same time. A dash means
no event or no target update, not a zero.

| UTC | Opening outcomes in slot order | Source label released | New desired shares |
| --- | --- | --- | --- |
| 14:30–14:32 | — | — | — |
| 14:33 | — | 14:30 | warm-up |
| 14:34 | — | 14:31 | A 2.00000001, B 1 |
| 14:35 | A buy 2.00000001 at 105.12345678; B missing, pending 1 | 14:32 | A 5, B 0 |
| 14:36 | A buy 2.99999999 at 106 | 14:33 | A 5, B 3 |
| 14:37 | B buy 3 at 207 | 14:34 | A 0 |
| 14:38 | A missing, pending 0 | 14:35 | — |
| 14:39 | A sell 5 at 109 | 14:36 | B 0 |
| 14:40 | outside schedule | 14:37 | — |
| 14:41 | outside schedule | 14:38 | — |
| 14:42 | outside schedule | 14:39 | A 1.25000001 |

Of 20 slots, 18 are present. Nine evaluation publications accept nine
intentions. The 14:35 replacement cannot change that opening, but cancels
B's unfilled purchase before 14:36. A's repeated 5 needs no second fill.
Four fills leave A flat and B long 3. Both final targets are outstanding:
B's liquidation coincides with the last opening and A's purchase comes later.

## Canonical bytes

`Write_Trace` streams ASCII fields to a synchronous borrowed sink. Concatenate
chunks without separators, BOM or newline. Each field is an unsigned decimal
byte count, colon and the bytes; empty is `0:`. Integers are unsigned without
leading zeros except zero itself. Quantities and prices have a decimal point
and exactly eight fractional digits. Dates are `YYYY-MM-DD`, UTC timestamps
`YYYY-MM-DDTHH:MM:SSZ`. All sequences, slots and interval ordinals start at 1.
An **intent** is the single field `0` for absence, otherwise origin sequence,
origin label, origin availability and target shares (four fields).

1. `market-backtest-minute-v1`, minute replay digest (lowercase SHA-256),
   `next-eligible-minute-open`, version `1`, ceiling, key count. For each
   canonical replay slot: provider, symbol, feed, adjustment, timeframe,
   currency, asof, initial shares. Then scheduled minute count N.
2. Interleave N openings and N releases in UTC order, openings first on ties.
   Each `opening` is followed by sequence, trading day, interval ordinal and
   label. Follow with zero or more events in ascending slot order, ending at
   the next opening or release. `missing` takes slot and pending intent.
   `fill` takes slot, desired intent, `buy` or `sell`, positive shares, price,
   before shares and after shares. The slot references the full header key.
3. Each `release` takes the same minute's sequence, availability and phase.
   `WARM_UP` has no decisions. `EVALUATION` adds exactly one field per slot:
   empty for omission or target shares, including `0.00000000` for flat.
4. `final`, warm-up count, evaluation count. For each slot: final shares,
   latest desired intent and unfulfilled intent.

The [independent golden bytes](https://github.com/zackboll/ada-market-framework/blob/main/backtest/tests/minute_execution.golden)
for the scripted example with a decoded v2 calendar are 2362 bytes, SHA-256
`cd1233c0474ac4b9e1e315850f3e59655c0e744fd7b5c4d918ed490bc4f567c9`.
The compiled consumer constructs its UTC calendar directly instead: the
replay hash binds calendar metadata and exact input bytes when present, so
identical outcomes do not imply identical snapshot hashes. The trace is not
a strategy source or configuration identity.

## Resources, errors and limits

`Run` checks admission and allocates the result before `Start`. An unadmitted
snapshot raises `Market.Replay.Not_Admitted`; incompatible keys raise
`Market.Backtest.Invalid_Configuration`. The runner rejects even a caught
invalid decision. After attempted start, finish runs once (failed on earlier
error); the first exception wins. No result, resume or automatic retry on
failure. A failing sink can leave a prefix; the completed result is reusable.
The result owns its keys, timing, decisions and events until finalization,
not observations. Share an immutable snapshot across runs with separate
strategies. Serialize strategy access and never finalize objects in use.

For N at most 100000, K at most 32 and NK at most 1000000, the two forward
passes, decision merge and event recording take linear work in scheduled
slots plus a bounded pairwise symbol check. No iteration over elapsed gaps.
One heap record reserves at most one target and event per slot. On the tested
64-bit GNAT build, arrays use 72N + 40NK + 160K bytes (under 47.21 MB),
plus fixed metadata, alignment and key strings. Working storage includes
two cursors, bounded current batches and proposals, separate from snapshot,
strategy and caller sink. Trace output does not require a trace-sized buffer.

Run `make test-backtest-minute-core test-external-backtest-minute` with GNAT
and GPRbuild. Use `alr -n exec -- make test-backtest-minute` for SQLite and
the generated oracle, `make mutate-backtest-minute` for isolated committed
HEAD controls and `alr -n exec -- make benchmark-backtest-minute` for Linux
timings. Storage checks use the existing C, SQLite, Sparrow and Python setup.

This idealized model assumes full liquidity even at zero reported volume.
It cannot establish real execution feasibility, queue priority, latency,
spread, slippage or market impact. Historical bars may reflect revisions.
Raw prices and positions are not corrected for corporate actions. There is
no capital check, cash ledger, fees, profit, risk analytics or order routing.
