# MARKET-DOC-001R1 — Reconcile the documentation branch with REPLAY-001

PR #22 (REPLAY-001) merged into `main` while MARKET-DOC-001 (PR #23) was in
review. This correction merges `origin/main` commit
`563261039a4bd658e90d540c575896253240e525` (tree
`632a18a5e78b7682bb5d6232a03da71bdfa9e22e`) into
`docs/market-doc-001-gnatdoc-foundation`. The branch was previously at
`19a31f4428fc329b5ee566a1dbaa27c55c7b8792`, tree
`67a3a7fc6a4e85ff5daa07efe63f521c5e901cea`. The merge commit is
`25caa229774d42ddb29e0871bddb5b700b22224e` (tree
`f266e00a54367f8cf3e4e7756aa5548b12b22b3d`). The PR records the final commit
and the hosted CI results.

## Merge

Only the Makefile `.PHONY` block conflicted. Both lines are kept: the replay
targets (`build-replay`, `test-replay`, `test-replay-sqlite`,
`benchmark-replay`) and the documentation targets. Git merged the README
automatically, keeping the replay section and the API documentation link. No
REPLAY-001 file is modified. Outside `docs/`, the branch differs from `main`
only in the Makefile documentation targets, the README link and the
documentation workflow.

## Scope

REPLAY-001 added three specifications and four GPR projects. Before
classification, `make docs-inventory` failed and named the two unclassified
library specifications.

| Project | Classification | Evidence and limitation |
| --- | --- | --- |
| `gpr/market_replay.gpr` (`Market.Replay`) | library, measured | `docs/replay.md`: import it and use `Market.Replay` as a standalone library; README; `alire.toml`. Not published: GNATdoc also documents the imported `Market.Collection` and `Market.Storage`, and the enhancer rejects `Market.Storage` (U1). |
| `gpr/market_collection.gpr` (`Market.Collection`) | library, measured (was component, deferred) | `Market.Replay`'s public profiles take its `Date`, `Timestamp` and `Session_Calendar`, which consumers supply (`docs/replay.md`). Same import limitation. |
| `gpr/market_replay_sqlite.gpr` (`Market.Replay.SQLite`) | library, deferred | `docs/replay.md`; `alire.toml`. Imports `market_storage.gpr` (Sparrow SQLite through Alire). |
| `gpr/market_session_calendar.gpr` (`Market.Collection.Calendars`) | library, deferred (was component) | `docs/replay.md` names `Decode` and `Read_Private` as calendar sources; REPLAY-001 added the project to `alire.toml`. Imports Sparrow JSON through Alire. |
| `replay/tests/replay_tests.gpr`, `replay/tests/sqlite/replay_sqlite_tests.gpr` | tests | `Replay_Test_Data` is excluded by the existing test-file rule. |

A probe confirmed the publication limitation; it is described in
[the campaign document](../gnatdoc-campaign-progress.md#replay-publication-probe).
Publishing and documenting all four libraries is DOC-010.

## Coverage reconciliation

1. After the merge, and before any scope change, `make docs-coverage`
   reported the same 345 gaps as the baseline. REPLAY-001 changed no
   specification in the measured scope.
2. Adding `market_collection` and `market_replay` to
   `market_api_coverage.gpr` made the check fail with exactly 168 new gaps (92
   in `Market.Collection`, 76 in `Market.Replay`) and no stale entries. The
   measurement was consistent: GNATdoc's 500 public warnings equal the 513
   gaps minus 13 package descriptions, and the rendered declarations equal the
   lexical visible parts.
3. Those 168 entries were added, and nothing else changed. A script asserted
   that the old baseline plus the gaps of the two newly measured packages
   equals the current measurement. Regenerating from the 345-line file in a
   clean clone reports `168 added, 0 removed` and produces the committed file
   byte for byte.
4. The 9 descriptions and 2 component comments in the new packages were
   reviewed for meaning. Four are partial; one is a group comment. See
   [the campaign document](../gnatdoc-campaign-progress.md#presence-versus-meaningful-documentation).

| Scope | Declarations documented | Elements documented | Accepted gaps |
| --- | --- | --- | --- |
| Before (11 packages) | 14/117 | 5/236 | 345 |
| `Market.Collection` | 3/31 | 2/65 | +92 |
| `Market.Replay` | 6/32 | 0/49 | +76 |
| After (13 packages) | 23/180 | 7/350 | 513 |

No package has a real description, before or after.

## Tooling changes

- `make docs-check` (scope check) now requires every library that is not
  published to record the limitation that blocks it. There is a unit test.
- `make docs-coverage-baseline` prints how many entries it added and removed,
  and the additions per package, so regenerating the baseline cannot silently
  accept new gaps.
- The inventory test now asserts the measured set and the replay
  classifications.
- The first R1 CI run showed that the uploaded reports recorded no source
  commit (`"source": null`). The container runs as root and the checkout
  belongs to the runner user, so Git refused to read it. This defect dates
  from MARKET-DOC-001. The documentation workflow now marks the checkout as a
  safe Git directory, so the reports carry the commit and tree.

## Qualification

| Check | Result |
| --- | --- |
| `make test test-indicators test-replay`, `make check` | Passed: 43 market checks, CLI checks, indicator suite, replay tests, `git diff --check` |
| `make test-replay-sqlite` | Not run locally. It needs Sparrow through Alire, and this host has no Alire workspace; setting one up would download a toolchain. The hosted Alire job runs it (see the PR). |
| `make test-docs` | 20 offline tests passed |
| `make docs` | 10 packages, 20 files; enhancer: 83 declaration snippets, 83 local type links, 339 links (one more: the replay guide). Native GNATdoc output is byte-identical to the previous head (`8f077d49255f44de416ef3b0fdf4e020f844c93a28fcc84f1ad81a70ef4a0f6a`). |
| `make docs-check` | 339 links and 85 search records verified; regeneration byte-identical; site `48d3a6ddf3e0746cbb16314b613f9553e5dc662025d34c8d3c96c908137df2c8` |
| `make docs-coverage` | 513 gaps equal the baseline. Warnings: 500 public, 48 private-unit, 25 private-part, and 22 environment in a clean clone. |
| `make docs-inventory` | 66 specifications classified (63 before) |
| Negative cases | Unclassified replay specifications fail the inventory. The 168 gaps fail coverage until they are added to the baseline. In a scratch clone, an undocumented new `Market.Replay` function fails with 3 new gaps. Removing a recorded limitation fails the scope check. |
| `git diff --check` | Clean |

Publication build warnings are unchanged: 220 public, 48 private-unit and 23
private-part warnings.

## Limitations

The replay libraries and `Market.Collection` are not published (U1, Sparrow).
Their coverage is measured, but descriptions were reviewed only for the
declarations that have one. `test-replay-sqlite` relies on hosted CI. The
enhancer stages after the profile check were not exercised for the replay
packages.
