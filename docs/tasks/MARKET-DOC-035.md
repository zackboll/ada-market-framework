# MARKET-DOC-035 — Architecture, library selection and extension

| Guide | Content |
| --- | --- |
| [Architecture](../architecture.md), revised | How data flows, how a strategy is called, how a decision becomes a fill, where training ends, daily and minute packages, who owns what, public and internal parts |
| [Choosing a library](../library-selection.md), new | The 13 libraries by task, their dependencies as a table and a text diagram, and the programs |
| [Extending the framework](../extending.md), new | Where strategies, grids, indicators, replay sources and storage backends plug in, and why a provider needs a framework change |

Statements were checked against the project files, the implementation and the
tests. That showed errors in the old architecture guide, now corrected. It
called finished features deferred (general backtesting, a dashboard), and
described the bootstrap instead of the framework.

The diagrams are plain text fences. A test compares the dependency table with
the `with` clauses of the projects, so that a new dependency cannot be forgotten.
