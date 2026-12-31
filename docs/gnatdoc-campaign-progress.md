# GNATdoc documentation campaign

Long-running work to document the Ada sources, run in parallel with feature
development. Since MARKET-DOC-011, feature pull requests document their own
changes ([checklist](documentation-standard.md#documentation-in-feature-work));
this campaign owns the historical backlog, the documented scope and the
tooling, not newly introduced interfaces. Tooling and targets:
[API documentation](api-documentation.md). Rules for comments:
[documentation standard](documentation-standard.md).

## Progress

| Task | Scope | Status |
| --- | --- | --- |
| MARKET-DOC-001 | Tooling, portal, standard, inventory, coverage baseline, regression check; reconciled with REPLAY-001 (R1) | Merged: PR #23, `main` `54779627c81f45574e9c7afe987c977eacddb10b` (2026-12-13 UTC) |
| MARKET-DOC-002 (DOC-002) | `Market`, `Market.Bars`, `Market.Fixtures`; [record](tasks/MARKET-DOC-002.md) | Merged: PR #25, `main` `7b2aace712694919778896dd4aa581b356fde149` (2026-12-13 UTC) |
| MARKET-DOC-009 (DOC-009) | GitHub Pages publication of `main`; [record](tasks/MARKET-DOC-009.md) | Merged: PR #26, `main` `a53ec94762d3d7675f2141468e6a5105ec975728` (2026-12-13 UTC); live site verified |
| MARKET-DOC-003 (DOC-003) | `Market.Indicators` and its six public children; [record](tasks/MARKET-DOC-003.md) | Merged: PR #28, `main` `698a5ae8d58e7260e07e0826c7a08957ebff711c` (2026-12-13 UTC); live site verified |
| MARKET-DOC-005A (part of DOC-005) | Document `Market.Storage` (measured; publication unchanged); [record](tasks/MARKET-DOC-005A.md) | Merged: PR #29, `main` `eba341bfd8a169c6ee100bfa4c547b76aac96127` (2026-12-13 UTC); live site verified |
| MARKET-DOC-010A (part of DOC-010) | Document `Market.Collection` (measured); [record](tasks/MARKET-DOC-010A.md) | Merged: PR #30, `main` `3479ad8c8ac5a5dc036de88a8c2eda950597f4de` (2026-12-13 UTC); live site verified |
| MARKET-DOC-010B (part of DOC-010) | Document `Market.Replay` (measured); [record](tasks/MARKET-DOC-010B.md) | Merged: PR #31, `main` `b2bf0a4ef84b259a025f09a7a39b620e569f1b63` (2026-12-13 UTC); live site verified |
| MARKET-DOC-008 (DOC-008) | Compiled API examples shown verbatim in Markdown guides; [record](tasks/MARKET-DOC-008.md) | Merged: PR #33, `main` `b744f026ae6657a74b3285eb4c8a529ea2cd203a` (2026-12-13 UTC); live site verified |
| MARKET-DOC-011 | Documentation in feature development: `AGENTS.md`, feature checklist, `make docs-guard` in the API documentation workflow; [record](tasks/MARKET-DOC-011.md) | Merged: PR #37, `main` `b053937af3760d917d8c327c5b569cfa017a0376` (MARKET-DOC-011R1) |
| MARKET-DOC-012 | `Research_Config`, `Research_Report`, `Research_Simulation` (internal engineering API); [record](tasks/MARKET-DOC-012.md) | Merged: PR #39, `main` `294a947148b4df16efd76b58d2e33d6ff06fdd4e` |
| MARKET-DOC-013 | `Market.Storage.SQLite`, `Market.Replay.SQLite`, `Market.Collection.Calendars`; Sparrow in the measurement environment; storage, replay capture, calendar and research projects measured; [record](tasks/MARKET-DOC-013.md) | Merged: PR #40, `main` `e65edd5dffc78a4f403276e245d6e37aab4607a1` |
| MARKET-DOC-014 | Alpaca provider and HTTPS transport (`providers/alpaca/src`, `providers/alpaca/https`), measured as internal components; [record](tasks/MARKET-DOC-014.md) | Merged: PR #41, `main` `947028fa0227b96b08d926d8e8349c6586e1a036` |
| MARKET-DOC-015 | `Alpaca.Sync`, `Alpaca.Storage_Import`, `Market.Data_Access.Storage_Import` (synchronization, archive import and export import), measured as internal components; [record](tasks/MARKET-DOC-015.md) | Merged: PR #42, `main` `ead7284706cfb5c7aeccfc23b6864f8c6df20f41` |
| MARKET-DOC-016 | `Market.Filesystem` and its children, `Market.Data_Access` and its local children, measured as internal components; [record](tasks/MARKET-DOC-016.md) | Merged: PR #52 (consolidated), `main` `26c9e058ace29f6e7dddc5faa38f303ae0c5774b` (2026-12-14 UTC); live site verified |
| MARKET-DOC-017A (part of DOC-017) | `Market.Web`, `Market.Web.Server` and its private part, the private `Market.Web` children, `Market.Web.Server.Local_Auth`, `Sparrow.Http.Requests.Market_Local` and `Market.Analysis`, measured as internal components; [record](tasks/MARKET-DOC-017A.md) | Merged: PR #52 (consolidated), `main` `26c9e058ace29f6e7dddc5faa38f303ae0c5774b` (2026-12-14 UTC); live site verified |
| MARKET-DOC-017B (part of DOC-017) | History, collection and research compositions (`Market.Web.Server.History`, `.History.Collection`, `.Research`, `Market.Data_Access.Coordinator`, `Research_Jobs`, `Research_Results`) and the 11 main procedures, documented in their application projects (excluded, not measured); [record](tasks/MARKET-DOC-017B.md) | Merged: PR #52 (consolidated), `main` `26c9e058ace29f6e7dddc5faa38f303ae0c5774b` (2026-12-14 UTC); live site verified |
| MARKET-DOC-018A (part of DOC-018) | Internal documentation standard; every private unit, and every private-part declaration GNATdoc reports, of the measured projects except `Market.Backtest.Portfolios` (private-unit warnings 144 → 0, private-part 48 → 11); [record](tasks/MARKET-DOC-018A.md) | Merged: PR #52 (consolidated), `main` `26c9e058ace29f6e7dddc5faa38f303ae0c5774b` (2026-12-14 UTC); live site verified |
| MARKET-DOC-018B (part of DOC-018) | Complex implementation bodies (collection coordinator, market-data service, worker and rate ledger, SQLite backend, planner, replay, backtest, performance metrics, money rounding, bar parsing, HTTP request validation, terminal compositions, dataset writer, synchronization, archive import) and the token-check lexer fix; [record](tasks/MARKET-DOC-018B.md) | Merged: PR #52 (consolidated), `main` `26c9e058ace29f6e7dddc5faa38f303ae0c5774b` (2026-12-14 UTC); live site verified |
| MARKET-DOC-018C (part of DOC-018) | Private parts and bodies of `Market.Backtest.Portfolios`, `Market.Strategies.Runner`, `Market.Backtest.Allocation`, `Market.Optimization` and `.Sweeps`, and the `Market.Backtest.Sizing` body, as added or changed by PORTFOLIO-001/002 and OPTIMIZATION-001/002 (private-part warnings 11 → 0); [record](tasks/MARKET-DOC-018C.md) | Merged: PR #52 (consolidated), `main` `26c9e058ace29f6e7dddc5faa38f303ae0c5774b` (2026-12-14 UTC); live site verified |
| MARKET-DOC-018D (part of DOC-018) | The 23 older uncommented private declarations in measured specifications, which GNATdoc does not report (indicator states, Alpaca client, budget, JSON and request types, export dataset, bar, session calendar, reference strategies); [record](tasks/MARKET-DOC-018D.md) | Merged: PR #52 (consolidated), `main` `26c9e058ace29f6e7dddc5faa38f303ae0c5774b` (2026-12-14 UTC); live site verified |
| MARKET-DOC-020R1 | Audit refresh after VALIDATION-001 and 002: validation private parts and body invariants, recounted inventory and coverage; [record](tasks/MARKET-DOC-020R1.md) | Merged: PR #56 (consolidated), `main` `9e8d2750b506631494a6ea575d0cebd4bc9efdec` (2026-12-14 UTC); live site verified |
| MARKET-DOC-021A | Specification source navigation (enhancer schema 1) qualified, with independent page, link and browser checks; [record](tasks/MARKET-DOC-021A.md) | Merged: PR #56 (consolidated), `main` `9e8d2750b506631494a6ea575d0cebd4bc9efdec` (2026-12-14 UTC); live site verified |
| MARKET-DOC-021B | Implementation source navigation (schema 2) qualified and enabled; omitted body links inventoried; [record](tasks/MARKET-DOC-021B.md) | Merged: PR #56 (consolidated), `main` `9e8d2750b506631494a6ea575d0cebd4bc9efdec` (2026-12-14 UTC); live site verified |
| MARKET-DOC-022 | Source-view evidence lifecycle: `docs-source-pin` targets, stale-evidence detection in CI, review listing, feature checklist; [record](tasks/MARKET-DOC-022.md) | Merged: PR #56 (consolidated), `main` `9e8d2750b506631494a6ea575d0cebd4bc9efdec` (2026-12-14 UTC); live site verified |
| MARKET-DOC-023 | Documentation enforcement review and required-check recommendation (branch protection unchanged); [record](tasks/MARKET-DOC-023.md) | Merged: PR #56 (consolidated), `main` `9e8d2750b506631494a6ea575d0cebd4bc9efdec` (2026-12-14 UTC); live site verified |
| MARKET-DOC-024 | Semantic audit of replay, accounting, optimization and validation documentation; 13 corrections; [record](tasks/MARKET-DOC-024.md) | Merged: PR #56 (consolidated), `main` `9e8d2750b506631494a6ea575d0cebd4bc9efdec` (2026-12-14 UTC); live site verified |
| MARKET-DOC-020R2 | Walk-forward and training implementation comments and the `Market.Validation` description (deferred from 020R1 until VALIDATION-003 merged); review of the VALIDATION-004 documentation, 8 corrections; [record](tasks/MARKET-DOC-020R2.md) | Merged: PR #59 (consolidated), `main` `e73e82ca548cf6b2e2ffc56ad778f72ed68d1cfd` (2026-12-15 UTC); live site verified |
| MARKET-DOC-025 | Guides published in the enhancer's `authored-markdown` mode: contract, refresh and stale-evidence checks, independent page checks; [record](tasks/MARKET-DOC-025.md) | Merged: PR #59 (consolidated), `main` `e73e82ca548cf6b2e2ffc56ad778f72ed68d1cfd` (2026-12-15 UTC); live site verified |
| MARKET-DOC-026 | Ada example highlighting and example API links (38), with a Chromium check of text, focus, selection, contrast, links and narrow layout; [record](tasks/MARKET-DOC-026.md) | Merged: PR #59 (consolidated), `main` `e73e82ca548cf6b2e2ffc56ad778f72ed68d1cfd` (2026-12-15 UTC); live site verified |
| MARKET-DOC-027 | 39 guides published (24 component guides added), every `docs/*.md` classified, new landing page, 30 new prose API links (53 in all); [record](tasks/MARKET-DOC-027.md) | Merged: PR #59 (consolidated), `main` `e73e82ca548cf6b2e2ffc56ad778f72ed68d1cfd` (2026-12-15 UTC); live site verified |
| MARKET-DOC-019 | Expanded publication: 91 packages in 12 libraries (includes 005B and 010C); [record](tasks/MARKET-DOC-019.md) | Merged: PR #97 (consolidated), `main` `f0c61adeafd6265e5be140daa4d8b8137dce18b9` (2026-12-30 UTC); live site verified; `market_optimization` blocked by U13 |
| MARKET-DOC-028 | Enhancer 0.1.10 adopted; [record](tasks/MARKET-DOC-028.md) | Merged: PR #97 (consolidated), `main` `f0c61adeafd6265e5be140daa4d8b8137dce18b9` (2026-12-30 UTC); live site verified |
| MARKET-DOC-029 | Source navigation for every newly published package; [record](tasks/MARKET-DOC-029.md) | Merged: PR #97 (consolidated), `main` `f0c61adeafd6265e5be140daa4d8b8137dce18b9` (2026-12-30 UTC); live site verified |
| MARKET-DOC-030 | Guides, examples and landing page linked to the expanded API; [record](tasks/MARKET-DOC-030.md) | Merged: PR #97 (consolidated), `main` `f0c61adeafd6265e5be140daa4d8b8137dce18b9` (2026-12-30 UTC); live site verified |
| MARKET-DOC-031 | Semantic audit of the newly published contracts; [record](tasks/MARKET-DOC-031.md) | Merged: PR #97 (consolidated), `main` `f0c61adeafd6265e5be140daa4d8b8137dce18b9` (2026-12-30 UTC); live site verified |
| MARKET-DOC-032 | Documentation checks extended to the new scope; [record](tasks/MARKET-DOC-032.md) | Merged: PR #97 (consolidated), `main` `f0c61adeafd6265e5be140daa4d8b8137dce18b9` (2026-12-30 UTC); live site verified |
| MARKET-DOC-033 | Getting-started guide and an application built outside the source tree; [record](tasks/MARKET-DOC-033.md) | Merged: PR #102 (consolidated), `main` `24f5cb5176df6230dba2fc89feab577d2e8fa3a9` (2026-12-31 UTC); live site verified |
| MARKET-DOC-034 | Daily and minute research tutorials with two compiled programs; [record](tasks/MARKET-DOC-034.md) | Merged: PR #102 (consolidated), `main` `24f5cb5176df6230dba2fc89feab577d2e8fa3a9` (2026-12-31 UTC); live site verified |
| MARKET-DOC-035 | Architecture guide revised; library selection and extension guides; [record](tasks/MARKET-DOC-035.md) | Merged: PR #102 (consolidated), `main` `24f5cb5176df6230dba2fc89feab577d2e8fa3a9` (2026-12-31 UTC); live site verified |
| MARKET-DOC-036 | Operations and troubleshooting guides; outdated service documentation corrected; [record](tasks/MARKET-DOC-036.md) | Merged: PR #102 (consolidated), `main` `24f5cb5176df6230dba2fc89feab577d2e8fa3a9` (2026-12-31 UTC); live site verified |
| MARKET-DOC-037 | Landing page and README organized by reader goals; excerpt and dependency-table checks; [record](tasks/MARKET-DOC-037.md) | Merged: PR #102 (consolidated), `main` `24f5cb5176df6230dba2fc89feab577d2e8fa3a9` (2026-12-31 UTC); live site verified |
| MARKET-DOC-020 | Final documentation audit: every specification and body accounted for and given a documentation treatment by `make docs-inventory`, private parts guarded by `make docs-guard`, completion criteria, blocked scope; [record](tasks/MARKET-DOC-020.md) | Merged: PR #52 (consolidated), `main` `26c9e058ace29f6e7dddc5faa38f303ae0c5774b` (2026-12-14 UTC); live site verified; refreshed by MARKET-DOC-020R1 and 020R2 |
| MARKET-DOC-CAMPAIGN-008-PREP | Campaign 007 closed, upstream reports U13 and U14, acceptance matrix, backlog audit; [record](tasks/MARKET-DOC-CAMPAIGN-008-PREP.md) | In review |
| DOC-004 | Upstream findings; [state against 0.1.10 and 0.1.11](tasks/ENHANCER-ACCEPTANCE.md#open-findings) | U1, U9 and U10 resolved in 0.1.10; U2 to U7, U11 to U14 open in 0.1.10 and 0.1.11 |
| MARKET-DOC-005B (part of DOC-005) | Publish `Market.Storage` | Delivered by MARKET-DOC-019 |
| MARKET-DOC-010C (part of DOC-010) | Publish `Market.Collection`, `Market.Replay`, `Market.Strategies`, `Market.Replay.SQLite` and `Market.Collection.Calendars` | Delivered by MARKET-DOC-019 |
| MARKET-DOC-006 (DOC-006) | Specification source browsing and pin ownership | Delivered by MARKET-DOC-021A/021B (specifications and bodies) and MARKET-DOC-022 (evidence lifecycle); merged in PR #56 |
| MARKET-DOC-007 (DOC-007) | Support decisions for deferred components | Replaced by MARKET-DOC-012 to 017, which classify each component by its actual consumers |

Update this table and the coverage section when a task merges. Coverage
numbers come from `make docs-coverage` (`build/docs/reports/coverage.md`).

## Campaign stack and resume point

### MARKET-DOC-CAMPAIGN-008-PREP

Started 2026-12-31 UTC from `main` `24f5cb5176df6230dba2fc89feab577d2e8fa3a9`,
which has CAMPAIGN-007 (#102). It closes that campaign, prepares the reports of U13
and U14 for the enhancer campaign, defines how the next release is accepted, and
corrects what a last audit found. The enhancer pin and the published scope do
not change: [report](tasks/MARKET-DOC-CAMPAIGN-008-PREP.md).

**Resume point.** The documentation that does not depend on the enhancer is
complete for the code on `main`. Three things reopen it:

- A new enhancer release: follow the
  [acceptance matrix](tasks/ENHANCER-ACCEPTANCE.md#how-to-test-a-release).
- A release that resolves U13: publish `gpr/market_optimization.gpr`.
- A new feature: extend the matching guide and, if it adds a message or an exit
  code, [troubleshooting](troubleshooting.md).

### MARKET-DOC-CAMPAIGN-007 (complete)

Started 2026-12-30 UTC from `main` `f0c61adeafd6265e5be140daa4d8b8137dce18b9`,
which has CAMPAIGN-006 (#97). The published API scope and the enhancer pin do not
change. The campaign adds what a reader needs before and around the API:
getting started, two tutorials, library selection, extension, operations and
troubleshooting, and a landing page organized by goals. Figures, qualification
and open points: [report](tasks/MARKET-DOC-CAMPAIGN-007.md).
R1 corrects the findings of the independent manual review: recovery after an
interrupted synchronization, leftover journals and the Alire-only path
([record](tasks/MARKET-DOC-CAMPAIGN-007.md#manual-review-r1)).

**Merged and published.** The owner merged PR #102 on 2026-12-31 (UTC) as
`24f5cb5176df6230dba2fc89feab577d2e8fa3a9`, tree
`49b618faa503697631b9ebcf4ca6264c971a8293`, the tree reviewed at `0e0d9f0`. Run
[52901377187](https://github.com/zackboll/ada-market-framework/actions/runs/52901377187)
built, checked and deployed it. `verify-live` found the public site identical to
the build: 349 URLs, site SHA-256
`6df0132f2b0c0a3cac5f5573cc4d14d972122091dbd29c3465d87eeec3c942c7`.

### MARKET-DOC-CAMPAIGN-006 (complete)

Started 2026-12-25 UTC from `main` `fff3625f7944a97808db6e622f084604b5a25d1b`,
which has CAMPAIGN-005 (#59). Enhancer 0.1.10 resolves U1, so the site grows
from 10 packages to 91. Figures, package matrix, upstream findings and
qualification: [report](tasks/MARKET-DOC-CAMPAIGN-006.md).
R1 corrects the findings of the owner's independent review: names are
resolved where they stand, reviewed exceptions identify each overload, and
evidence commands name the Alire environment
([record](tasks/MARKET-DOC-032.md#second-independent-review-r1)).
R2 merges `main` `3ce0d89` (PRs #96 and #98) and publishes the five packages
of `Market.Reference.Intraday`
([record](tasks/MARKET-DOC-CAMPAIGN-006.md#main-integration-r2)).
R3 merges `main` `c9939ff` (PR #92, VALIDATION-015) and publishes its three
packages of minute parameter stability
([record](tasks/MARKET-DOC-CAMPAIGN-006.md#final-integration-with-validation-015-r3)).

**Complete.** #97 merged as `f0c61ad` on 2026-12-30 (UTC). Its push passed all
three workflows, and `verify-live` found the site identical to the build
(337 files). U13 and U14 remain for a separate enhancer task. When a release
fixes U13, publish `gpr/market_optimization.gpr`; `api-scope.json` records the
condition. The sections below are historical.

### MARKET-DOC-CAMPAIGN-005

Started 2026-12-14 UTC from `main` `5904c7dbe0d21a2fc9f6a8f0b2c650c076a5c8d9`
(tree `90560db6`), which has CAMPAIGN-004 (#56), VALIDATION-003 (#55) and
VALIDATION-004 (#57). GNATdoc 26.0.0 and enhancer 0.1.9 (still the latest
release) are pinned, and the gap baseline is empty. Starting figures:

- 113 tracked specifications and 181 bodies;
- 74 measured packages with 0 gaps;
- 10 published packages, 19 source pages, 55 site files and 16 published
  guide pages (the hub and the 15 example guides), without highlighting.

On `main` the documentation checks passed. The push run of `5904c7d` first
failed in the browser job: `packages.microsoft.com` refused the runner's
`apt-get update` (HTTP 403) during `playwright install --with-deps`. A rerun
of the failed jobs passed, deployed and verified the live site; no change
was made for this runner incident.

**Delivery.** MARKET-DOC-020R2, 025, 026 and 027 are delivered together in
one pull request from `docs/market-doc-campaign-005` to `main`, as the owner
prefers. The result:

- every component guide published beside the API reference, with a
  landing page and every remaining Markdown file classified;
- Ada examples highlighted, with 38 verified example links and 53 verified
  prose links, checked independently and in Chromium;
- guide evidence that feature authors refresh like source-view evidence;
- the deferred validation implementation comments, and 8 corrections from
  the VALIDATION-004 review.

**Reconciliation with VALIDATION-005.** PR #58 merged as `fbe78d7`.
The consolidated delivery retains its bootstrap implementation, tests and
examples. The statistical robustness guide and example join the authored
manifest; the benchmark guide shows the updated compiled program verbatim.
The legacy guide map and architecture hub remain superseded by the authored
contract and landing page. The authored input hashes are refreshed; the
published Ada library and pristine native evidence scope are unchanged.
Fresh qualification must confirm the integrated inventory and coverage.

**Resume point.** After merge, confirm that the push to `main` deploys and
that `verify-live` passes with all 41 guide pages. Report U11 and U12
upstream with U1 to U10. Resume MARKET-DOC-019 when an official enhancer
release fixes U1; publishing more packages will then also link more example
names. A release that fixes U12 would let examples keep `use type` clauses.

### MARKET-DOC-CAMPAIGN-004

Started 2026-12-14 UTC from `main` `8ff2e936479c5e8e82ae1202d5a414790ef3d2f2`
(tree `3205a57ce0339f53ad52bd916bdc7076882c4a5c`). That revision has the
consolidated CAMPAIGN-003 work (#52) and VALIDATION-001 and 002 (#53, #54).
GNATdoc 26.0.0 and enhancer 0.1.9 are pinned, and the gap baseline is empty.
Starting figures:

- 105 tracked specifications and 169 bodies;
- 68 measured packages with 0 gaps;
- 10 published packages and no source browsing.

The push of `8ff2e93` failed the API documentation workflow, so the Pages
deployment was skipped and the live site shows `26c9e05`. #54 had merged
after #52 tightened the guard
([MARKET-DOC-020R1](tasks/MARKET-DOC-020R1.md)).

**Delivery.** MARKET-DOC-020R1, 021A, 021B, 022, 023 and 024 are delivered
together in one pull request from `docs/market-doc-campaign-004` to `main`,
as the owner prefers. The result:

- source navigation for specifications and bodies, with evidence that
  feature authors refresh and reviewers check;
- the validation internals documented, which makes `main`'s guard pass
  again;
- 13 semantic corrections;
- a recommendation for required checks.

MARKET-DOC-019 stays blocked by U1.

**Complete.** #56 merged as `9e8d275`; its push deployed the site and
`verify-live` passed with the 19 source pages. On `5904c7d` (after #57)
`docs-inventory`, `docs-coverage` and `docs-guard` pass. The merge settings
of MARKET-DOC-023 remain the owner's decision. The deferred walk-forward and
training comments and the `Market.Validation` description were written in
MARKET-DOC-020R2 (CAMPAIGN-005). MARKET-DOC-019 remains blocked by U1; U9
and U10 would complete the body links.

### MARKET-DOC-CAMPAIGN-003 (complete)

Started 2026-12-13 from `main` `65626fc1d54a4e8e523e42f4e9cfadcaa335b77b`
(tree `b7e1afc5d0120fbaa1c6ad9c39c474b90ca80eeb`, BACKTEST-003 merged), with
an empty gap baseline and GNATdoc 26.0.0 and enhancer 0.1.9 pinned. Starting
figures (recalculated): 87 tracked specifications and 135 bodies; 25
measured public packages with 313 declarations and 663 elements, 0 gaps; 10
published packages; 42 deferred specification files. Outside the rendered
scope, 329 of 377 visible production declarations and 41 specifications
have no comment (lexical count, [MARKET-DOC-011](tasks/MARKET-DOC-011.md)).

The PRs form a stack, as in campaign 002, because each updates this ledger
and most change the documented scope. Owner merges with merge commits are
reconciled by merging the new `main` into the next branch and pushing a fast
forward; descendants keep their commit identities. At most four PRs wait on
an unmerged parent. The campaign does not approve, merge or enable
auto-merge.

**Consolidated delivery (owner requested).** The eight remaining eligible
work packages (MARKET-DOC-016, 017A/B, 018A–D and 020) are delivered together
in one pull request from `docs/market-doc-campaign-003-consolidated` to `main`. All prepared
commits and original branch tips are preserved. PRs #45, #46, #47, #48 and #50
are superseded by the consolidated delivery; no individual follow-on PRs are
needed for these tasks. The original stack below is retained as historical
provenance, not an active merge sequence. MARKET-DOC-019 remains blocked by
the official enhancer release dependency.

| Position | Task | Branch | Parent | PR |
| --- | --- | --- | --- | --- |
| 1 | MARKET-DOC-016 | `docs/market-doc-016-filesystem-data-access` | `main` `14e7fe6` | #45 |
| 2 | MARKET-DOC-017A | `docs/market-doc-017-http-analysis` | position 1 | #46 |
| 3 | MARKET-DOC-017B | `docs/market-doc-017b-terminals` | position 2 | #47 |
| 4 | MARKET-DOC-018A | `docs/market-doc-018-internals` | position 3 | #48 |
| 5 | MARKET-DOC-018B | `docs/market-doc-018b-bodies` | position 4 | #50 |
| 6 | MARKET-DOC-018C | `docs/market-doc-018c-portfolios` | position 5 | waits for room |
| 7 | MARKET-DOC-018D | `docs/market-doc-018d-private-types` | position 6 | waits for room |
| 8 | MARKET-DOC-020 | `docs/market-doc-020-audit` | position 7 | waits for room |

**Restack 1 (campaign 003).** PR #37 (MARKET-DOC-011R1) merged as `b053937`,
including PORTFOLIO-001 and the guard corrections. MARKET-DOC-012 merges that
main into its existing branch, preserves all three annotated specifications,
and retargets to main. Descendants retain their branches; reconcile them
against the next merged main. Qualification is recorded in PR #39.

**Restack 2 (campaign 003).** PR #39 merged as `294a947`, including the
corrected documentation guard and PORTFOLIO-001. MARKET-DOC-013 merges that
main into its branch, retains the portfolio example and all guard tests,
and retargets to main. Descendants keep their branches. Fresh hosted CI
qualifies the integrated candidate; see PR #40.

**Restack 3 (campaign 003).** PR #40 merged as `e65edd5`, preserving
PORTFOLIO-001 and the corrected documentation guard. MARKET-DOC-014 merges
that main into its branch and retargets to main. The Alpaca annotations,
coverage expansion, guard corrections and portfolio checks are retained.
Descendants keep their branches. Fresh hosted CI qualifies the integrated
candidate; see PR #41.

**Restack 4 (campaign 003).** PR #41 merged as `947028f`. Main subsequently
advanced to `87ad7c7` with OPTIMIZATION-001 (#44), in addition to
PORTFOLIO-001 and PORTFOLIO-002. MARKET-DOC-015 merges that main into its
branch and retargets to main. The corrected regression guard, portfolio
and optimization packages, tests and examples, generic formal coverage,
and synchronization and import coverage expansion are retained.
Fresh hosted CI qualifies the integrated candidate; see PR #42.

**Restack 5 (campaign 003).** PR #42 merged as `ead7284`, which already
contains PORTFOLIO-001, PORTFOLIO-002, OPTIMIZATION-001 and the
MARKET-DOC-011R1 guard corrections. MARKET-DOC-016 merges that main into
its existing branch (`bf615c2`) and targets main. The filesystem and data
access annotations and coverage expansion are retained together with the
corrected regression guard and its tests, generic formal coverage, and the
portfolio and optimization packages, tests, examples and guides. The
prepared descendants merge their reconciled parent in order; see the
MARKET-DOC-016 task record. Main then advanced to `466c314` with
OPTIMIZATION-002 (#49), which MARKET-DOC-016 and its descendants merge in
the same way, without conflict, and then to `14e7fe6` with OPTIMIZATION-003
(#51, experiment ranking and sensitivity), merged the same way.

**Outcome.** Merged as PR #52 (`26c9e05`, 2026-12-14 UTC) and deployed; the
final audit checks were repeated on the following `main` by
MARKET-DOC-020R1.

### MARKET-DOC-CAMPAIGN-002 (complete)

MARKET-DOC-CAMPAIGN-002 (from 2026-12-13) worked through the tasks above as a
stack of pull requests, because each one updates this ledger and the
coverage baseline. The first open PR targets `main`; each later PR targets
its predecessor's branch, so its diff shows only its own task. At most four
PRs wait on another unmerged PR. The campaign does not merge, approve or
enable auto-merge on its own PRs. When a parent merges, its descendants are
reconciled with the merged `main` without replaying merged commits (by
rebasing, or from restack 3 by merging, as the owner does), the next PR is
retargeted to `main`, and affected branches are requalified.
Exact commit, tree and CI identities are in each PR description and task
record.

No campaign PR is open: the stack is empty.

**Restack 1 (2026-12-13).** BACKTEST-001 (PR #27) merged as `fd3a370`, then
MARKET-DOC-009 (PR #26) as merge commit `a53ec94` (parents `fd3a370` and the
PR head `d5d254b`). The MARKET-DOC-003 commit was rebased onto `a53ec94` with
`git rebase --onto origin/main d5d254b`, so no MARKET-DOC-009 commit was
replayed, and its PR was retargeted to `main`. The later positions were
rebased onto their new parents in order. BACKTEST-001 changed no source that
these tasks document; its new `Market.Backtest`, `Market.Replay` and
`Market.Strategies.Runner` declarations were already fully documented.

**Restack 2 (2026-12-13).** MARKET-DOC-003 (PR #28) merged as merge commit
`698a5ae` (parents `a53ec94` and the PR head `927b72e`); its tree equals
the PR head's tree. Position 1's commits already sat on `927b72e`, so
none was replayed: its PR was retargeted to `main` and a reconciliation
commit updated this ledger and its task record. The later positions were
rebased onto their new parents in order.

**Restack 3 (2026-12-13).** The owner integrated three PRs with merge
commits. BACKTEST-002 (PR #32) merged as `35a654c`. The owner merged that
`main` into MARKET-DOC-005A (`e76ebcf`) and merged PR #29 as `eba341b`
(parents `35a654c` and `e76ebcf`). The owner then did the same for
MARKET-DOC-010A (`5773a2a`, PR #30 merged as `3479ad8`) and merged `main`
into MARKET-DOC-010B (`712044d`), retargeting its PR to `main`. Each merged
tree equals its PR head's tree. Those branches were left as the owner
pushed them, so the MARKET-DOC-010A and 010B task records name their
parents before these merges. MARKET-DOC-008 merged `712044d` in the same
way; its earlier commits are unchanged. BACKTEST-002 added `test-portfolio`
targets at the same places as MARKET-DOC-008's `test-examples` targets;
both are kept. BACKTEST-002's new `Market.Backtest` children and the new
`Market.Strategies.Runner.Run` overload were already fully documented
(0 gaps).

**Restack 4 (2026-12-13).** PR #31 (MARKET-DOC-010B) merged as
`b2bf0a4` (parents `3479ad8` and `712044d`). Its tree equals the
former parent branch's tree (`ce8caf2`). The main API documentation run
[49071133381](https://github.com/zackboll/ada-market-framework/actions/runs/49071133381)
deployed and verified 23 byte-identical URLs. PR #33's prior head `2c47d7f`
and its CI trial merge `8b2efd0` have identical trees (`abf22d4`), and
all six push/PR workflows passed, including both executions of each
example. The remaining PR incorporates `b2bf0a4` as a merge parent and
retargets to `main`; only the campaign ledger and task records change in
this reconciliation. The final head's qualification is tracked in PR #33.

**Restack 5 (2026-12-13).** STRATEGY-002 (PR #34) merged as `f073ff0`.
It added `test-reference-strategies` and `test-backtest-cli` at the same
places in the Makefile, CI and README as MARKET-DOC-008's `test-examples`
targets, so PR #33 conflicted with `main`. Merge commit `3f9e90f` keeps
both sets; outside those three files each side's changes are carried over
unchanged. The architecture guide now also lists the reference strategies
guide.

**Close-out (2026-12-13).** MARKET-DOC-008 (PR #33) merged as merge commit
`b744f02` (parents `f073ff0` and the PR head `8cca65d`); its tree equals the
PR head's tree. The `main` push run 49075301414 deployed it, and
`verify-live` reported the site serving `b744f02` (29 URLs byte-identical).
Every task in the campaign's ordered list is merged: MARKET-DOC-009, 003,
005A, 010A, 010B and 008.

Backlog at campaign start (`main` `7b2aace`, re-measured): 407 accepted gaps:
indicators 124, `Market.Storage` 115, `Market.Collection` 92,
`Market.Replay` 76. Each annotation task is expected to remove its own
package's entries only (283, 168, 76 and 0 remaining).

At the close of campaign 002 every task that could proceed without
outside input was merged (closing record: PR #35, `main` `82dd520`).

## Baseline (MARKET-DOC-001, reconciled in R1)

First measured on `origin/main` commit
`26d7045e1017eee3dac5265c09526d5883b0ba76`, tree
`08cc10d2e7c8a02bb5a5df2f463b5f27cfcd1982`. MARKET-DOC-001R1 merged
`origin/main` commit `563261039a4bd658e90d540c575896253240e525`, tree
`632a18a5e78b7682bb5d6232a03da71bdfa9e22e` (REPLAY-001), and the figures
below describe that tree. Tools: GNATdoc `26.0.0 (20260415)` and
ada-gnatdoc-enhancer 0.1.9. The baseline adds documentation tooling only; no
Ada source changed.

**BACKTEST-001:** `Market.Backtest` enters measured coverage with no accepted
gaps. Its imported strategy and storage projects still prevent publication
under DOC-004 (U1). The new `Market.Replay` metadata and
`Market.Strategies.Runner` overload are also measured with no new gaps. The
historical baseline and publication configuration are unchanged.

### Inventory

`make docs-inventory` classifies all 66 tracked specifications
(`docs/gnatdoc/api-scope.json`); none is unclassified. Declaration counts are
lexical counts of visible parts (`docs/gnatdoc/ada_specs.py`), cross-checked
against GNATdoc for the measured packages.

| Class | Projects | Public units | Private units | Visible declarations |
| --- | --- | --- | --- | --- |
| Library, published | `market_framework`, `market_indicators` | 10 | 2 | 83 public (15 in private units) |
| Library, measured | `market_storage_interface`, `market_collection`, `market_replay` | 3 | 0 | 97 |
| Library, deferred | `market_storage` (SQLite), `market_replay_sqlite`, `market_session_calendar` | 3 | 3 | 21 public (19 in private units) |
| Component, deferred | filesystem, analysis, Alpaca provider and HTTPS, storage import/export, sync, data access, HTTP service | 23 | 9 | 161 public (46 in private units) |
| Application, excluded | history server, collection terminal, data service and others | 9 | 0 | 70 |
| Test file, excluded | `Alpaca.Test_Transport`, `Indicator_Fixtures`, `Probe_Routes`, `Replay_Test_Data` | 4 | 0 | 38 |

**Supported public API.** The README and architecture guide present
`market_framework` and `market_indicators` as importable libraries; both
build standalone without provider, network or persistence dependencies.
`Market.Storage` is the documented backend-independent contract
(`docs/storage.md`). The SQLite backend is a reusable library but depends on
Sparrow through Alire. Component guides describe their packages as building
blocks of this repository's services; whether any is supported for external
callers is left to DOC-007. Applications and test files are not APIs.

**Replay (R1).** `docs/replay.md` tells consumers to import
`market_replay.gpr` and use `Market.Replay` as a standalone library, and
`market_replay_sqlite.gpr` for `Market.Replay.SQLite`; `alire.toml` exports
both. Both are libraries. `Market.Replay`'s public profiles take
`Market.Collection` `Date`, `Timestamp` and `Session_Calendar` values that
the consumer supplies, and the guide names `Market.Collection.Calendars`
`Decode` and `Read_Private` as calendar sources. REPLAY-001 also added
`market_session_calendar.gpr` to `alire.toml`. `market_collection` and
`market_session_calendar` were deferred components; they are now libraries
for that reason. The replay test projects (`replay/tests/replay_tests.gpr`,
`replay/tests/sqlite/replay_sqlite_tests.gpr`) are not APIs; their only
specification, `Replay_Test_Data`, is excluded by the test-file rule.
Publication is deferred for all four libraries
([probe](#replay-publication-probe), DOC-010): `Market.Replay` and
`Market.Collection` are measured instead. `Market.Replay.SQLite` and
`Market.Collection.Calendars` import Sparrow through Alire, which the
documentation job did not fetch, so they were inventoried only (measured
since MARKET-DOC-013).

**Private and implementation-only units** (14 `private package` units):
`Market.Indicators.Rolling`, `Market.Indicators.Smoothing`, the three
`Market.Storage.SQLite` children, `Market.Filesystem.Native`, two Alpaca HTTPS
children, and five `Market.Web` units plus `Market.Web.Assets` (`web/demo`).
Specifications with private parts: 22.

**Generated code and third-party sources.** No tracked Ada file is
generated. Alire dependencies (Sparrow JSON, HTTP and SQLite; libcurl) live
outside the tree and are not imported by the documentation projects. `web/demo/stub` and the test doubles
are classified as part of the component or as excluded tests.

**Dependencies and groupings.** `Market.Indicators` depends only on
`Market.Bars`; `Market.Storage` depends on `Market.Bars` and
`Market.Fixtures`. `Market.Replay` depends on `Market.Bars`,
`Market.Collection`, `Market.Fixtures` and `Market.Storage`;
`Market.Collection` on `Market.Storage`. The portal groups packages by
library project, and the architecture page maps guides to packages.

### Coverage by package

A cell is *documented / total*. A declaration counts as documented when GNATdoc
renders a description for it. Elements count only with their own text (an
`@param`, `@return` or attached component or literal comment). *Description*
is the package description state.

| Package | Description | Types | Constants | Exceptions | Subprograms | Instantiations | Parameters | Return values | Components | Literals |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `Market` | license-header | – | – | – | – | – | – | – | – | – |
| `Market.Bars` | shared-with-declaration | 2/6 | 0/1 | 0/1 | 2/21 | – | 0/30 | 0/19 | – | 0/9 |
| `Market.Fixtures` | license-header | 0/1 | – | 0/1 | 2/3 | 0/1 | 0/7 | 0/2 | 0/7 | – |
| `Market.Indicators` | shared-with-declaration | 1/4 | 0/1 | 0/4 | – | – | – | – | 0/3 | – |
| `Market.Indicators.ATR` | license-header | 0/1 | – | – | 0/5 | – | 0/7 | 0/2 | – | – |
| `Market.Indicators.Bollinger` | license-header | 0/2 | – | – | 0/5 | – | 0/8 | 0/2 | 0/6 | – |
| `Market.Indicators.EMA` | license-header | 0/1 | – | – | 0/5 | – | 0/7 | 0/2 | – | – |
| `Market.Indicators.MACD` | license-header | 0/2 | – | – | 1/6 | – | 0/10 | 0/3 | 0/3 | – |
| `Market.Indicators.RSI` | license-header | 0/1 | – | – | 0/5 | – | 0/7 | 0/2 | – | – |
| `Market.Indicators.SMA` | license-header | 0/1 | – | – | 0/5 | – | 0/7 | 0/2 | – | – |
| `Market.Collection` (measured) | license-header | 0/9 | 0/4 | 0/2 | 3/12 | 0/4 | 0/34 | 0/12 | 2/19 | – |
| `Market.Replay` (measured) | license-header | 0/9 | 0/3 | 0/8 | 6/12 | – | 0/21 | 0/9 | 0/15 | 0/4 |
| `Market.Storage` (measured) | license-header | 1/13 | – | 0/6 | 5/15 | – | 0/51 | 0/4 | 5/31 | 0/5 |
| **Total** | 0/13 present | 4/50 | 0/9 | 0/22 | 19/94 | 0/5 | 0/189 | 0/59 | 7/84 | 0/18 |

Types include subtypes. Summary:

| Scope | Package descriptions | Declarations | Elements | Accepted gaps |
| --- | --- | --- | --- | --- |
| Published (10 packages) | 0/10 | 8/83 | 0/145 | 230 |
| `Market.Storage` | 0/1 | 6/34 | 5/91 | 115 |
| `Market.Collection` (R1) | 0/1 | 3/31 | 2/65 | 92 |
| `Market.Replay` (R1) | 0/1 | 6/32 | 0/49 | 76 |
| Total | 0/13 | 23/180 | 7/350 | 513 |

GNATdoc's public "not documented" warnings (220 published, 500 in the
coverage build) equal the gaps minus package descriptions; `make
docs-coverage` checks this equality, and that GNATdoc renders exactly the
lexically visible declarations of each package.

### Reconciliation with REPLAY-001 (R1)

REPLAY-001 changed no specification in the previously measured scope
(`src`, `indicators/src`, `storage/interface`). After the merge the
measurement of the 11 original packages was unchanged: all 345 baseline
entries were still gaps and there were no others. The baseline was not
regenerated. The only additions are the existing gaps of the two packages
that entered the measured scope, added in one change that leaves every other
line untouched: 92 for `Market.Collection` and 76 for `Market.Replay`. Of the
`Market.Collection` entries, 87 belong to declarations that predate
REPLAY-001. The other 5 belong to its new functions: `Session_Count` has no
documentation, and `Exact_Byte_Digest` has a description but no parameter or
return-value text. These additions are submitted for reviewer approval as the
standard requires.

REPLAY-001's specification changes in deferred projects are inventoried
only: `Market.Replay.SQLite.Capture` (one subprogram) and the new
`Market.Storage.SQLite.With_Read_Snapshot` both have a leading comment, but
neither is rendered by GNATdoc here.

### Presence versus meaningful documentation

Coverage records presence only. The 14 attached descriptions were reviewed
against the code and the standard:

| Assessment | Declarations |
| --- | --- |
| Behavioral, specific to the declaration | `Bars.Bar`, `Bars.Price`, `Bars.Parse_CSV_Row`, `Fixtures.Load`, `Fixtures.Parse`, `Storage.Availability`, `Storage.Bounded_Reader`, `Storage.Import_Dataset`, `Storage.Query` |
| Behavioral, but a group comment GNATdoc attaches to one declaration only | `Bars.Validate_Symbol` (rules for timestamps, prices, volume and high/low that apply to `Validate_Timestamp` and `Create`); `Storage.List_Series` (two overloads: cursor rules shared with `List_Symbols`, callback rules shared by every callback operation); `MACD.Is_Ready` (also describes `Signal_Ready`) |
| Partial | `Indicators.Value` (states that values are approximate; precision is documented only in `docs/indicators.md`) |

R1 reviewed the 9 descriptions and 2 component comments in `Market.Replay`
and `Market.Collection` against `replay/src/market-replay.adb`,
`docs/replay.md` and the planner:

| Assessment | Declarations |
| --- | --- |
| Behavioral, specific to the declaration | `Replay.Advance`, `Replay.Key_At`, `Collection.Build`, `Collection.Exact_Byte_Digest`, components `First` and `Last` of `Collection.Window` (one same-line comment) |
| Behavioral, but a group comment GNATdoc attaches to one declaration only | `Replay.Initialize` (snapshot lifetime, plus the serialization rule for every session and batch operation) |
| Partial | `Replay.Admit` (mostly the `Read` callback contract; the exceptions the body raises, `Invalid_Request`, `Invalid_Observation`, `Limit_Exceeded`, `Incomplete_Coverage` and `Already_Admitted`, are not named); `Replay.Digest` (no encoding, which `docs/replay.md` specifies, and no `Not_Admitted`); `Replay.Observation` (does not name `Absent_Observation`); `Collection.Create_Calendar` (states the calendar's label and time-zone semantics; validation and `Session_Limit` are not described) |

`Market.Replay.SQLite` (deferred) has a single comment directly after
`package ... is`, above `Capture`; by the attribution rules below, GNATdoc
would use it both as the package description and as `Capture`'s description.

No package has a real description. `Market.Storage`, `Market.Collection`,
`Market.Replay` and eight of the published packages show the SPDX header;
`Market.Bars` and
`Market.Indicators` show their first declaration's comment. (MARKET-DOC-002
later added descriptions for `Market`, `Market.Bars` and `Market.Fixtures`;
[below](#market-doc-002-core-packages).)
`Market.Indicators` also has an unattached lifecycle and concurrency comment
at the end of its visible part, which is not published. Much of the missing
behavioral content already exists in tested form in `docs/indicators.md`,
`docs/storage.md` and the README's CSV contract; the follow-on tasks move it
to the specifications.

### GNATdoc attribution findings

Probed with GNATdoc 26.0.0, `--style leading` (minimal packages, no
repository code). These are the basis of the placement rules in the
standard.

- A comment after `package Name is` becomes the package description. When it
  directly precedes the first declaration, it also documents that declaration
  (the `Market.Bars`/`Market.Indicators` case).
- Without it, the comment immediately before `package` is used, and otherwise
  the file's first comment (the SPDX header).
- A leading comment documents only the next declaration.
- Comments immediately above enumeration literals and record components, and
  same-line comments after components, document them.
- `@param`, `@return` and `@exception` render as Parameters, Return Value and
  Raised exceptions.
- A comment followed by `private` is not published.
- With the trailing and `gnat` styles, the leading comment on `Market.Bars.Bar`
  was not attached; the repository uses leading style.
- (MARKET-DOC-002) In `package Market is pragma Pure;`, a comment after the
  pragma is ignored and the SPDX header is used; the description must come
  before the pragma.
- (MARKET-DOC-002) A snippet line that starts with `(--` is dropped from the
  rendered declaration, parenthesis included (G1 below). `use type` between
  the package description and the first declaration does not interfere.
- (MARKET-DOC-002) Comments inside descriptions render as Markdown: a `--`
  line separates paragraphs, backticks render as code, and `- ` and `1. `
  lines render as lists. Underscores in identifiers are not treated as
  emphasis.
- (MARKET-DOC-003) A comment above or beside a record discriminant documents
  it but is also prepended to the first component's text (G2 below).
  `@field Name text` in the type's description documents a discriminant or
  component without that effect, and documents each name of a shared
  declaration (`Middle, Upper : Value;`) separately; a comment above such a
  declaration gives every name the same text. `@member` is not recognized
  for components.
- (MARKET-DOC-005A) A comment above a declaration of several exceptions
  documents each of them with the same text. A tag name ends at the first
  `.`: `@exception Market.Bars.Invalid_Bar text` renders the name `Market`
  and the text `.Bars.Invalid_Bar text`.

## MARKET-DOC-002: core packages

Started from `origin/main` `54779627c81f45574e9c7afe987c977eacddb10b` (tree
`c217e83a92bcfcba0fa4a16f654c1cb3ca05e9c9`) and was rebased before delivery
onto `260d8e216c4b8cbf6dd1e3f336d9d634070eb402` (tree
`f01b4afaeae1418500cfa2883038230437bb1f51`, STRATEGY-001), with the same
tools. STRATEGY-001 changed no core specification. It added two measured
packages, `Market.Strategies` and `Market.Strategies.Runner`, with no gaps, so
the baseline on that `main` was still 513 entries. MARKET-DOC-002 changes
comments and layout only in `src/market.ads`, `src/market-bars.ads` and
`src/market-fixtures.ads`; `make docs-tokens` and GNAT's source checksums show
that their code is unchanged. Evidence, identities and qualification:
[task record](tasks/MARKET-DOC-002.md).

### Coverage

| Package | Description | Types | Constants | Exceptions | Subprograms | Instantiations | Parameters | Return values | Components | Literals |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `Market` | present | – | – | – | – | – | – | – | – | – |
| `Market.Bars` | present | 6/6 | 1/1 | 1/1 | 21/21 | – | 30/30 | 19/19 | – | 9/9 |
| `Market.Fixtures` | present | 1/1 | – | 1/1 | 3/3 | 1/1 | 7/7 | 2/2 | 7/7 | – |
| `Market.Strategies` (measured, STRATEGY-001) | present | 5/5 | 1/1 | 1/1 | 4/4 | – | 10/10 | – | – | 2/2 |
| `Market.Strategies.Runner` (measured, STRATEGY-001) | present | 2/2 | – | 1/1 | 5/5 | – | 9/9 | 4/4 | 2/2 | – |
| **Total** (15 packages) | 5/15 present | 16/57 | 2/10 | 4/24 | 48/103 | 1/5 | 56/208 | 25/63 | 16/86 | 11/20 |

The other ten packages are unchanged from the [baseline table](#coverage-by-package).

| Scope | Package descriptions | Declarations | Elements | Accepted gaps |
| --- | --- | --- | --- | --- |
| Published (10 packages) | 3/10 | 37/83 | 74/145 | 124 |
| `Market.Storage` | 0/1 | 6/34 | 5/91 | 115 |
| `Market.Collection` | 0/1 | 3/31 | 2/65 | 92 |
| `Market.Replay` | 0/1 | 6/32 | 0/49 | 76 |
| `Market.Strategies`, `Market.Strategies.Runner` | 2/2 | 19/19 | 27/27 | 0 |
| Total | 5/15 | 71/199 | 108/377 | 407 |

The baseline went from 513 to 407 entries. `make docs-coverage-baseline`
reported 0 added and 106 removed (`Market` 1, `Market.Bars` 84,
`Market.Fixtures` 21) and no other line changed. GNATdoc's public "not
documented" warnings fell from 500 to 397 in the coverage build and from 220
to 117 in the published build; none remain for the three specifications
(before: 83 for `market-bars.ads`, 20 for `market-fixtures.ads`).

### Quality review

All 35 declarations, 74 elements and three package descriptions were written
from the bodies, `tests/test_market.adb`, `tests/test_cli.sh`, the README's
dataset contract and the consumers (Alpaca pages and requests, data-access
export, storage). Behavior the tests do not pin down was established with
scratch probes on synthetic data against the unmodified library (listed in
the task record). Alpaca feed and adjustment meanings are attributed to
Alpaca's documentation rather than stated as properties of this code.

The baseline's group comments were replaced: the `Validate_Symbol` block that
also described timestamps, prices and the high/low rule now appears as
separate contracts on `Validate_Symbol`, `Validate_Timestamp` and `Create`;
the shared `Load`/`Inspect` block is split, and the `Price` comment that also
described share volumes is now separate `Price` and `Volume` comments. Every
declaration in the three packages is now behavioral and specific to it.

Deliberately not claimed: calendar, session or market-hours completeness;
which instant of an interval a timestamp names; task safety beyond "keeps no
state; synchronize shared objects"; and any meaning of `IEX`, `SIP` or the
adjustments beyond what the producer states.

### Behavior findings and proposals

Documented as they are; changing them is behavior work for a separate task.

1. **Stream attributes bypass validation.** `Bar'Input` and `Bar'Read` accept
   any bytes: a probe that patched the stream produced a bar with an opening
   price of -5.00000000, whose `To_CSV` text `Parse_CSV_Row` then rejects.
   Proposal: give `Bar` stream attributes that validate through `Create`, or
   that raise.
2. **`Fixtures.Parse` is not transactional.** After a failure, `Rows` holds
   the accepted prefix and `Result` a partial summary with `Symbol_Count` 0.
   Proposal: build into locals and assign the outputs only on success.
3. **`Parse` omits the line number** for an unterminated, empty or over-long
   line (`invalid canonical CSV line`), unlike its other diagnostics.
   Proposal: report `CSV:line:` there too.
4. **Wrapped runtime messages.** `Load` and `Inspect` turn unexpected
   exceptions into `path: message`; for a directory the message is a runtime
   location (`a-textio.adb:870`), not a reason. Proposal: map the
   `Ada.IO_Exceptions` cases to explicit reasons.
5. **Diagnostic order.** When several numeric fields of a row are invalid,
   which one `Parse_CSV_Row` reports depends on the evaluation order of
   `Create`'s actual parameters (a probe reported `close` before `open`).
   Proposal: parse the fields into locals in column order first.

### GNATdoc and enhancer findings

- **G1 (GNATdoc 26.0.0).** A snippet line that starts with `(--` is dropped.
  Minimal repro (leading style, `--generate public`):

  ```ada
  package Probe is
     --  Source doc.
     type Data_Source is
       (--  Synthetic doc.
        Synthetic,
        --  Alpaca doc.
        Alpaca);
  end Probe;
  ```

  The literal descriptions render, but the snippet is `type Data_Source is`,
  `Synthetic,`, `Alpaca);`. Consumer fix (used here, now in the standard):
  `type Data_Source is (` with each literal's comment above it. Upstream:
  report to GNATdoc; not filed from this task.
- **U4 (enhancer 0.1.9).** Package search records have no text (0 of 10), so
  package descriptions are found only by package name. Through U2, the first
  declaration's record can instead contain the package description as raw
  comment text: `Market.Bars.Price` matches "timeframe", which occurs only in
  the package description. Proposal (with U2): index the rendered package
  description in the package record and build declaration records from
  rendered text only.
- **U5 (enhancer 0.1.9).** Names in a generic instantiation's actuals
  (`Element_Type => Market.Bars.Bar`) and types of an instance
  (`Bar_Vectors.Vector` in `Load` and `Parse`) are not linked; unchanged from
  the baseline build. Other `Market.Bars` types are linked from
  `Market.Fixtures`. Proposal: link actuals that resolve to verified
  declarations.

### Remaining backlog

407 accepted gaps: `Market.Indicators` and its six children 124 (DOC-003),
`Market.Storage` 115 (DOC-005), `Market.Collection` 92 and `Market.Replay` 76
(DOC-010). Ten package descriptions remain.

## MARKET-DOC-009: GitHub Pages publication

Publishes the verified site for `main` at
<https://zackboll.github.io/ada-market-framework/> from the "API
documentation" workflow. How it works and what is published:
[API documentation](api-documentation.md#publishing-on-github-pages); evidence:
[task record](tasks/MARKET-DOC-009.md). The repository's Pages source was
already "GitHub Actions" and the `github-pages` environment allows only
`main`, so no owner action was needed.

**Live publication observed.** PR #26 merged as `a53ec94762d3d7675f2141468e6a5105ec975728`. The
push run [49065573070](https://github.com/zackboll/ada-market-framework/actions/runs/49065573070)
built, deployed and verified it: its `verify-live` job reported "serves
`a53ec94762d3d7675f2141468e6a5105ec975728` (23 URLs byte-identical after 1 attempts)". An
independent fetch afterwards matched all 20 files of the live
`publication.json`, which names commit `a53ec94`, tree
`cc5be4438b38265cebb3913c49db27149dd8f01b` (the tree of that commit) and
run 49065573070.

- **U6 (enhancer 0.1.9).** Authored guide links cannot name the documented
  commit. The portal is verified against committed inputs pinned by SHA-256,
  and a commit cannot contain its own identifier, so the links point to
  `blob/main`. Rewriting them after verification would bypass the enhancer's
  check. Proposal: a guide token such as `{{source:docs/replay.md}}` that the
  enhancer resolves to `https://github.com/<repository>/blob/<revision>/<path>`
  from a `--source-revision` option, checking that the value is a 40-digit
  SHA and that the file exists in that revision.

## MARKET-DOC-003: indicators

Documents `Market.Indicators` and `SMA`, `EMA`, `RSI`, `MACD`, `Bollinger`
and `ATR` in comments only (`make docs-tokens`: code tokens unchanged in all
seven specifications). Evidence for each claim: [task
record](tasks/MARKET-DOC-003.md).

### Coverage

| Package | Description | Types | Constants | Exceptions | Subprograms | Parameters | Return values | Components |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `Market.Indicators` | present | 4/4 | 1/1 | 4/4 | – | – | – | 3/3 |
| `Market.Indicators.ATR` | present | 1/1 | – | – | 5/5 | 7/7 | 2/2 | – |
| `Market.Indicators.Bollinger` | present | 2/2 | – | – | 5/5 | 8/8 | 2/2 | 6/6 |
| `Market.Indicators.EMA` | present | 1/1 | – | – | 5/5 | 7/7 | 2/2 | – |
| `Market.Indicators.MACD` | present | 2/2 | – | – | 6/6 | 10/10 | 3/3 | 3/3 |
| `Market.Indicators.RSI` | present | 1/1 | – | – | 5/5 | 7/7 | 2/2 | – |
| `Market.Indicators.SMA` | present | 1/1 | – | – | 5/5 | 7/7 | 2/2 | – |

Measured on `main` `a53ec94`, which includes BACKTEST-001 (PR #27), plus this
task. Declarations are types, constants, exceptions, subprograms and
instantiations; elements are parameters, return values, components and
enumeration literals.

| Scope | Package descriptions | Declarations | Elements | Accepted gaps |
| --- | --- | --- | --- | --- |
| Published (10 packages) | 10/10 | 83/83 | 145/145 | 0 |
| `Market.Storage` | 0/1 | 6/34 | 5/91 | 115 |
| `Market.Collection` | 0/1 | 3/31 | 2/65 | 92 |
| `Market.Replay` | 0/1 | 10/36 | 10/59 | 76 |
| `Market.Strategies`, `Market.Strategies.Runner` | 2/2 | 20/20 | 32/32 | 0 |
| `Market.Backtest` (BACKTEST-001) | 1/1 | 29/29 | 67/67 | 0 |
| Total | 13/16 | 151/233 | 261/459 | 283 |

The baseline went from 407 to 283 entries: `make docs-coverage-baseline`
reported 0 added and 124 removed, all `Market.Indicators*`. The published
build has no public "not documented" warnings left (117 before); the
coverage build has 280 (397 before), all in `Market.Storage`,
`Market.Collection` and `Market.Replay`.

- **G2 (GNATdoc 26.0.0).** The documentation of a record discriminant is also
  prepended to the first component. Minimal repro (leading style,
  `--generate public`):

  ```ada
  package Probe is
     --  Package description.

     --  Type doc.
     type T (
        --  Ready doc.
        Ready : Boolean := False) is record
        case Ready is
           when True =>
              --  First doc.
              First : Integer;
           when False => null;
        end case;
     end record;
  end Probe;
  ```

  `Ready` renders "Ready doc." and `First` renders "Ready doc. First doc.".
  The same happens with the comment beside the discriminant, after it, on the
  discriminant line, or after `is record` (which leaves `Ready`
  undocumented), with or without blank lines, and for records without a
  variant part. Consumer fix (used here, now in the standard): `@field Ready
  text` in the type's description. Upstream: report to GNATdoc; not filed
  from this task.
- **U7 (enhancer 0.1.9).** Search has records only for packages, types,
  subtypes, functions and procedures (`search.py` skips other declaration
  kinds). Exceptions, constants, named numbers and generic instances are
  not found by name: "Invalid_Stream" lists the six `Update` operations that
  mention it but not the exception, "Max_Period" finds `Period_Type` and
  the `Initialize` operations but not the constant, and
  `Market.Bars.Invalid_Bar` and `Market.Fixtures.Bar_Vectors` have no
  records. Their pages document them. Proposal: add symbol records for these
  kinds, verified like the others against the public declarations.

### Remaining backlog

283 accepted gaps: `Market.Storage` 115 (MARKET-DOC-005A),
`Market.Collection` 92 (MARKET-DOC-010A) and `Market.Replay` 76
(MARKET-DOC-010B). Three package descriptions remain.

## MARKET-DOC-005A: storage contract

Documents `Market.Storage` in comments only (`make docs-tokens`: code tokens
unchanged). The package stays measured, not published (U1), and no abstract
interface changed. Every comment says whether it states a requirement of
the interfaces, which every backend must meet, or a property of the SQLite
backend (`Market.Storage.SQLite.Connection`), marked "SQLite". Evidence:
[task record](tasks/MARKET-DOC-005A.md).

Measured on `main` `a53ec94` plus MARKET-DOC-003 and this task:

| Scope | Package descriptions | Declarations | Elements | Accepted gaps |
| --- | --- | --- | --- | --- |
| Published (10 packages) | 10/10 | 83/83 | 145/145 | 0 |
| `Market.Storage` | 1/1 | 34/34 | 91/91 | 0 |
| `Market.Collection` | 0/1 | 3/31 | 2/65 | 92 |
| `Market.Replay` | 0/1 | 10/36 | 10/59 | 76 |
| `Market.Strategies`, `Market.Strategies.Runner` | 2/2 | 20/20 | 32/32 | 0 |
| `Market.Backtest` (BACKTEST-001) | 1/1 | 29/29 | 67/67 | 0 |
| Total | 14/16 | 179/233 | 347/459 | 168 |

`make docs-coverage-baseline` reported 0 added and 115 removed, all
`Market.Storage`. Public "not documented" warnings in the coverage build fell
from 280 to 166, all in `Market.Collection` and `Market.Replay`.

### Behavior findings and proposals

Documented as they are; changing them is behavior work for a separate task.

1. **Symbol errors of the bounded reads.** SQLite's bounded `List_Symbols`
   and `List_Series` check symbols with `Market.Bars.Validate_Symbol` and
   so raise `Market.Bars.Invalid_Bar`, while every other argument error of
   the interface is `Invalid_Input` (`Validate` converts the same check).
   Callers must handle both; the storage CLI does. Proposal: raise
   `Invalid_Input` there too.
2. **Unchecked import preconditions.** `Import_Dataset` requires unique
   (symbol, timestamp) pairs and a verified dataset, but no backend check
   reports a duplicate pair as such; adapters guarantee it today.
   Proposal: check uniqueness in the interface's contract (for example a
   precondition helper) or report it as `Invalid_Input`.
3. **An existing digest hides row differences.** When the manifest digest
   is already stored, `Import_Dataset` returns `Already_Imported` without
   comparing the rows. Rows are bound to the manifest only by the adapters'
   hash checks. This is the documented identity rule; a backend-level check
   would need the stored row set per dataset.

### Remaining backlog

168 accepted gaps: `Market.Collection` 92 (MARKET-DOC-010A) and
`Market.Replay` 76 (MARKET-DOC-010B). Two package descriptions remain.

## MARKET-DOC-010A: collection planner

Documents `Market.Collection` in comments only (`make docs-tokens`: code
tokens unchanged). The package stays measured, not published (U1).
The comments separate what the caller supplies, the calendar, from what
the planner does with it. The calendar's sessions, labels, eligibility
instants and declared span are caller data. The planner adds no sessions,
holidays, hours, time zone rules or delays, and cannot detect an omitted
session; coverage is relative to the calendar and the exact series key.
Evidence: [task record](tasks/MARKET-DOC-010A.md).

Measured on `main` `a53ec94` plus MARKET-DOC-003, MARKET-DOC-005A and this
task:

| Scope | Package descriptions | Declarations | Elements | Accepted gaps |
| --- | --- | --- | --- | --- |
| Published (10 packages) | 10/10 | 83/83 | 145/145 | 0 |
| `Market.Storage` | 1/1 | 34/34 | 91/91 | 0 |
| `Market.Collection` | 1/1 | 31/31 | 65/65 | 0 |
| `Market.Replay` | 0/1 | 10/36 | 10/59 | 76 |
| `Market.Strategies`, `Market.Strategies.Runner` | 2/2 | 20/20 | 32/32 | 0 |
| `Market.Backtest` (BACKTEST-001) | 1/1 | 29/29 | 67/67 | 0 |
| Total | 15/16 | 207/233 | 410/459 | 76 |

`make docs-coverage-baseline` reported 0 added and 92 removed, all
`Market.Collection`. Public "not documented" warnings in the coverage build
fell from 166 to 75, all in `Market.Replay`.

### Behavior findings and proposals

Documented as they are; changing them is behavior work for a separate task.

1. **Target keys are checked late.** `Build` checks each target's symbol
   and rejects duplicates, but not the other key components. The store's
   `Query` checks the full key, so an invalid key raises
   `Market.Storage.Invalid_Input` (SQLite), not
   `Market.Collection.Invalid_Input`, and only when a session is expected.
   With no expected session, `Build` returns a plan for it. Proposal:
   validate each target with `Market.Storage.Validate` in `Build` and report
   `Invalid_Input`.
2. **A window is not bound to its calendar.** `Includes` and
   `Count_Missing` check only that a window's session numbers are in range,
   so a window used with another calendar gives answers about different
   sessions. The callers keep the calendar with the plan. Proposal, if
   needed: record the calendar's identity or digest in the plan.
3. **Unchecked timestamps.** `Includes` compares `Label_UTC` and `Now_UTC`
   as text without checking them, so a non-canonical value gives `False`
   or an arbitrary eligibility answer instead of `Invalid_Input`.

### Remaining backlog

76 accepted gaps, all `Market.Replay` (MARKET-DOC-010B). One package
description remains.

## MARKET-DOC-010B: replay

Documents `Market.Replay` in comments only (`make docs-tokens`: code tokens
unchanged). The package stays measured, not published (U1). Evidence:
[task record](tasks/MARKET-DOC-010B.md).

The package description states what a consumer of a `Session` sees before
the first release, after each release, and in the warm-up and evaluation
phases. Both phases carry the same kind of data with no reset; the phase
only labels a release, and `Market.Strategies.Runner` rejects targets in
warm-up. The description limits the causality claim to what the code
establishes. Ordering is an API-level boundary for holders of a `Session`
or `Batch` only, not for holders of the `Snapshot` (its `Digest` covers
every release) or of the source. Availability is the caller's modeled
`Eligible_UTC`. The replay does not establish freedom from look-ahead bias
through revisions, calendar or eligibility errors, survivorship or vintage.

Measured on `main` `a53ec94` plus the stacked tasks:

| Scope | Package descriptions | Declarations | Elements | Accepted gaps |
| --- | --- | --- | --- | --- |
| Published (10 packages) | 10/10 | 83/83 | 145/145 | 0 |
| `Market.Storage` | 1/1 | 34/34 | 91/91 | 0 |
| `Market.Collection` | 1/1 | 31/31 | 65/65 | 0 |
| `Market.Replay` | 1/1 | 36/36 | 59/59 | 0 |
| `Market.Strategies`, `Market.Strategies.Runner` | 2/2 | 20/20 | 32/32 | 0 |
| `Market.Backtest` (BACKTEST-001) | 1/1 | 29/29 | 67/67 | 0 |
| Total | 16/16 | 233/233 | 459/459 | 0 |

`make docs-coverage-baseline` reported 0 added and 76 removed, all
`Market.Replay`; the baseline now holds only its header. The coverage build
has no public "not documented" warnings left (75 before).

### Behavior findings and proposals

Documented as they are; changing them is behavior work for a separate task.

1. **Source errors reported as request errors.** `Admit` converts
   `Market.Bars.Invalid_Bar` and `Market.Storage.Invalid_Input` raised
   anywhere, including inside the caller's `Read`, into `Invalid_Request`.
   A source that fails that way is reported as a bad request. Proposal:
   convert only the exceptions of `Admit`'s own checks.
2. **The session bound counts the whole calendar.** `Bounds.Sessions`
   limits every session of the calendar, including those outside the
   replay dates, because the snapshot copies the whole calendar. A short
   replay over a long calendar can exceed it. This matches the documented
   memory bound; it is recorded so that callers trim calendars.

### Remaining backlog

None: the baseline is empty and all 16 measured packages have
descriptions. Publication of the measured packages waits for DOC-004 (U1).

## MARKET-DOC-008: compiled examples

Adds six complete example programs in `examples/ada/`: a validated bar, a
synthetic dataset, indicators and readiness, SQLite storage, replay, and a
minimal strategy. Each is shown verbatim, with its expected output, by a
Markdown guide on the site. No library source changes. Evidence:
[task record](tasks/MARKET-DOC-008.md); the build guide's
[compiled examples](api-documentation.md#compiled-examples) section has the
contract.

**Mechanism.** The released enhancer 0.1.9 `markdown` guide mode: a site-map
guide entry that names an `example` must contain exactly one Ada fence,
byte-identical to that file. The portal moved from `html` to `markdown` mode
for this, so the architecture guide is now Markdown, and the build installs
the renderer that mode requires, `markdown-it-py` 3.0.0 and `mdurl` 0.1.2
(MIT; hash-pinned in `toolchain.json`).

| Check | Requires |
| --- | --- |
| Enhancer, in `make docs` | Each example guide's only Ada fence equals its program |
| `make docs-check` | Every `examples/ada/example_*.adb` backs exactly one guide; the guide's only `text` fence equals `examples/ada/expected/<name>.txt` |
| `make test-examples` (Debian and Alire CI jobs), `make test-examples-storage` (Alire job) | Compiles against the public `gpr/` projects with `-gnatwa`; two runs, exit status 0, empty standard error, output equal to the expected file |

The published API scope is unchanged: coverage stays at 0 gaps. The site
grows from 20 to 26 files (six example guides), 480 checked links and 91
search records.

Not adopted, both supported by the enhancer but unsuitable here: example
highlighting and lexical API links in example fences (U8), and
compiler-verified call links, which need Libadalang, GNAT 16.1.0 and the
enhancer's source checkout in a qualified environment.

- **U8 (enhancer 0.1.9).** The `markdown` guide mode allows one Ada fence
  per guide and renders it without highlighting or links, and its headings
  get no `id`, so a guide cannot link to its own sections. Example
  highlighting and links need `authored-markdown`, whose manifest must equal
  the digest of every native API page (`native_sha256`). Any comment change
  in a published package would then need a regenerated manifest and pin.
  Proposal: allow the example options in `markdown` mode, or let an authored
  manifest verify native destinations at build time without pinning page
  digests; add heading anchors.

Corrections found while writing the guides: the landing page said many
declarations were undocumented, false for the published scope since
MARKET-DOC-003; and the build guide called the portal inputs hash-pinned,
while `presentation.json` pins only API pages and Ada sources. Both are
corrected.

### Remaining limitations

- The storage example builds and runs only in the hosted Alire job, which
  provides the Sparrow SQLite binding; locally it was checked with
  `gcc -gnatc` against a stub of the one Sparrow type its parent's private
  part names.
- Storage, replay and strategy examples link to GitHub, not API pages, until
  those packages are published (U1, MARKET-DOC-005B and 010C).
- `make docs-tokens` reports the added example sources by design: this task
  adds code and is not comment-only.

## MARKET-DOC-011: documentation in feature development

Feature agents now document their own changes in the same pull request
(`AGENTS.md`, and the
[feature checklist](documentation-standard.md#documentation-in-feature-work)
in the standard). `make docs-guard` compares a change with its base revision
and fails on baseline additions other than historical admissions, on
unrecorded reductions of the published or measured scope, on unclassified
new specifications or `gpr/` projects, and, outside the rendered scope, on
new or changed declarations, elements and specifications without comments
(lexical). The "API documentation" workflow runs it on the pull request's
merge candidate against the base branch. Design, the eleven negative cases,
and the split between mechanical checks and review:
[task record](tasks/MARKET-DOC-011.md).

Applied to earlier merges, the guard passes MARKET-DOC-010B and BACKTEST-002
and fails STRATEGY-002 (37 findings) and BACKTEST-003 (79), all
undocumented research, job, terminal and authentication declarations and
elements outside the measured scope. That backlog is assigned to
MARKET-DOC-012 and 017.

`main` has no branch protection or ruleset, so the checks do not block a
merge. The task record recommends a ruleset for the owner to decide on.

## MARKET-DOC-012: research components

`Research_Config`, `Research_Report` and `Research_Simulation`
(`gpr/market_research.gpr`) are documented: configuration admission and
file policy, research identity and hash framing, strategy parameters and
bounds, dataset selection, simulation and portfolio settings, modeled
timing, availability and costs (hypothetical, not realized results), exact
versus approximate numbers, errors and their codes, output order and
resource bounds. Comments only. The project stays a `component`: its only
consumers are the two research applications and a benchmark, so it is an
internal engineering API, and its comments say so. It was `deferred`
until MARKET-DOC-013 provided Sparrow for measurement; a local probe
rendered all three packages without an undocumented-entity warning.
Before: 13 of 21 visible declarations without a comment. Evidence and
findings: [task record](tasks/MARKET-DOC-012.md).

## MARKET-DOC-013: SQLite storage, replay capture and calendars

The coverage measurement now runs in the crate's Alire environment
(`alr -n exec -- make docs-coverage` after `alr -n build
--stop-after=generation`, which compiles nothing), so the projects that
import Sparrow 1.0.0 can be measured: `market_storage`,
`market_replay_sqlite`, `market_session_calendar` and `market_research`
moved from deferred to measured. `docs.py` excludes every unmeasured
project of the coverage closure (Sparrow and `market_filesystem.gpr`) from
GNATdoc, checks that the publication project needs no Alire dependency, and
handles GNATdoc's untracked output for package renamings. The workflow
builds and verifies the site before Alire resolves anything.

`Market.Storage.SQLite`, `Market.Replay.SQLite` and
`Market.Collection.Calendars` are documented (86 gaps when first measured,
0 on the original stack). Historical measured and published packages:
25 → 31; declarations 313 → 351; elements 663 → 777. The integrated
candidate also includes PORTFOLIO-001's measured sizing package; see
current-head CI for updated counts. Historical measured specification
files 15 → 24, deferred 42 → 33.
Findings (invalid stored symbols in the bounded `List_Symbols`, qualified
`@exception` tags in measured packages, guide drift): [task
record](tasks/MARKET-DOC-013.md).

## MARKET-DOC-014: Alpaca provider and HTTPS transport

`market_alpaca_provider` and `market_alpaca_http` moved from deferred to
measured as internal components (consumers: `market-alpaca`, `market-sync`,
the Alpaca storage adapter and the local market-data service). `Alpaca`,
`Alpaca.Requests`, `Alpaca.Times`, `Alpaca.Collector`, `Alpaca.Pages`,
`Alpaca.Datasets`, `Alpaca.JSON` and `Alpaca.HTTPS` are documented (219 gaps
when first measured, 0 now) from the bodies and the C bridge, with no
credential, session or dataset access. Historical measured and published
packages: 31 → 39; declarations 351 → 420; elements 777 → 927. The integrated
candidate also includes PORTFOLIO-001's measured sizing package; see
current-head CI for updated counts. Historical measured specification
files 24 → 34, deferred 33 → 23. The private units
`Alpaca.HTTPS_Credentials` and `Alpaca.HTTPS_Destination` are left to
MARKET-DOC-018. Findings (GNATdoc rejects `@field` on private extensions,
the undocumented late-HTTP-200 retry, credential-file permissions): [task
record](tasks/MARKET-DOC-014.md).

## MARKET-DOC-015: synchronization and storage import

`market_sync`, `market_storage_alpaca` and `market_storage_export` moved
from deferred to measured as internal components. `Alpaca.Sync`,
`Alpaca.Storage_Import` and `Market.Data_Access.Storage_Import` are
documented (88 gaps when first measured, 0 on the original stack);
`market_data_access.gpr` joins the excluded closure until MARKET-DOC-016.
Historical measured and published packages: 39 → 42; declarations 420 → 438;
elements 927 → 1000. The integrated candidate also includes measured
portfolio sizing, allocation and optimization packages, plus generic formal
coverage. See current-head CI for updated counts. Historical measured
specification files 34 → 37, deferred 23 → 20. Findings (which
`Synchronize` failures propagate, `Unsafe_Path` from `Verify_Private_Run`,
consumers): [task record](tasks/MARKET-DOC-015.md).

## MARKET-DOC-016: filesystem policy and local data access

`market_filesystem` and `market_data_access` moved from deferred to
measured as internal components, so the coverage closure now excludes only
the Sparrow projects. `Market.Filesystem`, `.Paths`, `.Privacy`,
`Market.Data_Access`, `.Client`, `.Exports`, `.Protocol` and `.Wire` are
documented (134 gaps when first measured, 0 now); the private unit
`Market.Filesystem.Native` is left to MARKET-DOC-018. Measured and
published packages: 42 → 50; declarations 438 → 489; elements 1000 → 1083.
Measured specification files 37 → 46, deferred 20 → 11 (the HTTP, terminal
and analysis units of MARKET-DOC-017). The six service-internal
specifications of `market-data-service` (`Service`, `Worker`, `Policy`,
`Rate`, `Native`, `Files`) are documented as internal engineering
interfaces; the application project stays excluded. Findings (trailing
comments moved, `Read_Private_File` of a missing file, structural request
decoding, where credential text is checked, the ledger's single-writer
assumption): [task record](tasks/MARKET-DOC-016.md).

## MARKET-DOC-017A: HTTP server and indicator analysis

`market_http`, `market_web_private` and `market_analysis` moved from
deferred to measured as internal components; no repository project is
deferred any more. `Market.Web`, `Market.Web.Server` (with its private
composition part), `Sparrow.Http.Requests.Market_Local` and
`Market.Analysis` are documented (51 gaps when first measured, 0 now), and
so are the seven private units (`Market.Web.API`, `.Assets`, `.Chart_Data`,
`.Demo`, `.Queries`, `.Terminal_Assets`, `Market.Web.Server.Local_Auth`),
which add no warnings. Measured and published packages: 50 → 54;
declarations 489 → 508; elements 1083 → 1114. Measured specification files
46 → 57, deferred 11 → 0. Findings (the research page's content security
policy, a comment before `private package` not attached, the exclusion
test fixture): [task record](tasks/MARKET-DOC-017A.md).

## MARKET-DOC-017B: terminal compositions and application entry points

The authenticated compositions `Market.Web.Server.History`,
`Market.Web.Server.History.Collection` and `Market.Web.Server.Research`,
with `Market.Data_Access.Coordinator`, `Research_Jobs` and
`Research_Results`, are documented as service-internal engineering
interfaces of their application projects, which stay excluded. Each of the
11 main procedures now starts with its executable name, guide, usage,
defaults and exit statuses. Ada changes are comments only; coverage is
unchanged (54 packages, 0 gaps). Findings (`market-backtest` exits 1 for
invalid arguments, the fixed `market-server` name, import-only retries
refused after operation 128, budgets checked in two places):
[task record](tasks/MARKET-DOC-017B.md).

## MARKET-DOC-018A: internal documentation standard, private units and private parts

`docs/documentation-standard.md` now has an internal documentation standard
for private parts, private units and bodies, separate from public coverage
and not gated. Applying it, the eight private units (`Market.Filesystem.Native`,
`Market.Indicators.Rolling` and `.Smoothing`, `Alpaca.HTTPS_Credentials`
and `_Destination`, `Market.Storage.SQLite.Exact`, `.Schema` and `.Files`)
and the private parts of `Market.Indicators`, `Market.Backtest`,
`Market.Strategies`, `Market.Replay`, `Market.Storage.SQLite` and
`Alpaca.Datasets` are documented: private-unit warnings 144 → 0,
private-part warnings 48 → 11 (all in `Market.Backtest.Portfolios`,
deferred while PR #38 changes it). The publication build reports no
warnings. Ada changes are comments only; public coverage is unchanged.
GNATdoc does not report undocumented private types and subtypes, so 65
uncommented private-part declarations remain on the integrated tree (with
`main` `14e7fe6`), for MARKET-DOC-018C and 018D.
Findings (tag-only comments, credential buffers not erased, the deferral):
[task record](tasks/MARKET-DOC-018A.md).

## MARKET-DOC-018B: complex implementation bodies

The bodies of `Market.Data_Access.Coordinator`, `Market.Data_Access.Service`,
`Market.Data_Access.Rate`, `Market.Storage.SQLite`, the planner
(`Market.Collection`), `Market.Replay`, `Market.Backtest`,
`Market.Backtest.Performance`, `Market.Backtest.Money`, `Market.Web.Server`,
`Market.Data_Access.Worker`, the collection and research terminal
compositions, `Market.Bars`, `Alpaca.Datasets`, `Alpaca.Sync` and
`Alpaca.Storage_Import` now explain their concurrency, admission order,
transactions, budgets, numerical choices, request validation and
verification strategy. Ada changes are comments only. Reading these bodies exposed a
defect in the token check: a character literal after a reserved word
(`in '!'`, `when '"'`) failed to lex. `docs/gnatdoc/ada_specs.py` is fixed
and tested; all 222 tracked Ada files lex, and no specification's tokens
changed. `Market.Backtest.Portfolios` and `Market.Strategies.Runner` waited
for PR #38, which has merged; MARKET-DOC-018C documents them:
[task record](tasks/MARKET-DOC-018B.md).

## MARKET-DOC-018C: portfolio, runner, allocation and optimization internals

PORTFOLIO-001/002 and OPTIMIZATION-001/002 added private parts with 30
uncommented declarations and components, of which GNATdoc reported 11 (the
two private subprograms of `Market.Backtest.Portfolios`). All are now
commented, and the bodies of `Market.Backtest.Portfolios`,
`Market.Strategies.Runner`, `Market.Backtest.Allocation`,
`Market.Optimization`, `Market.Optimization.Sweeps` and
`Market.Backtest.Sizing` explain the hook order of a run, all-or-nothing
execution and basis release, the exact accounting identities, publication
after validation, cautious rounding of limits, the phases of allocation,
grid decoding and the preflight, execution and identity order of a sweep.
The feature guides already document the public behaviour and are
referenced, not repeated. Ada changes are comments only; private-part
warnings 11 → 0 and coverage unchanged (58 packages, 0 gaps). Findings
(private-part debt that no check reports; adequate feature documentation):
[task record](tasks/MARKET-DOC-018C.md). After OPTIMIZATION-003 (#51)
merged as `14e7fe6`, this branch keeps both sides of the one conflict in
the private part of `Market.Optimization.Sweeps` and comments the 12
private declarations that #51 added there and in
`Market.Optimization.Analysis`, whose public documentation and guide are
adequate.

## MARKET-DOC-018D: private types that GNATdoc does not report

A lexical review of all tracked specifications found 23 uncommented private
declarations left in measured specifications after MARKET-DOC-018C: the
six indicator states, `Alpaca.HTTPS.Client`, `Alpaca.Collector.Work_Budget`,
`Alpaca.JSON.Document`, `Alpaca.Requests.Request`,
`Market.Data_Access.Exports.Dataset`, `Market.Bars.Bar`,
`Market.Collection.Session_Calendar` and the private parts of the four
reference strategies. All are now commented, each checked against its
body. Ada changes are comments only; GNATdoc warnings and coverage are
unchanged. The uncommented example `strategies/examples/example_averages.ads`
is outside the measured scope. Finding (no check covers private
declarations): [task record](tasks/MARKET-DOC-018D.md).

## MARKET-DOC-020: final documentation audit

Refreshed against `main` `14e7fe6` with the portfolio and optimization
work, including OPTIMIZATION-003. `make docs-inventory` accounts for all
156 tracked bodies as well as the 95 specifications, fails on an unclassified one, and gives every file a
documentation treatment
([Documentation treatment](api-documentation.md#documentation-treatment));
an exclusion rule now decides the treatment of the compiled examples inside
their project. `make docs-guard` now rejects new private declarations and
elements without comments, which GNATdoc does not report; replaying the
PORTFOLIO-002 and OPTIMIZATION-001 to 003 merges shows it would have
rejected the private-part debt that MARKET-DOC-018A and 018C removed. The
feature-work checklist covers implementation documentation. Coverage: 60
packages, 669 declarations and 1,562 elements, 0 gaps. Every completion
criterion of the campaign is met for the audited stack. Blocked:
publication (MARKET-DOC-019, U1; v0.1.9 is still the latest enhancer
release): [task record](tasks/MARKET-DOC-020.md).

## MARKET-DOC-020R1: audit refresh after VALIDATION-001 and 002

Documents the 13 private declarations that VALIDATION-001 and 002 left
uncommented, which made the push of `8ff2e93` fail. It also documents the
ownership and fold-major invariants of the sensitivity bodies. The
walk-forward body comments are deferred because VALIDATION-003 (#55, open)
restructures that body. Every count is recalculated: 105 specifications and 169
bodies; 68 packages, 772 declarations and 1,904 elements; 0 gaps. Replays of
#53 and #54 through the current guard show 4 and 28 rejections, and the
branch passes against the bases before both:
[task record](tasks/MARKET-DOC-020R1.md).

## MARKET-DOC-021A/021B: source navigation

Enhancer 0.1.9's source view is qualified for the ten published packages:

- **Schema 1.** 10 specifications.
- **Schema 2, enabled.** The same specifications and 9 bodies: 19 source
  pages, 75 declaration links and 47 body links (20 ordinary bodies and 27
  expression functions).

The repository checks them independently: page text identity, line
anchors, the scanner's declaration lines, a unique matching body,
navigation in both directions, and a Chromium journey in the new `browser`
CI job. No upstream defect was found. Eight body links are omitted (U9, U10)
and eight declaration kinds are not linked, as documented. Records:
[021A](tasks/MARKET-DOC-021A.md), [021B](tasks/MARKET-DOC-021B.md).

## MARKET-DOC-022: evidence lifecycle

- **Candidate.** `make docs-source-pin` produces candidate evidence with
  the enhancer's own pin utility, from the pinned source distribution, and
  checks it independently.
- **Adoption.** `make docs-source-pin-adopt` is a developer action that is
  refused in CI.
- **Detection.** `make docs-guard` detects stale specifications and bodies
  without GNATdoc, and `make docs` detects stale GNATdoc output. Evidence
  changes are listed for review, and disabling browsing is a scope
  reduction.

The feature checklist and `AGENTS.md` describe the steps. The record lists
the regression tests and the nine checks each test was shown to need:
[task record](tasks/MARKET-DOC-022.md).

## MARKET-DOC-023: enforcement review

Fifteen demonstrations show that each class of regression fails a CI check:
undocumented public or private declarations, unclassified files, stale
examples, invalid evidence and unrecorded scope reductions. The remaining
gaps are procedural: no required checks on `main`, and results computed
against an outdated base (the #54 race). The record recommends required
checks (`gnatdoc`, `browser`, `debian`, `alire`, `chromium`) and up-to-date
branches. Branch protection is unchanged:
[task record](tasks/MARKET-DOC-023.md).

## MARKET-DOC-024: semantic audit

Independent reviews of replay, accounting, optimization and validation
found 13 statements that disagreed with the code. Most were explanations
that became stale when later features added capabilities, such as
`Slice`, public identity functions and new exceptions. All 13 are
corrected in comments and guides:
[task record](tasks/MARKET-DOC-024.md).

## Regression strategy

New API must be documented by the change that adds it; the existing backlog
is paid down by this campaign:

1. `docs/gnatdoc/coverage-baseline.txt` lists the accepted gaps, one per
   line: 513 after R1 (345 from MARKET-DOC-001; 168 added in R1 when
   `Market.Collection` and `Market.Replay` entered the measured scope), 407
   after MARKET-DOC-002 removed 106, 283 after MARKET-DOC-003 removed 124,
   168 after MARKET-DOC-005A removed 115, 76 after MARKET-DOC-010A removed
   92, and 0 after MARKET-DOC-010B removed 76. With an empty baseline, every
   public declaration in the measured scope is documented, and any new gap
   fails the check unless a reviewer accepts adding it.
   Entries are identified by package,
   declaration and element. Identities use normalized subprogram profiles
   instead of line numbers, so unrelated edits do not disturb them and
   overloads stay distinct.
2. `make docs-coverage` (run by the "API documentation" workflow) fails on a
   new gap, such as a new undocumented public declaration or parameter, or
   a changed profile of an undocumented subprogram. It also fails on a stale
   entry, so the baseline only shrinks as documentation is added.
3. Adding an entry is visible in the diff and needs a reason accepted in
   review. A newly measured package's existing gaps are added in one change
   that touches no other line; `make docs-coverage-baseline` prints the
   additions by package.
4. Scope changes (new packages, new projects, a newly published project) fail
   `make docs-check` or `make docs-inventory` until `api-scope.json`, the GPRs
   and `enhance.toml` agree. A library that is not published must record the
   limitation that blocks it. REPLAY-001's new specifications failed
   `make docs-inventory` until R1 classified them. Every `gpr/*.gpr` project
   must be classified (MARKET-DOC-011).
5. `make docs-guard` (MARKET-DOC-011) makes items 1 to 4 relative to the
   base revision: baseline additions are rejected except as historical
   admissions of a newly measured package with unchanged code, and leaving
   the published or measured scope needs a recorded, owner-approved
   reduction.
6. Outside the rendered scope, the guard checks new and changed
   declarations lexically, so feature work in deferred components,
   applications and private units documents what it adds without having to
   pay down existing debt.

Feature developers without GNATdoc run `make test-docs docs-guard` (Python
and Git) and rely on CI for the GNATdoc targets.

## MARKET-DOC-020R2: validation implementation comments and VALIDATION-004 review

The walk-forward and training bodies are annotated where their invariants
are implemented, against the code VALIDATION-003 merged: preflight before
any factory, sequential folds, whole results, the testing slice only after
selection, exact per-fold budgets and the versioned selection evidence.
`Market.Validation` names all five parts. A review of VALIDATION-004's
documentation found nine gaps and no contradiction; eight were confirmed
and corrected (statistic availability, zero final benchmark equity, the
funding baseline of `Compare`, sign and stale counts, an exception
condition, a split paragraph, three body comments):
[task record](tasks/MARKET-DOC-020R2.md).

## MARKET-DOC-025/026/027: published guides, highlighted examples and API links

The portal moved to the enhancer's `authored-markdown` mode. A contract
(`docs/gnatdoc/authored.json`) pins every guide, example, the landing page,
the layout and the pristine GNATdoc pages; `make docs-source-pin-adopt`
refreshes it, `make docs-guard` rejects it when stale, and
`docs/gnatdoc/guide_check.py` checks the rendered pages independently. 39
guides are published, including the 24 component guides that were only on
GitHub; 9 Markdown files stay unpublished with recorded reasons. Ada fences
are highlighted (17 blocks, 1,920 lines, each identical to its fence) with
38 example links; three examples and one snippet were rewritten with full
names because the lexical resolver follows no renaming and is defeated by
`use type` (U12). 53 prose links reach their declarations; exceptions
cannot be linked in this mode (U11). A Chromium check covers keyboard
entry, example focus and selection, 4.5:1 contrast in both schemes, example
link navigation and 375 px layout: task records
[MARKET-DOC-025](tasks/MARKET-DOC-025.md),
[MARKET-DOC-026](tasks/MARKET-DOC-026.md) and
[MARKET-DOC-027](tasks/MARKET-DOC-027.md).

## Upstream enhancer findings (DOC-004)

Proposed as a separate task in
[ada-gnatdoc-enhancer](https://github.com/zackboll/ada-gnatdoc-enhancer).
No consumer workaround is used: the affected packages are simply not
published. Each case needs only GNATdoc 26.0.0, the enhancer 0.1.9 wheel and
a project `Repro` with `src/repro.ads`, built with
`gnatdoc -P repro.gpr --backend html --generate public --style leading -O site/api`
and `gnatdoc-enhancer enhance --config docs/gnatdoc-enhance.toml --source-root . --site site`
(configuration: one package, leading style, packages navigation).

**U1: abstract, null and overriding subprograms are rejected.**

```ada
package Repro is
   type Store is limited interface;
   procedure Open (Item : in out Store) is abstract;
end Repro;
```

GNATdoc renders `procedure Open (Item : in out Store)` and the enhancer exits 2
with `native declaration profile unmatched or swapped: Repro.Open at 3;
requires unique exact or supported source-verified profile
(unsupported/ambiguous projection rejected)`. The same happens with `is null`,
and with `overriding procedure Open (Item : in out Child);` (reported at the
overriding declaration). GNATdoc omits the suffix or indicator, which the
enhancer's supported projections do not cover. Proposal: add source-verified
projections for `is abstract`, `is null` and `[not] overriding`, with tests
for overloads that differ only in those markers. Blocks `Market.Storage` and
the SQLite backend, and through project imports `Market.Collection` and
`Market.Replay` (below).

**U2: search records repeat the declaration.** With

```ada
package Repro is

   --  Starts the counter.
   procedure Start (Count : Natural);

end Repro;
```

and `[search] mode = "documentation"`, `verify` succeeds, but the record text
is `procedure Start (Count : Natural); -- Starts the counter. procedure Start
(Count : Natural);`. The rendered description is `Starts the counter.`.
In this repository, 67 of 85 records repeat their declaration. Matches and
links are correct. Proposal: build record text from the rendered signature and
rendered description.

**U3: tagged types in the native index.** For `type Base is tagged null
record;` GNATdoc 26.0.0 lists `Repro.Base` under "Tagged Types" in `index.html`
with a link to a page it does not generate. The enhancer stops with `missing
local target` (correct fail-closed behavior). This is a GNATdoc output defect.
Proposal: the enhancer recognizes this exact native shape and renders the
entry without a link, or links the type's declaration on its package page if
it can be verified, never a fabricated page. Current published packages have
no tagged types; `Market.Storage.SQLite.Connection` is tagged and would likely
be affected (not verified).

**U9 and U10: body links for two kinds of profile (enhancement, found by
MARKET-DOC-021B).** Schema 2 omits a body link, with the reason
`unsupported-or-unresolved-profile`, in two cases:

- **U9.** A profile names a type through the parent unit: `Item : Bars.Bar`
  in the six `Market.Indicators.*.Update` procedures.
- **U10.** A profile names a type from a generic instance in the same
  package: `Bar_Vectors.Vector` in `Market.Fixtures.Load` and `Parse`.

Both omissions follow the documented conservative rule, and the enhancer
never links a body it cannot prove. Each of the eight has exactly one
textually matching body. Proposal: resolve parent-visible type marks and
instance-declared types when matching a declaration with its body, with
tests for overloads that differ only in those types. This does not block
anything.

**U11: authored `api:` links cannot target exceptions (found by
MARKET-DOC-027).** In `authored-markdown` mode an `api:` link resolves only
through the source destinations, which cover packages, types, subtypes,
subprograms and constants. `[`Invalid_Bar`](api:Market.Bars.Invalid_Bar)`
fails the build with an unknown authored API declaration, although GNATdoc
renders the exception with an anchor and the `markdown` mode linked it.
Proposal: resolve exceptions (and named numbers) to their rendered
anchors, as the native page shows them. Workaround: the three guides name
the exception and link its package.

**U12: `use type` suppresses lexical example links (found by
MARKET-DOC-026).**

```ada
with Market.Bars;
procedure Demo (Item : Market.Bars.Bar) is
   use type Market.Bars.Price;
   Close : constant Market.Bars.Price := Market.Bars.Close_Price (Item);
begin
   null;
end Demo;
```

With this repository's configuration, the enhancer's `Resolver` finds
`Market.Bars.Bar`, `Market.Bars.Price` and `Market.Bars.Close_Price` in the
fence without the `use type` line, and nothing with it or with `use all
type`. It collects locally declared names with a pattern for
`type|subtype|package|... <identifier>`, which also matches `type Market` in
the use clause, so `market` is treated as shadowed. Proposal: exclude `use type` and `use all type`
clauses from the declaration pattern; a regression test with a qualified
call after such a clause. Workaround: examples avoid `use type` (the bar
example compares written rows instead of bars). Renamings are also not
followed; that is documented behavior, not a defect.

**U13: private generic library packages are taken for public ones.** Blocks
`market_optimization`. [Report](tasks/ENHANCER-U13.md).

**U14: operator functions have no source links.** Blocks nothing.
[Report](tasks/ENHANCER-U14.md).

### Replay publication probe

R1 tested whether `Market.Replay` could be published. A probe aggregate
outside the repository imported `market_framework`, `market_indicators` and
`market_replay`; the enhancer configuration, which must be under the source
root, was placed in the ignored `build/docs`. GNATdoc 26.0.0 (same arguments
as `make docs`) exited 0 with
no fatal lines and generated 13 package pages: the published ten plus
`Market.Collection`, `Market.Replay` and `Market.Storage`, because GNATdoc
documents every imported project. The pinned enhancer, configured with all
13 packages, failed with `native declaration profile unmatched or swapped:
Market.Storage.Open at 16` (U1). It checks packages in source-directory order,
so every `Market.Replay` and `Market.Collection` declaration passed the
profile check first. Later enhancer stages (type links, search, verification)
were not reached, so further blockers are not ruled out. Leaving
`Market.Storage` out of the configuration failed with `unrecognized or
duplicated native package: Market.Storage`. Nothing was published and no
tracked file changed. `Market.Replay`'s own visible part has no abstract,
null or overriding declaration; its `Finalize` override is in the private part.

## Follow-on tasks

Each documentation task changes comments only. It does not change behavior or
signatures, uses this standard, removes its resolved lines from the baseline,
and records evidence for new claims in the PR.

- **DOC-002, core packages.** Done in MARKET-DOC-002 (above).
  `Market`, `Market.Bars`, `Market.Fixtures`:
  package descriptions; `Price`/`Volume` units and decimal grid;
  timestamp format and UTC; symbol rules; `Invalid_Bar` conditions;
  per-operation validation rules (replacing the `Validate_Symbol` group
  comment); CSV contract from the README.
- **DOC-003, indicators.** Done in MARKET-DOC-003 (below). Package
  description and lifecycle/concurrency from the unattached comment; `Value`
  precision; `Sample`; each exception; for each indicator the formula,
  warm-up and readiness, reset behavior and numerical limits, using
  `docs/indicators.md` and the indicator tests as evidence.
- **DOC-004, enhancer.** U1, U9 and U10 are fixed in 0.1.10 (MARKET-DOC-028).
  The plan was: U1–U3 above, in ada-gnatdoc-enhancer, then adopt the release
  here (re-verify checksums and update `toolchain.json`).
- **DOC-005, storage contract.** Done; published by MARKET-DOC-019. Document
  atomicity, snapshots, cursor semantics, bounds and exceptions from
  `docs/storage.md` and the storage tests (done in MARKET-DOC-005A, below),
  then publish `Market.Storage` (MARKET-DOC-005B, blocked by U1).
- **DOC-006, source browsing.** Done in MARKET-DOC-021A/021B (schema 2,
  specifications and bodies) and MARKET-DOC-022. The feature author
  refreshes the evidence with `make docs-source-pin-adopt` and a reviewer
  checks it. CI reports stale evidence only for changes to published
  files, so unrelated work is not blocked.
- **DOC-007, deferred components.** Decide which components become supported
  APIs (filesystem, data access, SQLite with Sparrow available to the
  documentation build), then publish them through `api-scope.json`.
- **DOC-008, examples.** Done in MARKET-DOC-008 (above), by the second
  option: guides show compiled example programs verbatim, the enhancer and
  `docs-check` enforce it, and `make test-examples` checks their output.
  Comments still hold no multi-line examples (documentation standard).
  Since MARKET-DOC-026 the examples are highlighted and link names of
  published packages.
- **DOC-009, publication.** Host the site (for example GitHub Pages from
  `main`) and link guides to the documented commit rather than `main`.
  MARKET-DOC-009 publishes `main` on GitHub Pages and records its revision in
  `publication.json`. Revision-pinned guide links need enhancer support (U6);
  older revisions are not kept.
- **DOC-010, replay.** Done in MARKET-DOC-019. The plan was: after DOC-004
  (U1) is released, publish `market_collection` and `market_replay` together
  with `Market.Storage` and rerun the probe through verification.
  `Market.Collection` and `Market.Replay` are documented (MARKET-DOC-010A and
  010B, below): admission and its exceptions, the release clock and phases,
  slot order, batch ownership, lifetime and serialization, the digest, and
  bounds. `Market.Replay.SQLite` and `Market.Collection.Calendars`
  additionally need Sparrow (SQLite and JSON); the documentation job provides
  it for coverage since MARKET-DOC-013, but the publication build does not use
  it.

## Outstanding limitations

- GNATdoc is qualified for Linux x86-64 only, and only as the Alire release
  binary. The `gnatdoc` found on a developer `PATH` may be a different build.
- Search works only over HTTP(S) on loopback or a host. Package descriptions
  are not indexed (U4).
- `make docs-tokens` shows that only comments and layout changed; it cannot
  show that the comments are correct. Review does that.
- Warnings about absent object directories depend on whether the libraries
  were built first; counts in reports vary accordingly.
- Inventory counts are lexical. They agree with GNATdoc for the measured
  packages; deferred projects have not been rendered.
- Source navigation omits 48 body links (46 profiles that the enhancer cannot
  match and 2 null procedures) and has no bodies of generic packages; it does not link
  exceptions, named numbers or instantiations. Every change to a published
  file needs refreshed, reviewed evidence in the same pull request.
- `main` has no required checks, so a failing documentation job does not
  block a merge (MARKET-DOC-023).
- Example links are lexical: names of unpublished packages, overloads,
  enumeration literals, `use`-visible names and fences with `use type` (U12)
  are not linked; exceptions cannot be linked from prose (U11). Six operator
  guides with screenshots and the contributor documents are not published.
  Every edit to a published guide or example needs refreshed guide evidence.

### MARKET-DOC-011R1 — guard corrections

Independent review identified three source-level regression cases. R1 checks
loss of existing descriptions and element documentation even when code is
unchanged, matches declarations by enclosing scope and exact profile, and
requires all current elements of new or changed declarations to have their
own documentation. Historical admission requires unchanged specification
path and complete text including comments. Six focused tests supplement the
original guard qualification. The feature branch also incorporates merged
PORTFOLIO-001 (PR #38). Earlier coverage figures and historical guard counts
remain historical evidence; see the PR for final-head qualification.
