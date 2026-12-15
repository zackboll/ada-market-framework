# MARKET-DOC-026 — Ada example highlighting and example API links

With the authored contract in place (MARKET-DOC-025), every Ada fence in a
published guide is highlighted by enhancer 0.1.9 and names in it link to
their declarations where the enhancer can resolve them lexically. This task
makes the published examples linkable, and checks the result as a reader
sees it. Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-campaign-005).

## Making examples linkable

The lexical resolver links only qualified names of supported published
packages, calls followed by `(` and type marks. Reading its source showed
two further limits that affected our examples:

- a package renaming (`package B renames Market.Bars;`) is not followed;
- any `use type P.T` clause makes the resolver treat `P` as a locally
  declared name (its declaration pattern matches `type P`), which suppresses
  every qualified link in the fence. Reported upstream as U12.

Three compiled examples and one guide snippet use only published packages,
so they were rewritten with full names:

| Program | Change | Links |
| --- | --- | --- |
| `example_indicators.adb` | renamings replaced by full names | 21 |
| `example_dataset.adb` | renamings replaced by full names | 3 |
| `example_bar.adb` | full names; the round trip compares the written row with the row read back (`String` equality) instead of bars with `use type` | 8 |
| `docs/indicators.md` replay snippet | `SMA` renaming replaced by full names | 6 |

The bar example's fourth output line changed from `row reads back as the
same bar: TRUE` to `row reads back to the same row: TRUE`; its guide
explains that `Parse_CSV_Row` passes the fields to `Create`, so the row is
checked exactly as values are and nothing is rounded in either direction.
`make test-examples` passes all 14 programs. The replay snippet is not a
compiled example; its old and new text were compiled against
`gpr/market_indicators.gpr` and run from the repository root, and print
identical output. The other twelve examples use packages that are not
published (backtest, validation, optimization, storage, replay), so they
are highlighted without links. `example_benchmarks.adb` gained only a
corrected path in a comment and four programs a final line break, which the
enhancer requires for an exact match.

## Browser check

`docs/gnatdoc/tests/guide_browser.mjs` runs in `make docs-browser` (and in
the CI browser job) after the source navigation check. It serves the built
site on loopback in Chromium and:

- tabs into the landing page (the skip link must be the first stop) and
  opens a guide by keyboard;
- in every guide, compares the DOM text of each highlighted example with its
  fence, focuses it, selects it and requires the selection to be exactly the
  fence;
- in the light and dark schemes, requires every token class, plain text and
  links of every example to keep at least 4.5:1 contrast with the example
  background;
- follows the first example link of every guide that has one (four guides)
  to its declaration, which must be the visible `:target` and carry the
  link's last name segment, then returns with Back;
- requires the landing page and every guide not to scroll sideways at
  375 px;
- fails on console errors, page errors and any request that leaves
  loopback.

Result: 39 guides; 17 highlighted examples (1,920 lines) match their fences,
take focus and copy exactly; light and dark contrast at least 4.5:1; 4
example links followed; no sideways scrolling.

Negative checks, each on a modified copy of the built site, are all
detected: an altered example token; a light-scheme keyword colour and a
dark-scheme comment colour with low contrast; an example without
`tabindex`; an example link pointing at another declaration; a 900 px
element in a guide; a link before the skip link; an external stylesheet; an
extra character inside the example block.

## Limitations

- Example links are lexical (U12 above, and no overloads, enumeration
  literals or `use`-visible names). Most examples use unpublished packages,
  which have no reference pages to link to.
- Highlighting follows `prefers-color-scheme`, like the theme; there is no
  manual scheme switch.
