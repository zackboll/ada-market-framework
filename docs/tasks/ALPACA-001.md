# ALPACA-001: Collect a small historical daily-bar dataset

**Status: implemented and verified offline.** The existing inspector and core
stay independent. `market-alpaca collect --request REQUEST.json --output-dir
DIRECTORY` uses the same collection path for production HTTPS and fake-transport
tests. See [ALPACA-002](ALPACA-002.md) for the operator-reported authenticated
qualification and its source-revision caveat.

## Request contract

The example selects three US-listed instruments solely as engineering examples:
`AAPL`, `MSFT`, and `SPY`. The window covers January 2–5, 2024 in New York. It is
fixed so the first experiment is small and repeatable; it is not an investment
selection or a complete research universe.

Use `GET https://data.alpaca.markets/v2/stocks/bars`. Encode `request.symbols` as
one comma-separated query parameter; encode the other `request` fields by name.
Keep `bounds`, `provider`, and `schema_version` local. Omit `page_token` on the
first call and add the returned token on subsequent calls. The checked-in
configuration has no credentials, headers, or output location.

Alpaca documents inclusive `start` and `end`, a page-wide `limit`, and ordering
by symbol then time. A short page can still have a continuation token. The
example deliberately specifies `sip`, `raw`, `USD`, `asc`, and `1Day` instead of
depending on defaults. `asof` fixes the date used for symbol-identity mapping;
it does **not** request the historical version of a dataset as known on that
date. Preserve it in provenance. See [historical bars][bars].

The initial version requires all fields in the example and rejects unknown
request fields and unsupported profile values before transport execution. Use
1–100 unique core-compatible symbols, inclusive RFC3339 start/end (GNAT
Calendar years 1901–2399), a fixed `YYYY-MM-DD` `asof`, and a page-wide limit
of 1–10,000. Leap seconds and nonzero subsecond timestamps are not supported.
The request file is capped at 16 KiB. For safety the example's maximum pages,
bars, bytes, attempts and timeouts are also the maximum supported values;
the minimum request interval can be configured from 0 to 120,000 ms.

Basic access supports historical SIP queries whose `end` is at least 15 minutes
old; its live stock feed is IEX. This task stays well outside that delay. If the
requested feed is refused, report the HTTP status and a safe entitlement error;
never change the feed, date window, or subscription automatically. See
[market-data plans][plans] and [FAQ][faq].

Keep the endpoint fixed to this HTTPS host and path for the production transport.
Reject another endpoint in configuration, and reject redirects. Offline tests
use fake transport or a separate loopback-only TLS composition (see
[HTTPS transport](../https-transport.md)), not an arbitrary network URL.

## Credentials and output

Read `APCA_API_KEY_ID` and `APCA_API_SECRET_KEY` only from the process
environment (credential-file support is deferred). Both values must be
nonempty, URL-safe ASCII and shorter than 256 bytes. Send them only in the
`APCA-API-KEY-ID` and `APCA-API-SECRET-KEY` headers. The transport does not
follow redirects, use environment proxies, or emit HTTP traces. It refuses
literal credential values in request provenance, query or successful response
bytes. Error bodies and header values are not written or logged. The command
rejects `SSLKEYLOGFILE`; do not run it with shell tracing enabled either.
Paper-account credentials also use
`data.alpaca.markets` for market data. See [authentication][auth].

The caller must select a private local output directory outside any Git worktree.
The collector resolves existing parents and symlinks, refuses a destination under
a `.git` marker (including linked worktrees), and creates missing directories
with mode `0700`. Use a trusted destination whose ancestors are not concurrently
replaced by another process. Keep downloaded data private. [Alpaca's redistribution
guidance][redistribution] is a reason to use invented public fixtures rather
than copying successful provider responses into tests.

## Parsing, validation, and provenance

- Decode the multi-symbol shape: `bars` is an object of symbol-to-array entries;
  `next_page_token` is a string or JSON null. Do not accidentally implement the
  single-symbol endpoint's array-shaped top-level `bars`. Reject missing or
  wrongly typed required fields and duplicate JSON keys; tolerate unknown
  nonconflicting fields.
- Each bar has `t`, `o`, `h`, `l`, `c`, `v`, `n`, and `vw`. The current US bar
  reference specifies numeric prices/VWAP and signed 64-bit integer volume and
  trade count. Validate the integers without passing through a floating-point
  representation. Preserve original numeric values in the saved response and
  reject overflow or unsupported precision in conversion to the core model;
  never silently round a value to fit. OHLC and VWAP must each be exactly
  representable at core price precision; trades can use the full nonnegative
  signed-64-bit range but volume must additionally fit the core. See
  [bar field schema][bar-schema].
- Require finite positive OHLC and VWAP values, nonnegative volume/trade count,
  and the core's OHLC invariants. Reject malformed timestamps, unrequested
  symbols, timestamps outside the requested inclusive range, conflicting or
  repeated `(symbol, timestamp)` records, and nonascending times within a
  symbol across pages. Report a validation failure instead of repairing data.
- Retain the vendor's timestamp and its UTC interpretation. Daily timestamps
  mark New York midnight, with daylight-saving-dependent UTC offsets; they
  are not market-open timestamps or times when the completed bar became known.
  January's example labels are `05:00:00Z`. Do not hard-code that offset for
  other dates, or claim these downloaded bars are point-in-time safe for
  trading simulations. See [aggregation semantics][faq].
- Produce a per-symbol count, first/last timestamp, and missing-symbol report.
  An omitted symbol on one page is normal. If a requested symbol has no bars
  after all pages, report it explicitly; the first example must not pass its
  manual integration check with such a gap. Do not fill missing dates with
  fabricated bars or claim exchange-calendar completeness.
- Save provenance with the schema/parser version, build identifier (when
  available), exact nonsensitive request parameters, requested/returned
  symbols, UTC retrieval times, page count, row counts, and SHA-256 of each raw
  successful response and normalized output. Preserve the selected feed,
  adjustment, currency, and `asof`. Record a returned currency if present and
  reject a mismatch. Do not claim the response independently attests the feed
  when it merely reflects the request.

## Bounded collection and atomic completion

Requests are serial and the minimum interval is measured start-to-start,
including retries. `max_attempts_per_page` includes the first attempt. Retries
are for transient transport failures (e.g. timeouts and interrupted transfers),
HTTP 429 and HTTP 5xx, with 1 s then 2 s backoff at the default attempt limit.
The collector also respects valid `Retry-After` delay seconds or HTTP date and
`X-RateLimit-Reset` epoch seconds; the greater applicable wait wins. If this
wait would exhaust the monotonic run deadline, collection fails without another
attempt. HTTP 400/401/403, redirects, TLS verification errors, parse errors and
validation errors are not retried. Tests inject a clock and sleeper.

Follow every nonnull continuation token with all original parameters unchanged.
Treat tokens as opaque strings and URL-encode them. Stop only at null; reject
an empty token, a repeated token/cycle, or a cap/deadline violation. A cap is an
incomplete-run failure, never a successful truncated dataset.

Body bytes are capped in the libcurl write callback before copying each chunk;
headers have a separate 64 KiB receipt budget. The raw files contain the original
successful HTTP body bytes (after HTTP framing, without content decoding).
The monotonic deadline bounds network attempts and waits and is checked after
processing and before publication. It cannot interrupt an in-flight local
filesystem syscall.

Files are closed before the collector atomically renames the private
`.incomplete-*` directory to `run-*` on the same filesystem using
`renameat2(RENAME_NOREPLACE)`. The completion manifest is written last. The
collector tries to delete a partial run on error; an interrupted process can
leave the hidden directory. Consumers must accept only final `run-*` directories
with a manifest. The rename protects against observing partial publication or
overwriting any prior path, including an empty directory. No file or directory
`fsync` is done, so a power loss or OS crash can lose or damage even a published
run. The hashes allow consumers to check saved bytes, not to authenticate data.

## Synthetic response examples

These values and symbols are invented. They illustrate the provider's JSON
shape, not historical prices. Use separate synthetic request parameters in
tests; do not send these symbols to Alpaca or replace live responses with them.
Keep fixture provenance (`synthetic`, generator/author, schema source) in a
sidecar file so the response shape stays authentic.

First page, intentionally containing only one requested test symbol:

```json
{
  "bars": {
    "SYNTHA": [
      {"t":"2024-01-02T05:00:00Z","o":101.125,"h":103.5,"l":100.25,"c":102.75,"v":12000,"n":80,"vw":102.3125}
    ]
  },
  "next_page_token": "synthetic-page-2"
}
```

Final page:

```json
{
  "bars": {
    "SYNTHB": [
      {"t":"2024-01-02T05:00:00Z","o":42.5,"h":44.25,"l":41.75,"c":43.25,"v":9000,"n":60,"vw":42.875}
    ]
  },
  "next_page_token": null
}
```

## Dependencies and verification

- Sparrow `sparrow_json` **1.0.0** and transitive `sparrow_core` **1.0.0** (MIT) via
  Alire; `market_alpaca_provider.gpr` imports `sparrow_json.gpr`. Sparrow keeps
  every number's original text and exposes exact integer conversion. The
  adapter rejects duplicate decoded names in every object before field lookup;
  tests include escaped-equivalent names and duplicates in unknown fields.
- System **libcurl 7.87+** (curl license; locally tested with Debian's 8.14.1
  OpenSSL build) via Alire's `libcurl` system crate. This external crate ships no
  GPR; `market_alpaca.gpr` explicitly imports the local `market_alpaca_http.gpr`
  binding and that project links `-lcurl`. Use `libcurl4-openssl-dev`, system CA
  certificates, libc development headers, and libcurl with asynchronous DNS.
- SHA-256 from the selected GNAT runtime (`GNAT.SHA256`, GPL-3.0 with GCC Runtime
  Library Exception). Neither executable needs Python at runtime; `python3`
  independently verifies manifests and hashes in the offline provider tests.

The provider runs on Linux/glibc on a filesystem supporting no-replace rename.
The core projects do not import the provider. Use `make test` with Debian
GNAT/GPRbuild alone; with the [README toolchain](../../README.md#build-with-alire-recommended)
and native prerequisites, run `alr build`, `alr exec -- make test`, and
`alr exec -- make test-alpaca`. Run the demo with
`alr run market --args="inspect tests/fixtures/synthetic_bars.csv"`.

All automated checks use synthetic fixtures. These collector checks use fake
transport; `make test-https` separately exercises the real adapter on loopback:

1. Valid multi-symbol pages normalize identically on repeat runs; pagination
   reaches symbols absent from the first page and follows a token on a short
   or empty page.
2. Invalid fields, out-of-range integers, malformed times, wrong symbols,
   invalid OHLC, duplicate records, and token cycles fail with useful messages.
3. Fake 429/5xx/timeouts obey the retry and time budgets; 401/403 fail once;
   feed fallback never occurs. An injected fake secret never appears in output.
4. A second-page failure and an output-write failure publish no completed run;
   repeated runs do not overwrite one another. Manifests match actual files.
5. Fixtures cover winter/summer daily timestamp offsets and a numeric value
   requiring more precision than the core supports, without silent coercion.
6. The example configuration parses, the documented command builds, existing
   offline checks still pass, and no downloaded data or credentials are tracked.

An authenticated run is a **separate, optional manual integration check** after
the implementation is reviewed and credentials are configured locally. Use
the checked-in fixed window, confirm all three symbols have data, inspect the
manifest and safe failure behavior, and report what actually ran. An unrun
integration check must remain explicitly unverified.

## Primary references

[bars]: https://docs.alpaca.markets/us/reference/stockbars
[bar-schema]: https://docs.alpaca.markets/us/reference/stockbarsingle-1
[faq]: https://docs.alpaca.markets/us/docs/market-data-faq
[plans]: https://docs.alpaca.markets/us/docs/about-market-data-api
[auth]: https://docs.alpaca.markets/us/docs/authentication
[redistribution]: https://alpaca.markets/support/redistribute-alpaca-api

- [Historical multi-symbol bars][bars]
- [US bar fields (same bar object, single-symbol reference)][bar-schema]
- [Historical SIP access, symbol mapping, and bar aggregation][faq]
- [Market-data plan limits][plans]
- [Authentication and host selection][auth]
- [Data redistribution guidance][redistribution]
