# MARKET-DOC-020 — Final comprehensive documentation audit

Audit of MARKET-DOC-CAMPAIGN-003 after the eligible work packages
(MARKET-DOC-011 to 018D), refreshed against `main` after PORTFOLIO-001,
PORTFOLIO-002 and OPTIMIZATION-001 to 003. It accounts for every
tracked Ada specification and body, makes that accounting a permanent
check, closes the private-part gap in the regression guard, and records the
scope that remains blocked. None of the counts of the original audit
(`4ac5a49`) are reused. Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-020-final-documentation-audit).

## Identities

| Item | Value |
| --- | --- |
| Branch | `docs/market-doc-020-audit` |
| Parent (stack position 8) | `docs/market-doc-018d-private-types` at `c84f3129c856067a30037ac5c8c3bfbecb43dc09` |
| Audited state | The cumulative documentation stack (positions 1 to 7) on `main` `14e7fe6ae53a53d178c979379af3ec27ec2027d1` (after OPTIMIZATION-003). None of the stack is merged yet; repeat `make docs-inventory docs-coverage docs-guard` on `main` once it is. |
| Integration | The prepared audit (`4ac5a49`, on the old MARKET-DOC-018B `daf8235`) merges position 7 with merge commits, on `main` `466c314` and again on `14e7fe6`; no prepared commit is rewritten. |
| GNATdoc, enhancer, Sparrow | 26.0.0, 0.1.9 and 1.0.0, unchanged |
| Final commit and tree | Recorded in the PR, with hosted CI |

## Changes

- `make docs-inventory` classifies every tracked `.adb` as well as every
  `.ads` file and fails on an unclassified one. A body row names its unit,
  kind, the specification it implements (a subunit through its parent),
  its project or exclusion rule, and its code and comment lines.
  `ada_specs.scan_body` reads only the context clause and unit header.
- The test and example exclusion rules in `api-scope.json` cover bodies and
  every `examples/` directory; before this change the test and example
  bodies matched no rule.
- Every specification and body gets a documentation treatment, described in
  [Documentation treatment](../api-documentation.md#documentation-treatment).
  An exclusion rule decides the treatment even inside a project, so the
  compiled examples in `examples/ada/api_examples.gpr` (classified by
  OPTIMIZATION-001) are tests or examples, not application entry points
  (finding 4).
- `make docs-guard` checks private parts (finding 3). In every classified
  specification outside the test and example rules, rendered or not, a new
  private declaration needs a comment above it and comments for all its
  elements, a changed one for the elements it adds, and existing private
  documentation may not disappear. Editing existing private code, such as a
  constant's value, needs no new comment, so historical code stays editable.
- The feature-work checklist of the
  [documentation standard](../documentation-standard.md#documentation-in-feature-work)
  covers implementation documentation, new main programs and new source
  directories, and the standard describes the private-part rule.

## Accounting

All 95 specifications and 156 bodies are classified; none is generated
(the terminal asset bodies are generated under `build/`, untracked).

| Category (campaign specification) | Treatment | Specifications | Bodies |
| --- | --- | --- | --- |
| Published supported library APIs | published library API | 10 | – |
| Measured supported library APIs awaiting publication | library API awaiting publication | 24 | – |
| Documented internal engineering interfaces | measured engineering interface; application-internal interface | 26 + 12 | – |
| Application entry points | application entry point | – | 11 |
| Private implementation helpers | private implementation unit; implementation | 15 | 82 |
| Tests, examples and generated code | test or example | 8 | 63 |
| Explicitly deferred or unsupported cases | none deferred since MARKET-DOC-017A; see [Blocked scope](#blocked-scope) | – | – |

Compared with the original audit (87 specifications, 135 bodies), the
portfolio and optimization work added 6 library specifications
(`Market.Backtest.Sizing`, `Market.Backtest.Allocation`,
`Market.Optimization`, `Market.Optimization.Sweeps`,
`Market.Optimization.Analysis` and `.From_Sweeps`) with their 6 bodies, 2
example specifications, and 15 test and example bodies. The 82
implementation bodies include 3 subunits. The 93 production bodies have
13,727 code lines and 834 comment lines (lines holding a comment, including
license headers); this is a measurement, not a target.

## Completion criteria

| Criterion | Result | Evidence |
| --- | --- | --- |
| No unclassified production specifications | Met, and extended to bodies | `make docs-inventory`: 95 specifications and 156 bodies classified; unit tests fail if a body is unclassified, if the body rules are removed, or if an example is treated as production code |
| Zero undocumented gaps in all admitted measured scopes | Met | `make docs-coverage`: 60 packages, 60 descriptions, 669 of 669 declarations (including 8 generic formals) and 1,562 of 1,562 elements documented, 0 gaps, empty baseline |
| No newly accumulated documentation debt | Met, and extended to private parts | `make docs-guard` against the parent: no regressions. GNATdoc public, private-unit and private-part warnings are 0 (only the 8 package-renaming lines remain). A lexical review finds no uncommented private declaration in a classified production specification (MARKET-DOC-018C and 018D), and the guard now prevents new ones (finding 3) |
| Useful documentation of significant internal algorithms and lifecycle behavior | Met for the reviewed scope | MARKET-DOC-018A (private units and parts); 018B (17 annotated bodies, 12 reviewed without change); 018C (portfolio ledger, runner, allocation, optimization, sweeps and analysis); 018D (23 private types) |
| Current architecture and operational guides | Met, mechanically checked | Updated by MARKET-DOC-011 to 018C and by the feature tasks. In 95 tracked Markdown files none of 407 relative links is broken (the ten site-relative example links are verified in the built site by `make docs-check`); every `make` target that a command in a guide names exists (the other hits are the Debian package `make` and Florist's upstream `make gen`); every quoted repository path exists, except generated output (`build/`, the terminal's `charts-assets/`), name prefixes, runtime archive layouts, and hypothetical or since-renamed paths in task records |
| Verified compiled examples | Met | `make test-examples` (10) and `make test-examples-storage` (1) pass; eleven compiled example guides in the site |
| Accurate publication scope and limitations | Met | [Publication boundaries](../api-documentation.md#publication-boundaries), [Documentation treatment](../api-documentation.md#documentation-treatment) and [Limitations](../api-documentation.md#limitations) agree with `api-scope.json`, which `docs-check` enforces against the GPRs and the enhancer configuration |
| Permanent feature-development documentation requirements | Met | The feature-work checklist, and CI: `docs-guard` (now with private parts), `docs-coverage`, `docs-inventory` (with bodies), `docs-check` and the example targets |
| New feature PRs maintain their own documentation | Met for public documentation; private parts now guarded | PORTFOLIO-001/002 and OPTIMIZATION-001 to 003 added public declarations without coverage gaps, guides (`docs/portfolio-accounting.md`, `docs/optimization.md`, `docs/optimization-analysis.md`) and five compiled examples. Their private parts were not documented (finding 3) |

The guide check is mechanical: it shows that links, targets and paths
resolve, not that every statement in every guide is still true. Coverage
and the guard show that comments exist, not that they are correct; review
does that.

## Blocked scope

| Scope | Dependency | Next action |
| --- | --- | --- |
| Publication of the 24 library APIs awaiting publication, and source navigation (MARKET-DOC-019, including 005B, 010C and DOC-006) | U1: enhancer 0.1.9 rejects abstract, null and overriding subprogram declarations. Rechecked on 2026-12-13: v0.1.9 (2026-12-11) is still the latest release. Upstream `main` has merged further work since (for example "Extend verified Ada callable profile conformance", #43), none of it released and none describing U1; nothing unpublished is adopted | When a release fixes U1: verify its provenance and digests, then qualify the expanded scope as MARKET-DOC-019 specifies |
| Package renamings (8 warning lines: `Research_Config`, `Alpaca.JSON.J`, `Market.Data_Access.Protocol.J`, `Alpaca.Sync`) | GNATdoc 26.0.0 does not render package renamings | None in this repository; their comments are checked lexically |
| Private types and subtypes | GNATdoc 26.0.0 does not warn about them | None in this repository; `make docs-guard` checks new and changed ones lexically |

`Market.Backtest.Portfolios` and `Market.Strategies.Runner`, blocked in the
original audit by PR #38, are documented by MARKET-DOC-018C.

## OPTIMIZATION-003

PR #51 (OPTIMIZATION-003) opened after MARKET-DOC-018C was pushed and
merged as `14e7fe6` (23:35 UTC on 2026-12-13) while this audit was being
completed. It changes `Market.Optimization` and
`Market.Optimization.Sweeps` and adds `Market.Optimization.Analysis` and
`.From_Sweeps`. A trial merge of its head (`39f8b52`) into this branch,
before it merged, predicted the integration:

- one conflict, in the private part of `market-optimization-sweeps.ads`,
  where #51 adds `Fields` and `Axis_List` next to the MARKET-DOC-018C
  comments; keeping both sides resolves it;
- no failure of the visible-declaration checks of `make docs-guard`: #51
  documents its public declarations, and adds a guide and a compiled
  example;
- 29 failures of the new private-part check: 25 in
  `Market.Optimization.Analysis`, and `Fields`, `Axis_List`,
  `Experiment.Geometry` and `Experiment.Metadata` in `Sweeps`.

The stack was then reconciled with `14e7fe6` as before, each branch
merging its reconciled parent. MARKET-DOC-018C kept both sides of the
conflict and commented the 12 private declarations behind those 29
failures; `make docs-guard` against `main` now passes for the whole stack.

## Findings

1. **Bodies were not accounted for.** The inventory covered specifications
   only, and the exclusion rules matched `.ads` files only, so test and
   example bodies were covered by no rule and nothing would have noticed an
   unclassified body. Fixed and tested.
2. **The feature-work checklist covered interfaces only.** The internal
   standard of MARKET-DOC-018A was not part of what a feature pull request
   must do. Fixed.
3. **Private parts were unguarded.** GNATdoc does not warn about private
   types and subtypes, and the guard checked visible declarations only, so
   feature work could add uncommented private declarations unnoticed.
   Replaying four feature merges through the extended guard (each merge
   commit against its first parent) shows what it would have rejected:
   PORTFOLIO-002 (`c1ec060`) 13 uncommented private declarations or
   elements, OPTIMIZATION-001 (`87ad7c7`) 15 in production specifications
   and 6 in an example that the example rule now excludes, and
   OPTIMIZATION-002 (`466c314`) 5, and OPTIMIZATION-003 (`14e7fe6`) 29.
   MARKET-DOC-018A documented the replay's new `Digest` component and
   MARKET-DOC-018C the rest. Fixed, with
   negative tests that fail without the change.
4. **The examples project hid examples from the example treatment.**
   OPTIMIZATION-001 classified `examples/ada`, which now holds two helper
   specifications, as an excluded application project (`api_examples.gpr`,
   "compiled guide examples and their invented-data helpers"). Merged with
   this audit's broader example rule, the
   inventory counted the example programs as application entry points
   and the two helper specifications as application-internal interfaces;
   the body test failed. Exclusion rules now decide the treatment; a unit
   test checks an example program and a helper specification, and fails
   without the change.

## Qualification

Recorded in the PR: the documentation targets (with `make test-docs`
including the new tests, and checks that they fail without the changes),
`make docs-guard` and `make docs-tokens` against the parent, the example
targets, and the guard replay of the feature merges.
