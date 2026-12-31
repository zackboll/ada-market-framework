# MARKET-DOC-CAMPAIGN-007 — Tutorials, architecture and operations

Report for MARKET-DOC-[033](MARKET-DOC-033.md), [034](MARKET-DOC-034.md),
[035](MARKET-DOC-035.md), [036](MARKET-DOC-036.md) and
[037](MARKET-DOC-037.md), delivered in one pull request.

**Result.** The site had complete API pages and component guides, but no way
in. It now has a getting-started guide with an application that is built
outside the source tree, a daily and a minute tutorial that run from a CSV
file to a bootstrap, guides for choosing libraries, extending, operating and
troubleshooting, a corrected architecture guide, and a landing page organized
by what a reader wants to do. The published API scope is unchanged, and no
production code was touched.

## Starting point

`main` `f0c61adeafd6265e5be140daa4d8b8137dce18b9`, tree
`89d98070db6a866a68c5b12396fb880611e9686c`, after PR #97. Its deployment
succeeded and `verify-live` found the public site identical to the build
(site SHA-256 `48dd7edae3ecf88bf4d1945998261ea369eec1415c2fb3899758c1893702eece`).

What the inventory found:

| Finding | Examples | Handled in |
| --- | --- | --- |
| Missing | First steps, a program of one's own, one path from data to validation, a dependency table, extension points, messages and remedies, recovery | 033 to 036 |
| Fragmented | Exit codes, tokens, logs and recovery spread over about ten documents | 036 |
| Outdated | Architecture and security policy describing the bootstrap; two example guides calling published packages unpublished; daily-only collection in the README | 035, 036, 037 |
| Hard to navigate | One landing table with 46 guides; most guides start with cross-references before they say what they define | 037 |

## Before and after

| Metric | Before | After |
| --- | --- | --- |
| Published guides | 79 | 88 |
| of these, tutorials, overviews and component guides | 46 | 53 |
| of these, example guides | 33 | 35 |
| Compiled examples | 38 (35 offline, 3 with SQLite) | 40 (35 offline, 5 with SQLite) |
| Applications qualified outside the source tree for a guide | 0 | 1, with GPRbuild and with Alire |
| Site files | 337 | 346 |
| Links checked | 42,140 | 44,079 |
| Search records | 1,212 | 1,221 |
| Entry-point, prose and example links to the API | 344, 208, 366 | 421, 254, 373 |
| Tracked Ada specifications, bodies | 180, 314 | 180, 317 (three example programs) |
| Published packages, supported libraries | 91, 12 of 13 | 91, 12 of 13 |
| Documented public declarations, published | 1,207 of 1,207 | 1,207 of 1,207 |
| Documentation gaps in the measured scope | 0 | 0 |
| Specification and implementation links | 1,083 and 362 | 1,083 and 362 |

## Qualification

Run on the delivered content with GNATdoc 26.0.0 and enhancer 0.1.10. The
pull request names the exact commit and the hosted results.

| Check | Result |
| --- | --- |
| `make test-docs` | 151 tests, 2 of them with GNAT |
| `make docs-check` | 91 packages, 346 files, 44,079 links; second build byte-identical |
| `make docs-coverage`, `docs-inventory`, `docs-guard` | 0 gaps; every file classified; no regression |
| `make docs-browser` (Chromium) | Source links, search and navigation; 88 guides at 375 px and in light and dark |
| `make test-examples`, `test-examples-storage` | 35 and 5 programs print their expected output twice; the datasets equal their generator |
| `make test-getting-started`, `test-getting-started-alire` | The application builds outside the source tree and prints the guide's output |
| `make docs-pages`, `git diff --check` | Pass |
| Production Ada | No existing Ada file changed. `make docs-tokens` lists only the three added example programs, which it always reports |

The checks of the API pages are unchanged, so the mutation and differential
evidence of [CAMPAIGN-006](MARKET-DOC-CAMPAIGN-006.md) still applies and was not
repeated. The two new checks have tests with changed excerpts.

## Independent review

Two reviewers in separate contexts checked the first complete version
(`8dc42bf`) against the code, one the learning and architecture guides, one
operations, portal and checks. Their findings were confirmed in the code and
corrected. The ones that mattered most:

- **Advice that could have done harm.** The operations guide told operators to
  import any archive that `market-sync` had left behind. After
  `unexpected_observations` that would store bars which the calendar had
  rejected. It also said that a missing rate ledger stops collection; in fact it
  counts as empty. Both sections are rewritten.
- **A demonstration that proved nothing.** The daily tutorial's impossible bar
  was refused because of its number format, not its prices. The program now
  offers a valid and an impossible bar in the same format.
- **Steps that failed.** The getting-started commands, followed in order, put
  the application inside the source tree, and one block started in the wrong
  directory.
- **Wrong or missing causes.** Several `market-sync` and data service messages
  are corrected or added, and the symptom of a leftover journal is given for
  each program.
- **Checks that were too loose.** Other fence forms, code shown as output, and
  parts of the dependency table and picture could be wrong unnoticed. They are
  now rejected; eleven altered copies confirmed this after the unaltered copy
  had passed. The order of excerpts and `sh` blocks are not checked.

Both reviewers then checked the corrections. They confirmed them and found seven
smaller points, which are corrected too: among others the advice for edited
data, the exceptions of the minute engines and two failure reasons.

## Manual review (R1)

The owner's independent review of `4bc86c1` found three documentation errors.
All are corrected; no Ada source, dataset, checker or API page changed.

- **Interrupted synchronization (P2).** The recovery table advised importing an
  archive after a power failure, and the text allowed it once the timestamps had
  been compared with the calendar. `market-sync` publishes an archive before
  `Check_Window` compares the request, timeframe, limits, symbol, window,
  expected times and, for minutes, completion time. `market-storage import` does
  none of that. The guide now says to run `sync` again whenever that result is
  unknown, and separates archives of `market-alpaca` from those of `market-sync`.
  [Troubleshooting](../troubleshooting.md) agrees. The
  [incremental collection guide](../incremental-collection.md) had the same advice
  from before this campaign and is corrected too.
- **SQLite journals (P3).** The guides said that every leftover journal blocks
  the database. Only a hot one does. The guides now tell the two apart with
  `market-storage summary` and keep the rule never to delete a journal.
- **Alire without a system compiler (P3).** The getting-started guide ran
  `make test-examples` without `alr exec --`. The commands are now separate for
  the two ways of installing.
- **Temporary directory.** `examples/consumer/check.sh` now removes its directory
  after success. It removes the link to the checkout first, on its own.
  `KEEP_APP=1` keeps the directory, and a failure always does.

Checks for these corrections:

| Check | Result |
| --- | --- |
| Interrupted import, invented data | The real `market-storage import` of 200 synthetic bars was killed at each of its 168 stops at SQLite's write, sync and delete calls (entry and return), each time on a new database. 73 left a journal that was not hot: `summary` worked and a repeated import succeeded. 94 left a hot journal: `summary` and `import` failed and left it unchanged, the `sqlite3` step restored the earlier totals, the backup pair recovered in the same way, and the repeated import succeeded. One came after the commit |
| Other programs | `market-sync plan` and the history server work beside a journal that is not hot, and fail as described beside a hot one |
| Alire without a system compiler | In a sandbox that blocks Debian's GNAT, GCC and GPRbuild programs, plain `make test-examples` fails. The guide's `alr exec --` commands pass with `gnat_native` 14.2.1 and GPRbuild 25.0.1, and the built examples run directly |
| Temporary directory | Removed after success, kept with `KEEP_APP=1` and after a failure; the checkout was unchanged |

The local evidence above for programs, datasets, checkers and API pages was
reused. The documentation build, links, guide evidence, inventory and guard were
run again, and the hosted workflows repeat everything.

## Concerns for separate development tasks

These are observations about code and packaging. Nothing was changed.

- **Hot journal.** If an import was killed after SQLite had made its journal
  valid, no framework program can recover the database, because each one first
  opens it read-only. The operator needs the `sqlite3` shell. Journals left
  earlier in an import block nothing.
- **Failed `init`.** It can leave an empty file that every command then refuses.
- **Hidden causes.** `market-sync` reports `collection_failed` for every collector
  error, and the data service writes two fixed journal lines without a cause.
- **Exit codes.** `market-backtest` and `market-data-service` return 1 for wrong
  usage; the other programs return 2.
- **Importing past the calendar.** `market-storage import` accepts an archive
  that `market-sync` rejected for unexpected observations, or never checked
  because it was interrupted. Nothing in the archive says so, and no command
  deletes stored bars.
- **Archive directory.** An existing archive directory that others can read is
  accepted without a warning.
- **Providers.** The source and feed enumerations are closed, so a new provider
  needs changes to the core, storage and tests.
- **Alire manifest.** `alire.toml` does not list `gpr/market_storage_interface.gpr`,
  although it is a supported library. Importing it still works.

The four observations of [MARKET-DOC-031](MARKET-DOC-031.md#behavior-worth-a-decision)
stay separate.

## Remaining limitations

- `market_optimization` is not published (U13), so the tutorials name its
  packages without links.
- U2, U4 to U7, U11, U12 and U14 are unchanged. Guides cannot show images, so the six operator guides with screenshots stay on
  GitHub.
- Installing the data service, rotating credentials and using a real provider
  or vault were not run. The guides say that these steps belong to the operator.
- PRs #99, #100 and #101 were open. Their features are not described; each
  should extend the matching guide when it merges.
