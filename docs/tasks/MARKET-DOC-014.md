# MARKET-DOC-014 — Alpaca provider and HTTPS transport

Documents the Alpaca historical-bar provider (`providers/alpaca/src`) and
its HTTPS transport (`providers/alpaca/https`), and promotes both projects
from deferred to measured as internal components. Ada changes are comments
only. Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-014-alpaca-provider-and-https-transport).

## Identities

| Item | Value |
| --- | --- |
| Branch | `docs/market-doc-014-alpaca` |
| Parent (stack position 4) | `docs/market-doc-013-sqlite-calendars` at `018b5fd21724bd87292b4be66c8a58cd36291367` (PR #40) |
| GNATdoc, enhancer, Sparrow | 26.0.0, 0.1.9 and 1.0.0, unchanged |
| Final commit and tree | Recorded in the PR, with hosted CI |

## Scope

| Project | Units | Before | After | Support |
| --- | --- | --- | --- | --- |
| `gpr/market_alpaca_provider.gpr` | `Alpaca`, `Alpaca.Collector`, `Alpaca.Datasets`, `Alpaca.JSON`, `Alpaca.Pages`, `Alpaca.Requests`, `Alpaca.Times` | deferred | measured | component |
| `gpr/market_alpaca_http.gpr` | `Alpaca.HTTPS`; private units `Alpaca.HTTPS_Credentials`, `Alpaca.HTTPS_Destination` | deferred | measured | component |

Both are internal components, not a supported API. The provider is imported
by `market-alpaca`, the HTTPS transport and `market_storage_alpaca.gpr` (and
through it by synchronization and the local market-data service); the
transport by `market-alpaca`, `market-sync` and the market-data service. The
evidence in `api-scope.json` names these importers. Both projects import
Sparrow JSON, so they are measured under `alr exec` like the MARKET-DOC-013
projects, and the excluded closure is unchanged (`market_filesystem.gpr`
and the Sparrow projects). The two private units are measured as private
units (29 warnings) and belong to MARKET-DOC-018. A unit test now checks
that they stay private units.

Security boundary: only source code, specifications and repository guides
were read. No credential file, environment value, broker session, account
or downloaded dataset was read or used, and no example contains a
credential. The comments state the credential rules (environment variable
names, file format, header names and the literal-text checks) without
values.

Offline and authenticated behavior: the comments describe what the code
accepts, rejects and writes. The `Alpaca` and `Alpaca.HTTPS` descriptions
state that this is qualified offline only (synthetic responses, test
transports, loopback TLS peers with a disposable CA and a test destination
body), and that it does not establish how the live service responds.
No authenticated collection was run for this task.

## Coverage

| Measure | Before (DOC-013) | After |
| --- | --- | --- |
| Measured and published packages | 31 | 39 |
| Declarations | 351 | 420 |
| Elements | 777 | 927 |
| Gaps | 0 | 0 |
| Gaps when first measured | — | 219 (8 package descriptions, 61 declarations, 150 elements) |
| Specification files: measured / deferred | 24 / 33 | 34 / 23 |
| Warnings: private unit / private part / package renaming | 81 / 46 / 4 | 110 / 48 / 5 |

The fifth package renaming is `Alpaca.JSON.J` (`Sparrow.Json`); it has a
comment above it.

## What is documented

| Unit | Topics |
| --- | --- |
| `Alpaca` | Provider structure and consumers, network boundary, supported bars, `Endpoint`, the safe-message rule of `Error`, `Require`, `Image`. |
| `Alpaca.Requests` | Version 1 request file: exact members and fixed values, symbol rules, timestamps, `asof`, bounds and their ranges (`Limits` fields), file size; the query string, its encoding and `page_token`. |
| `Alpaca.Times` | Accepted RFC 3339 forms and UTC normalization; `Retry-After` forms (seconds and three HTTP date forms with weekday check), `X-RateLimit-Reset`, the 121-second cap. |
| `Alpaca.Collector` | `Outcome` literals, `Response` defaults, the `Transport` and `Clock` contracts (no exception text reaches callers), shared `Work_Budget`, and `Collect`: deadlines, spacing, attempts, backoff and hints, accepted and rejected statuses, late HTTP 200, pagination and token rules, publication only after success, cleanup. |
| `Alpaca.Pages` | Response shape, each bar field's validation, exact price conversion, limits, and the partial state after an error. |
| `Alpaca.Datasets` | Archive layout, the private temporary directory and no-replace publication, raw pages, `bars.csv`, the manifest members, the 48 KiB manifest limit and its compile-time budget check, the test hook. |
| `Alpaca.JSON` | Duplicate-key rejection, NUL in strings, workspace sizing, the typed accessors and their errors. |
| `Alpaca.HTTPS` | libcurl settings, credential sources and format, `SSLKEYLOGFILE`, literal credential checks, client lifetime, the two `Check_Environment` overloads, `Load_Files`, and how `Get` reports each failure. |

Every statement was checked against the bodies (`alpaca.adb`,
`alpaca-requests.adb`, `-times.adb`, `-collector.adb`, `-pages.adb`,
`-datasets.adb`, `-json.adb`, `alpaca-https.adb`,
`alpaca-https_credentials.adb`, `-https_destination.adb` and the libcurl
options and result mapping in `curl_transport.c`) and against
`docs/https-transport.md` and `docs/storage.md`, which agree with the code.

## Findings

1. **`@field` on private extensions.** GNATdoc 26.0.0 rejects an `@field`
   tag in the description of a private extension
   (`type Run (...) is limited new ... with private`) with "tag `@field` is
   not allowed", and does not list its discriminants; it accepts `@field`
   for a private type with discriminants (`Alpaca.JSON.Document`). The
   coverage check failed on the unrecognized diagnostic, as designed. The
   documentation standard now says to describe such discriminants in the
   type's text.
2. **Late HTTP 200.** `Collect` treats an HTTP 200 that arrives after the
   attempt's deadline as a timeout and retries it; on the last attempt the
   message is "attempt limit reached after transport timeout or transient
   failure". This was not documented; it is now. Behavior unchanged.
3. **`Load_Files` does not check permissions.** The credential files are
   only size- and character-checked; directory and file permissions are
   the caller's responsibility. Its only caller, the market-data service
   worker, reads `alpaca-key` and `alpaca-secret` from the absolute
   `$CREDENTIALS_DIRECTORY` that the service manager provides. Documented
   as implemented.

## Qualification

Recorded in the PR. Locally, coverage ran under `alr exec` with the
isolated settings of MARKET-DOC-013, the documentation targets ran as in
the workflow, and `make docs-tokens` and `make docs-guard` ran against the
parent branch. The Alpaca functional tests (`test-alpaca`, `test-https`)
compile and run Sparrow and libcurl code, so they run in the hosted Alire
job, not locally.

## Limitations

- The two projects are measured, not published: they import Sparrow, and
  they are not a supported API.
- `Alpaca.HTTPS_Credentials` and `Alpaca.HTTPS_Destination` are private
  units without declaration comments (MARKET-DOC-018).
- The C bridge `curl_transport.c` is outside GNATdoc's scope; its
  behavior is described in `docs/https-transport.md`.

## Current-main reconciliation

PR #40 merged into main as `e65edd5dffc78a4f403276e245d6e37aab4607a1`. This candidate retains
PORTFOLIO-001, the corrected documentation guard and its regression tests,
and the previous Sparrow coverage expansion. Four shared tooling files
were reconciled by disjoint base-relative line edits. The ledger and this
record were updated explicitly. All eight annotated Ada specifications
have unchanged non-comment tokens relative to current main. The original
qualification and coverage figures above describe the historical stack;
fresh hosted CI must establish the integrated results. No local compiler
or GNATdoc rerun was performed by the reconciliation reviewer.
