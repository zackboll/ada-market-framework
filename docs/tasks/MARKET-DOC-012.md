# MARKET-DOC-012 — Research framework documentation

Documents the research components that BACKTEST-003 moved into
`gpr/market_research.gpr`: `Research_Config`, `Research_Report` and
`Research_Simulation`. Comments only; no declaration, aspect or executable
token changes. Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-012-research-components).

## Identities

| Item | Value |
| --- | --- |
| Branch | `docs/market-doc-012-research` |
| Parent (stack position 2) | `docs/market-doc-011-feature-documentation` at `ea2bbdbd2135c70fc061e432604742e91022b850` (PR #37), on `main` `65626fc` |
| GNATdoc, enhancer | 26.0.0 and 0.1.9, unchanged |
| Final commit and tree | Recorded in the PR, with hosted CI |

## Scope and classification

Packages found in `main` that belong to the reusable research layer:

| Unit | Specification | Consumers | Classification |
| --- | --- | --- | --- |
| `Research_Config` | `services/market_research/src/research_config.ads` | `market-backtest` (`app/backtest/market_backtest_main.adb`), the research terminal (`services/market_research/web`), the research benchmark | Internal engineering API (component, deferred) |
| `Research_Report` | `services/market_research/src/research_report.ads` | `market-backtest`, the research terminal | Internal engineering API |
| `Research_Simulation` | `services/market_research/src/research_simulation.ads` | `market-backtest`, the research terminal (`Research_Results.Execute`) | Internal engineering API |

`gpr/market_research.gpr` is imported only by the two research application
projects and is not an `alire.toml` project file, so it stays a `component`:
nothing outside this repository consumes it, and the comments say it is not
a supported library API. The terminal's own packages (`Research_Jobs`,
`Research_Results`, `Market.Web.Server.Research`) are application internals
under `services/market_research/web` and belong to MARKET-DOC-017.

Before this task the three specifications had 21 visible declarations, 13
without a comment, one-line package descriptions, and 14 findings from
`make docs-guard` replayed on BACKTEST-003 (undocumented subtype, function
and parameters).

## What is documented

| Topic | Where |
| --- | --- |
| Configuration admission: exact member sets (17 file members, 13 selection members), required fields, no defaults or inference, rejected duplicates and unknown members | `Research_Config` description, `Read_Private`, `Select_Scope` |
| File policy: absolute path ≤ 4,096 bytes, directory resolved outside Git, owner-only `0700` directory, owner-only single-link regular file ≤ 512 KiB, no symbolic link, no truncation | `Read_Private` |
| Research identity: what the run hash commits to and excludes; trace, schedule and run hash framing | `Research_Report` description, `Trace_Digest`, `Web_Summary` |
| Strategy configuration: the four kinds, parameter names and bounds, ceiling | `Strategy_Kind`, `Rule`, `Parameters` |
| Dataset and replay selection: key restrictions (raw, `1Day`, `USD`, distinct symbols), approved IDs, ascending startup order | `Configuration`, `Select_Scope` |
| Simulation parameters and portfolio integration | `Configuration.Finance`, `Research_Simulation.Run` |
| Modeled execution timing, data availability, costs, hypothetical versus realized results | `Research_Config` and `Research_Simulation` descriptions |
| Exact versus approximate numbers: eight-place money and shares; RSI thresholds approximate, reported on the exact grid; ratios approximate, never hashed | `Research_Config`, `Research_Report` descriptions, `Parameters` |
| Errors: `Invalid_Config`, `Invalid_Schedule` and its five codes, propagation from `Market.Backtest.Portfolios.Run`, `Program_Error` on report overflow, output prefixes | Exceptions, `Validate_Schedule`, `Web_Summary`, `Write`, `Run` |
| Determinism and output ordering: fixed section order, canonical slot order, parameter hash order | `Research_Report` description, `Parameters` |
| Resource bounds: 32 series, 4,096 sessions, 512 KiB file, 2,048-byte selection, 65,536-byte web report | `Configuration`, `Read_Private`, `Select_Scope`, `Web_Summary` |

## Evidence

Every statement was checked against the bodies in
`services/market_research/src/`, their callers
(`app/backtest/market_backtest_main.adb`,
`services/market_research/web/research_results.adb`,
`services/market_research/web/market-web-server-research.adb`), the
`Market.Backtest.Portfolios`, `Market.Backtest.Costs`,
`Market.Backtest.Money`, `Market.Reference.*`, `Market.Filesystem.Paths` and
`Market.Filesystem.Privacy` contracts and bodies, and
`app/backtest/tests/test_research.py` (duplicate and escaped members, the
512 KiB limit, invalid dates, unsigned eight-place strings, cost ranges,
relative paths, the opening codes, permissions and symbolic links).

Findings while cross-checking:

- `Select_Scope` leaves `Calendar_Path` empty; the terminal keeps the
  calendar it loaded at startup. Now documented on the field and the
  function; no guide described it.
- `Read_Private` decodes the openings but does not compare them with a
  calendar. Both callers call `Validate_Schedule` before capture; the
  contract now says callers must.
- `docs/research-runner.md`, `docs/research-api.md` and the comments agree
  on bounds, member sets, codes and hash framing; no guide change was
  needed.

## Measurement

`gpr/market_research.gpr` imports `market_replay_sqlite.gpr` and
`market_session_calendar.gpr`, which need Sparrow (through Alire); the
documentation job does not provide it, so the project stays `deferred`, and
`make docs-guard` checks it at source level. A local feasibility probe (not
qualification) ran GNATdoc 26.0.0 on a root importing
`market_research.gpr`, with Sparrow 1.0.0 sources from an existing Alire
build and Sparrow's projects listed in `Documentation'Excluded_Project_Files`.
It rendered all three packages with no undocumented-entity warning; the
coverage model read 17 declarations and 47 elements (parameters, return
values, components and literals), all documented, and real package
descriptions. It also
printed `<PackageRenamingDecl ...>` for the four package renamings in
`Research_Config`, which GNATdoc 26.0.0 does not render. Measuring these
packages in CI is part of MARKET-DOC-013, which adds the Sparrow measurement
environment and must account for that output.

## Qualification

Recorded in the PR: `make docs-tokens` and `make docs-guard` against the
parent branch, `make docs-check docs-coverage docs-inventory docs-pages
test-docs test-examples test`, `git diff --check`, and hosted CI, whose
Alire job builds and runs `test-backtest-cli` (the research CLI and its
validation cases) on the annotated sources.

## Current-main reconciliation

PR #37 merged into main as `b053937af3760d917d8c327c5b569cfa017a0376`, including PORTFOLIO-001 and
MARKET-DOC-011R1. This PR merges that revision into its existing branch and
retargets to main. All research source annotation blobs are preserved;
only the shared campaign ledger and this record are updated. Independent
source inspection compared non-comment tokens with current main and
reviewed the configuration, report and simulation contracts against their
bodies and guides. Earlier qualification figures describe the prior stack;
fresh hosted qualification is required for the new integration. No local
compiler or GNATdoc run was performed by the reconciliation reviewer.
