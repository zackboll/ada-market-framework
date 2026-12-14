# MARKET-DOC-021B — Implementation source navigation

Qualifies the enhancer 0.1.9 source view, schema 2
(`public-specifications-and-bodies`), and enables it. The published
packages' bodies can be read beside their specifications, with verified
links in both directions. The ten published packages stay the same
([MARKET-DOC-021A](MARKET-DOC-021A.md) has the identities and tools).
Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-campaign-004).

## Evidence

| Item | Value |
| --- | --- |
| Evidence | `docs/gnatdoc/source-native-bodies.json`, SHA-256 `046b900477d9eb4ff9df20c509a0bc602e28795252a4241ba6ec07750aa160fb`, pinned in `docs/gnatdoc/enhance.toml` |
| Contents | The 12 pristine GNATdoc files (aggregate `b8c051…de27a`, unchanged), the 10 specifications and the 9 bodies, each with its package and SHA-256 |
| Produced by | `make docs-source-pin-adopt SOURCE_SCHEMA=2`: the enhancer's `pin_source_view.py` (from the pinned source distribution) on freshly built pristine output, recomputed independently |

## Bodies reviewed for publication

Schema 2 publishes each package body in the configured directories. All
nine were read in full: `src/market-bars.adb`, `src/market-fixtures.adb`,
`indicators/src/market-indicators.adb` and the six indicator bodies.
`Market` has no body.

All nine are original Apache-2.0 code. They contain no credentials, host
names, paths, addresses or data. `Market.Fixtures` reads a CSV path given
by its caller; no file name is embedded. The private helpers they publish
(bar validation and CSV parsing, rolling and smoothing state updates)
describe the published behavior and contain nothing operational. The
private units `Rolling` and `Smoothing` (`.ads` and `.adb`) are not
eligible.

## Changes

- `source_check.py` adds the checks for bodies:
  - **Body links.** Every "View body" link must reach a line of a
    subprogram body in the evidence's body file. That body must be the
    only one there with the same kind, name and profile tokens, and must
    not be `is separate`, `is abstract`, a renaming or an instantiation.
  - **Navigation.** The navigation between the two pages may name only
    verified correspondences: in both directions, every linked operation
    is listed, and nothing else is.
  - **Package links.** Each package heading links to its specification
    and to its body.
- The browser check's schema-2 journey also opens "View body" on
  `Market.Bars.Create`, opens the corresponding-operation list, follows
  "View specification at line" back to the specification, and returns
  with Back. It checks the 19 page texts and all 141 source links.
- `enhance.toml` selects schema 2. A return to schema 1 is a scope
  reduction (MARKET-DOC-022).

## Qualification

| Check | Result |
| --- | --- |
| `make docs-check` | 10 packages, 53 files, 3,166 links and 98 search records verified; regeneration byte-identical. 19 source pages (2,097 lines) identical to their files; 19 package, 75 declaration and 47 body links confirmed |
| `make docs-browser` | Schema 2: journey, 141 source links, 19 page texts, no-JavaScript anchors and search verified in Chromium; no request left loopback |
| `make docs-guard` | No regressions; the new evidence is listed for independent review with the 9 newly authorized bodies |
| Search, guides, examples | Unchanged (98 records, 11 example guides) |

**Body links: 47.**

- **Ordinary bodies: 20.** `Market.Bars.Create`, `Validate_Symbol`,
  `Validate_Timestamp`, `Parse_CSV_Row`, `Parse_Source`, `Parse_Feed` and
  `Parse_Adjustment`, `Market.Fixtures.Inspect`, and `Initialize` and
  `Reset` of each indicator.
- **Expression functions: 27.** `Market.Bars.To_CSV`, the ten field
  accessors of `Market.Bars`, three overloads of `Market.Bars.Image` (each
  linked to its own line), and the `Current`, `Is_Ready` and
  `Signal_Ready` accessors of the indicators.

The independent check classifies each destination by reading the body; for
an expression function, `is` is followed by a parenthesis.

## Omission inventory

The enhancer omits a body link when it cannot prove which body implements a
declaration. It never guesses a destination, and `check.json` lists each
omission:

| Declaration | Line | Reason (enhancer) | Cause | Body in the published file |
| --- | --- | --- | --- | --- |
| `Market.Fixtures.Load` | 96 | `unsupported-or-unresolved-profile` | The return type `Bar_Vectors.Vector` comes from a generic instance | Yes, one textually matching body |
| `Market.Fixtures.Parse` | 136 | same | Parameter `Bars : out Bar_Vectors.Vector` | Yes |
| `Market.Indicators.ATR.Update` | 47 | same | Parameter `Item : Bars.Bar`, a type mark visible through the parent unit (`Market.Bars`), not declared in the package or a `with`ed unit by that name | Yes |
| `Market.Indicators.Bollinger.Update` | 85 | same | same | Yes |
| `Market.Indicators.EMA.Update` | 45 | same | same | Yes |
| `Market.Indicators.MACD.Update` | 71 | same | same | Yes |
| `Market.Indicators.RSI.Update` | 57 | same | same | Yes |
| `Market.Indicators.SMA.Update` | 45 | same | same | Yes |

The eight bodies stay reachable from the package link and the body page. If
a later enhancer release links them, `make docs-check` verifies those links
like any other, and `check.json` stops listing them. No published
subprogram is abstract, null, separate or a renaming, so no omission has
those causes.

The rendered declarations without a specification link are the same eight
as in schema 1 (exceptions, `Max_Period`, `Bar_Vectors`).

## Upstream report

No defect of the enhancer was found. Every omission follows its documented
conservative rule; output is byte-identical between runs, and the enhancer
and the independent checks agree on every link. Two enhancement requests,
reported separately, would complete the navigation without weakening it:

- **U9.** Resolve type marks that are visible through the parent unit
  (`Bars.Bar` in a child of `Market`) when matching a declaration with its
  body. This covers the six indicator `Update` procedures.
- **U10.** Resolve a type declared by a generic instance in the same
  package (`Bar_Vectors.Vector`). This covers `Market.Fixtures.Load` and
  `Parse`.

Neither blocks this task, and neither is worked around here.
