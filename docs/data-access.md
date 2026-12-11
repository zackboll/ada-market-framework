# Credential-isolated local market data

`market-data-request` uses a filesystem Unix socket, not Alpaca, environment
credentials, or a network API. An operator must separately authorize deployment,
authenticated collection, and any export. These are interface examples, not
authorization. See [DATA-ACCESS-002](tasks/DATA-ACCESS-002.md) for the gates.

```sh
market-data-request status
market-data-request collect --symbols AAPL,MSFT,SPY \
  --start 2024-01-01 --end 2024-12-31 --asof 2024-12-31
market-data-request export ABC123   # only if authorized and enabled
```

`--socket PATH` before the operation selects a local socket on the **client**;
no path is transmitted. Use only the operator-approved socket. Exit `0` means
the operation succeeded; `1` means a structured service rejection/failure;
`2` means CLI usage error; `3` means service unavailable or transport failure.
Status may succeed while collection is busy or rate-limited. The client does
not retry. A disconnect after admission does not cancel the collection and a
lost response does not establish whether publication occurred. Do not blindly
retry. Collection completion means a validated archive, not all requested
symbols or all exchange sessions. A completely empty result is a failure.

## Trust and authority

The operator, OS administrator, dedicated service UID, reviewed installed
executable and its configuration/runtime dependencies are trusted. The agent
and its checkout are not. Unix permissions grant local request access via
`marketdata-clients`, not access to state or credentials. Run the agent under
a restricted development identity or appropriately isolated container. **Root,
unrestricted sudo, privileged container/VM management sockets, or control of
the service account, its executable, loader, config, or trust store defeats
isolation.** No editor, Git, or prompt rule is an access control. The group is
a single authorization cohort, with no per-user quota, ownership or audit.
Authorized clients can deny availability to one another within the bounds.

The shared-development-identity exception in DATA-ACCESS-002 applies to
engineering preparation, not to authenticated agent use. The service's separate
UID and root-controlled files still matter, but do not isolate the administrator
from a malicious or compromised same-UID agent. The operator performs the first
authenticated acceptance outside agent execution. For future authenticated
agent use, require a separately verified restricted execution boundary and
explicit scope/authorization. Use only the installed client and approved socket;
no direct provider CLI or sync, credentials, trading, state/archive access,
runtime modification, automatic fallbacks, or unapproved exports. The service
provides bounded collection, not authenticated `market-sync` orchestration.

The only provider operation is the existing verified-TLS HTTPS `GET` to
`data.alpaca.markets/v2/stocks/bars`, for US stocks/ETFs with `1Day`, SIP, raw,
USD and ascending sort. No redirects, ambient proxies, trading, or provider
configuration from a client. The inclusive dates identify UTC **label days**:
start becomes `T00:00:00Z`, end becomes `T23:59:59Z`. US daily bars labeled at
Eastern midnight fall within the corresponding UTC date in standard and
daylight time. This is not an exchange calendar, a completeness claim, or a
data-availability cutoff. `asof` is required, and fixes Alpaca's symbol mapping,
**not** the version/vintage of historical bars. No feed or date fallback.

## Local protocol v1

One request and response per `AF_UNIX` `SOCK_STREAM` connection. Each is an
unsigned 4-byte big-endian length followed by that many UTF-8 JSON bytes and
a write-side half-close. No extra bytes, pipelining, or zero-length frames.
Request ceiling 2,048 bytes; response ceiling 1,048,576 bytes. Receipt has a
one-second monotonic deadline from admission, including the half-close;
response writes get 250 ms. Overload or broken framing/connection can close a
socket without a reply. Listener backlog is 8 (subject to kernel semantics),
with up to two accepted sockets: the active job's peer and one admission peer.

Exact request objects (no unknown or duplicate decoded names):

```json
{"v":1,"op":"status"}
{"v":1,"op":"collect","symbols":["SYNTHA","SYNTHB"],"start":"2024-01-02","end":"2024-01-02","asof":"2024-12-31"}
{"v":1,"op":"export","run_id":"ABC123"}
```

Dates are valid `YYYY-MM-DD` Gregorian dates in the collector's supported
calendar range (1901–2399). Symbols follow `Market.Bars` and must be unique.
Responses have `v`, `request_id` (process-local sequence, reset on restart),
`ok` and `disposition` (`ready`, `completed`, `exported`, or `failed`). Status
includes `busy` and `export_enabled`. Completion includes `requested_symbols`,
`received_symbols`, `missing_symbols`, `observations`, `http_attempts`,
`elapsed_ms`, and an opaque `run_id`. Diagnostics never include exception
text, raw headers, tokens or private paths. Stable failure `category` values:

- `invalid_request`, `request_timeout`, `busy`, `export_disabled`;
- `rate_limited`, `rate_unavailable`, `archive_capacity`, `archive_unavailable`;
- `work_limit`, `collection_failed`, `credentials_or_unsafe_request`, `deadline`;
- `run_unavailable`, `worker_unavailable`, `worker_failed`, `archive_or_worker_failed`.

Where available, failures after collection starts include aggregate counts and
elapsed time; none imply returned observations can be consumed without success.

## Bounds and lifecycle

| Administrator policy key | Default and hard ceiling |
| --- | --- |
| `max_symbols` | 10 |
| `max_days` | 366 inclusive days |
| `max_bars` | 3,000; also the provider's page-wide limit |
| `max_attempts` | 10 total, across pages and retries; at most 3 per page |
| `max_page_bytes` | 1 MiB per page |
| `request_seconds` | 10 s per attempt, including connection/receipt |
| `collection_seconds` | 120 s per job including retries, with a worker watchdog |
| `attempts_per_minute` | 10 per rolling minute across all clients |
| `archive_bytes` | 512 MiB |

The strict, at most 4 KiB administrator JSON config uses `v: 1` and optionally
positive tighter values for these keys, `export` (boolean, default false),
and absolute `socket` and `state` overrides for isolated installations.
The operator controls the `--config` invocation, not clients. Do not edit
configuration or archive files live. Runtime/state directories must be local,
stable, trusted and outside Git. Use one service per provider identity.

The listener owns a singleton lock, validates requests, and runs at most one
worker (collection or export). It re-execs its installed image via Linux
`/proc/self/exe` with a fixed mode and trusted config path. No shell or PATH
lookup. Provider requests are synthesized before hand-off, not passed through.
The worker loads a validated credential snapshot, directly from systemd files;
the listener never loads secret values. The short-lived worker contains
libcurl's potentially detached DNS threads. A deadline or shutdown kills and
reaps the worker; parent death also kills it. The collector writes ordinary v1
archives into private staging; the listener promotes a completed run with
atomic no-replace rename only after successful, timely worker exit. Partial
staging is discarded on shutdown or same-state restart. Published data is not
automatically deleted. Power-loss durability of datasets is unchanged.

The worker durably reserves each attempt before transport, then charges its
completion time (conservative versus charging start). A denied reservation
does not trigger transport. After a crash the outstanding reservation counts
until the original worker deadline plus one minute. The private ledger uses
boot identity and monotonic time; restart does not grant new capacity and a
reboot with an old ledger waits out the first minute of monotonic uptime. A
corrupt ledger fails closed; preserving state is part of upgrades and
rollback. Administrators must not remove the ledger or reset it by switching
state directories; for recovery, stop all affected instances and wait at least
one minute after the last possible attempt before replacing state.

Admission scans private archive usage and reserves space for worst-case raw
pages, normalized CSV, manifest and staging overhead; insufficient available
space or budget rejects new work. This is application accounting (greater of
allocated blocks or logical 4 KiB rounded sizes plus a reserve), not a
filesystem quota. Only local filesystems with at most 4 KiB fragments and
atomic no-replace rename are supported. Other disk use can still race capacity
checks. For hard disk allocation enforcement configure a separate filesystem
or quota. Native blocking filesystem calls are not hard real-time.

## Optional normalized export

When explicitly enabled, every authorized client with a completed opaque ID
can request that run. The ID is not an authorization token or a path. The
service only reads its private published run namespace, applies the existing
offline manifest/hash and raw-to-normalized verification, and emits `csv`,
`observations`, and fixed series fields `provider`, `feed`, `adjustment`,
`timeframe`, `currency`, `asof`. The CSV includes symbol, UTC timestamp, and
exact decimal strings; no binary floating-point conversion is needed. There
is no index, private manifest, raw page, or access to staging.

Copy approved responses only to an isolated, owner-only development directory
outside Git. `market-storage import --dataset` requires an original verified
collector archive. The normalized response lacks collection/retrieval times,
page count, collector/parser build information and exact original manifest
bytes required by `Market.Storage.Dataset_Metadata`. Do not manufacture those
fields or use a normalized CSV digest as an original manifest digest.

### Proposed normalized-export provenance v1 (follow-up, not implemented)

Use a distinct, versioned document and storage provenance kind. This proposal
does not change the current local wire protocol or SQLite schema:

| Record | Meaning |
| --- | --- |
| Acquisition | Provider, full series profile and mapping `asof`, opaque source-run reference scoped to the issuing service. Original acquisition times, page count or manifest digest may be included only if verified and explicitly approved for disclosure; otherwise absent. `asof` is not acquisition time. |
| Verification/export | Service identity scoped to the deployment, verifier/build and verification profile, actual verification/export time if recorded, and approved export scope. Service verification is an assertion, not a provider signature. A digest alone does not authenticate the issuer. |
| Normalized payload | Profile/version and encoding, row/symbol counts, sorted unique full observation keys, exact decimal CSV, and SHA-256 of the decoded canonical CSV bytes. Bind provider/feed/adjustment/timeframe/currency/`asof` to the CSV digest in a separate, domain-separated payload identity so identical rows from different series profiles are not conflated. Specify the canonical metadata encoding and LF CSV format, including the final newline. |
| Development import | Adapter/schema version, actual import time and import disposition, linked to the verified payload and its export provenance. Do not use import/export time as retrieval time or transient response IDs as stable identities. |

An adapter must fail closed on unknown versions, duplicate metadata fields,
over-budget bytes/rows/symbols/line lengths, invalid types and profile, hash or
count mismatch, or duplicate `(series, timestamp)` keys. Apply the current wire
ceiling (1 MiB) and observation ceiling (3,000) or tighter bounds **before**
expansion/allocation. Parse with `Market.Fixtures`/`Market.Bars` as appropriate;
validate CSV provenance against metadata and preserve exact decimal OHLCV with
the existing fixed-point/scaled-integer model. Authenticate provenance through
an approved channel or an operator-reviewed attestation scheme if files leave
that channel. Treat the same payload and provenance as idempotent, separate
distinct approved export attestations from deduplicated observations, and
atomically roll back all changes on conflicting OHLCV for the same full key.
Use a separate import contract and SQLite schema/version or migration that
preserves both provenance kinds without fake mandatory acquisition fields. See
[storage](storage.md) for owner-only policy and existing conflict semantics.

**Once data is disclosed, the service cannot stop an agent from copying or
transmitting it.** Verify provider data-use restrictions and authorize the
data scope before enabling export; leave it off otherwise. See the
[administrator guide](deployment/marketdata-service.md) for deployment and the
[qualification record](tasks/DATA-ACCESS-002.md) for current evidence and gates.