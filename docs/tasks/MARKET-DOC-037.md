# MARKET-DOC-037 — Navigation by reader goals

The [landing page](../index.html) now starts with nine goals instead of one
table of 46 guides: start developing, integrate Ada libraries, collect and store
data, develop strategies, run backtests, perform research and validation,
operate local services, browse API references, and contribute.

- **Nothing was removed.** Every guide and every package page is still linked,
  each guide under one goal, together with the compiled examples for it. The
  eight operator documents that exist only on GitHub are linked there too.
- **README.** A short table leads to the same starting points.
- **Links between levels.** Seventeen component guides now say in one or two
  sentences what they define and where the tutorials introduce the subject. The
  tutorials link to component guides, examples and API pages.
- **Library selection and troubleshooting.** See
  [MARKET-DOC-035](MARKET-DOC-035.md) and [MARKET-DOC-036](MARKET-DOC-036.md).

New checks, each with tests that a changed excerpt or table fails:

| Risk | Check |
| --- | --- |
| A tutorial shows code or output that the program does not have | `make docs-check`: every `ada` and `text` fence of the three tutorial guides is a verbatim run of lines from the listed files, and unusual forms of fences are refused. Commands (`sh`), blocks without a language and the order of excerpts are left to review |
| The dependency table is out of date | `make test-docs`: it lists each supported library with exactly the projects its GPR imports and its Sparrow crate, and the picture shows no other arrow |

No existing check was changed or removed.
