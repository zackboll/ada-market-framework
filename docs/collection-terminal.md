# Ada Collection Terminal

`market-collection-terminal` is an explicit operator-only composition. It
embeds the historical terminal and adds one Ada coordinator for typed local
IPC and normalized import. `market-server`, `market-terminal`,
`market-history-server` and `market-history-terminal` expose no collection
operations; the two historical executables remain read-only and do not link the
IPC client. The new executable does not link provider HTTPS, credentials, or
the service worker. It cannot configure, restart or elevate the service. It
never enables the [one-minute history](historical-terminal.md#one-minute-series)
disclosure of the historical terminal and has no option for it.

The shared [indicator controls](indicator-terminal.md) use only the history
token, even here. Successful imports and synchronization settlement use the
same refresh rules below: automatic loads re-evaluate applied indicators;
manual ranges retain their snapshot until an explicit load. A backfill can
change subsequent values by changing the calculation prefix. Analysis never
triggers collection, plan execution, import or synchronization.

## Build and authorize separately

Use the existing pinned [Ada tools](../README.md#build-with-alire-recommended)
and [frontend tools](frontend.md#debian-13-quick-start). Qualify the exact build
with `alr exec -- make test-collection-terminal`. This is synthetic qualification,
not authorization to deploy, collect, disclose normalized data or permit remote
access. Review [local service trust](data-access.md#trust-and-authority) and the
[operator deployment procedure](deployment/marketdata-service.md) separately.

In an existing owner-only directory outside Git, provision **independent**
256-bit token values using two separate random generations. Bearer tokens are
not provider credentials. For an authorized operator, the startup shape is:

```sh
alr exec -- make build-collection-terminal
( umask 077; set -C; openssl rand -hex 32 > /absolute/private/history-token )
( umask 077; set -C; openssl rand -hex 32 > /absolute/private/collection-token )
./build/bin/market-collection-terminal \
  --db /absolute/private/development.sqlite3 \
  --token-file /absolute/private/history-token \
  --collection-token-file /absolute/private/collection-token --port 8080
```

Files must meet the [existing private-file policy](historical-api.md#provision-and-run).
Startup checks both token files and rejects equal values. The DB must already
exist with storage schema v1. It is labeled **Development database** in the UI;
no path enters the browser. `--socket ABSOLUTE_PATH` is a trusted startup
override for an operator-approved local service (e.g. an isolated fixture). The
default is `/run/marketdata/request.sock`. Keep both destinations, all path
components and permissions stable. No browser field can change them.
An optional `--calendar ABSOLUTE_PRIVATE_PATH` enables the separate
[historical synchronization panel](synchronization-terminal.md). It shares the
same operation admission slot and worker; retire its retained plan before
starting another manual job. Its confirmed batch can collect and import several
exact reviewed windows; the single-request workflow below is unchanged.

Open `http://127.0.0.1:8080/history`. Use the historical token for charts and
the distinct collection token for operations. Neither substitutes for the
other. The shell is public and neither token is stored by the application in
browser storage. **Lock collection** clears only the collection panel; the
historical **Lock** clears both. Navigation and page disposal clear both.
Locking or disconnecting does **not** cancel an admitted job. Browser memory,
extensions, captures, local traffic and malicious or compromised same-UID
processes are outside token isolation guarantees. Do not proxy, tunnel or use
SSH/Tailscale to expose the listener. The accepted shared-development-identity
limitation is not permission for authenticated agent use.

## Collect, then import

1. Separately unlock collection, optionally **Check service and export policy**,
   and enter one or more comma-separated symbols (not limited to SQLite's catalog),
   inclusive UTC start/end label dates and the explicit **Asof mapping date**.
2. **Review collection** shows the exact symbols, dates, destination, fixed
   Alpaca US stock/ETF `1Day`/SIP/raw/USD/ascending profile and limits. Confirm
   explicitly. Asof affects symbol mapping, not the version of historical prices,
   retrieval time, or point-in-time availability. The application does not infer
   the mapping date or change an existing series identity.
3. Monitor the retained job while using historical charts. Elapsed time and
   available verified counts are shown, not fabricated progress percentages.
   Polls read only the coordinator, at 750 ms between settled responses, with
   one in flight, a five-second browser deadline and cancellation on Lock or
   navigation. Polling stops once the current operation settles or a request
   fails. Explicit refresh reads status again; it does not retry anything.
4. Choose **Import completed run** separately. If export is off, the completed
   run is retained. Only an administrator can authorize export; the terminal
   does not attempt to enable it. Once separately authorized, retry only import.
   Busy and other import failures also retain the completed collection. No
   collection is retried, scheduled or subdivided by the terminal. Existing
   service pagination and bounded provider retry policy are unchanged.
5. Successful import refreshes the first page of symbols and, if a symbol is
   selected, the first page of its series. If either catalog request fails,
   the previous catalog remains usable. Editing query dates or explicitly
   loading a chart supersedes any pending refresh without locking the terminal
   or undoing the import. A current history 401 still locks both panels.
6. An uninterrupted refresh checks availability for the same complete series
   identity. Automatic ranges reload the chart; manual dates and any loaded
   chart for those dates stay in place until you explicitly load again.
   If the selected symbol or exact series is absent from its refreshed first
   page, the terminal appends at most one labeled **retained selection** per
   list to the up-to-100 server entries. It does not search subsequent pages,
   change the page count or cursor, or substitute a different identity. Normal
   catalog paging replaces the list and clears its selection as usual.
   Acknowledge and retire the job when finished.

Hard limits: 10 distinct `Market.Bars` symbols, 366 inclusive Gregorian days
within 1901–2399, up to 3,000 normalized observations, 10 provider attempts per
collection and per rolling minute, 120-second service collection deadline.
Administrator limits may be tighter; the service remains authoritative.

## Coordinator and recovery

An Ada protected object holds one job, one operation slot (no pending queue),
and a ledger of up to 128 admitted identifiers and their bounded canonical
requests. Admission with an identical retained ID/request is a read of that job,
not a new collection. A conflicting ID, occupied slot, or retired ID is rejected.
IDs stay reserved after acknowledgement until process exit. A full ledger
rejects new submissions until an intentional restart; it never evicts IDs.
There is no durable exactly-once guarantee. Reloading or leaving the browser
does not clear the server ledger; restarting the terminal does. Startup never
replays requests. Import/acknowledgement name the current submission to prevent
a delayed action from being applied to a different job.

`accepted → collecting → collection_completed | collection_failed |
collection_outcome_unknown`. A completed job can enter `import_accepted →
importing → import_completed | import_failed | awaiting_export_authorization`.
The latter two states allow an explicit import-only retry; a completed import
returns its retained result to duplicate import requests. Acknowledgement is
only possible after the operation settles. A separate explicit service probe
uses the same worker and never polls on ordinary GETs. Availability and export
policy are last-known results, not guarantees of admission or authorization.

An unverified, malformed or lost response is conservatively **outcome unknown**:
the client cannot distinguish all pre-send failures from a reply lost after
admission. Never assume no archive was published. Do not submit again until the
operator reconciles the attempt: wait for service work to settle, ask the
administrator to inspect the approved service's trusted completed-run records
for the corresponding request/time, then decide whether to use separately
authorized operator import tooling or explicitly acknowledge and try again.
After application restart the same manual procedure applies to any unresolved
previous job; the application cannot enforce acknowledgement of a record it no
longer has. If the browser loses an admission response, refresh the current job
instead of resubmitting. No job IDs, request details or observations are
persisted by the browser.

The worker shares no SQLite connection or job lock with HTTP or the historical
reader. After IPC and full normalized export verification, it opens a separate,
short-lived writer on the existing DB. The opaque run ID, fixed profile,
mapping date, requested symbol subset, inclusive UTC label bounds, and counts
must agree with the retained collection. The existing decoder checks exact
normalized digests; the importer uses no fake original manifest. Import is
transactional, exact, idempotent for the same dataset, and rolls back on
conflicting observations. No transaction spans socket I/O. DELETE rollback
journaling and the existing 250 ms SQLite busy policy remain. Readers use
independent statement snapshots. The in-process writer uses the existing
waited-child header check so it does not release the reader's POSIX locks.

The listener retains one reactor, one historical worker, four pending history
requests, 16 connections, the 4 KiB request head and 512-byte target limit.
Operation admission and immutable snapshots run on the reactor; one separate
worker makes at most one IPC exchange at a time with the existing bounded frame
limits. Graceful SIGINT/SIGTERM stops HTTP and drains one already-admitted
collection or import; an unstarted status probe may be dropped. The IPC client
has a 130-second receive deadline (plus bounded connect/send); native filesystem
or SQLite calls are not hard-deadline work. Force-killing the terminal is not a
service cancellation or rollback protocol.

## HTTP v1

Exact paths below are relative to `/api/v1/collection/`. All require exactly
one collection `Authorization: Bearer` header and the exact loopback Host.
If sent, Origin must be same-origin; POST requires exactly one matching Origin.
No queries, CORS, uploads, transfer/content encoding, streaming or `Expect`.
POST requires a single canonical Content-Length and exactly `application/json`,
with 1–2,048 bytes and exact JSON fields. The server closes application response
connections, uses `no-store`, and retains CSP and frame protections. Parser-level
rejections may have fixed plain text instead of application headers and JSON.

| Method | Path | Request |
| --- | --- | --- |
| GET | `status`, `job` | No body; both read the current bounded snapshot without IPC. |
| POST | `jobs` | `schema_version: 1`, `submission_id`, `symbols`, `start`, `end`, `asof`. |
| POST | `import` | `schema_version: 1`, `submission_id` of the current completed job. |
| POST | `acknowledge` | `schema_version: 1`, `submission_id` of the terminal job. |
| POST | `check-service` | Only `schema_version: 1`; schedules one status exchange. |

Submission IDs are 1–64 ASCII letters, digits, `_` or `-`; the UI generates a
fresh UUID for each confirmed request. Symbol array order is part of request
identity. Equivalent JSON encodings with the same decoded values are duplicates.
Admission is 202; status, acknowledgement and current duplicate are 200. State
conflicts are 409; invalid input 400, missing/wrong bearer 401, oversized body
413, unsupported media 415. New work
during shutdown is 503 `stopping`. The planning route of the
[synchronization terminal](synchronization-terminal.md) also answers 503
`calendar_unavailable` without a valid startup calendar and 400
`outside_calendar` for dates it does not cover; its responses have their own
fields. All successful responses of the routes above contain `schema_version`, `service`, `synchronization_configured`,
`calendar_error` (true if the file given with `--calendar` was rejected),
`export_policy`, `checking_service`, `destination`, and `job` (null
or the current submission ID, state, fixed diagnostic category, elapsed time
and aggregate collection/import counts). An unverified count is not a coverage
claim. No run ID, raw archive, export payload, private path or exception text
is exposed. See [WEB-005B](tasks/WEB-005B.md) for synthetic qualification.

![Collection terminal after importing two invented observations, showing aggregate results and an exact-value chart inspector](images/web-005b-collection-terminal.png)