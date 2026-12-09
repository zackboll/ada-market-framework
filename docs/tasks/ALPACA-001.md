# ALPACA-001: Collect a small historical daily-bar dataset

**Status: pending implementation.** This document and the example request are a
specification. They do not mean that a network collector exists or has passed an
Alpaca integration check. The bootstrap's existing offline programs have their
own documented scope.

## Task to give Cline

Implement this task in the public Ada framework. Read `AGENTS.md`, the README,
and the existing Ada packages first. Keep the current offline checks working.
Build a small Ada command that reads `examples/alpaca-request.json`, retrieves
historical stock bars from Alpaca, validates them, and writes one reproducible
local dataset. Keep HTTPS/authentication, vendor JSON decoding, and domain types
separate. Use an ordinary maintained HTTPS/JSON dependency if needed; record its
version and license. Use an established TLS implementation with certificate and
hostname verification. Do not implement cryptography.

Complete the parser, pagination, error handling, and atomic output using
synthetic responses and a fake transport before adding the real HTTP transport.
An injected transport must let every public test run without a key or network.
Keep this change focused on historical data: no account lookup, orders, paper
trading, streaming, corporate-action engine, strategy, GUI, or plugin loader.
Document the resulting CLI and exact build/check commands. State separately
whether the offline checks and an actual authenticated data download were run.
Do not obtain credentials, activate a subscription, or run an authenticated
download as part of implementing this task.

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

Basic access supports historical SIP queries whose `end` is at least 15 minutes
old; its live stock feed is IEX. This task stays well outside that delay. If the
requested feed is refused, report the HTTP status and a safe entitlement error;
never change the feed, date window, or subscription automatically. See
[market-data plans][plans] and [FAQ][faq].

Keep the endpoint fixed to this HTTPS host and path for the production transport.
Reject another endpoint in configuration, and reject redirects. Offline tests
use the injected transport, not an arbitrary network URL.

## Credentials and output

Read `APCA_API_KEY_ID` and `APCA_API_SECRET_KEY` from the process environment,
or from an explicitly selected local credentials file outside the checkout.
Choose one complete source; do not combine half a pair from each source. Send
them only in the `APCA-API-KEY-ID` and `APCA-API-SECRET-KEY` headers. Never accept
key values on the command line or put them in URLs, committed files, manifests,
exceptions, logs, or HTTP traces. A local credentials file must have restricted
permissions; document its format without including a real key. Paper-account
credentials also use `data.alpaca.markets` for market data. See
[authentication][auth].

Require the caller to select an output directory outside the checkout. Resolve
its location before writing, including symlinks; refuse a destination inside
the public repository. Keep downloaded data private. [Alpaca's redistribution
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
  never silently round a value to fit. See [bar field schema][bar-schema].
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

Honor all `bounds` values in the example. Reject invalid values before network
access. Keep requests serial and enforce the minimum interval, including
retries. `max_attempts_per_page` includes the first attempt. Retry only transient
transport failures, HTTP 429, and HTTP 5xx, with bounded exponential backoff.
For throttling, respect valid `Retry-After` or `X-RateLimit-Reset` hints; fail
cleanly if the required wait exceeds the remaining run budget. Do not retry
HTTP 400/401/403, TLS verification failures, invalid JSON, or validation errors.
Use an injectable clock/sleeper so tests do not wait. Log safe status/context,
not raw credential-bearing request headers or arbitrary error bodies.

Follow every nonnull continuation token with all original parameters unchanged.
Treat tokens as opaque strings and URL-encode them. Stop only at null; reject
an empty token, a repeated token/cycle, or a cap/deadline violation. A cap is an
incomplete-run failure, never a successful truncated dataset.

Write successful raw pages, normalized records, and the manifest under a new
temporary run directory in the selected output filesystem. Flush and close the
files, write the completion manifest last, then rename that directory to a new
final run name on the same filesystem. Never overwrite a prior run. Consumers
must accept only completed final runs. Failure leaves no final success dataset;
any retained partial directory must be visibly incomplete. State the actual
crash-durability guarantees of the filesystem operations used.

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

## Acceptance checks

All automated checks use synthetic fixtures/fake transport and no network:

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
