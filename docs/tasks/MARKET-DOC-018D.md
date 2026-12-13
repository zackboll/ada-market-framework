# MARKET-DOC-018D — Private types that GNATdoc does not report

Fourth part of MARKET-DOC-018 (internal implementation documentation).
GNATdoc 26.0.0 does not warn about undocumented private types and subtypes
(MARKET-DOC-018A, finding 4), so MARKET-DOC-018A left the private
declarations that it did not report. This task comments the 23 that remain
in measured specifications after MARKET-DOC-018C. Ada changes are comments
only.
Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-018d-private-types-that-gnatdoc-does-not-report).

## Identities

| Item | Value |
| --- | --- |
| Branch | `docs/market-doc-018d-private-types` |
| Parent (stack position 7) | `docs/market-doc-018c-portfolios` at `1bafab4852e2a17b57fcbcfdd270f6d707890a47` |
| GNATdoc, enhancer, Sparrow | 26.0.0, 0.1.9 and 1.0.0, unchanged |
| Final commit and tree | Recorded in the PR, with hosted CI |

## Method

A lexical review of every tracked specification (the same scanner that
`make docs-guard` uses for source-level checks) listed each private-part or
private-unit declaration without a comment, and each component,
discriminant or literal that its comment does not name. On the integrated
tree after MARKET-DOC-018C it found 25 declarations: 23 in measured
specifications, documented here, and 2 in the uncommented example
`strategies/examples/example_averages.ads`, which is outside the measured
scope and left as is.

## What the comments explain

| Declarations | What the comments explain |
| --- | --- |
| `State` of `Market.Indicators.SMA`, `.EMA`, `.ATR`, `.RSI`, `.Bollinger`, `.MACD` | Each component (series binding, ring of exact closes, period and precomputed weight, seed sum or average, previous close, MACD's first-close offset, latest result) and why a failed update leaves the state unchanged. |
| `Alpaca.HTTPS.Client` | The client holds only its credential snapshot; each request has its own libcurl handle. |
| `Alpaca.Collector.Work_Budget` | Deadline, request spacing carried into the next run, and attempts counted before the request is sent. |
| `Alpaca.JSON.Document` | The wrapper and its capacity discriminants. |
| `Alpaca.Requests.Request` | That only `Parse` builds it, and the meaning of each validated field. |
| `Market.Data_Access.Exports.Dataset` | That only `Decode` builds it, after cross-checking document and CSV. |
| `Market.Bars.Bar` | The `Stored_` components and their validation. |
| `Market.Collection.Session_Calendar` | Its fields, the default empty identity that operations reject, and the byte digest set only by `Market.Collection.Calendars`. |
| `Instance` and helpers of the reference strategies `Buy_Hold`, `Cash`, `Dual_SMA`, `RSI` | Configuration state, per-slot indicators and flags, and how `Start` makes an instance reusable. |

## Findings

1. **No check covers private declarations.** The lexical review finds what
   GNATdoc misses, but it is a local aid; nothing prevents new uncommented
   private declarations. MARKET-DOC-020 evaluates whether to report or gate
   them.

## Results

| Measure | Before | After |
| --- | --- | --- |
| Uncommented private declarations in measured specifications (lexical review) | 23 | 0 |
| GNATdoc private-unit and private-part warnings | 0 and 0 | unchanged |
| Coverage | 58 packages, 0 gaps | unchanged |

`make docs-tokens` against the parent reports 17 changed Ada files with
only comments and layout changed.

## Qualification

Recorded in the PR. Locally, under `alr exec` with the Debian GNAT 14.2.0
toolchain: the documentation targets as in the workflow, `make docs-tokens`
and `make docs-guard` against the parent branch, and the functional suites
of the annotated components.

## Limitations

- The review is lexical: it confirms that a comment exists and names each
  component, not that the comment is accurate. Each comment was checked
  against the body by hand.
- `strategies/examples/example_averages.ads` has no comments in its public
  part either; it is example code, outside the measured scope.
