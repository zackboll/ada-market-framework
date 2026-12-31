# MARKET-DOC-CAMPAIGN-008-PREP: closure and upstream preparation

Base: `main` `24f5cb5176df6230dba2fc89feab577d2e8fa3a9`, tree
`49b618faa503697631b9ebcf4ca6264c971a8293`. No program behavior, published package,
dependency, workflow or tool pin changes. Ada changes are comments, plus the
fixtures below, which no build of the framework compiles.

## Campaign 007 is closed

PR #102 merged on 2026-12-31 (UTC). The merged tree is the reviewed tree. All
three workflows of the push to `main` passed: API documentation
([52901377187](https://github.com/zackboll/ada-market-framework/actions/runs/52901377187)),
Offline Ada checks (52901377129) and Production terminal checks (52901377174).
`verify-live` compared 349 public URLs with the build at the first attempt; a
separate `make docs-live` gave the same result. Site SHA-256:
`6df0132f2b0c0a3cac5f5573cc4d14d972122091dbd29c3465d87eeec3c942c7`.

## Upstream blockers

| Finding | Effect here | Report |
| --- | --- | --- |
| U13 | `market_optimization` (7 packages) cannot be published | [ENHANCER-U13](ENHANCER-U13.md) |
| U14 | Two `"="` functions have no source links | [ENHANCER-U14](ENHANCER-U14.md) |

Both are reproduced with the released wheels of v0.1.10 and v0.1.11, from fixtures
of a few lines and from the framework's own sources. On 2026-12-31, searches of
the enhancer's open and closed issues and pull requests found no equivalent.
**The reports are not filed.** The enhancer repository was only read.

The fixtures are in [`docs/gnatdoc/tests/upstream`](../gnatdoc/tests/upstream).
`qualify.py` there runs them and the framework's sources against one release.
`make test-docs` checks that the reports show the same files.

v0.1.11 was tried in a separate checkout. The site builds and `docs.py check`
passes; the three tests that accept only the pinned version were not changed. The
site differs from the published one only in the version text. **It is not
adopted**, because it resolves none of the open findings. The next release is
measured with the [acceptance matrix](ENHANCER-ACCEPTANCE.md). v0.1.12 was not
released at the time of writing, and nothing is assumed about it.

## Backlog audit

Two audits by separate agents compared contracts, implementation comments,
programs, guides and operating procedures with the code. Each finding was
verified in the code before it was corrected.

| Defect | Correction |
| --- | --- |
| Four `market-backtest` messages and nine failure categories of the data service were not explained; the advice for two reasons of `invalid_opening_schedule` was wrong | [Troubleshooting](../troubleshooting.md) |
| The README's package list for Alire had no C compiler. In a sandbox without Debian's compilers, `make test-filesystem` stops with `cc: Permission denied` | `gcc` added |
| Exit status 4 of `market-storage` also means a busy service; demo web programs print their address first | [Operations](../operations.md) |
| Two limits were missing: 64 KiB for a minute configuration, 1 to 10,000 for `page_limit` | [Research terminal](../research-terminal.md), [incremental collection](../incremental-collection.md) |
| Two guides said that only collection programs link provider code; `market-storage` links the offline importer | [Library selection](../library-selection.md), [architecture](../architecture.md) |
| Cost sensitivity with new capital for each fold was missing from the daily-only features | [Extending](../extending.md) |
| Contracts of the minute continuous runs did not name `Invalid_Metric` | Three specifications, one of them private |
| The standalone minute `Analyze` did not state two of its input rules | One specification |
| Internal contracts: exceptions of `Research_Config.Read_Private` and `Market.Analysis`, the route of a field, the meaning of the replay cutoff, a guide that does not exist | Comments in five files |

**No gap that can be closed without the enhancer is known.** The second audit
read the daily component guides, the deployment files and the frontend only in
part; it lists no defect there, which is not proof that none exists. PRs #99, #100
and #101 are open and are not described.

## Blocked upstream

- Publishing `market_optimization`, and with it the links from guides and seven
  implementation links in `Market.Validation`: U13.
- Source links of operators: U14.
- Cleaner search text, package descriptions and more kinds of names in search:
  U2, U4 and U7.
- Links in instantiations, to the documented commit, to exceptions and beside
  `use type`: U5, U6, U11 and U12.

U3 blocks no published package.

## Concerns for separate development tasks

Nothing was changed for these.

- **Hidden cause.** `market-backtest --config` reports `research_run_failed` if the
  file is in a Git checkout or its directory does not exist. The path is resolved
  outside the handler of `Research_Config.Read_Private`, which would report
  `invalid_research_configuration`. Reproduced; the documentation describes the
  present behavior.
- **Reason without a name.** `Research_Config` raises `Invalid_Schedule` twice
  without a message, so `market-backtest` would print a source position where the
  reason belongs. Read in the code, not run.
- **Program name.** `market-terminal` prints its messages as `market-server`.

The concerns of [campaign 007](MARKET-DOC-CAMPAIGN-007.md#concerns-for-separate-development-tasks)
and [MARKET-DOC-031](MARKET-DOC-031.md#behavior-worth-a-decision) stay separate.

## Qualification

| Check | Result |
| --- | --- |
| `make docs-check` | 155 tooling tests; 91 packages, 346 files, 44,085 links and 1,221 search records; regeneration byte-identical |
| Guides | 88; 58 highlighted blocks identical to their files; 373 example, 254 prose and 421 entry-point links |
| Source browsing | 156 pages; 1,083 declaration and 362 body links, as before |
| `make docs-inventory` | 187 specifications and 322 bodies classified |
| `make docs-guard`, `git diff --check` | No regression |
| Source evidence | Four specifications and one body changed; nothing newly authorized |
| Existing Ada files | Comments only: the text without comments equals `main` |
| `qualify.py --corpus`, v0.1.10 and v0.1.11 | U13 and U14 reproduced, all controls passed |
| Commands of both issue reports | Followed literally in new directories with both releases; the output is as shown |

The Ada qualification was not repeated locally, because no code changed. The hosted
workflows run it for the pull request as usual.

## Independent review

A separate agent reviewed the change and found no P1, five P2 and six P3 defects.
All were corrected, and a second pass confirmed that. Its five further P3
findings, all about the test tool, were corrected with tests.

- **Withdrawn claim.** This report first said that all of `make docs-check` passed
  with v0.1.11. The tests that accept only the pinned version refuse it.
- **Test tool.** `qualify.py` accepted links to the wrong file, compared only sums,
  and called a wrong link `reproduced`. It now checks every destination.
- **Troubleshooting.** The advice for `collection_failed` left out dates without bars.
