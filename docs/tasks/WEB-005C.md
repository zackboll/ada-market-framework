# WEB-005C — Multi-year historical backfill and incremental synchronization

Started from `origin/main` / PR #17 merge, commit
`1b3e764d51ef59b2c6dd3e61cce840f20c0ce671`, tree
`513222195d2cdf6137a8e39a62be3758eb148e9d`.

See the [operator guide](../synchronization-terminal.md) for provisioning,
confirmation, budgets, coverage semantics and reconciliation. `Market.Collection`
remains provider-independent; `Market.Collection.Calendars` shares the v1 decoder
with the offline CLI. The graphical terminal uses only the typed IPC client,
normalized export validation and SQLite importer. No installed service/protocol,
SQLite schema, dependency version, toolchain pin or production authorization
changes. All fixtures and screenshots use invented data.

## Qualification

`alr exec -- make test-synchronization-terminal` builds the real embedded
terminal, runs the private Unix/SQLite fixture suite with an independent
Decimal/SQLite oracle, and exercises the resulting Ada executable with
Playwright. `TEST_FIREFOX=1` adds Firefox when installed; hosted CI runs Chromium
with the locked Node/npm and Ada tools. The existing `test-sync` covers the
offline CLI and shared planner, and `test-collection-terminal` covers the manual
workflow, binary dependencies, actual isolated TLS service and R1 ownership
regressions. Run serially where object directories are shared.

The focused suite covers offline planning without SQLite byte changes or service
traffic; ten-year and sparse leap-day partitioning; full identities; calendar
bounds, digest and startup immutability; exact approvals and duplicate/stale
actions; a 64-window continuation; tighter time/attempt budgets; partial results;
stop, shutdown, export denial and retry-only recovery; conservative unknown
outcomes; exact integer storage, provenance, overlap and conflict rollback;
and historical reads during planning/collection with independently owned SQLite
connections. The test interposer also holds a synchronization commit until an
operator stop is recorded. Browser qualification shows actual batch progress,
retains manual chart dates and full identity, and exercises Lock and stale poll
cancellation. No production authorization is implied by this qualification.