# Deterministic historical market replay

This guide describes how stored history is released to a strategy in time order, one completed bar at
a time. The [daily tutorial](tutorial-daily.md) captures one from SQLite with a missing bar.

Import `market_replay.gpr` and use [`Market.Replay`](api:Market.Replay) for the standalone Ada
library. [`Market.Replay.SQLite`](api:Market.Replay.SQLite) (`market_replay_sqlite.gpr`) adds offline SQLite
capture. Both projects are exposed through Alire. The core imports the domain
types and [`Market.Collection`](api:Market.Collection) but does not link SQLite, JSON, HTTP, provider
authentication, brokerage interfaces, browser code, or indicators.

## Slices

[`Market.Replay.Slice`](api:Market.Replay.Slice) copies a nonempty scheduled interval without contacting
the original source. It preserves full keys, missing slots, original labels
and modeled availability; the caller selects the first evaluation release.
The new snapshot has local ordinals, the slice's calendar span and cutoff,
and no original calendar file-byte digest. Its ordinary replay v1 identity
does not contain observations outside the slice. See [validation](validation.md)
for how training and testing use independent slices.

## Completed minute bars

For [chronological validation](intraday-validation.md), `Scheduled` reads a
clock entry by release number. `Slice` copies an inclusive range into an
independent owner. Supply the first evaluation in source coordinates.
Sequence numbers restart at one. The slice v1 digest frames
`market-replay-minute-slice-v1`, then the ordinary minute payload starting
with series count, adding session day and phase image before each label.
It excludes the parent digest and unselected calendar and observations.

Import the same projects and choose [`Market.Replay.Intraday`](api:Market.Replay.Intraday) for memory or
[`Market.Replay.Intraday.SQLite.Capture`](api:Market.Replay.Intraday.SQLite.Capture) for storage. This is a separate
clock, not a new input to daily strategies. Both use [`Market.Replay.Series_List`](api:Market.Replay.Series_List),
exceptions, phases and missing policies. Supply distinct full `1Min` keys;
`asof` is a symbol-mapping date, not a revision filter. No daily, mixed,
duplicate or empty selection is accepted. The original daily API remains
`1Day` only.

Use [`Market.Collection.Intraday.Create`](api:Market.Collection.Intraday.Create) or [`Market.Collection.Intraday.Calendars.Decode`](api:Market.Collection.Intraday.Calendars.Decode)
for a [v2 schedule](incremental-collection.md). `Scope` takes inclusive
`First`, `Evaluation_Start`, `Last` in that order, then `Lag` in whole seconds
(0 through 604800), `Availability_Cutoff` and `Missing`. All three labels must
be scheduled whole minutes. Times are canonical UTC `YYYY-MM-DDTHH:MM:SSZ`
from 1901 through 2399. A label T covers `[T,T+60 seconds)` and becomes
available at T + 60 seconds + Lag. Equality at the cutoff is admitted. Even
an absent final bar must have a representable release by then; otherwise no
bars are read. This simulation does not establish publication times and the
source may include later revisions.

One `Advance` delivers all slots at one scheduled minute. `Information`
provides `Sequence` from one, `Day` (the original session date even past
midnight), `Interval_Index` (one-based across the whole calendar), `Label`,
`Available_At` and `Stage`. The first evaluation **label**, not the release
time, ends warm-up without resetting state. Adjacent intervals retain their
own identities. No breaks, weekends, offsets or market hours are inferred:
only supplied half-open UTC intervals produce events. `Require_Complete`
rejects any absent slot; `Allow_Missing` keeps every release, even when no
key is present. See the [compiled minute example](example-minute-replay.md)
for an SMA that skips absent slots. Pass a fresh or explicitly reset session
to the separate [minute strategy runner](intraday-strategies.md) to validate
targets. Its callback sees only the current batch, not the snapshot or cursor.
It preserves this clock without applying the delay again.
For [minute fills](intraday-backtest.md), give the simulator the admitted
snapshot instead. Its opening cursor uses these same labels, never a second
calendar. An opening exactly at availability is too early for that decision.
The [minute portfolio](intraday-portfolio.md) consumes the same snapshot;
it can fill at an opening before that observation's close becomes a mark.

The owner can inspect `Totals` or `By_Series` for releases, expected slots,
present and missing counts, `Key_At` and `Digest`. Give consumers only a
session or batch. The cursor, retention, errors and concurrency rules below
apply to both clocks; the minute session exposes neither final counts nor
future observations. Use `Totals (Input).Releases` for the minute count.

Memory sources must return the first requested number of exact rows, or all
remaining rows if fewer, for each inclusive key/range query. As with daily
admission the source must be consistent and propagate visitor exceptions.
SQLite uses one read-only transaction as described below. Both read each
selected half-open UTC interval separately. At one-second precision the
initial inclusive query bounds are `max(First, interval open)` and
`min(Last, interval close minus one second)`. The read therefore includes
seconds after an internal interval's last scheduled minute, but never reads
in a break, before `First`, or strictly after the inclusive `Last` label.
Only scheduled whole minutes can produce releases. After a full page ending
before the query upper bound, the next query starts at the last returned
timestamp plus **one second**, even when all scheduled slots in that interval
have been accounted for. A short page or a row at the query upper bound ends
the scan. Out-of-range, off-grid, mis-keyed, unordered, duplicate or excess
rows fail admission. No callback or database is needed for delivery, reset or
finalization.

`Bounds` can lower the maxima: 32 series, 16,384 intervals including outside
scope, 100,000 releases, 1,000,000 logical slots, 1,000,000 admitted bars
and 16,384 rows per page. Sizes are checked before allocating the timeline
and slot map. Missing slots use a zero index, not a bar. Storage grows with
releases, slots and actual rows. Admission after key sorting is linear in
intervals, slots and returned rows plus source costs. Delivery costs one
pass over the keys; resetting a cursor takes constant work.

### Minute identity and golden vector

Use the daily `N:value` framing defined below, including unsigned decimal
counts, ASCII bytes, no separators or line endings. Hash the following fields
in order with SHA-256, rendered as lowercase hexadecimal:

1. `market-replay-minute-v1`, First, Evaluation_Start, Last, Lag,
   Availability_Cutoff and `complete` or `allow-missing`.
2. Calendar ID, timezone, inclusive from and through dates, lowercase SHA-256
   of exact calendar bytes (empty field for a constructed schedule), interval
   count, then session date, UTC open and exclusive close for every interval
   in calendar order, even outside scope.
3. Key count, then each key's seven wire fields in daily v1 order.
4. Release count, then for each release: sequence, full interval ordinal,
   UTC label, availability and one field per sorted key (empty for absence,
   exact `Market.Bars.To_CSV` otherwise). Day and phase follow from the
   interval and evaluation boundary. No path, insertion order, caller key
   order, page size, resource ceilings or playback speed enters the encoding.

Golden input: `2024-01-02`, `14:30` through `14:36`, evaluation from `14:33`,
lag 120, cutoff `14:39`, all UTC at second zero, `allow-missing`. Use these
exact calendar bytes without a trailing newline:

`{"schema_version":2,"calendar_id":"demo","timezone":"America/New_York","from_date":"2024-01-02","through_date":"2024-01-02","sessions":[{"date":"2024-01-02","intervals":[{"open_utc":"2024-01-02T14:30:00Z","close_utc":"2024-01-02T14:40:00Z"}]}]}`

Keys are `synthetic`, A or B, `synthetic`, `raw`, `1Min`, `USD`, `2024-01-02`.
Both have a 14:31 bar with open and close 51.12345678; A at 14:34 has
50.12345678 and B at 14:36 has 65.12345678. Each high is open plus 1.00000001,
low is open minus 0.00000001 and volume is 0.00000001. All other slots are
absent. The seven batches (four present bars, ten absent slots) hash to
`55f2e8bf181c9bc27c42b5961f9aa55fd1eb37afa7b4ddffc32a5cec56ae3f4e`.

## Daily admission and availability

Supply one or more explicit [`Market.Storage.Series`](api:Market.Storage.Series) keys: provider, symbol,
feed, adjustment, timeframe, currency and `asof` mapping date. Only `1Day` is
accepted: `Admit` rejects any other timeframe with `Invalid_Request`
(`invalid_daily_series`). Even keys with the same symbol remain separate. No values are
selected for you. `asof` is a mapping date, **not** a point-in-time data vintage.

Supply a validated [`Market.Collection.Session_Calendar`](api:Market.Collection.Session_Calendar), for example the
`Calendar` field returned by [`Market.Collection.Calendars.Decode`](api:Market.Collection.Calendars.Decode) or
`Read_Private`, and a `Scope` with inclusive replay start/end dates, evaluation
start and canonical UTC availability cutoff. The three dates are ordered and
within declared calendar coverage. Replay uses the calendar's **explicit**
`Eligible_UTC` as modeled availability, not the bar label, retrieval/import
time or the wall clock. Eligibility is an operator-supplied simulation
assumption, not evidence of actual historical availability. No schedules,
holidays, early closes or DST offsets are inferred. If any requested release is
later than the cutoff, admission fails even if its bar is missing.

`Admit` accepts a synchronous bounded source callback. It requests the entire
inclusive UTC-day interval, not just first/last scheduled labels; a row on a
closed day or with any nonmatching label is rejected. `Bar` construction
enforces exact validated OHLCV and canonical UTC labels. Admission verifies the
actual full key, the identity fields carried by the bar, strict chronological
order, scope, calendar and bounds. Source callbacks must return all matching
rows up to the requested limit, preserve a consistent view across series and
propagate any visitor exception. Admission pulls at most the lesser of the
remaining aggregate and per-series budgets plus one per query, rejecting on
overflow rather than truncating. A stable source is the caller's responsibility
unless using the SQLite adapter. Failures publish no partial snapshot. An
admitted snapshot cannot be overwritten.

- `Require_Complete` (default) rejects any expected session missing from any
  selected key. A span with no scheduled sessions has vacuous coverage but is
  still checked for off-calendar rows.
- `Allow_Missing` emits every scheduled release; each slot says whether that
  exact key was present. An all-absent release advances time but delivers no
  bar. Missing bars are never filled, interpolated or carried forward. Coverage
  is relative to the supplied calendar and keys, not evidence of a provider
  defect or of point-in-time accuracy.

## Clock, events, and indicator integration

Trusted drivers with the admitted snapshot can inspect `Series_Count`,
`Key_At`, `Release_Count` and `Scheduled_Session` before initializing a
consumer; these expose only selected identities and exact scoped calendar
metadata. The snapshot's owner can also read any admitted bar, released or
not, with `Visit_Observation`, and copy an interval with `Slice`, as the
validation drivers do for training and testing windows. A strategy does not
receive the snapshot or these additional capabilities.

An `aliased Snapshot` owns the immutable input. `Initialize (Input'Access)`
returns a limited session borrowing it; the snapshot must outlive its
sessions. `Current` is a discriminated release value with no time before the
first advance. `Advance` publishes the entire batch of observations at one
modeled release and moves the cursor to it. Daily v1 calendars enforce
strictly increasing eligibility across dates: this is one release per
scheduled session, not one decision per symbol. Slots use lexicographic ASCII
order of the seven wire fields listed above; neither reader order nor task
timing affects delivery. The stable slot index identifies a full key. A
completed-bar event consists of `Key_At`, `Observation` (including the
original label via [`Market.Bars.Timestamp`](api:Market.Bars.Timestamp)) and
`Information.Available_At`. Availability lives on the release envelope; future
event kinds can reuse that batching and clock contract without treating
non-bars as bars. No other event kinds are currently supported.

`Has_Next` reports pending releases. Advancing at EOF raises `End_Of_Replay`;
`Current` remains the last release, or absent if none ever occurred. `Reset`
clears the cursor/clock and restarts sequence numbers at 1 on the next advance;
it does not change the snapshot or consumer-owned state. A `Batch` owns only its
current release and can be copied/retained independently. Invalid slot indices
raise `Constraint_Error`; accessing an absent slot's bar raises
`Absent_Observation`. No peek, future row lookup, or snapshot digest is exposed
on a session. This is an API-level causality boundary, not an Ada sandbox for
callers who also hold the snapshot, a database or a source.

A batch before `Evaluation_Start` is explicitly `Warm_Up`; otherwise it is
`Evaluation`. There is no clock reset or state reset at the boundary. The
separate [strategy runner](strategies.md) rejects warm-up targets and invokes
strategies once per complete batch. For direct indicator use without the runner,
in an Ada consumer with `Market.Replay` renamed `R` and
[`Market.Indicators.SMA`](api:Market.Indicators.SMA) renamed `SMA`:

```ada
declare
   Run     : R.Session := R.Initialize (Input'Access);
   Batch   : R.Batch;
   Average : array (1 .. R.Max_Series) of SMA.State;
begin
   for State of Average loop
      SMA.Initialize (State, Period => 20);
   end loop;
   while R.Has_Next (Run) loop
      R.Advance (Run, Batch);
      for Slot in 1 .. R.Series_Count (Batch) loop
         if R.Available (Batch, Slot) then
            SMA.Update (Average (Slot), R.Observation (Batch, Slot));
         end if;
      end loop;
      -- Current readings now incorporate the whole release. Use
      -- R.Information (Batch).Stage to distinguish warm-up from evaluation.
   end loop;
end;
```

The integration test also uses EMA 50 and RSI 14 and compares all three with
direct incremental processing. See [indicator semantics](indicators.md).

## SQLite capture

Pass a trusted private existing database to [`Market.Replay.SQLite.Capture`](api:Market.Replay.SQLite.Capture).
The adapter uses ordinary [read-only v1 admission](storage.md) and a single
`BEGIN DEFERRED` read transaction, not a new connection per series. With DELETE
journaling the first selected-series read establishes the snapshot; a
compatible external writer can prepare changes but cannot commit while the
shared lock is held. No row callback reenters the database. Statements finalize
before the scope ends, and both the transaction and connection are gone before
the snapshot is published. Failure unwinds and closes the read transaction;
existing busy handling applies without retries. Capture never writes the DB.
This does not change the schema or existing terminal statement snapshots.

## Replay content identity (v1)

`Digest (Snapshot)` calculates lowercase SHA-256 incrementally, without
materializing the byte stream. Every field is `N:value`, where `N` is the byte
length in unsigned ASCII decimal (no padding, sign, or leading zeros, except
`0`), `:` is literal and exactly `N` bytes follow, with no delimiter. Counts
are field values written in the same unsigned decimal syntax. Fields, in order:

1. `market-replay-v1`, replay start, evaluation start, replay end, cutoff, and
`complete` or `allow-missing`. 2. Calendar identity, timezone, first and last
coverage dates, lowercase exact-byte decoder SHA-256 (empty field only for
`Create_Calendar` values without source bytes), calendar session count, then
day, label and eligibility fields for every calendar session in order,
including outside the replay interval. 3. Count of selected keys followed by
the seven fields of each key in canonical order, using
[`Market.Bars.Image`](api:Market.Bars.Image) for enumerations. 4. Count of
scheduled releases, then one field per slot (canonical key order) for each
scheduled release in order. It is empty for an absent bar or the exact
[`Market.Bars.To_CSV`](api:Market.Bars.To_CSV) v1 row without a newline for a
present bar. Modeled availability is committed by the calendar release fields
in step 2.

Admission computes the digest once from the complete snapshot. Reading it
after admission does not traverse observations again. The digest is
unaffected by file location, insertion order, input key order,
consumer pacing, and differences in admission ceilings that admit the same
content. Calendar byte changes (even formatting) are significant for decoded
calendars. This is not a provider provenance hash, proof of acquisition vintage,
or a guarantee that the stored content was knowable at that time.

## Bounds and lifetime

| Ceiling | Limit |
| --- | --- |
| Selected complete keys | 32 |
| Calendar sessions (including outside scope) | 4,096 |
| Admitted bars per key | 4,096 |
| Total admitted bars | 131,072 |
| Present events per batch | 32 |

Callers can lower each ceiling. A snapshot keeps a copy of the bounded calendar,
one vector of original bars and a 32-bit index per scheduled release/key pair
(up to 512 KiB); an absent slot uses index zero, not a bar. The vector's reserved
capacity is bounded by the lesser of the aggregate limit and scheduled slots
subject to the per-series limit. For pinned x86-64 GNAT, conservatively budget
256 bytes per admitted bar including its vector slot, heap object, symbol and
allocator overhead (32 MiB), plus under 1 MiB for calendar, index, keys and
scratch payload. SQLite, decoder, caller-owned inputs, allocator retention and
runtime baseline add separate overhead. See [measured peak RSS](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/REPLAY-001.md).

EOF retains the snapshot for reset/reuse; scope exit finalizes it and frees its
memory. Multiple sessions may share the same immutable input with independent
cursors. Finish admission and safely publish the snapshot before sharing it;
serialize access to any one session or batch. No concurrent finalization/use.
There are no workers, per-event database reads or unbounded queues. For `K`
keys, `C` calendar entries, `D` scheduled releases and `N` rows, in-memory
admission is `O(K² + C + K*D + N)` (bounded insertion sort and linear merge per
series); SQLite adds indexed seeks, row reconstruction and I/O. Digest is
`O(C + K*D + N)` with bounded field widths. Per-batch work is `O(K)` and its
payload never exceeds 32 bars. No machine-specific timing threshold is enforced.

## Limitations

Causal replay alone does not eliminate historical revision bias, survivorship
bias, inaccurate availability assumptions, or incomplete calendar coverage.
The replay library itself does not run strategies, model openings, orders,
fills or portfolio state, or support quotes, trades or live
events. The separate [backtest](backtest.md) adds modeled openings strictly
after the decision release, without changing replay's completed-bar clock.