# MARKET-DOC-016 — Filesystem policy and local data access

Documents the filesystem policy (`filesystem/src`) and the shared side of
the local market-data protocol (`services/market_data/src/local`), and
promotes both projects from deferred to measured as internal components.
Ada changes are comments only. Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-016-filesystem-policy-and-local-data-access).

## Identities

| Item | Value |
| --- | --- |
| Branch | `docs/market-doc-016-filesystem-data-access` |
| Parent (stack position 6) | `docs/market-doc-015-sync-import` at `54efa6f125214c0a7f83ed19afa60ac02533024b` (PR #42) |
| GNATdoc, enhancer, Sparrow | 26.0.0, 0.1.9 and 1.0.0, unchanged |
| Final commit and tree | Recorded in the PR, with hosted CI |

## Scope

| Project | Units | Before | After | Imported by |
| --- | --- | --- | --- | --- |
| `gpr/market_filesystem.gpr` | `Market.Filesystem`, `.Paths`, `.Privacy`; private unit `.Native` | deferred | measured | `market_alpaca_provider.gpr`, `market_session_calendar.gpr`, `market_storage.gpr`, `market_web_private.gpr`, filesystem tests |
| `gpr/market_data_access.gpr` | `Market.Data_Access`, `.Client`, `.Exports`, `.Protocol`, `.Wire` | deferred | measured | `market_data_request.gpr`, `market_data_service.gpr`, `market_storage_export.gpr`, service TLS tests |

Both are internal components, not a supported API. With them measured, the
coverage closure excludes only the Sparrow projects. `Market.Filesystem.Native`
is measured as a private unit (34 warnings) and belongs to MARKET-DOC-018,
like the HTTPS private units; a unit test now keeps it private. The
service itself (`services/market_data/src/service`) is an application
project and stays excluded.

Privacy boundary: only source code, the C bridge and repository guides
were read. The comments describe the code's default socket path, limits,
file modes and protocol, which are already public in the source and in
`docs/data-access.md` and `docs/filesystem.md`; they contain no local
configuration, deployment detail, credential or dataset.

## Coverage

| Measure | Before (DOC-015) | After |
| --- | --- | --- |
| Measured and published packages | 42 | 50 |
| Declarations | 438 | 489 |
| Elements | 1000 | 1083 |
| Gaps | 0 | 0 |
| Gaps when first measured | — | 134 (8 package descriptions, 43 declarations, 83 elements) |
| Specification files: measured / deferred | 37 / 20 | 46 / 11 |
| Warnings: private unit / package renaming | 110 / 7 | 144 / 8 (`Market.Data_Access.Protocol.J`, commented) |

## What is documented

| Unit | Topics |
| --- | --- |
| `Market.Filesystem` | Scope, consumers, dependencies, the race caveat, and the three exceptions with their message categories. |
| `Market.Filesystem.Paths` | The Git-marker rule on both routes, path limits, `.`/`..` handling, creation order and mode, non-transactional creation, `Additional_Bytes`, `Outside_Git_File`'s name rules, and each exception. |
| `Market.Filesystem.Privacy` | What private means for directories and files, no following of final links, `File_Status`, the two-stage check of `Read_Private_File`, `Reserve_Private_File`, directory creation with an exact mode, `mkdtemp` templates, and `renameat2` without replacement. |
| `Market.Data_Access` | Scope, consumers and the credential boundary; the default socket and the request, response, symbol and bar limits; `Invalid_Message`. |
| `Market.Data_Access.Client` | Connect, send and receive deadlines; which failures are `Invalid_Message` and which `Unavailable`; the envelope check of `Succeeded`. |
| `Market.Data_Access.Wire` | Framing, half-close, deadlines and the three exceptions. |
| `Market.Data_Access.Protocol` | The four request objects, `Operation` literals, `Request` fields, the structural scope of `Decode`, `Encode`, `Quote` and the helpers. |
| `Market.Data_Access.Exports` | Schema and parser, the four export exceptions and the failure categories behind them, `Acquisition` field rules, what `Encode` validates and emits, and every check of `Decode`. |

Every statement was checked against the bodies, `filesystem_linux.c`,
the callers, `docs/filesystem.md` and `docs/data-access.md`, which agree
with the code.

## Findings

1. **Trailing comments moved.** `Market.Filesystem.Paths` and
   `Market.Filesystem.Privacy` had comments after their declarations; the
   text now leads the declarations it describes (the standard's preferred
   form), unchanged, with the new tags. Before, GNATdoc used the first
   comment of `Paths`, `Privacy` and `Wire` both as the package description
   and as the first declaration's (coverage state
   `shared-with-declaration`), which coverage counts as a missing package
   description; each package now has its own.
2. **`Read_Private_File` of a missing file raises `Unsafe_Path`.** A missing
   file fails the `Inspect_File` check (`file_not_private`) rather than
   raising `Unavailable`. Documented as implemented.
3. **`Protocol.Decode` checks structure only.** Dates are 10-character
   strings and symbols 1 to 32 characters. The service's
   `Market.Data_Access.Policy` then validates the dates and symbols as
   `docs/data-access.md` describes. Documented as implemented.
4. **Test fixture.** The exclusion unit test used `market_filesystem.gpr` as
   its example of a deferred project; it now uses `market_analysis.gpr` and
   checks that a measured project is not excluded.

## Qualification

Recorded in the PR. Locally, coverage ran under `alr exec` with the
isolated settings of MARKET-DOC-013, the documentation targets ran as in
the workflow, and `make docs-tokens` and `make docs-guard` ran against the
parent branch. `make test-filesystem` and `make test-data-access` run in the
hosted jobs.

## Limitations

- Both projects are measured, not published (Sparrow for data access, and
  not a supported API).
- `Market.Filesystem.Native` has no declaration comments (MARKET-DOC-018).
