# MARKET-DOC-021A — Specification source navigation

Qualifies the official ada-gnatdoc-enhancer 0.1.9 source view, schema 1
(`public-specifications`), for the ten published packages, and adds the
independent checks that source pages need. MARKET-DOC-021B then extends the
same qualification to bodies, and the repository publishes schema 2; schema 1
remains available (`make docs-source-pin SOURCE_SCHEMA=1`). This task does
not change the publication scope. Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-campaign-004).

## Identities

| Item | Value |
| --- | --- |
| Base | `main` `8ff2e936479c5e8e82ae1202d5a414790ef3d2f2` (tree `3205a57ce0339f53ad52bd916bdc7076882c4a5c`), after VALIDATION-002 (#54) |
| GNATdoc | 26.0.0, Alire binary, unchanged |
| Enhancer | 0.1.9 wheel, unchanged. The source distribution `ada_gnatdoc_enhancer-0.1.9.tar.gz` (SHA-256 `d1bb5ff9772a7d8493babe14d3b9c828d951ef4c1842c5e2e5651457391535c2`, from the same PyPI release) is newly pinned for its `scripts/pin_source_view.py` (SHA-256 `11ffacb2952670865440990c6dc48a165290ca32e5fdaf0f6fbdd2a947484630`); its package sources are identical to the wheel's |
| Pristine GNATdoc output | 12 files, aggregate SHA-256 `b8c051371ea9edc095fd3060622e32fbae1112a56a78cc249bb24c10ad9de27a`, identical locally (Debian GNAT 14.2) and in CI, and equal to the `native_sha256` that the live `publication.json` records for `26c9e05` |
| Schema-1 evidence | `docs/gnatdoc/source-native.json` (SHA-256 `c1c39ffc7a26085038718cb7c1d0a850b4dd400e0bae12150f7a71726445a4c3`): 12 GNATdoc files, 10 specifications. Qualified, then replaced by the schema-2 evidence of MARKET-DOC-021B; it was never committed |

## Files reviewed for publication

Schema 1 publishes the whole of each eligible specification: every package
specification directly in `src/` and `indicators/src/` that is neither a
private nor a generic unit. Each was read in full, private part included:

`src/market.ads`, `src/market-bars.ads`, `src/market-fixtures.ads`,
`indicators/src/market-indicators.ads` and its `-atr`, `-bollinger`,
`-ema`, `-macd`, `-rsi` and `-sma` children.

All ten are original Apache-2.0 framework code (SPDX header) with no
credentials, tokens, account identifiers, host names, local paths, e-mail
addresses or dataset content; a search for URLs, paths, addresses and
secret-like strings found none. The private parts hold the state records of
the indicators and the bar representation that MARKET-DOC-018D documented.
The private units `Market.Indicators.Rolling` and `.Smoothing` are not
eligible and are not published. The repository is public, so publishing
these files reveals nothing new; the review establishes that each is
suitable to be shown whole on the documentation site.

## Changes

- `docs/gnatdoc/source_check.py` (new) verifies the evidence and the
  published pages without using the enhancer:
  - **Evidence.** The configuration table has exactly the four keys, a
    supported schema and mode, and pins the evidence's SHA-256. The
    evidence lists exactly the eligible specifications (and, in schema 2,
    bodies) with their current digests. In `docs`, the pristine GNATdoc
    output must equal the listed files, and a mismatch names the package
    whose page changed, or the file that is new or gone.
  - **Pages.** Exactly one source page per listed file. Its code text,
    with tags removed and entities decoded, equals the file. Lines are
    `L1` to `Ln`, and each has an empty `#Ln` anchor labelled "Line n".
    The code contains no links, scripts or unexpected elements.
  - **Declaration links.** Every "View specification" or "View source"
    link points to the line where the repository's own scanner
    (`ada_specs`) finds a declaration of that name. The declaration text
    shown under the heading must also match that line's tokens, so links
    between overloads cannot be swapped.
- `docs.py`: `make docs` checks the evidence before the enhancer runs;
  `make docs-check` runs the page checks, records the counts and the
  unlinked declarations in `check.json`, and accepts the source pages as
  site files. `site_check.py` allows exactly the pages listed in the
  evidence.
- `docs/gnatdoc/tests/source_browser.mjs` (new) and `make docs-browser`,
  run in CI by a new `browser` job of the API documentation workflow,
  with the same Playwright and Chromium as the production terminal
  checks. Pages deploy only after it passes. In Chromium, the check:
  - follows the journey: side navigation to `Market.Bars`, "View
    specification" on `Create` in the frame, the line is targeted, and
    Back returns to the frame;
  - follows every source link of every package page to its line;
  - clicks a line-number anchor;
  - compares every source page's text with its file;
  - checks an anchor with JavaScript disabled and searches for
    `Indicators.SMA`;
  - fails on any console or page error and on any request that leaves
    loopback.
- `docs/gnatdoc/enhance.toml` enables `[source_view]`.

## Qualification (schema 1)

| Check | Result |
| --- | --- |
| `make docs-check` | 10 packages, 44 files, 2,068 links and 98 search records verified; regeneration byte-identical (site SHA-256 `326f0fd937ccbbd9c464ec766cfd14591ec3b41bcdc2de7bd053f004f1278fd8`). 10 source pages (1,270 lines) identical to their files; 10 package and 75 declaration links confirmed at the scanner's line and snippet |
| Enhancer counts | 85 source links, 83 declaration snippets, 83 local type links, 0 external |
| `make docs-browser` | Journey, 85 source links, 10 page texts, no-JavaScript anchor and search verified in Chromium; no request left loopback |
| Search, guides, examples | Unchanged: 98 search records, the 11 example guides verified against their programs and expected outputs |

**Overloads.** `Market.Bars.Image` has three overloads, and `Create`,
`Is_Ready`, `Current` and `Update` repeat across packages. Each link is
checked against the declaration shown under its own heading, so two links
between overloads cannot be exchanged unnoticed. The page tests also
include a swapped pair.

**Unlinked declarations.** The enhancer links types, subtypes, constants and
subprograms (75). It gives no source link to 8 rendered declarations:

- the exceptions `Market.Bars.Invalid_Bar`, `Market.Fixtures.Invalid_Fixture`,
  `Market.Indicators.Invalid_Parameter`, `.Invalid_Stream`,
  `.Not_Initialized` and `.Numerical_Error`;
- the named number `Market.Indicators.Max_Period`;
- the instantiation `Market.Fixtures.Bar_Vectors`.

The package link leads to the same page, where these declarations can be
read. This is the enhancer's documented scope, not a defect, and nothing is
fabricated for them. `check.json` lists them.

## Negative checks

Unit tests (`SourceViewTests`) show that the checks fail for:

- **Evidence:** a missing, extra or stale specification; a wrong schema
  or mode; an unpinned or mismatched digest; a changed, new or missing
  GNATdoc file; a stray evidence file.
- **Pages:** changed page text; a missing page (the site check rejects an
  unlisted one); a renumbered or unlabelled anchor; a link inside the code;
  a link to a line that declares something else; a link to an overload's
  line; a script.

Run against the real tree:

- A comment added to `src/market.ads` fails `make docs-guard` (stale
  specification) and `make docs`, which also names the changed native page
  of `Market`.
- A page whose text was altered, and an SMA link pointed at `#L9999`, each
  fail `make docs-browser`.
