# Credential-isolated local market data

The installed service remains daily-only. Its collection protocol does not
admit a timeframe or intraday labels, and both `export` and `export_dataset`
refuse a minute archive even if it is valid for offline import. See
[intraday market data](intraday-market-data.md) for the separate offline path.
The direct [minute planner](incremental-collection.md) does not extend the
service protocol, installed permissions or terminal workflow.

`market-data-request` uses a filesystem Unix socket, not Alpaca, environment
credentials, or a network API. An operator must separately authorize deployment,
authenticated collection, and any export. These are interface examples, not
authorization. See [DATA-ACCESS-002](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/DATA-ACCESS-002.md) for the gates.

```sh
market-data-request status
market-data-request collect --symbols AAPL,MSFT,SPY \
  --start 2024-01-01 --end 2024-12-31 --asof 2024-12-31
market-data-request export ABC123   # only if authorized and enabled
```

`--socket PATH` before the operation selects a local socket on the **client**;
no path is transmitted. Use only the operator-approved socket. Exit `0` means
the operation succeeded; `1` means a structured service rejection/failure;
`2` means CLI usage error; `3` means no usable answer: the service is not
running, the reply was damaged, or your account may not open the socket. A new
group membership takes effect at the next login.
Status may succeed while collection is busy or rate-limited. The client does
not retry. A disconnect after admission does not cancel the collection and a
lost response does not establish whether publication occurred. Do not blindly
retry. Collection completion means a validated archive, not all requested
symbols or all exchange sessions. A completely empty result is a failure.

The optional [collection terminal](https://github.com/zackboll/ada-market-framework/blob/main/docs/collection-terminal.md) uses this same
protocol and requires separate browser operation authorization. It retains one
job and submits `export_dataset` only on explicit import authorization, which
may be included in an exact [synchronization batch](https://github.com/zackboll/ada-market-framework/blob/main/docs/synchronization-terminal.md).
Offline planning and ordinary browser polls do not call the service. The
terminal cannot enable export or inspect original archives, and the service's
persistent rate limits and other administrator policies apply to every window.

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

The DATA-ACCESS-002 `OPERATOR_ACCEPTED_SHARED_DEVELOPMENT_IDENTITY` exception
applies to engineering preparation, not to authenticated agent use. The service's
separate UID and root-controlled files still matter, but do not isolate the
administrator from a malicious or compromised same-UID agent. The operator
reported completing authenticated acceptance outside agent execution. For future
authenticated agent use, require a separately verified restricted execution
boundary and explicit scope/authorization. Use only reviewed local clients and
the approved socket; no direct provider CLI or sync, credentials, trading,
state/archive access, runtime modification, automatic fallbacks, or unapproved
exports. The service provides bounded collection, not authenticated `market-sync`
orchestration.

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

```text
{"v":1,"op":"status"}
{"v":1,"op":"collect","symbols":["SYNTHA","SYNTHB"],"start":"2024-01-02","end":"2024-01-02","asof":"2024-12-31"}
{"v":1,"op":"export","run_id":"ABC123"}
{"v":1,"op":"export_dataset","run_id":"ABC123"}
```

Dates are valid `YYYY-MM-DD` Gregorian dates in the collector's supported
calendar range (1901–2399). Symbols follow [`Market.Bars`](api:Market.Bars)
and must be unique. Responses have `v`, `request_id` (process-local sequence,
reset on restart), `ok` and `disposition` (`ready`, `completed`, `exported`,
`dataset_exported`, or `failed`). Status includes `busy` and `export_enabled`.
Completion includes `requested_symbols`, `received_symbols`,
`missing_symbols`, `observations`, `http_attempts`, `elapsed_ms`, and an
opaque `run_id`. Diagnostics never include exception text, raw headers, tokens
or private paths. Stable failure `category` values:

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
rollback. The service writes only two failure messages to the journal, neither
with a cause, and its unit does not restart it;
[troubleshooting](troubleshooting.md) lists what to check. Administrators must not remove the ledger or reset it by switching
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
can request that run. The ID is not an authorization token or a path. The service
only reads its private published run namespace and checks the manifest, hashes,
and raw-to-normalized agreement. Legacy `export` emits `csv`,
`observations`, and fixed series fields `provider`, `feed`, `adjustment`,
`timeframe`, `currency`, `asof`. The CSV includes symbol, UTC timestamp, and
exact decimal strings; no binary floating-point conversion is needed. There
is no index, private manifest, raw page, or access to staging.

### Normalized dataset export schema 1

`export_dataset` is a distinct protocol-v1 operation. It has the same explicit
administrator opt-in as legacy `export` (default off). Status, collect, and
legacy export requests and replies are unchanged. Older services return
`invalid_request` for the new operation; the import CLI reports incompatibility
without falling back to legacy export. The worker does no provider request or
rate-ledger reservation. It requires owner-only directories and single-linked
owner-only files, verifies the original inventory, manifest, hashes, decoded
raw pages and their exact agreement with CSV, and takes acquisition metadata and
the CSV from those checked buffers. No raw body, original manifest, HTTP header,
token, credential, or private path is part of the contract.

On success the exact envelope is `v:1`, positive integer `request_id`,
`ok:true`, `disposition:"dataset_exported"`, `verified_at` (actual verification
time in canonical UTC), `dataset_sha256` (lowercase hex), `dataset` (object),
and `csv` (string). Failure uses the common five-field error envelope. The
`dataset` fields below are listed in canonical byte order:

| Field(s) | Type and meaning |
| --- | --- |
| `kind`, `export_schema_version`, `export_parser` | String `market-normalized-export`, integer `1`, string `market-normalized-export/1+sparrow_json/1.0.0` |
| `provider`, `source_run_id` | String `alpaca`; six-character case-sensitive ASCII alphanumeric opaque ID |
| `source_manifest_sha256`, `source_manifest_schema_version` | Lowercase hex SHA-256 of exact verified original manifest bytes; integer `1` |
| `source_parser`, `source_build` | Verified original parser (`alpaca-stock-bars/1+sparrow_json/1.0.0`) and build (`market-alpaca/` followed by ASCII letters, digits, `.`, `_`, `+` or `-`, at most 256 bytes total) |
| `started_at`, `retrieved_at` | Actual acquisition times, strings `YYYY-MM-DDTHH:MM:SSZ`; start is not after retrieval |
| `page_count`, `observation_count` | Actual verified response pages (1–10) and normalized rows (1–3,000), JSON integers |
| `feed`, `adjustment`, `timeframe`, `currency`, `asof` | Strings `sip`, `raw`, `1Day`, `USD` and valid mapping date `YYYY-MM-DD` (1901–2399) |
| `normalized_csv_sha256` | Lowercase hex SHA-256 of exact decoded CSV bytes |

The dataset identity is lowercase SHA-256 of the `dataset` object canonically
encoded as compact ASCII JSON in the listed order, with no whitespace or final
newline, standard double-quoted strings and decimal integers. The explicit
`kind` separates this digest from the original archive manifest digest. JSON
member order, response ID, service restart and verification/import times do not
change identity. Verification time is transient; neither it nor development
import time is persisted or substituted for the source retrieval time. SHA-256
checks integrity and identity, **not provider authenticity or a signature**;
trust the operator-approved local service and socket, not arbitrary JSON peers.

CSV is the exact collector CSV with the `Market.Bars` header and canonical
rows ordered by symbol and increasing UTC timestamp, with LF after each line.
There are at most ten symbols. Maximum-length valid rows use 169 decoded bytes
including LF (32 symbol, 20 timestamp, five 19-byte decimals, 12 profile, nine
commas, one LF). Escaping adds one byte per LF; 4,096 extra bytes bound metadata
and envelope overhead. Both the 3,000-row and 1 MiB wire limits are unchanged.

Use [`market-storage import-export`](storage.md#import-an-authorized-normalized-export)
for direct in-memory validation and atomic import. Do not print or save real
responses to inspect them. `market-storage import --dataset` remains exclusively
for complete original archives and does not read export replies. Legacy
`export` lacks the acquisition fields needed for import; do not invent them.
Keep imported data in the owner-only development database outside Git.

**Once data is disclosed, the service cannot stop an agent from copying or
transmitting it.** Verify provider data-use restrictions and authorize the
data scope before enabling export; leave it off otherwise. See the
[administrator guide](https://github.com/zackboll/ada-market-framework/blob/main/docs/deployment/marketdata-service.md) for deployment and the
[DATA-ACCESS-002](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/DATA-ACCESS-002.md) for the operator's acceptance record.
The [DATA-ACCESS-003 synthetic qualification](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/DATA-ACCESS-003.md) is not
authorization to deploy or enable export.