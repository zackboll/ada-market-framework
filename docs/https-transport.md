# Alpaca HTTPS transport

## Baseline contract

At `af64c04d0c4c2d68d38d0664c0ca9f7970031321`, `Alpaca.HTTPS` adapted the
collector interface to a C wrapper around system libcurl. The wrapper builds
a fixed `GET https://data.alpaca.markets/v2/stocks/bars?...` with authentication
in two headers. It enables certificate-chain and hostname verification, disables
redirects, ambient proxies, tracing and content decoding, and requires HTTP/1.1,
asynchronous DNS and `NOSIGNAL`. The same millisecond budget bounds connect
(including DNS and TLS) and transfer; Ada floors the passed duration.

The body callback aborts before exceeding the caller's buffer; the header
callback charges all delivered status lines, fields, separators and trailers to
one 64 KiB budget. A new status line resets the retry hints, not the budget.
Duplicate names are independently ambiguous. Valid huge numeric hints saturate
rather than becoming absent. The wrapper preserves complete HTTP 200 bytes,
including NUL, without content decoding. It discards error bodies and retains
known HTTP 300–599 statuses and hints for selected interrupted transfers.
Certificate/TLS failures are permanent; selected DNS, connect and I/O failures
are transient. Receipt overflow takes precedence over the HTTP status.

The native code read and validated the two environment credentials (1–255 bytes
of `[A-Za-z0-9._~-]`), rejected any `SSLKEYLOGFILE` setting, and checked for
literal secrets in request provenance, output paths, query and successful body
bytes. It initialized and cleaned up libcurl on every request. The collector,
not the transport, interpreted statuses, waited on retry hints, paginated, and
managed per-page and cumulative synchronization budgets.

## Selected implementation

System libcurl remains the only production client. The smaller C bridge handles
the libcurl ABI (including typed varargs), fresh easy handles and slists, bounded
write/header callbacks, and classification by `CURLcode` rather than by error
message. Ada owns the fixed destination, credential policy, budget conversion,
and response publication. The `Alpaca.Collector`/`Alpaca.Sync` contracts,
status handling, pagination, shared budgets and retry policy are unchanged. See
[INFRA-001](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/INFRA-001.md) for the dependency matrix and probe procedures.

### Credentials

`Alpaca.HTTPS.Client` lazily takes a bounded snapshot of the two credential
values; the production CLI preflight binds it before collection starts. The
sync CLI preflights each proposed window using that same client and snapshot;
no-work sync and offline planning require no credentials. Use a fresh client
for a new operation or after credential rotation. The original two-argument
`Check_Environment` still validates with a temporary snapshot; callers needing
the same snapshot for validation and transfer should use the new client-bound
overload. Direct `Get` with no preflight still validates credentials at first
use. Use one client per operation/task, not concurrent calls on the same client.

Ada rejects `SSLKEYLOGFILE` even if set to an empty value, before initialization
and on each call. It checks request provenance, literal and normalized archive
paths, the URL (including one percent-decoding pass on the query), and complete
HTTP 200 bytes. It strips credential-bearing retry hints. Neither native error
strings nor discarded bodies are surfaced. These are literal checks (not a
general detector of JSON escapes, compression or arbitrary encodings); use
trusted local configuration, a trusted archive path and a stable process
environment. Do not mutate the environment concurrently or let other in-process
libcurl users initialize a key log. No transport code mutates the environment.

Copies exist in the environment, Ada temporaries and the snapshot, the transient
C header buffers and libcurl's slist/transfer state. The last two are released
on return and the snapshot goes out of scope with the client. This is lifetime
management, not guaranteed erasure from process memory, core files or swap.

### Runtime and deadlines

A protected Ada owner acquires one libcurl global reference lazily, after
environment validation, and fails closed on initialization failure or lack of
asynchronous DNS. The process owns this reference until exit; it is not released
by individual clients or unloaded while they run. Each request owns and releases
its own easy handle, header list and buffers on success and failure. There is no
connection pool and no retry loop inside the adapter.

Connect and total timeouts share one integer millisecond budget. Ada deducts
preparation time, rounds down, and does not start with less than 1 ms remaining.
The collector also checks its attempt/run deadlines after the call. `NOSIGNAL`
avoids libcurl changing signal handlers. The tested Debian threaded resolver's
default shutdown joins a still-blocked `getaddrinfo`, so `AsynchDNS` by itself did
not bound return time. `CURLOPT_QUICK_EXIT` (libcurl 7.87+) allows libcurl to leave
that internal resolver thread running until it returns. Global cleanup does not
wait for detached resolver threads; the adapter intentionally does not call it.
This bounds the tested caller wait, not the OS resolver's lifetime or the
number of unfinished resolver threads if many clients time out. The collector
and sync attempt/spacing limits still apply. This is not a hard real-time API.

## Loopback qualification

Run `alr exec -- make test-https` after installing the README prerequisites.
Python starts independent IPv4 loopback servers and uses OpenSSL to generate a
disposable CA and valid, expired and wrong-host leaves in a private `/tmp`
directory. The test GPR extends the production transport project and replaces
only the Ada destination body. The production composition always uses the fixed
endpoint and system trust store; there is no runtime endpoint setting or TLS
verification bypass. The test-only resolver shim simulates a stalled and a
failed `getaddrinfo` and confirms the call was reached. The DNS test specifically
qualifies the distro threaded backend (not a c-ares build that bypasses the shim).
The connection timeout test stalls TLS after local TCP accept; pure dropped-SYN
timeout is not deterministically reproduced on loopback. No tests contact the
provider or require real data or credentials.