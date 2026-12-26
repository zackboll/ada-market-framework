# MARKET-DOC-030 — Guides and examples linked to the expanded API

Connects the 77 published guides (45 component guides and 32 example guides)
to the newly published packages. Figures:
[MARKET-DOC-CAMPAIGN-006](MARKET-DOC-CAMPAIGN-006.md).

- **Entry points.** 327 links instead of 116. Guides that had pointed to a distant published package,
  such as `Market.Bars`, now start from the package they describe. The entry
  points of an example guide are the packages its program imports.
- **Prose links.** 199 links instead of 61. The first mention of a published
  declaration is linked where the name denotes exactly one declaration.
- **Example links.** 366 instead of 93, all created by the enhancer from the
  compiled programs. No example program changed.
- **Landing page.** Lists every published package under the library project
  that owns it, with a one-line description, and names the unpublished
  library.
- **Search.** 1,154 records instead of 161.

U11 (links to exceptions) and U12 (`use type` hides example links) are still
present in 0.1.10, so guides still name an exception's package, and example
programs with `use type` have no links in their text. The programs were not
rewritten for this.
