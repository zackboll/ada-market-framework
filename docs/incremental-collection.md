# Incremental historical collection

This workflow is daily-only. [Minute collection](intraday-market-data.md)
does not use the daily session planner, eligibility schedule, or service
synchronization. Minute holes are not synchronization targets in this release.

`market-sync` fills missing **eligible daily-bar labels** in an existing SQLite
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
[storage file rules](storage.md#private-files-and-archives). For a wholly
offline example (the symbol and schedule are illustrative):

```sh
umask 077
work=$(mktemp -d "${TMPDIR:-/tmp}/market-plan.XXXXXX")
cp examples/sync-config.json examples/sync-sessions.json "$work/"
./build/bin/market-storage init --db "$work/bars.db"
./build/bin/market-sync plan --db "$work/bars.db" --config "$work/sync-config.json"
```

```text
expected=4
existing=0
missing=4
deferred=0
windows=1
```

The example archive path is a placeholder. For real use, set `archive_directory`
to an absolute private path, supply your actual schedule and symbols, choose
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

## Calendar and configuration v1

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

## Planner and bounds

[`Market.Collection`](https://github.com/zackboll/ada-market-framework/blob/main/sync/planner/market-collection.ads) has no Alpaca,
SQLite, HTTP, or authentication dependency. It consumes `Market.Storage.Database`,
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

If publication succeeded and import was interrupted or failed due to a local
problem, inspect the `run-*` archive locally. Once the problem is resolved,
use the existing offline command and re-plan:

```sh
./build/bin/market-storage import --db "$PRIVATE_DB" --dataset "$VERIFIED_RUN_DIR"
./build/bin/market-sync plan --db "$PRIVATE_DB" --config "$PRIVATE_SYNC_CONFIG"
```

The offline importer does **not** enforce your calendar. Do not use it to
bypass a rejected timestamp or conflict; investigate the schedule, request,
or data first. Completed archives are never deleted automatically. Do not
import `.incomplete-*` directories. Assume one synchronization writer per
database. Stable instrument identity, corporate actions, revisions, scheduling,
multi-symbol requests, and authenticated qualification for this feature are not
covered by the offline implementation and tests.