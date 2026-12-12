# WEB-005A — Historical series availability and automatic range selection

## Baseline and scope

Started from `origin/main` at `73c92fff3d33ff5348f90ca0c9968972400fa06f`
(tree `71dc2409288fb710d29c40f3953acb19a9f2117b`), the merge of WEB-004 PR #15,
on `feature/web-005a-series-availability`. The final commit/tree and hosted
checks are recorded on the delivery PR. Compiler, dependencies, schema v1,
and frontend toolchain pins are unchanged.

The operator reported successful normalized import of twelve historical
observations across three symbols, repeat import without duplicates, restoration
of the export-disabled policy, and historical candlestick and volume rendering.
That is operator-reported acceptance, not independently reproduced qualification.
The previously accepted exact-build VM qualification exception and shared
administrative identity limitation remain unchanged. No installed service,
authorization policy, credentials, production data, or private captures were
used or changed for this task.

## Implementation

- `Market.Storage.Bounded_Reader.Availability` takes a complete `Series` and
  row limit, and returns `Series_Availability` with exact `Bar_Statistics` and
  optional inclusive whole-UTC-day boundaries. The legacy `Database` operations,
  including range-specific `Statistics`, retain their contracts.
- SQLite uses one statement with bound full-key values and limit. The aggregate
  gives `count(*)`, `min(timestamp)`, and `max(timestamp)`. On overflow, the
  reverse timestamp scan reads through the first excluded observation. An
  ascending seek finds the first label strictly after the excluded UTC day;
  if none exists, there is no bounded range ending on the last stored day.
  Otherwise the range extends from midnight of the first included day to
  `23:59:59Z` of the last day. No financial values or observation arrays enter
  Ada for this operation. The exact count can visit all selected index entries.
- `GET /api/v1/history/availability` reuses the authenticated historical worker,
  full identity validation, and loopback checks. It returns an exact decimal
  count string, the stored UTC extent, and the recommendation or null for the
  1,000-row limit. Unknown valid daily keys return zero with null metadata.
  The server and client cap replies at 4 KiB; [the compact size proof](../historical-api.md#errors-and-resource-bounds)
  budgets 400 bytes even for a 19-digit count and maximum-width daily identity.
- Only explicit daily series selection or retry requests availability. The
  current reply sets dates and starts a bars request unless the series is empty,
  no recommendation fits, or the operator edited the dates. A selection change,
  date edit, Lock, current HTTP 401, or navigation prevents obsolete requests
  from restoring state or starting a follow-up query. The token remains in page
  memory. Presets fill editable UTC query dates; viewport actions make no requests.
  Exact decimals still reach the inspector unchanged.

## Query plan and snapshot evidence

The HTTP suite verifies `EXPLAIN QUERY PLAN` for the availability statement on
SQLite 3.46.1. In order, its three `bars` accesses are:

| Read | Plan |
| --- | --- |
| Exact count/min/max | Full seven-field equality search using covering `sqlite_autoindex_bars_1` |
| First included label | Same covering index with all seven equality terms and `timestamp>?` |
| First excluded label (`DESC`, `LIMIT 1 OFFSET ?8`) | Same covering index with all seven equality terms |

No temporary B-tree or schema changes. A test-only interposer pauses the actual
worker during the availability statement while a compatible external writer
attempts to commit. In DELETE journal mode the commit is blocked until the
reader finishes. The in-flight response has the old count, extent and range;
the next response has the newly committed state. A later bars request for the
old range can exceed the limit and returns `result_limit`, not partial success.
The interposer also verifies one worker-owned read-only connection, one active
plus four pending requests, and no outbound connections. Tests compare database
bytes and directory inventory for read-only scenarios.

## Local qualification

Debian 13, Alire 2.1.1, `gnat_native=14.2.1`, `gprbuild=25.0.1`, SQLite 3.46.1,
Node.js 22.23.5, npm 10.9.9, and Playwright 1.65.2. All checks below passed
with invented data, invented tokens and temporary private databases:

```sh
make test
make demo
alr build
alr exec -- make test
TZ=America/New_York alr exec -- make test-alpaca
alr exec -- make test-storage
TZ=America/New_York alr exec -- make test-sync
alr exec -- make test-web
alr exec -- make test-https
alr exec -- make test-filesystem
alr exec -- make test-data-access
alr exec -- make test-export-import
alr exec -- make test-history-web
TEST_FIREFOX=1 alr exec -- make test-frontend
TEST_FIREFOX=1 alr exec -- make test-history-terminal
git diff --check
```

The historical HTTP suite has ten tests, including sparse histories, full
identity isolation, exact and over-limit counts, crowded boundary days, and
busy, malformed, unauthorized, unsupported and overloaded conditions. The
20 TypeScript unit cases include exact count and extent decoding, leap dates,
and cancellation. The embedded terminal passed two synthetic and four historic
Playwright cases per browser (Chromium and Firefox). The historical suite
covers old dates loading immediately, exact values and plot panes, query
presets, manual edits, no viewport requests, delayed availability and bars,
Lock during availability, 401, reload and navigation, empty and busy databases,
service failure, no token persistence, and unchanged DB bytes. The existing CI
targets run these suites with pinned Chromium and publish invented screenshots.

[Updated invented-data screenshot](../images/web-005a-history-terminal.png).
See the [API](../historical-api.md), [terminal](../historical-terminal.md), and
[storage](../storage.md) guides for the operator contract.

## Remaining limits

Availability describes SQLite contents, not provider coverage, exchange-session
completeness or point-in-time availability. The chart remains daily and rejects
two timestamps on a single UTC day instead of combining or discarding either.
A month/year query can exceed 1,000 observations. The worker's exact count is
not constant time; a browser deadline or cancellation cannot interrupt a query
already executing in SQLite. Availability and bars are separate snapshots.

Disposition: `READY_FOR_INDEPENDENT_REVIEW`.