# Incremental historical collection

This guide finds the observations that a database lacks and collects them within bounds. For the whole
path from collection to research see [operating local services](operations.md).

The direct CLI accepts daily configuration and calendar schema 1, or minute
configuration and calendar schema 2. Never mix versions. The installed service,
its exports and the graphical synchronization workflow remain daily-only.

`market-sync` fills missing **eligible labels** in an existing SQLite
database. Coverage is relative to a local operator-supplied calendar and an
exact series key. It does not establish complete exchange data, final bars, or
point-in-time backtest correctness. Eligibility is only a scheduling gate.

The [synchronization terminal](https://github.com/zackboll/ada-market-framework/blob/main/docs/synchronization-terminal.md) uses the same v1
calendar decoder and planner but confirms immutable, service-compatible batches.
Unlike the direct CLI documented below, it uses typed local IPC and does not
load provider credentials or replan its confirmed scope.

## Offline plan, then local synchronization

Build with Alire as in the [README](https://github.com/zackboll/ada-market-framework/blob/main/README.md#build-with-alire-recommended).
Use a trusted, owner-only local directory outside every Git worktree for the
database, config, calendar, and run archives. Follow the
[storage file rules](storage.md#private-files-and-archives). The programs check
the database and archive directory, but not where the config and calendar are. For a wholly
offline example (the symbol and schedule are illustrative):

```sh
umask 077
work=$(mktemp -d "${TMPDIR:-/tmp}/market-plan.XXXXXX")
cp examples/sync-config.json examples/sync-sessions.json "$work/"
./build/bin/market-storage init --db "$work/bars.db"
./build/bin/market-sync plan --db "$work/bars.db" --config "$work/sync-config.json"
```

The daily fixture reports `expected=4`, `existing=0`, `missing=4`,
`deferred=0` and `windows=1`.

The example archive path is a placeholder. For real use, set `archive_directory`
to an absolute private path. `sync` creates a missing directory with mode `0700`,
but does not check the mode of an existing one, so check that it is private. Supply your actual schedule and symbols, choose
explicit bounds and a fixed mapping date, and run `plan` against your intended
database. `--details` adds calendar metadata, window endpoints, and full series
keys; treat this output as private. A missing database is an error: `plan` does
not initialize, write, check credentials, or invoke the network transport.

After inspecting the plan, load `APCA_API_KEY_ID` and `APCA_API_SECRET_KEY`
through your local secret mechanism, not the config or command line. Use the
same SIP access and TLS policies as [the existing collector](https://github.com/zackboll/ada-market-framework/blob/main/README.md#collect-alpaca-historical-daily-bars).
Run locally with your reviewed configuration:

```sh
./build/bin/market-sync sync --db "$PRIVATE_DB" --config "$PRIVATE_SYNC_CONFIG"
```

`sync` replans from the database; it does not execute a saved plan. It needs no
credentials when there are no eligible gaps. Routine output contains aggregate
counts and fixed failure categories, not prices, raw bodies, credentials,
symbols or private paths. Exit codes (`market-sync --help`):

| Code | Meaning |
| --- | --- |
| 0 | Plan produced, or synchronization completed all eligible gaps |
| 1 | Failed (including invalid input/bounds, storage, collection, import, or elapsed budget) |
| 2 | Invalid command-line syntax |
| 3 | Sync did not need collection; deferred observations may still exist |
| 4 | Sync processed the planned windows, but eligible gaps remain |

## Minute workflow (v2)

Use [the synthetic config](https://github.com/zackboll/ada-market-framework/blob/main/examples/sync-minute-config.json)
and [its calendar](https://github.com/zackboll/ada-market-framework/blob/main/examples/sync-minute-sessions.json)
with the private database initialized above. Only three invented sessions are
listed; this is not an exchange schedule. Plan without provider access:

```sh
cp examples/sync-minute-*.json "$work/"
./build/bin/market-sync plan --db "$work/bars.db" --config "$work/sync-minute-config.json" --details
```

On an empty database after the last release, expect `scheduled=1470`,
`eligible=1470`, `existing=0`, `missing=1470`, `deferred=0` and `windows=6`.
Details include calendar ID, timezone, exact input-byte SHA-256, UTC snapshot,
eligibility delay, full series identities and inclusive window labels and
counts. For direct collection the same `sync` command and exit codes apply.
Never send this invented schedule to the provider. Set the archive destination
and review your actual calendar, entitlement and bounds before any acquisition.

All example fields are mandatory; unknown and duplicate fields are errors.
Use a 16 KiB or smaller config. As in v1 the calendar reference is absolute or
relative to the config, and the archive path must be absolute. In v2 use
nonempty path components of at most 255 bytes without `.` or `..` components.
Keep secrets out of both files. `series` is exactly Alpaca `alpaca`, `sip`,
`raw`, `1Min`, `USD`, fixed `asof` date and `asc`. Neither a daily row at the
same instant nor another mapping date satisfies a missing minute.

The 2 MiB maximum calendar uses the same ID, timezone and inclusive exchange-date
coverage fields as v1. Use canonical dates (1901–2399) and ordered `sessions`.
Each `date` has a nonempty `intervals` list. `open_utc` is inclusive and on
that date; `close_utc` is exclusive, later, and at most 24 hours after open.
Use whole-minute `YYYY-MM-DDTHH:MM:00Z` boundaries. Intervals must be globally
chronological and disjoint. Adjacent intervals still split requests. Supply
explicit UTC offsets through your choice of boundaries across DST; there is no
timezone lookup. List authorized extended hours separately, omit breaks and
holidays, or supply an empty sessions array for a fully closed span. No weekday
or session length is assumed. The example winter 14:30–21:00 session gives 390
labels; the July 13:30–17:00 early close gives 210.

A label T represents the minute starting at T. Eligibility begins at T plus
60 seconds plus `eligibility_delay_seconds` (0–604800, inclusive). The planner
uses one injected UTC snapshot. Every scheduled label is eligible or deferred,
even when already stored. Every eligible label is existing or missing. For
14:30–14:40, snapshot 14:39 and a 120-second delay, only 14:30 through 14:36
are eligible. Existing 14:31 and 14:34 split the three gaps; stored 14:38 is
still deferred. Actual acquisition start must also satisfy the latest release
in the window. Time advancing never expands the plan. Retrieval time and
[historical publication or correction](intraday-market-data.md) are distinct.

[`Market.Collection.Intraday.Covers`](api:Market.Collection.Intraday.Covers) returns false for malformed, impossible
or reversed dates. `Interval_At` copies a span by its one-based ordinal in
the full calendar. [Minute replay](replay.md) traverses those spans, **not**
the gap plan, and uses the same checked completion-plus-delay calculation
as the planner. Replay rejects a late final release instead of deferring it.

| v2 bound | Positive maximum or admission rule |
| --- | --- |
| `max_calendar_sessions`, `max_calendar_intervals` | 4096 sessions, 16384 intervals across the entire calendar |
| `max_symbols`, `max_planned_minutes` | 100 distinct symbols; 10000000 scheduled minutes including deferred across symbols |
| `max_windows` | 10000; the plan must also fit at least one HTTP attempt per window |
| `max_minutes_per_window` | 1440 and no more than either `max_bars` or `page_limit` times `max_pages` |
| `max_query_rows` | 16384 per indexed call; use a few hundred or more for dense history |

The HTTP limits below also apply to v2. Page capacity checks do not guarantee
success: short pages with distinct continuation tokens, retries or the elapsed
deadline can exhaust a budget. Even the minimum start spacing between windows
must fit strictly inside the synchronization timeout. Release instants must be
representable through year 2399. Planning rejects an oversized result before any
collection. [`Market.Collection.Intraday.Build`](api:Market.Collection.Intraday.Build) streams timestamps with constant
scan workspace, retaining only bounded intervals, series totals and windows.
It partitions missing runs at existing minutes and every interval boundary,
not at query page boundaries. Daily limits and daily output are unchanged.

`sync` adds `completed_archives`, `imported_datasets`, `empty_archives`,
`http_attempts`, `new_bars`, `remaining` and `disposition`. A missing minute
may have no qualifying trades. Sparse or empty archives do not close gaps;
only verified stored observations count. No filling, feed substitution or
negative cache is used. Exit 4 means unresolved, not necessarily an error at
the provider. A later explicit `sync` replans from committed rows. Follow the
recovery procedure below for interrupted imports, conflicts or `remaining=unknown`.

## Daily calendar and configuration v1

The [example calendar](https://github.com/zackboll/ada-market-framework/blob/main/examples/sync-sessions.json) is strict JSON, up to
512 KiB. It declares `schema_version: 1`, `calendar_id`, `timezone`, inclusive
`from_date` / `through_date`, and an ordered `sessions` array. ID and timezone
are 1–64 ASCII letters, digits, `/_.+-` characters; use a meaningful versioned
identifier and a zone such as `America/New_York`. The timezone is metadata:
the program does not consult a timezone database or verify offset transitions.
Each session has exactly these fields:

| Field | Meaning |
| --- | --- |
| `date` | Exchange session date, `YYYY-MM-DD` |
| `label_utc` | Canonical expected label, `YYYY-MM-DDTHH:MM:SSZ`, on that UTC date |
| `eligible_utc` | Earliest collection instant, same UTC syntax, strictly later than the label |

Dates and eligibility instants must be strictly increasing; date and label
must agree and fall in the declared span. Use the real schedule to compute
`eligible_utc`, e.g. UTC close plus your chosen delay, accounting for shorter
sessions and DST. Delay is already applied by the operator, not inferred or
added by the executable. US Eastern midnight labels can be `05:00Z` in winter
and `04:00Z` in summer. Omit holidays and closed days; the program never uses
weekdays as a proxy. Empty session lists can represent fully closed spans.
The declared span is an operator assertion: omitted trading sessions cannot
be detected by this tool. Calendar files have no automatic refresh or external
lookup. Keep the calendar and configuration unchanged while a command runs.

The [example configuration](https://github.com/zackboll/ada-market-framework/blob/main/examples/sync-config.json) shows every required
field. The config is at most 16 KiB, has no credentials, and rejects duplicate
or unknown fields, unsupported versions, and duplicate symbols. Calendar
references are absolute or relative to the config's directory. The configured
date interval must lie within the calendar's declared span. The initial
profile is US-listed stocks/ETFs with Alpaca `1Day` / `sip` / `raw` / `USD` /
`asc` and a fixed `asof` date. Changing `asof`, provider, symbol, feed,
adjustment, timeframe, or currency selects a different series. The mapping
date is not an availability or retrieval date and never advances automatically.

## Daily planner and shared acquisition bounds

[`Market.Collection`](https://github.com/zackboll/ada-market-framework/blob/main/sync/planner/market-collection.ads) has no Alpaca,
SQLite, HTTP, or authentication dependency. It consumes [`Market.Storage.Database`](api:Market.Storage.Database),
the calendar, full series keys, and an injected UTC snapshot. `expected` means
eligible; `existing` and `missing` partition that count. `deferred` counts
sessions after the snapshot separately, even if a bar is already stored.
The planner queries actual timestamps, ignores off-calendar rows for coverage,
and groups adjacent missing entries in the expected-session sequence. A
holiday between two missing trading sessions does not split their window.
Covered sessions and the configured max sessions per window split windows.
The terminal additionally splits before a window exceeds 366 inclusive
Gregorian days, regardless of session density. This does not change the
offline CLI's configured session-based partitioning.
Series sort by symbol and remaining key fields; windows within a series sort
chronologically. Each request has one symbol and inclusive first/last labels.

| Bound | Maximum or behavior |
| --- | --- |
| `max_calendar_sessions`, `max_symbols`, `max_windows` | 4,096, 100, 1,000 respectively; exceeding a bound rejects the plan before collection |
| `max_sessions_per_window` | 4,096, also limited by `max_bars` and `page_limit × max_pages`; long missing sequences are split |
| Storage rows scanned | 16,384 per series/range query, including unrelated labels in that query's interval; exceeding this fails planning or rechecking |
| `max_http_attempts` | Up to 10,000 total; every transport attempt, including retries and continuation pages, consumes one |
| `sync_timeout_seconds` | Up to 3,600 monotonic seconds starting before the fresh coverage plan, after config load and DB open |
| Per collector run | Existing bounds, including 20 pages, 10,000 bars, 1 MiB per response page, 3 attempts per page, 10 s per attempt, 120 s per run |
| `page_limit` | 1 to 10,000 bars asked for in one request |
| Request spacing | Configured start-to-start minimum (0–120,000 ms) across pages, retries, **and** windows |

[`Alpaca.Sync`](https://github.com/zackboll/ada-market-framework/blob/main/sync/alpaca/alpaca-sync.ads) reuses `Alpaca.Requests` and
`Alpaca.Collector`. The earlier of the collector and sync deadlines clips
waits and transport timeouts. Retry/backoff and provider hints remain those of
the collector; there is no extra sync retry loop. Local work uses cooperative
deadline checks; a filesystem call or SQLite transaction already in flight
cannot be interrupted by this deadline and can overrun it. A commit is not
undone if it finishes late. SQLite's existing busy timeout still applies.

## Partial completion, recovery, and limitations

Each completed collection publishes its original raw pages, normalized CSV,
and manifest before calling `Alpaca.Storage_Import`. The importer verifies the
archive, then the adapter checks its request and exact expected timestamps
before SQLite begins writing. An in-range but off-calendar timestamp rejects
the entire import. A response that fails the collector's own validation (such
as a timestamp outside the request endpoints or broken pagination) does not
produce a completed archive. An empty but otherwise valid collection preserves
a zero-row archive and writes nothing. A valid short response imports actual
bars only. No window is collected again in the same sync, even if some bars
remain missing.

After an archive is published, the adapter rechecks that window in the DB. A
failure stops further collection and retains prior commits, all completed
archives, and aggregate progress; if coverage cannot be rechecked there is no
assertion that the remaining count is known. Storage retains identical bars,
deduplicates repeated imports, and rolls back a conflicting dataset as a unit.
No write transaction spans a network request.

If `sync` was killed, lost power, or stopped because of a local problem, solve
that problem and run it again:

```sh
./build/bin/market-sync plan --db "$PRIVATE_DB" --config "$PRIVATE_SYNC_CONFIG"
./build/bin/market-sync sync --db "$PRIVATE_DB" --config "$PRIVATE_SYNC_CONFIG"
```

The new plan contains only what the database still lacks. Do **not** import the
`run-*` archive that an interrupted `sync` left behind. It was published before
the adapter compared it with the planned request, limits, symbol, window,
calendar and, for minutes, completion time, so that result is unknown.
`market-storage import` verifies the archive itself and does none of these checks.
An intact archive with plausible timestamps is therefore not enough. The same
holds for a rejected timestamp or a conflict: investigate the schedule, request,
or data first. The [operations guide](operations.md#an-archive-that-was-not-imported)
explains each case. Completed archives are never deleted automatically. Do not
import `.incomplete-*` directories. Assume one synchronization writer per
database. Stable instrument identity, corporate actions, revisions, scheduling,
multi-symbol requests, and authenticated qualification for this feature are not
covered by the offline implementation and tests.

## Compiled offline minute example

`alr -n exec -- make test-examples-storage` builds this separate Ada consumer
of the storage and collection projects. It seeds one synthetic observation,
constructs a calendar and inspects the two gaps at a fixed snapshot.

```ada
--  SPDX-License-Identifier: Apache-2.0

--  Offline example_minute_plan DATABASE; supply a new private database.
--  See docs/incremental-collection.md. Exit 0 on success; errors propagate.

with Ada.Command_Line;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Bars;
with Market.Collection.Intraday;
with Market.Fixtures;
with Market.Storage.SQLite;

procedure Example_Minute_Plan is
   DB : Market.Storage.SQLite.Connection;
   Day : constant String := "2024-01-02";
   Targets : Market.Collection.Series_Lists.Vector;
   Intervals : Market.Collection.Intraday.Interval_Lists.Vector;
   Rows : Market.Fixtures.Bar_Vectors.Vector;
   Metadata : constant Market.Storage.Dataset_Metadata :=
     (Market.Bars.Synthetic, To_Unbounded_String ("invented"), To_Unbounded_String ("example"),
      To_Unbounded_String ("example"), 1, To_Unbounded_String (Day & "T15:00:00Z"),
      To_Unbounded_String (Day & "T15:00:00Z"), 1, 1, To_Unbounded_String ("synthetic example"));
begin
   Targets.Append (Market.Storage.Series'
     (Market.Bars.Synthetic, To_Unbounded_String ("SYNTHA"), Market.Bars.Synthetic_Feed, Market.Bars.Raw,
      To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"), To_Unbounded_String (Day)));
   Intervals.Append (Market.Collection.Intraday.Interval'
     (Day, Day & "T14:30:00Z", Day & "T14:40:00Z"));
   DB.Open (Ada.Command_Line.Argument (1), Market.Storage.Initialize);
   Rows.Append (Market.Bars.Create ("SYNTHA", Day & "T14:31:00Z", 1.0, 1.0, 1.0, 1.0, 10.0,
                                   Market.Bars.Synthetic, Market.Bars.Synthetic_Feed, Market.Bars.Raw));
   declare
      Seed : constant Market.Storage.Import_Result := DB.Import_Dataset
        (Metadata, Market.Bars.Synthetic_Feed, Market.Bars.Raw, "1Min", "USD", Day, Rows);
      Calendar : constant Market.Collection.Intraday.Schedule :=
        Market.Collection.Intraday.Create ("example", "America/New_York", Day, Day, Intervals);
      Plan : constant Market.Collection.Intraday.Minute_Plan := Market.Collection.Intraday.Build
        (DB, Calendar, Targets, Day, Day, Day & "T14:39:00Z", Lag => 120, Limits => (others => <>));
   begin
      Ada.Text_IO.Put_Line ("seeded" & Seed.New_Bars'Image & " existing" & Plan.Totals.Existing'Image &
                            " missing" & Plan.Totals.Missing'Image & " deferred" & Plan.Totals.Deferred'Image);
      for Item of Plan.Windows loop
         Ada.Text_IO.Put_Line (Item.First & " through " & Item.Last);
      end loop;
   end;
   DB.Close;
end Example_Minute_Plan;
```

Expected output:

```text
seeded 1 existing 1 missing 6 deferred 3
2024-01-02T14:30:00Z through 2024-01-02T14:30:00Z
2024-01-02T14:32:00Z through 2024-01-02T14:36:00Z
```
