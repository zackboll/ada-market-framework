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

## Local regression and mutation results

- Debian system GNAT (`gnat-14` 14.2.0-19, GPRbuild package 2025.0.0-4)
  passed the core, Alpaca, intraday, HTTPS, SQLite, sync, filesystem, data
  access, export/import, replay, SQLite replay, backtest, portfolio, overfitting,
  examples, storage examples, history web, indicator web and research CLI
  targets in a clean checkout-shaped export. The system build compiled its
  own copy of the pinned Sparrow sources rather than reusing Alire objects.
- Pinned Alire passed the same affected suites (plus the external
  overfitting and research consumers). Historical, collection,
  synchronization and research terminal suites passed their Ada/HTTP checks
  and Chromium tests (6, 10, 2 and 1 browser tests respectively). The optional
  previous client/service test also passed with real baseline binaries rebuilt
  from `4cd140fbda547e63dce125cb4131185e5603e129`; only the alternate loopback
  TLS transport and invented keys were used.
- The isolated mutation driver compiled and rejected 11/11 controls: stored
  daily instead of minute; unaligned page label; shifted interval label;
  unfinished window; missing cross-page order; duplicate observation;
  manifest/profile mismatch; raw/CSV mismatch; daily legacy export; daily
  versioned export with relabeled metadata; and daily replay admission. Clean
  controls ran first; each fault was reverted in the disposable tree and the
  corresponding project rebuilt. No production worktree was mutated.
- Documentation: 113 tooling tests, guard, inventory (129 specifications and
  211 bodies), byte-reproducible build and Chromium source/guide checks passed.
  GNATdoc measured 90 packages with zero measured or accepted gaps. The
  authored pin adds the intraday guide and Ada example and updates the
  architecture, data access, historical API, incremental collection, landing,
  research API and storage inputs. The native/source pins and empty accepted-gap
  baseline are unchanged.

Exact delivery and GitHub trial-merge identities, hosted checks and independent
review request are recorded on the pull request. No inference about real SIP
access or point-in-time availability is supported by these offline results.
