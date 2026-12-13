# MARKET-DOC-016 — Filesystem policy and local data access

Documents the filesystem policy (`filesystem/src`) and the shared side of
the local market-data protocol (`services/market_data/src/local`), and
promotes both projects from deferred to measured as internal components.
It also documents the service-internal specifications
(`services/market_data/src/service`), which stay excluded. Ada changes are
comments only. Campaign status:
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
project and stays excluded from measurement; its six specifications are
documented as internal engineering interfaces (below), not as library API.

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

Service-internal specifications of `market-data-service`
(`gpr/market_data_service.gpr`, excluded application; not measured by
GNATdoc, written to the same standard and marked internal):

| Unit | Topics |
| --- | --- |
| `Market.Data_Access.Service` | Listener startup checks and locks, the credential check worker, socket mode, admission order, staging, promotion with no-replace rename, deadline handling, failure categories and shutdown. |
| `Market.Data_Access.Worker` | Credential source, `--check` and `--worker` modes, the watchdog, the reply file, collect and export flows with their failure categories, and where credential text is checked. |
| `Market.Data_Access.Policy` | The configuration file rules, `Limits` (default is the ceiling), path rules, the provider request built from a collect request, the capacity reserve, and the archive and staging directories. |
| `Market.Data_Access.Rate` | The attempt ledger, reservation before transport and restamping after, boot identity, durable commit, fail-closed behavior and the single-writer assumption. |
| `Market.Data_Access.Native` | Return conventions of every C helper in `process_linux.c` (process setup, watchdog, locks, socket helpers, spawn and reap, ledger commit and capacity walk). |
| `Market.Data_Access.Files` | Whole-file reads and writes, size limit, no path policy and no durability. |

Every statement was checked against the bodies, `filesystem_linux.c`,
`process_linux.c`, `app/market_data_service`, the callers,
`docs/filesystem.md` and `docs/data-access.md`, which agree with the code.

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
5. **Collect replies are not scanned for credential text.** The worker
   checks the provider request and staging path before collecting, and an
   export reply before writing it; a collect reply carries only counts and
   a validated run ID. Documented as implemented.
6. **The attempt ledger has no lock of its own.** `Market.Data_Access.Rate`
   relies on the state lock (one service per state directory), on running
   at most one worker, and on the listener reading the ledger only while
   no worker runs. Documented as the single-writer assumption.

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
- The service-internal comments are checked by `docs-tokens` only; GNATdoc
  does not render or measure the excluded application project.

## Current-main reconciliation

PR #42 merged as `ead7284706cfb5c7aeccfc23b6864f8c6df20f41`, which contains
PORTFOLIO-001 (#38), PORTFOLIO-002 (#43), OPTIMIZATION-001 (#44) and the
MARKET-DOC-011R1 guard corrections. This candidate merges that main into the
prepared branch (`bf615c2`) with a merge commit; no prepared commit is
rewritten. The scope, coverage GPR and test changes merged without
conflict: `api-scope.json` keeps main's optimization and example projects
and this task's two promotions; the coverage closure imports
`market_optimization.gpr` as well as the filesystem and data access
projects; the measured-package test lists both sets. Two Markdown overlaps
were resolved by hand: the campaign ledger rows and stack table, and the
warning-count paragraph in `api-documentation.md`, whose counts were
remeasured.

The tables above describe the historical stack. Measured on the integrated
tree (GNATdoc 26.0.0 under `alr exec`): 54 measured and published packages,
574/574 declarations and 1311/1311 elements, 0 gaps; warnings 0 public,
144 private-unit, 48 private-part and 8 package-renaming lines. The
portfolio and optimization packages added by main bring no private-unit
warning. Against main, the annotated Ada files change only comments
(`make docs-tokens`). Commit, tree and hosted CI identities are in the PR.

Main then advanced to `466c3147f143b3169fb5f0891c90a35a0fe0a59e` with
OPTIMIZATION-002 (#49, bounded parallel experiment execution). It changes
the optimization sources, tests, examples and guides and the build files,
and merges into this branch without conflict, again with a merge commit.
Remeasured on that tree: 54 packages, 585/585 declarations and 1343/1343
elements, 0 gaps; warnings unchanged (0 public, 144 private-unit, 48
private-part, 8 package-renaming).

Main then advanced to `14e7fe6ae53a53d178c979379af3ec27ec2027d1` with
OPTIMIZATION-003 (#51, deterministic experiment ranking and parameter
sensitivity), which adds `Market.Optimization.Analysis` and `.From_Sweeps`
and changes the optimization specifications, guides, examples and
documentation scope. It merges into this branch without conflict, again with
a merge commit. Remeasured: 56 packages, 650/650 declarations and 1531/1531
elements, 0 gaps; warnings unchanged.
