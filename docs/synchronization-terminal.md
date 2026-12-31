# Historical synchronization terminal

This workflow remains daily-only, using the v1 calendar. Minute intervals
and v2 configurations belong to the [direct CLI](incremental-collection.md),
not to terminal review, authorization or export.

`market-collection-terminal` can plan multi-symbol, multi-year backfills without
contacting the provider or the local marketdata service. It uses the existing
service **only** after a separate operator confirmation. The manual one-request
workflow and read-only historical charts remain available without a calendar.
See the [collection terminal guide](collection-terminal.md) for the two bearer
tokens, private database, loopback listener and startup instructions. Do not
expose the listener through a proxy or tunnel.

## Supply a trusted calendar

Use `--calendar /absolute/private/sessions.json` when starting the terminal.
Place the v1 JSON file in a trusted, owner-only (`0700`) local directory outside
Git. Use an owner-only regular file (`0600` recommended), with no final symlink
or additional hard link. The file is admitted once before listening. Changes to
its path or bytes after startup do not change the in-memory snapshot. An absent
or rejected calendar disables synchronization but not the manual workflows.
The collection-authorized status shows the identity, timezone, declared date
coverage and SHA-256 of the exact admitted bytes, never the path.

Use the [v1 format](incremental-collection.md#daily-calendar-and-configuration-v1)
and [invented example](../examples/sync-sessions.json) as format references.
For real data, obtain the official exchange schedule through an approved
operator process, and cross-check its dates against published holidays, short
sessions and exceptional closures for the entire declared span. Convert the
expected daily-bar label and the exchange close plus your chosen availability
delay to canonical whole-second UTC. Verify label conventions for the fixed
provider profile, including both sides of daylight-saving transitions. Verify
the SHA-256 with `sha256sum` on the private file and compare it to the terminal
status. Confirm representative dates and expected counts with an offline plan
before authorizing collection. Use a new versioned ID for a revised schedule.

No automatic download, timezone inference, holiday inference or weekday
substitution occurs. The decoder rejects invalid date coverage, unordered or
duplicate dates, noncanonical labels, and invalid or unordered eligibility
timestamps. It admits at most 512 KiB and 4,096 sessions. Structural validation
does not validate the accuracy or completeness of an operator's schedule.

## Plan, review, execute

1. Separately unlock collection. Enter up to ten distinct stock/ETF symbols,
   inclusive dates within the calendar and supported years (1901–2399), and
   the **explicit Asof mapping date**. The profile is Alpaca / SIP / Raw / 1Day /
   USD, ascending. Asof is part of the series key and is fixed throughout the
   plan, not a vintage, acquisition or point-in-time availability cutoff.
2. **Build synchronization plan**. One worker takes one UTC eligibility
   snapshot and uses a separately owned read-only SQLite connection. Each
   full-key scan uses a separate statement snapshot, not a shared transaction
   snapshot across symbols. SQLite limits the scan to 16,385 rows (one extra to
   detect exceeding 16,384). No provider or service IPC, export permission,
   credentials, or database writes are involved. An interval of ten years is
   supported when the session and workload bounds permit it.
3. Review the aggregate and per-symbol counts, calendar, mapping, destination
   label, and pages of windows. **Expected** counts only eligible labels;
   **existing** is the exact eligible labels already stored for the complete
   identity; **missing** is expected minus existing; **deferred** is calendar
   labels not yet eligible, even if stored. Coverage is the whole percent
   rounded down, or not applicable when no labels are eligible. Groups of
   adjacent missing sessions split at covered sessions, the observation cap, or
   when adding a session would exceed 366 **inclusive Gregorian days**. Sparse
   schedules obey the same limit. Ordering is by complete key, then time.
4. Review every page in the proposed batch and explicitly confirm collection
   **and** normalized import. This can issue multiple requests, not one
   provider call. Confirmation binds the retained immutable plan ID, next
   operation number and exact window indices. To change inputs, retire the
   old plan and build a new one with a fresh ID. The worker cannot regenerate,
   add to, or widen a confirmed plan. It can skip a window that became complete.
   A partially filled window stays at its original approved endpoints; exact
   identical overlap is safe, not a request to revise earlier observations.
5. Monitor verified counts and continue viewing charts. The UI refreshes
   historical availability on batch or import-retry settlement when new bars
   were committed, not on each poll/window. It preserves the complete selected
   series and manual dates using the existing catalog ownership rules. The next
   batch, if any, needs another review and confirmation. A no-work plan does
   not require (or permit) execution.

| Resource | Limit |
| --- | --- |
| Calendar and plan | 512 KiB, 4,096 sessions, 10 symbols, 1,000 windows |
| Window | One full identity, 366 inclusive days, 3,000 returned observations |
| Batch | 64 windows, 640 attempts (at most 10 per window), 3,600 seconds |
| Admission | One operation at a time, no pending queue; 128 manual IDs and 128 plan IDs per process |
| Responses | 16 windows per page; status and page JSON at most 4 KiB |

`--batch-attempts 10..640` and `--batch-seconds 1..3600` allow tighter trusted
startup limits. The preview shows the lower of the attempt limit and ten
times the proposed window count, and the elapsed admission budget. The worker
reserves ten attempt slots before dispatch and reconciles against the verified
reply when counts are available. A lost/malformed reply stops all new work;
the recorded count is **known** attempts only. A rejection does not trigger an
automatic retry. The terminal waits at least one second after a collection
reply before another collection. This pacing does not replace the service's
persistent rate ledger, archive limits, 120-second per-collection deadline, or
tighter administrator policy. Rate-limited or busy batches stop at the first
rejection, even though some scope and time may remain.

## Stop, partial completion and reconciliation

- **Stop after current operation** prevents admission of new recheck,
  collection, export or write stages. The current IPC exchange or transaction
  can settle; stop does not cancel a service worker or roll back a committed
  transaction. SIGINT/SIGTERM use the same stage boundaries and drain the
  admitted stage. The monotonic deadline gates admission, not completion of
  already admitted native work or IPC. Browser Lock, navigation and disconnect
  clear browser state but **do not stop** the terminal process's confirmed batch.
- The normalized export decoder checks the entire response and its digests.
  The terminal verifies the retained run, count, fixed complete series,
  inclusive bounds, and exact eligible UTC labels against the original snapshot
  before opening a write connection. An off-calendar in-range label rejects
  the whole dataset. The existing SQLite importer preserves original normalized
  acquisition provenance, reuses identical bars, and atomically rolls back
  conflicting values. No database transaction spans IPC, and SQLite's busy
  timeout, header lock checks and rollback-journal mode are unchanged.
- A short successful reply imports only verified actual observations. The
  worker rechecks that window and reports unresolved labels, never automatically
  retries it. The remaining count combines last-known rechecked windows with
  the original counts of untouched windows. It does not rescan earlier windows
  or detect changes to previously covered labels; replan for a fresh view.
  Coverage is shown as unknown if a recheck fails or an admitted commit settles
  after stop/deadline without a post-import recheck. Earlier commits remain.
- If collection completes but export is denied, stop intervenes, or import
  fails, the completed run can be retained. After resolving the issue, choose
  **Retry import only**. This can fetch and import only that retained run;
  any later collection needs explicit new batch confirmation. Retiring a plan
  discards its process-local handles, not committed data or service archives.
- An unknown collection outcome requires reconciliation before acknowledgement.
  Wait for in-flight service work to settle and ask the administrator to inspect
  the trusted completed-run records for the corresponding scope/time. Do not
  replay an uncertain collection. Restart loses retained IDs, plan, attempts
  and run handles, and never resumes a batch. Reconcile unresolved work before
  new collection; there is no durable exactly-once guarantee.

A missing eligible observation is a gap relative to an asserted calendar and
identity. It is not evidence that the provider has historical data for a
delisted, not-yet-listed or renamed symbol, that the exchange was open, or that
the feed/subscription is comprehensive. A stored observation is not evidence
of point-in-time availability. Investigate calendar and provider limitations
without inventing observations, changing mappings, or retrying automatically.

## HTTP v1

Routes are registered only in the collection composition. All use the separate
collection bearer and the existing exact Host/Origin checks, same-origin POST,
2 KiB mutation body cap, security headers, and no CORS. Mutation JSON uses exact
fields and `schema_version: 1`.

| Method | `/api/v1/sync/…` | Scope |
| --- | --- | --- |
| GET | `status` | Bounded current state, calendar, profile and limits. No IPC. |
| GET | `windows?id=ID&offset=N` | Canonical zero-based offset, up to 16 windows for retained ID. |
| POST | `plan` | `submission_id`, `symbols`, `start`, `end`, `asof`. |
| POST | `execute` | `submission_id`, next `operation`, exact `batch_first`, `batch_last` (one-based). |
| POST | `stop`, `acknowledge` | `submission_id`, current `operation`. |
| POST | `retry-import` | `submission_id`, next `operation`. |

One immutable plan is retained at a time; IDs cannot be reused during the
process, even after retirement. The initial operation number is zero. Exact
duplicates of the current admitted execution or retry return its retained state
without starting work; changed or stale requests are rejected. A lost browser
response calls for a status read, not blind resubmission. No browser-supplied
paths, archive IDs or provider addresses are accepted. Polls are bounded to one
in flight with a five-second timeout, spaced 750 ms after settlement, and
canceled on Lock/navigation. Browser polls do not trigger work.

![Invented two-symbol plan after a four-window batch, showing coverage and unresolved gaps](images/web-005c-synchronization-terminal.png)