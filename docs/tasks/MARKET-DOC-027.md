# MARKET-DOC-027 — Comprehensive guide publication and verified API links

The site published 16 pages of prose (the hub and the example guides). The
24 component guides, which describe every subsystem, were only links to
GitHub. This task publishes them, classifies every other Markdown file, and
links the published declarations they mention. Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-campaign-005).

## Published and unpublished guides

Published (39): the architecture guide; indicators, storage, filesystem,
incremental collection, replay, strategies, reference strategies, backtest,
portfolio accounting, backtest performance, optimization, optimization
analysis, validation, cost sensitivity, continuous validation, benchmark
analytics, data access, HTTPS transport, research runner, research API,
historical API, web architecture and privacy; and the 15 example guides.

Not published (9), each with its reason in `unpublished_guides` of
`docs/gnatdoc/api-scope.json`: six operator guides that show screenshots
(collection, frontend, historical, indicator, research and synchronization
terminals), which authored pages cannot carry; this repository's API
documentation guide (also a screenshot) and documentation standard, which
address contributors; and the campaign record. They remain on GitHub.

## Conversion

Authored Markdown is stricter than GitHub's. Every published guide was
converted, without changing its content:

- links between published guides became `name.md`; links to other
  repository files (sources, task records, unpublished guides, the README)
  became absolute GitHub URLs on `main`, and `docs/web-architecture.md`'s
  autolink to the loopback server became code text;
- `json` and `toml` fences became `text` (only `ada`, `sh`, `shell` and
  `text` are allowed);
- three inline JSON error envelopes gained spaces between braces, because
  the enhancer's template check rejects `{{` and `}}` anywhere in a page;
- two tables lost right alignment, which renders as a `style` attribute
  that authored pages may not carry;
- three `api:` links to exceptions (`Invalid_Bar`, `Invalid_Fixture`,
  `Invalid_Stream`) now name the exception and link its package: the
  authored resolver does not resolve exceptions (reported as U11; the old
  `markdown` mode did).

## Landing page

`docs/index.html` is published verbatim. It links the 10 package pages
(`api/<SHA-256 of the lower-case package name>.html`), a table of the 24
component guides with the published package each starts from, a table of
all 15 compiled examples (the old page omitted five), how to read the pages,
and the repository documents that stay on GitHub. A skip link leads to the
main content. `docs-check` requires every guide and package page to be
linked.

## API links in prose

First mentions of published declarations in the component guides now link
to their reference entries where the mention denotes exactly one
declaration: 17 in the indicators guide (the package, its types, its six
children and the MACD and Bollinger readings), two in the architecture
guide, and one to four each in replay, strategies, backtest, storage, web
architecture, data access and historical API. Names declared in all six
indicator packages (`State`, `Initialize`, `Update`, `Current`, `Is_Ready`,
`Reset`) and exceptions are left as code text. `docs-check` verifies 53
prose links, each naming its destination.

## Limitations

- Links to repository files that are not published go to `main`, not to the
  documented commit (U6).
- Markdown headings have no `id`, so guides cannot link to their own
  sections.
- Unpublished guides are still reachable only on GitHub.
