# MARKET-DOC-CAMPAIGN-006 — Expanded API documentation publication

Qualification report for MARKET-DOC-[028](MARKET-DOC-028.md),
[019](MARKET-DOC-019.md), [029](MARKET-DOC-029.md),
[030](MARKET-DOC-030.md), [031](MARKET-DOC-031.md) and
[032](MARKET-DOC-032.md), delivered in one pull request.

**Result.** The site documents 91 packages in 12 libraries instead of 10 in
2. One supported library, `market_optimization` (7 packages), stays
unpublished because of a defect in enhancer 0.1.10 (U13).

## Starting point

`main` `fff3625f7944a97808db6e622f084604b5a25d1b`, tree
`9ac3120bdaee6ecb3da8ef15ad9f5db06137a912`, after PR #59. All documentation
checks passed there with enhancer 0.1.9. `main` moved to `1a7236c` (PR #88,
no Ada or guide changes) during the campaign and was merged. It then moved to
`3ce0d89` (PRs #96 and #98) and was merged again: see
[Main integration](#main-integration-r2). Last it moved to `c9939ff` (PR #92):
see [Final integration](#final-integration-with-validation-015-r3). "After"
below is that state.

## Before and after

| Metric | Before | After | Counted as |
| --- | --- | --- | --- |
| Tracked Ada specs | 162 | 180 | Every tracked `.ads` |
| Tracked Ada bodies | 294 | 314 | Every tracked `.adb`: 160 implementations, 11 entry points, 143 tests and examples |
| Supported reusable libraries | 13 | 13 | Projects classified `library` |
| Published reusable libraries | 2 | 12 | Of those 13 |
| Measured packages | 116 | 127 | Public packages in `make docs-coverage`; 98 belong to supported libraries |
| Published packages | 10 | 91 | Of those 98 |
| Documented public declarations, measured | 1,589 of 1,589 | 1,666 of 1,666 | Types, constants, exceptions, subprograms, instantiations and generic formals that GNATdoc renders |
| Documented public declarations, published | 83 of 83 | 1,207 of 1,207 | The same, in published packages |
| Documentation gaps | 0 | 0 | Undocumented declarations, parameters, results, components, literals or packages in the measured scope |
| Published guides | 77 | 79 | 46 component guides and 33 example guides |
| Compiled examples | 37 | 38 | 35 offline and 3 storage programs, each run twice |
| Search records | 161 | 1,212 | Packages, types, operations and guides |
| Verified specification links | 75 of 83 | 1,083 of 1,207 | Published declarations; exceptions and some other kinds never have links |
| Eligible implementation links | 55 | 410 | Operations with a body on a published page |
| Verified implementation links | 47 | 362 | Of the eligible |
| Unresolved implementation links | 8 | 48 | Eligible, not linked by the enhancer: 46 profiles not matched, 2 null procedures. All 8 earlier ones are resolved |
| Remaining publication blockers | 1 (U1) | 1 (U13) | Before: 11 libraries. After: 1 library |

Implementation links by category, with abstract, renaming and generic cases:
[MARKET-DOC-029](MARKET-DOC-029.md).

## Upstream findings against 0.1.10

Each was retested with a minimal project or on this site's own data.

| Finding | State | Evidence |
| --- | --- | --- |
| U1: abstract, null and overriding subprograms rejected | Resolved | `Market.Storage` and its SQLite child publish |
| U2: search text repeats declarations | Still reproducible | All 1,042 declaration records show the declaration twice and contain raw comment markers |
| U3: missing page for a tagged type (GNATdoc) | Still reproducible | `type Base is tagged null record` stops the enhancer with `missing local target`. No published type has this form |
| U4: package records have no search text | Still reproducible | 91 of 91 are empty |
| U5: names in instantiation actuals not linked | Still reproducible | `Market.Bars.Bar` in `Bar_Vectors` |
| U6: guide links cannot name the documented commit | Still reproducible | No option for it |
| U7: exceptions, constants and instances not in search | Still reproducible | `Invalid_Bar`, `Max_Period` and `Bar_Vectors` have no records |
| U8: no highlighting in `markdown` guides | No longer applicable | The site uses `authored-markdown` since CAMPAIGN-005 |
| U9: type named through the parent unit | Resolved | Indicator `Update` body links |
| U10: type from a local instance | Resolved | `Market.Fixtures.Load` and `Parse` body links |
| U11: `api:` links to exceptions | Still reproducible | `Market.Bars.Invalid_Bar` is not a destination |
| U12: `use type` hides example links | Still reproducible | Same program: 3 links without the clause, 0 with it |
| U13 (new): private generic library package taken as public | Blocks `market_optimization` | Fails with `private generic`; `private package` and a public generic pass |
| U14 (new): operator functions have no source links | Minor | A function named `"="` has no link; the same function named `Same` has both links. Two declarations affected |

U13 and U14 have not been reported upstream yet; a separate enhancer task
handles them. The enhancer was not changed. The owner's review found U13 in
the inventory parser of 0.1.11 too, so this campaign does not wait for it.

## Qualification

Run on the delivered content with GNATdoc 26.0.0 and enhancer 0.1.10. The
pull request names the exact commit. All checks passed:

| Check | Result |
| --- | --- |
| `make test-docs` | 148 tests, 2 of them with GNAT |
| `make docs-check` | 91 packages, 337 files, 42,140 links; 156 source pages identical to their files; second build byte-identical |
| `make docs-coverage` | 127 of 127 package descriptions, 0 gaps, 0 private-part findings |
| `make docs-inventory`, `docs-guard`, `docs-tokens` | Every file classified; no regression; 43 Ada files changed in comments only |
| `make docs-browser` (Chromium) | Source links, search and navigation; 79 guides at 375 px and in light and dark, contrast at least 4.5:1 |
| `make test-examples`, `test-examples-storage` | 35 and 3 programs print their expected output twice |
| `make docs-pages`, `git diff --check` | Pass |

An independent review covered scope, links, evidence, release pins, checks
and the accuracy of every changed comment. Its confirmed findings were
corrected: 11 on documentation, and the check defects described in
[MARKET-DOC-032](MARKET-DOC-032.md#independent-review).

The owner's independent review of `d62ee29` then found that the check of body
links ignored declaration order, that reviewed exceptions did not tell
overloads apart, and that some commands lacked the Alire environment. All are
corrected ([R1](MARKET-DOC-032.md#second-independent-review-r1)). No figure
changed then, and no published link was wrong. GNAT's cross references pair
the same declaration and body for each of the 362 links published now.

## Main integration (R2)

After R1 (`18576ad`), `main` gained PR #96 (minute backtesting in the research
terminal) and PR #98 (OpenBao delivery through systemd). Commit `3ce0d89` was
merged without rewriting history.

| Metric | R1 | R2 | Difference |
| --- | --- | --- | --- |
| Specifications, bodies | 162, 294 | 176, 308 | 14 and 14 from PR #96 |
| Measured packages | 116 | 124 | 5 published ones and 3 research components |
| Published packages | 83 | 88 | `Market.Reference.Intraday` and its four children |
| Published declarations | 1,147 | 1,170 | |
| Specification links | 1,035 | 1,057 | |
| Implementation links | 351 of 390 | 360 of 405 | 9 of 15 new operations |
| Unresolved implementation links | 39 | 45 | The 39 reviewed ones, unchanged, and 6 new |
| Source pages | 143 | 152 | 5 specifications and 4 bodies |
| Search records | 1,154 | 1,181 | |
| Documentation gaps | 0 | 0 | |

- **New packages.** They belong to `market_reference_strategies`, which is
  already published, so they are published with it. Their specifications named
  exceptions with a dot, which GNATdoc truncates, and left out one that
  `On_Release` can pass on. Comments only were changed. The guide, the landing
  page and the guide's entry points name the new packages.
- **Four conflicts.** The guide contract and its digest were regenerated, not
  merged; the guide keeps the new title of PR #96 and the entry points of this
  campaign. The expected package lists in `test_docs.py` have the new packages.
  `docs/intraday-strategies.md` keeps the statements of both sides.
- **One change to a check.** `Market.Reference.Intraday.Cash` completes its
  operations with null procedures, which the enhancer does not link:
  [R2 in MARKET-DOC-032](MARKET-DOC-032.md#null-procedures-as-bodies-r2).
- **Unchanged.** Every figure of the 83 packages, the files published for
  them and GNATdoc's pages of them.

## Final integration with VALIDATION-015 (R3)

The owner's independent review of R2 (`dacd33d`) reported no blocking findings.
`main` then gained PR #92 (minute parameter stability). Commit `c9939ff` was
merged without rewriting history.

| Metric | R2 | R3 | Difference |
| --- | --- | --- | --- |
| Specifications, bodies | 176, 308 | 180, 314 | 4 and 6 from PR #92 |
| Measured packages | 124 | 127 | The 3 published ones |
| Published packages | 88 | 91 | `Market.Validation.Intraday.Stability` and the `Stability` children of `Walk_Forward` and `Continuous` |
| Published declarations | 1,170 | 1,207 | |
| Specification links | 1,057 | 1,083 | |
| Implementation links | 360 of 405 | 362 of 410 | 2 of 5 new operations |
| Unresolved implementation links | 45 | 48 | The 45 reviewed ones, unchanged, and 3 new |
| Operations of generic packages | 145 | 148 | |
| Source pages | 152 | 156 | 3 specifications and 1 body |
| Guides, compiled examples | 77, 37 | 79, 38 | The guide and the example of PR #92 |
| Search records | 1,181 | 1,212 | |
| Documentation gaps | 0 | 0 | |

- **New packages.** They belong to `market_validation`, which is already
  published, so they are published with it. The fourth new specification,
  `Stability_Builder`, is a private child package and stays internal, as do
  the bodies of the two generic packages. No Ada file of PR #92 was changed.
- **Six conflicts.** The guide contract, its digest and the source evidence were
  regenerated. `api-scope.json` keeps this campaign's publication state with the
  extended evidence of `main`. `test_docs.py` keeps the lists of both sides, and
  the publication list has the new packages. `docs/architecture.md` and the
  landing page keep the new text of `main`, now with links to the packages. The
  new guide links to them too.
- **Three new omissions.** `Reserve`, `Compare` and `Is_Mode` of the new package
  name types of `Market.Optimization`, which is not published (U13), and the
  enhancer does not resolve them. Each has exactly one matching body. They are
  listed by identity like `Market.Validation.Intraday.Windows.Identity`, which
  has the same cause.
- **Unchanged.** The programs that check the documentation are those reviewed in
  R2, so the mutation and differential evidence of R1 and R2 still applies and was
  not repeated. Compared with the site that CI built for R2, no file was lost and
  every figure, link and omission of the 88 packages is the same. GNAT's cross
  references for the 65 published bodies pair 407 of 412 operations as the
  check does, all 362 links included; the other five are those of R2.

## Remaining limitations

- `market_optimization` is not published (U13).
- 48 operations have a published body but no direct link to it, and 148
  operations of generic packages have no published body.
- Search and link limitations U2, U4 to U7, U11, U12 and U14.
- Four observations about code behavior, for the owner:
  [MARKET-DOC-031](MARKET-DOC-031.md#behavior-worth-a-decision).

## Package matrix

All supported library packages. Links are shown as linked of all
declarations or operations; "–" means there is nothing to link. The
last column counts operations without a body link: "generic" (no published
body), "abstract", "renaming", "profile" (not matched by the enhancer) and
"null body" (a null procedure in the package body).

| GPR | Package | Support | Documentation | Publication | Specification links | Implementation links | Remaining limitations |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `market_framework.gpr` | `Market` | library | complete | published | – | – | – |
| `market_framework.gpr` | `Market.Bars` | library | complete | published | 28/29 | 21/21 | – |
| `market_framework.gpr` | `Market.Fixtures` | library | complete | published | 4/6 | 3/3 | – |
| `market_indicators.gpr` | `Market.Indicators` | library | complete | published | 4/9 | – | – |
| `market_indicators.gpr` | `Market.Indicators.ATR` | library | complete | published | 6/6 | 5/5 | – |
| `market_indicators.gpr` | `Market.Indicators.Bollinger` | library | complete | published | 7/7 | 5/5 | – |
| `market_indicators.gpr` | `Market.Indicators.EMA` | library | complete | published | 6/6 | 5/5 | – |
| `market_indicators.gpr` | `Market.Indicators.MACD` | library | complete | published | 8/8 | 6/6 | – |
| `market_indicators.gpr` | `Market.Indicators.RSI` | library | complete | published | 6/6 | 5/5 | – |
| `market_indicators.gpr` | `Market.Indicators.SMA` | library | complete | published | 6/6 | 5/5 | – |
| `market_storage_interface.gpr` | `Market.Storage` | library | complete | published | 34/40 | 2/17 | 15 abstract |
| `market_storage.gpr` | `Market.Storage.SQLite` | library | complete | published | 17/17 | 12/16 | 4 profile |
| `market_replay.gpr` | `Market.Replay` | library | complete | published | 31/39 | 17/19 | 2 profile |
| `market_replay.gpr` | `Market.Replay.Intraday` | library | complete | published | 27/28 | 16/18 | 2 profile |
| `market_strategies.gpr` | `Market.Strategies` | library | complete | published | 10/11 | 1/4 | 3 abstract |
| `market_strategies.gpr` | `Market.Strategies.Intraday` | library | complete | published | 6/6 | 1/4 | 3 abstract |
| `market_strategies.gpr` | `Market.Strategies.Intraday.Runner` | library | complete | published | 7/8 | 5/5 | – |
| `market_strategies.gpr` | `Market.Strategies.Runner` | library | complete | published | 10/11 | 8/8 | – |
| `market_backtest.gpr` | `Market.Backtest` | library | complete | published | 27/29 | 11/12 | 1 profile |
| `market_backtest.gpr` | `Market.Backtest.Allocation` | library | complete | published | 25/26 | 9/9 | – |
| `market_backtest.gpr` | `Market.Backtest.Benchmarks` | library | complete | published | 12/15 | 5/6 | 1 profile |
| `market_backtest.gpr` | `Market.Backtest.Costs` | library | complete | published | 7/9 | 3/3 | – |
| `market_backtest.gpr` | `Market.Backtest.Intraday` | library | complete | published | 22/22 | 11/12 | 1 profile |
| `market_backtest.gpr` | `Market.Backtest.Intraday.Allocation` | library | complete | published | 47/49 | 11/11 | – |
| `market_backtest.gpr` | `Market.Backtest.Intraday.Benchmarks` | library | complete | published | 15/16 | 7/8 | 1 profile |
| `market_backtest.gpr` | `Market.Backtest.Intraday.Performance` | library | complete | published | 18/18 | 7/7 | – |
| `market_backtest.gpr` | `Market.Backtest.Intraday.Performance.Relative` | library | complete | published | 16/18 | 6/8 | 2 profile |
| `market_backtest.gpr` | `Market.Backtest.Intraday.Portfolios` | library | complete | published | 46/47 | 28/31 | 1 abstract; 2 profile |
| `market_backtest.gpr` | `Market.Backtest.Money` | library | complete | published | 6/7 | 4/4 | – |
| `market_backtest.gpr` | `Market.Backtest.Performance` | library | complete | published | 10/11 | 3/3 | – |
| `market_backtest.gpr` | `Market.Backtest.Performance.Relative` | library | complete | published | 13/14 | 4/5 | 1 profile |
| `market_backtest.gpr` | `Market.Backtest.Portfolios` | library | complete | published | 40/41 | 22/25 | 1 abstract; 2 profile |
| `market_backtest.gpr` | `Market.Backtest.Portfolios.Segmented` | library | complete | published | 5/5 | 0/1 | 1 profile |
| `market_backtest.gpr` | `Market.Backtest.Sizing` | library | complete | published | 4/5 | 3/3 | – |
| `market_optimization.gpr` | `Market.Optimization` | library | complete | measured | – | – | U13 |
| `market_optimization.gpr` | `Market.Optimization.Analysis` | library | complete | measured | – | – | U13 |
| `market_optimization.gpr` | `Market.Optimization.Analysis.From_Sweeps` | library | complete | measured | – | – | U13 |
| `market_optimization.gpr` | `Market.Optimization.Intraday_Analysis` | library | complete | measured | – | – | U13 |
| `market_optimization.gpr` | `Market.Optimization.Intraday_Analysis.From_Sweeps` | library | complete | measured | – | – | U13 |
| `market_optimization.gpr` | `Market.Optimization.Intraday_Sweeps` | library | complete | measured | – | – | U13 |
| `market_optimization.gpr` | `Market.Optimization.Sweeps` | library | complete | measured | – | – | U13 |
| `market_validation.gpr` | `Market.Validation` | library | complete | published | 0/2 | – | – |
| `market_validation.gpr` | `Market.Validation.Analysis` | library | complete | published | 4/5 | 0/1 | 1 generic |
| `market_validation.gpr` | `Market.Validation.Benchmarks` | library | complete | published | 9/10 | 0/7 | 7 generic |
| `market_validation.gpr` | `Market.Validation.Continuous` | library | complete | published | 19/22 | 0/14 | 14 generic |
| `market_validation.gpr` | `Market.Validation.Continuous.Analysis` | library | complete | published | 2/2 | 0/1 | 1 generic |
| `market_validation.gpr` | `Market.Validation.Continuous.Sensitivity` | library | complete | published | 14/15 | 0/9 | 9 generic |
| `market_validation.gpr` | `Market.Validation.Continuous.Sensitivity.Analysis` | library | complete | published | 12/14 | 0/9 | 9 generic |
| `market_validation.gpr` | `Market.Validation.Intraday` | library | complete | published | 4/4 | 1/1 | – |
| `market_validation.gpr` | `Market.Validation.Intraday.Holdouts` | library | complete | published | 7/8 | 0/3 | 3 generic |
| `market_validation.gpr` | `Market.Validation.Intraday.Holdouts.Continuous` | library | complete | published | 21/23 | 0/15 | 15 generic |
| `market_validation.gpr` | `Market.Validation.Intraday.Holdouts.Continuous.Benchmarks` | library | complete | published | 31/31 | 0/21 | 21 generic |
| `market_validation.gpr` | `Market.Validation.Intraday.Holdouts.Continuous.Benchmarks.Sources` | library | complete | published | 1/1 | 0/1 | 1 generic |
| `market_validation.gpr` | `Market.Validation.Intraday.Holdouts.Continuous.Sensitivity` | library | complete | published | 24/25 | 0/13 | 13 generic |
| `market_validation.gpr` | `Market.Validation.Intraday.Holdouts.Continuous.Sensitivity.Analysis` | library | complete | published | 16/16 | 0/7 | 7 generic |
| `market_validation.gpr` | `Market.Validation.Intraday.Holdouts.Continuous.Sources` | library | complete | published | 1/1 | 0/1 | 1 generic |
| `market_validation.gpr` | `Market.Validation.Intraday.Holdouts.Continuous.Stability` | library | complete | published | 4/6 | 0/2 | 2 generic |
| `market_validation.gpr` | `Market.Validation.Intraday.Holdouts.Walk_Forward` | library | complete | published | 13/13 | 0/8 | 8 generic |
| `market_validation.gpr` | `Market.Validation.Intraday.Holdouts.Walk_Forward.Stability` | library | complete | published | 3/4 | 0/1 | 1 generic |
| `market_validation.gpr` | `Market.Validation.Intraday.Stability` | library | complete | published | 19/27 | 2/5 | 3 profile |
| `market_validation.gpr` | `Market.Validation.Intraday.Windows` | library | complete | published | 5/5 | 1/2 | 1 profile |
| `market_validation.gpr` | `Market.Validation.Regimes` | library | complete | published | 18/19 | 6/7 | 1 profile |
| `market_validation.gpr` | `Market.Validation.Regimes.Analysis` | library | complete | published | 11/14 | 2/2 | – |
| `market_validation.gpr` | `Market.Validation.Sensitivity` | library | complete | published | 7/7 | 2/2 | – |
| `market_validation.gpr` | `Market.Validation.Sensitivity.Analysis` | library | complete | published | 14/15 | 0/5 | 5 generic |
| `market_validation.gpr` | `Market.Validation.Sensitivity.Runs` | library | complete | published | 22/24 | 0/16 | 16 generic |
| `market_validation.gpr` | `Market.Validation.Sensitivity.Scenarios` | library | complete | published | 21/22 | 10/12 | 2 profile |
| `market_validation.gpr` | `Market.Validation.Stability` | library | complete | published | 13/22 | 0/4 | 4 generic |
| `market_validation.gpr` | `Market.Validation.Statistics` | library | complete | published | 17/21 | 9/9 | – |
| `market_validation.gpr` | `Market.Validation.Statistics.Bootstrap` | library | complete | published | 31/33 | 12/14 | 2 profile |
| `market_validation.gpr` | `Market.Validation.Statistics.Continuous` | library | complete | published | 2/4 | 0/2 | 2 generic |
| `market_validation.gpr` | `Market.Validation.Statistics.Distributions` | library | complete | published | 5/5 | 1/2 | 1 profile |
| `market_validation.gpr` | `Market.Validation.Statistics.Inference` | library | complete | published | 14/15 | 6/6 | – |
| `market_validation.gpr` | `Market.Validation.Statistics.Intraday` | library | complete | published | 2/2 | 0/2 | 2 profile |
| `market_validation.gpr` | `Market.Validation.Statistics.Multiple_Testing` | library | complete | published | 7/8 | 0/1 | 1 profile |
| `market_validation.gpr` | `Market.Validation.Statistics.Overfitting` | library | complete | published | 7/8 | 1/1 | – |
| `market_validation.gpr` | `Market.Validation.Statistics.Overfitting.CSCV` | library | complete | published | 13/16 | 0/2 | 2 profile |
| `market_validation.gpr` | `Market.Validation.Statistics.Random` | library | complete | published | 6/6 | 3/3 | – |
| `market_validation.gpr` | `Market.Validation.Statistics.Trials` | library | complete | published | 19/21 | 8/9 | 1 renaming |
| `market_validation.gpr` | `Market.Validation.Statistics.Trials.From_Sweeps` | library | complete | published | 1/2 | 0/1 | 1 generic |
| `market_validation.gpr` | `Market.Validation.Walk_Forward` | library | complete | published | 12/13 | 0/7 | 7 generic |
| `market_validation.gpr` | `Market.Validation.Windows` | library | complete | published | 11/11 | 1/1 | – |
| `market_reference_strategies.gpr` | `Market.Reference` | library | complete | published | 0/1 | – | – |
| `market_reference_strategies.gpr` | `Market.Reference.Buy_Hold` | library | complete | published | 6/6 | 4/4 | – |
| `market_reference_strategies.gpr` | `Market.Reference.Cash` | library | complete | published | 4/4 | 3/3 | – |
| `market_reference_strategies.gpr` | `Market.Reference.Dual_SMA` | library | complete | published | 6/6 | 4/4 | – |
| `market_reference_strategies.gpr` | `Market.Reference.Intraday` | library | complete | published | 0/1 | – | – |
| `market_reference_strategies.gpr` | `Market.Reference.Intraday.Buy_Hold` | library | complete | published | 6/6 | 3/4 | 1 profile |
| `market_reference_strategies.gpr` | `Market.Reference.Intraday.Cash` | library | complete | published | 4/4 | 0/3 | 2 null body; 1 profile |
| `market_reference_strategies.gpr` | `Market.Reference.Intraday.Dual_SMA` | library | complete | published | 6/6 | 3/4 | 1 profile |
| `market_reference_strategies.gpr` | `Market.Reference.Intraday.RSI` | library | complete | published | 6/6 | 3/4 | 1 profile |
| `market_reference_strategies.gpr` | `Market.Reference.RSI` | library | complete | published | 6/6 | 4/4 | – |
| `market_collection.gpr` | `Market.Collection` | library | complete | published | 21/31 | 10/12 | 2 profile |
| `market_collection.gpr` | `Market.Collection.Intraday` | library | complete | published | 18/24 | 10/12 | 2 profile |
| `market_replay_sqlite.gpr` | `Market.Replay.Intraday.SQLite` | library | complete | published | 1/1 | 0/1 | 1 profile |
| `market_replay_sqlite.gpr` | `Market.Replay.SQLite` | library | complete | published | 1/1 | 0/1 | 1 profile |
| `market_session_calendar.gpr` | `Market.Collection.Calendars` | library | complete | published | 4/5 | 1/2 | 1 profile |
| `market_session_calendar.gpr` | `Market.Collection.Intraday.Calendars` | library | complete | published | 2/2 | 1/1 | – |
