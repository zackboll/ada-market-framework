# ALPACA-003 — Historical one-minute bars

Repository qualification ledger, not an authored API-site guide. See the
[reader guide](../intraday-market-data.md) for supported behavior and the
compiled offline example.

## Base and provider contract

Refreshed `origin/main` was `a42bd52311585a3e91af5d652ef16fbc41387e02`, the
verified merge of PR #62. Its tree was `3da68b98c8ab471b2e80f892d3907b6fb6ca9ed1`.
Pinned Alire baseline passed Alpaca, storage, sync, data access, export/import,
replay and SQLite replay. No later main commit was present at initial fetch.

- Alpaca's [historical bars reference](https://docs.alpaca.markets/reference/stockbars)
  specifies inclusive start/end, symbol-first then timestamp sorting, and a
  total page limit of at most 10,000, not a per-symbol limit. Short pages
  need not be terminal; follow `next_page_token`. The provider supports
  additional intervals, feeds, adjustments and bound formats; this adapter
  intentionally does not. We request `1Min` or `1Day`, SIP, raw, USD, ascending
  and explicit `asof` on every page. SIP availability depends on entitlement;
  non-realtime defaults can be delayed by 15 minutes. A refusal is not a
  reason to substitute IEX. No authenticated qualification was performed.
- The [market data FAQ](https://docs.alpaca.markets/docs/market-data-faq)
  describes minute labels as the left edge of an interval, aggregating trades
  by SIP timestamp, and daily labels by the New York day. Trade tape and
  conditions affect which components update; minutes without eligible trades
  need not have a bar. Extended-hours trade rules differ between minute and
  daily aggregates; no regular-hours filter is imposed on returned rows.
- `asof` identifies the underlying entity on the mapping date and can return
  earlier symbols under the requested name. The FAQ documents that rename
  mappings may not be available until the day after a rename. The adapter
  requires a date, not Alpaca's default or `-` opt-out. The label and modeled
  completion do not tell us when a value or subsequent correction became
  available. No point-in-time entitlement, completeness or revision guarantee
  is inferred from an archive, its hashes, or the wall clock.

## Boundaries and qualification

`market-alpaca` uses the generalized request, decoder and collector. The
storage CLI uses the verified request's profile and keeps the SQLite v1 schema.
`Alpaca.Sync` constructs daily requests and checks the returned profile in its
verified import callback. The service policy constructs daily requests from
calendar-date wire inputs; the worker checks the typed profile before
collection or either export, and the versioned export codec independently
checks v1 source metadata. The generic verifier has no network access.
`Market.Replay.Admit`, history observations/availability and analysis, and
research configuration retain their own daily-only admission checks.

The Python oracle independently computes UTC and decimal coefficients,
compares original bytes and hashes, verifies exact intervals and unordered
per-symbol page inventories, and reads SQLite directly. The daily regression
locks a v1 manifest digest after substituting only the random run ID; it also
checks the unchanged raw and CSV bytes. The export test proves a v2 fixture
imports offline before proving both daily exports refuse it. The replay
negative checks that a minute key fails before calling the reader.

## Local performance

`alr -n exec -- make benchmark-intraday` runs bounded invented archives on
ext4. Measurements below are one run on AMD Ryzen 9 7945HX (x86-64), Debian
13, Linux 6.12.121, GNAT 14.2.0 from Alire `gnat_native=14.2.1` with
`gprbuild=25.0.1`, project `-O0`, Python 3.13.5, SQLite 3.46.1. No timing gates.

| Rows | Archives | Decode rows/s | Collect rows/s | Verify rows/s | Import rows/s | Duplicate ms/archive | Indexed 390-row query ms | DB bytes | Peak child RSS KiB |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 390 | 1 | 148,219 | 69,251 | 66,341 | 13,947 | 7.5 | 3.47 | 184,320 | 21,064 |
| 1,950 | 1 | 102,900 | 66,352 | 68,665 | 28,799 | 25.5 | 3.16 | 749,568 | 26,416 |
| 9,750 | 1 | 171,988 | 103,375 | 89,742 | 44,436 | 109.4 | 2.93 | 3,649,536 | 50,852 |
| 107,250 | 11 | 164,761 | 116,790 | 89,013 | 43,871 | 106.4 | 2.80 | 39,542,784 | 53,032 |
| 1,004,250 | 103 | 163,522 | 114,654 | 89,220 | 43,088 | 110.3 | 3.10 | 371,023,872 | 53,668 |

Decode times only in-process page decoding. Other times include process
startup; import and repeat include full verification. The range query includes
CLI/CSV overhead; an independent SQLite plan check confirms indexed timestamp
bounds. RSS is the largest child-process high-water mark per workload, not
combined Python and Ada memory. Cumulative workloads add disjoint histories,
each in at most 10 pages of at most 1,000 rows. Outer batches reproduced CSV
and manifest bytes modulo run ID. Same-archive imports retained the same digest
and inserted no rows; a fresh acquisition gets a distinct provenance digest.
