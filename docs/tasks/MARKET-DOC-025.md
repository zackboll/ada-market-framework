# MARKET-DOC-025 — Authored guide publication and its evidence

Until this task the site published one hub page and the example guides from
`docs/guides/`, through the enhancer's `markdown` mode and
`docs/gnatdoc/site-map.json`; every other guide was a link to GitHub. The
enhancer's Ada example highlighting and example links exist only in its
`authored-markdown` mode, whose contract pins the digest of every input,
including the pristine GNATdoc pages. This task moves the portal to that
mode and gives the contract the same lifecycle as the source-view evidence
(MARKET-DOC-022), so that the pins never need manual editing. Campaign
status: [campaign progress](../gnatdoc-campaign-progress.md#market-doc-campaign-005).

## Contract and configuration

- `docs/gnatdoc/authored.json` (schema 2) lists 39 guides with their label,
  page, Markdown source and API entry points; the 15 example programs; the
  landing page `docs/index.html` and the layout `docs/gnatdoc/guides.css`;
  the SHA-256 of each of those 56 inputs; and the SHA-256 of the 12
  pristine GNATdoc pages a link can target (the index, its stylesheet and
  the 10 package pages). `enhance.toml` pins the contract's own digest and
  enables `ada_example_highlighting` and `ada_example_api_links`.
- The Ada policy is `source-text`. `exact-examples` would require every Ada
  fence to be a compiled example and is incompatible with the helper
  programs (`continuous_data.adb` and others) that the examples share.
- The example guides moved from `docs/guides/` to `docs/` (the enhancer
  links guides only within one directory) and the hub page was removed; the
  landing page now does its job.
- `docs/gnatdoc/guides.css` (Apache-2.0) sets only layout: navigation,
  tables that scroll, a narrow-screen rule. Colours are the theme's
  variables, so guides follow its light and dark schemes. The enhancer
  copies it to `guides/gnatdoc-guides.css` after its CSS safety check.

## Lifecycle

| Step | Behavior |
| --- | --- |
| `make docs-source-pin` | After the source-view candidate, recomputes the contract's digests from the tree and the same fresh GNATdoc output, keeping the reviewed fields (labels, paths, entry points). Loads the candidate back through the independent parser and rechecks every digest before anything is reported. Prints the guides added, removed or changed and the changed inputs; writes `build/docs/source-pin/authored.json` and records both candidates in `source-pin.json`. |
| `make docs-source-pin-adopt` | Writes whichever evidence changed, and its digest line, into the tree; refuses to run in CI. The two evidences are adopted independently. |
| `make docs-guard` | Before GNATdoc: stale or missing input digests fail with the refresh hint; any Markdown in `docs/` that is neither published nor in `unpublished_guides` fails; a changed contract is listed for review; removing a guide or switching off highlighting or example links is a scope reduction (`"guide"` and the new `"guides"` record kinds). |
| `make docs` | Fails before the enhancer runs if the pristine GNATdoc pages or inputs differ from the contract. |
| `make docs-check` | The independent checks in `docs/gnatdoc/guide_check.py` (below). |

The guard reads the guide list from the authored contract, or for a base
before this task from the old site map, so the first comparison with `main`
still detects a dropped guide.

## Independent checks (`guide_check.py`)

Policy, from the repository alone:

- fixed contract values (schema, landing page, stylesheet, languages,
  attribution base, Ada policy, no source links or source inventory);
- each guide is `docs/<id>.md` published as `guides/<id>.html`, its first
  line is `# <label>`, it has at least one entry point;
- every `docs/*.md` is published or listed with a non-empty reason, and no
  listed file is missing or also published;
- the 15 examples equal the example programs, each appears verbatim in
  exactly one guide as its only Ada fence, and the guide's only `text`
  fence equals the expected output (moved from `docs.py`, MARKET-DOC-008);
- the landing page has no template braces and links every guide and every
  published package page.

Rendered pages, from the built site:

- each guide's single `h1` is its label;
- with highlighting on, the page loads the example stylesheet, there is one
  highlighted block per Ada fence, each block's text is exactly its fence,
  and it carries only the enhancer's markup (`pre.ada-example` with
  `tabindex="0"`, `code.language-ada`, the seven token classes, the end
  marker and `a.ada-api-reference`); with it off, blocks are plain;
- every example, prose and entry-point link to the API reaches an existing
  anchor, and its text names the declaration under that anchor (the full
  name or a dot-separated suffix of it); entry points equal the contract's.

`docs-check` reports: 39 guides; 17 highlighted Ada blocks (1,920 lines)
identical to their fences; 38 example, 53 prose and 66 entry-point links
name their declarations. Site: 10 packages, 79 files, 4,996 links and 123
search records (the search index now includes the 39 guides).

## Tests

`docs/gnatdoc/tests/test_docs.py` replaces the 7 site-map example tests
with `GuideCheckTests` (20 tests), and `GuardTests` gains 5 tests and
rewrites the guide-removal test for the authored contract. They cover: stale
input, substituted or missing GNATdoc page, duplicate JSON key, wrong
digest, unclassified Markdown, landing page missing a guide or package,
template braces, wrong label, block text or markup changed, example, prose
and entry-point link naming the wrong declaration, highlighting disabled,
guide removal and option switch-off as scope reductions, the legacy
site-map base, an unreadable configuration and the digest rewrite. 113
tests pass. Fifteen mutations of the new checks in `guide_check.py` and
`guard.py` (each removing one condition) are each caught by the tests.

## Limitations

- The enhancer's compiler-verified example links (GNAT 16.1, Libadalang 26)
  are not used: the qualified toolchain is GNAT 14 with GNATdoc 26.0.0.
- Every edit to a published guide or example needs refreshed evidence in the
  same pull request, like source-view evidence.
