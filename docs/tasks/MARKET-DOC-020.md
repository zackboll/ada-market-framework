# MARKET-DOC-020 — Final comprehensive documentation audit

Audit of MARKET-DOC-CAMPAIGN-003 after the eligible work packages
(MARKET-DOC-011 to 018B). It accounts for every tracked Ada specification
and body, makes that accounting a permanent check, and records the scope
that remains blocked. Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-020-final-documentation-audit).

## Identities

| Item | Value |
| --- | --- |
| Branch | `docs/market-doc-020-audit` |
| Parent (stack position 11) | `docs/market-doc-018b-bodies` at `daf82350475d4be4d6067aed12a398e4afd6c6aa` |
| Audited state | The cumulative documentation stack (positions 1 to 10) on `main` `65626fc`. None of the stack is merged yet; repeat `make docs-inventory docs-coverage` on `main` once it is. |
| GNATdoc, enhancer, Sparrow | 26.0.0, 0.1.9 and 1.0.0, unchanged |
| Final commit and tree | Recorded in the PR, with hosted CI |

## Changes

- `make docs-inventory` classifies every tracked `.adb` as well as every
  `.ads` file and fails on an unclassified one. A body row names its unit,
  kind, the specification it implements (a subunit through its parent),
  its project or exclusion rule, and its code and comment lines.
  `ada_specs.scan_body` reads only the context clause and unit header.
- The test and example exclusion rules in `api-scope.json` cover bodies;
  before this change the 48 test and example bodies matched no rule.
- Every specification and body gets a documentation treatment, described in
  [Documentation treatment](../api-documentation.md#documentation-treatment).
- The feature-work checklist of the
  [documentation standard](../documentation-standard.md#documentation-in-feature-work)
  now covers implementation documentation, new main programs and new source
  directories.

## Accounting

All 87 specifications and 135 bodies are classified; none is generated
(the terminal asset bodies are generated under `build/`, untracked).

| Category (campaign specification) | Treatment | Specifications | Bodies |
| --- | --- | --- | --- |
| Published supported library APIs | published library API | 10 | – |
| Measured supported library APIs awaiting publication | library API awaiting publication | 18 | – |
| Documented internal engineering interfaces | measured engineering interface; application-internal interface | 26 + 12 | – |
| Application entry points | application entry point | – | 11 |
| Private implementation helpers | private implementation unit; implementation | 15 | 76 |
| Tests, examples and generated code | test or example | 6 | 48 |
| Explicitly deferred or unsupported cases | see [Blocked scope](#blocked-scope) | – | – |

The 76 implementation bodies include 3 subunits. The 87 production bodies
have 12,134 code lines and 611 comment lines (lines holding a comment,
including license headers); this is a measurement, not a target.

## Completion criteria

| Criterion | Result | Evidence |
| --- | --- | --- |
| No unclassified production specifications | Met, and extended to bodies | `make docs-inventory`: 87 specifications and 135 bodies classified; a unit test fails if a body is unclassified or the body rules are removed |
| Zero undocumented gaps in all admitted measured scopes | Met | `make docs-coverage`: 54 packages, 54 descriptions, 508 of 508 declarations and 1,114 of 1,114 elements documented, 0 gaps, empty baseline |
| No newly accumulated documentation debt | Met | `make docs-guard` against the parent: no regressions; GNATdoc public and private-unit warnings 0. The 11 private-part warnings are older and blocked (below) |
| Useful documentation of significant internal algorithms and lifecycle behavior | Met for the reviewed scope | MARKET-DOC-018A (private units and parts); MARKET-DOC-018B (17 annotated bodies, and 12 reviewed without change); blocked: `Market.Backtest.Portfolios` and `Market.Strategies.Runner` |
| Current architecture and operational guides | Met, mechanically checked | Updated by MARKET-DOC-011 to 017B. In 83 tracked Markdown files no relative link is broken (the six site-relative example links are verified in the built site by `make docs-check`), every `make` target the guides name exists, and the repository paths they quote exist |
| Verified compiled examples | Met | `make test-examples` (5) and `make test-examples-storage` (1) pass; six compiled example guides in the site |
| Accurate publication scope and limitations | Met | [Publication boundaries](../api-documentation.md#publication-boundaries), [Documentation treatment](../api-documentation.md#documentation-treatment) and [Limitations](../api-documentation.md#limitations) agree with `api-scope.json`, which `docs-check` enforces against the GPRs and the enhancer configuration |
| Permanent feature-development documentation requirements | Met | The feature-work checklist, and CI: `docs-guard`, `docs-coverage`, `docs-inventory` (now with bodies), `docs-check` and the example targets |

The guide check is mechanical: it shows that links, targets and paths
resolve, not that every statement in every guide is still true. Coverage
shows that comments exist, not that they are correct; review does that.

## Blocked scope

| Scope | Dependency | Next action |
| --- | --- | --- |
| `Market.Backtest.Portfolios`: 11 private-part warnings and the body; `Market.Strategies.Runner` body (MARKET-DOC-018C) | PR #38 (PORTFOLIO-001) changes both | After PR #38 merges, document them on a branch from `main` |
| Publication of the 18 library APIs awaiting publication, and source navigation (MARKET-DOC-019, including 005B, 010C and DOC-006) | U1: enhancer 0.1.9 rejects abstract, null and overriding subprogram declarations. v0.1.9 (2026-12-11) is still the latest release on 2026-12-13; upstream development continues, unreleased | When a release fixes U1: verify its provenance and digests, then qualify the expanded scope as MARKET-DOC-019 specifies |
| Package renamings (8 warning lines: `Research_Config`, `Alpaca.JSON.J`, `Market.Data_Access.Protocol.J`, `Alpaca.Sync`) | GNATdoc 26.0.0 does not render package renamings | None in this repository; their comments are checked lexically |

## Findings

1. **Bodies were not accounted for.** The inventory covered specifications
   only, and the exclusion rules matched `.ads` files only, so 48 test and
   example bodies were covered by no rule and nothing would have noticed an
   unclassified body. Fixed and tested.
2. **The feature-work checklist covered interfaces only.** The internal
   standard of MARKET-DOC-018A was not part of what a feature pull request
   must do. Fixed.

## Qualification

Recorded in the PR: the documentation targets (with `make test-docs`
including the new tests and a check that they fail without the change),
`make docs-guard` and `make docs-tokens` against the parent, and the
example targets.
