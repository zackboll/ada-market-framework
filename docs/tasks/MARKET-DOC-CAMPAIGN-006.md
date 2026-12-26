# MARKET-DOC-CAMPAIGN-006 — Expanded API documentation publication

Qualification report for MARKET-DOC-[028](MARKET-DOC-028.md),
[019](MARKET-DOC-019.md), [029](MARKET-DOC-029.md),
[030](MARKET-DOC-030.md), [031](MARKET-DOC-031.md) and
[032](MARKET-DOC-032.md), delivered in one pull request.

**Result.** The site documents 83 packages in 12 libraries instead of 10 in
2. One supported library, `market_optimization` (7 packages), stays
unpublished because of a defect in enhancer 0.1.10 (U13).

## Starting point

`main` `fff3625f7944a97808db6e622f084604b5a25d1b`, tree
`9ac3120bdaee6ecb3da8ef15ad9f5db06137a912`, after PR #59. All documentation
checks passed there with enhancer 0.1.9. `main` moved to `1a7236c` (PR #88,
no Ada or guide changes) during the campaign and was merged.

## Before and after

| Metric | Before | After | Counted as |
| --- | --- | --- | --- |
| Tracked Ada specs | 162 | 162 | Every tracked `.ads` |
| Tracked Ada bodies | 294 | 294 | Every tracked `.adb`: 143 implementations, 11 entry points, 140 tests and examples |
| Supported reusable libraries | 13 | 13 | Projects classified `library` |
| Published reusable libraries | 2 | 12 | Of those 13 |
| Measured packages | 116 | 116 | Public packages in `make docs-coverage`; 90 belong to supported libraries |
| Published packages | 10 | 83 | Of those 90 |
| Documented public declarations, measured | 1,589 of 1,589 | 1,589 of 1,589 | Types, constants, exceptions, subprograms, instantiations and generic formals that GNATdoc renders |
| Documented public declarations, published | 83 of 83 | 1,147 of 1,147 | The same, in published packages |
| Documentation gaps | 0 | 0 | Undocumented declarations, parameters, results, components, literals or packages in the measured scope |
| Published guides | 77 | 77 | 45 component guides and 32 example guides |
| Compiled examples | 37 | 37 | 34 offline and 3 storage programs, each run twice |
| Search records | 161 | 1,154 | Packages, types, operations and guides |
| Verified specification links | 75 of 83 | 1,035 of 1,147 | Published declarations; exceptions and some other kinds never have links |
| Eligible implementation links | 55 | 390 | Operations with a body on a published page |
| Verified implementation links | 47 | 351 | Of the eligible |
| Unresolved implementation links | 8 | 39 | Eligible, profile not matched by the enhancer. All 8 earlier ones are resolved |
| Remaining publication blockers | 1 (U1) | 1 (U13) | Before: 11 libraries. After: 1 library |

Implementation links by category, with abstract, renaming and generic cases:
[MARKET-DOC-029](MARKET-DOC-029.md).

## Upstream findings against 0.1.10

Each was retested with a minimal project or on this site's own data.

| Finding | State | Evidence |
| --- | --- | --- |
| U1: abstract, null and overriding subprograms rejected | Resolved | `Market.Storage` and its SQLite child publish |
| U2: search text repeats declarations | Still reproducible | All 994 declaration records show the declaration twice and contain raw comment markers |
| U3: missing page for a tagged type (GNATdoc) | Still reproducible | `type Base is tagged null record` stops the enhancer with `missing local target`. No published type has this form |
| U4: package records have no search text | Still reproducible | 83 of 83 are empty |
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
| `make test-docs` | 147 tests, 2 of them with GNAT |
| `make docs-check` | 83 packages, 314 files, 40,498 links; 143 source pages identical to their files; second build byte-identical |
| `make docs-coverage` | 116 of 116 package descriptions, 0 gaps, 0 private-part findings |
| `make docs-inventory`, `docs-guard`, `docs-tokens` | Every file classified; no regression; 40 Ada files changed in comments only |
| `make docs-browser` (Chromium) | Source links, search and navigation; 77 guides at 375 px and in light and dark, contrast at least 4.5:1 |
| `make test-examples`, `test-examples-storage` | 34 and 3 programs print their expected output twice |
| `make docs-pages`, `git diff --check` | Pass |

An independent review covered scope, links, evidence, release pins, checks
and the accuracy of every changed comment. Its confirmed findings were
corrected: 11 on documentation, and the check defects described in
[MARKET-DOC-032](MARKET-DOC-032.md#independent-review).

The owner's independent review of `d62ee29` then found that the check of body
links ignored declaration order, that reviewed exceptions did not tell
overloads apart, and that some commands lacked the Alire environment. All are
corrected ([R1](MARKET-DOC-032.md#second-independent-review-r1)). No figure in
this report changed, and no published link was wrong. GNAT's cross references
pair the same declaration and body for each of the 351 links.

## Remaining limitations

- `market_optimization` is not published (U13).
- 39 operations have a published body but no direct link to it, and 145
  operations of generic packages have no published body.
- Search and link limitations U2, U4 to U7, U11, U12 and U14.
- Four observations about code behavior, for the owner:
  [MARKET-DOC-031](MARKET-DOC-031.md#behavior-worth-a-decision).

## Package matrix

All supported library packages. Links are shown as linked of all
declarations or operations; "–" means there is nothing to link. The
last column counts operations without a body link: "generic" (no published
body), "abstract", "renaming" and "profile" (not matched by the enhancer).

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
| `market_validation.gpr` | `Market.Validation.Intraday.Holdouts.Walk_Forward` | library | complete | published | 13/13 | 0/8 | 8 generic |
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
| `market_reference_strategies.gpr` | `Market.Reference.RSI` | library | complete | published | 6/6 | 4/4 | – |
| `market_collection.gpr` | `Market.Collection` | library | complete | published | 21/31 | 10/12 | 2 profile |
| `market_collection.gpr` | `Market.Collection.Intraday` | library | complete | published | 18/24 | 10/12 | 2 profile |
| `market_replay_sqlite.gpr` | `Market.Replay.Intraday.SQLite` | library | complete | published | 1/1 | 0/1 | 1 profile |
| `market_replay_sqlite.gpr` | `Market.Replay.SQLite` | library | complete | published | 1/1 | 0/1 | 1 profile |
| `market_session_calendar.gpr` | `Market.Collection.Calendars` | library | complete | published | 4/5 | 1/2 | 1 profile |
| `market_session_calendar.gpr` | `Market.Collection.Intraday.Calendars` | library | complete | published | 2/2 | 1/1 | – |
