# MARKET-DOC-011 — Documentation as part of feature development

Makes documentation part of ordinary feature work, so that new interfaces are
documented by the pull request that adds them rather than by a later
documentation campaign. `AGENTS.md` makes feature agents responsible for it,
the [documentation standard](../documentation-standard.md#documentation-in-feature-work)
gains the feature checklist, and `make docs-guard` stops a change from adding
documentation debt or shrinking the documented scope without a visible,
reviewed record. Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-011-documentation-in-feature-development).

## Identities

| Item | Value |
| --- | --- |
| Branch | `docs/market-doc-011-feature-documentation` |
| Parent (stack position 1) | `main` at commit `65626fc1d54a4e8e523e42f4e9cfadcaa335b77b`, tree `b7e1afc5d0120fbaa1c6ad9c39c474b90ca80eeb` (BACKTEST-003, PR #36) |
| GNATdoc, enhancer | GNATdoc 26.0.0 (`20260415`) and ada-gnatdoc-enhancer 0.1.9, unchanged |
| Final commit and tree | Recorded in the PR, with hosted CI |

## Starting point

Recalculated on the parent (`make docs-inventory`, `make docs-coverage`, and
the scanner for the last two rows):

| Metric | Count |
| --- | ---: |
| Tracked Ada specifications | 87 |
| Tracked Ada bodies | 135 |
| Measured public packages (rendered coverage) | 25 |
| Measured public declarations | 313 |
| Measured declaration elements (parameters, return values, components, literals) | 663 |
| Measured documentation gaps | 0 |
| Published public packages | 10 |
| Deferred specification files | 42 |
| Visible declarations in production specifications outside rendered coverage (deferred, application, private units) | 377, of which 329 have no comment above or beside them |
| Production specifications without a package description | 41 |

The last two rows are historical debt. `make docs-guard` does not report it
unless a change touches the declaration; MARKET-DOC-012 to 018 reduce it.

## Changes

| File | Change |
| --- | --- |
| `AGENTS.md` | Feature agents document new and changed functionality in the same pull request (specification comments, guides, examples, scope) and run the documentation checks before review |
| `docs/documentation-standard.md` | Scope now covers every production specification; new "Documentation in feature work" checklist; "Coverage, regression checks and review" describes the baseline rules, historical admissions, `make docs-guard` and scope reduction records |
| `docs/gnatdoc/guard.py` | The regression guard (below) |
| `docs/gnatdoc/ada_specs.py` | Each declaration records its code tokens and whether each parameter, discriminant, component and literal has a comment of its own; `scan_text` scans a revision's text |
| `docs/gnatdoc/docs.py` | `guard` subcommand writing `guard.json`; `docs-check` (scope consistency) also requires every `gpr/*.gpr` project to be classified |
| `docs/gnatdoc/tests/test_docs.py` | 21 tests: 19 guard cases on a scratch Git repository, the scanner's element comments and code signatures, the unlisted-project check |
| `Makefile` | `docs-guard` with `DOCS_BASE` (default `origin/main`) |
| `.github/workflows/docs.yml` | The `gnatdoc` job fetches full history and runs `make docs-guard` before the build |
| `docs/api-documentation.md` | The target, how CI selects the base, two limitations |
| `README.md` | Links the feature checklist |
| `docs/gnatdoc-campaign-progress.md` | MARKET-DOC-CAMPAIGN-003 stack and plan, this task, the regression strategy |

No Ada source changes.

## Design

Two layers, kept separate in the output and in the documentation:

1. **Rendered coverage (authoritative).** `make docs-coverage` already
   measured GNATdoc's output for the published and measured packages and
   failed on any gap missing from the baseline. What it could not see was
   the baseline itself growing, or a package leaving the measured scope: both
   make it pass again. The guard closes those two holes by comparing with the
   base revision.
2. **Source-level presence (lexical).** Specifications outside the rendered
   scope cannot all be run through GNATdoc yet (several need Sparrow, see
   MARKET-DOC-013). For them the guard checks, from the scanner, that every
   new or changed visible declaration has a comment directly above it, that
   every new parameter, discriminant, component or literal has its own
   comment or is named in that comment, and that a new specification has a
   package description. "Changed" means the declaration's code tokens
   differ (case-insensitive); an unchanged declaration is never reported, so
   existing debt does not block unrelated work. For a changed declaration
   only elements absent from the base version are checked.

Other rules:

- **Base.** The merge base of `HEAD` and `DOCS_BASE`; the working tree
  (including untracked, unignored files) is the proposed change. A pull
  request run checks out GitHub's merge of the PR into its base branch, and
  the workflow passes `HEAD^1`, the base branch, after checking that `HEAD`
  is a merge. A push to `main` passes the previous `main`; other pushes use
  their fork point from `origin/main`.
- **Historical admissions.** A baseline addition is accepted only for a
  package that enters the rendered scope in this change, existed at the
  base, and whose specification code tokens equal the base's, so the gaps
  can only belong to declarations that already existed. They are listed
  separately from failures. Additions for packages measured at the base, for
  new packages or with changed code fail.
- **Scope reductions.** Published packages must stay published and measured
  packages measured or published (deletion and renaming count); a production
  specification may not be newly matched by an exclusion rule; a compiled
  example guide may not be removed. An owner-approved reduction is recorded
  in `api-scope.json` `scope_reductions` in the same change; only records new
  in the change count, and a record without a matching reduction fails.
- **Classification.** New specifications must belong to a classified project
  or a pre-existing exclusion rule; every `gpr/*.gpr` must be in
  `api-scope.json`. The guard lists new specifications with their
  classification for review.
- **Review list.** Changes to `docs/gnatdoc/` (except the baseline), the
  workflows, `Makefile`, `AGENTS.md` and the standard are listed as needing
  independent review, as are changed declarations whose comment did not
  change.

The guard needs only Python and Git, so feature agents without GNATdoc can
run it. It runs in the existing "API documentation" workflow, before the
existing single build; no second documentation build was added, and the
Pages, deployment and live-verification jobs and their permissions are
unchanged. `guard.json` is uploaded with the existing reports artifact.

Applied retroactively, each merge guarded against its first parent, the
guard reports nothing for MARKET-DOC-010B (`b2bf0a4`) and BACKTEST-002
(`35a654c`; its new `Market.Backtest` children were fully documented). It
fails STRATEGY-002 (`f073ff0`) with 37 findings and BACKTEST-003 (`94e4c3b`
against `b744f02`) with 79, all in its source-level layer: research
configuration and report, job, result, terminal-asset and
local-authentication declarations, parameters, components and literals
without comments. Those are now MARKET-DOC-012 and 017 backlog.

## Negative qualification

Run on commit `9d168d2` in a scratch worktree, with each mutation applied
uncommitted and `DOCS_BASE` set to that commit (GNATdoc 26.0.0 for the
coverage and site cases):

| Case | Mutation | Result | Enforced by |
| --- | --- | --- | --- |
| New undocumented public procedure | `procedure Probe_Undocumented (Count : Natural);` in measured `Market.Backtest.Costs` | `docs-coverage` fails with two new gaps (description, parameter `Count`); `docs-guard` passes (the rendered scope is coverage's) | Mechanical: GNATdoc coverage |
| Documented new procedure | The same with a comment and `@param Count` | `docs-coverage` and `docs-guard` pass | — |
| Undocumented parameter | `Probe_Parameter (Count : Natural; Limit : Natural)` with `@param Count` only | `docs-coverage` fails: `parameter Limit` | Mechanical: GNATdoc coverage |
| New package omitted from the inventory | `newcomponent/src/market-probe_component.ads` and `gpr/market_probe_component.gpr`, neither classified | `docs-inventory` fails (specification missing); `docs-guard` fails for both files; `test-docs` fails (scope consistency) | Mechanical |
| Accepting new gaps by editing the baseline | The first case plus its two gaps appended to `coverage-baseline.txt` | `docs-coverage` **passes**; `docs-guard` fails twice: "adds a gap in a package the base already measured" | Mechanical: guard |
| Removing a measured package from coverage | `market_reference_strategies` set to `deferred` and removed from `market_api_coverage.gpr` | `docs-coverage` **passes** (20 instead of 25 packages); `docs-guard` fails with five scope reductions; `test-docs` fails (its pinned measured set) | Mechanical: guard |
| Correctly documented deferred extension | `function Is_Probe (Path : String) return Boolean;` with a comment and `@param Path` in deferred `Market.Filesystem` | `docs-guard` passes, one declaration checked | Presence mechanical; content by review |
| Undocumented deferred extension | The same without a comment | `docs-guard` fails: no comment above `Is_Probe`, parameter `Path` not named | Mechanical: guard (lexical) |
| Harmless private implementation change | An unreferenced constant in `src/market-bars.adb` | `docs-guard`, `docs-coverage` and `make test` pass | — |
| Outdated compiled example (expected output) | A line appended to `examples/ada/expected/example_bar.txt` | `test-examples` fails (output differs); `docs-check` fails (the guide's text fence differs) | Mechanical |
| Outdated compiled example (program) | `example_bar.adb` prints a different first line | `test-examples` fails; `docs-check` fails (enhancer: Ada fence differs from its example source) | Mechanical |

`make test-docs` runs the same guard cases offline on a scratch repository,
plus historical admissions (accepted, then rejected once the code changes),
recorded and unused reduction records, a new exclusion rule hiding a
specification, a removed example guide, a new specification without a
description, a changed undocumented declaration, a changed declaration that
adds a parameter, and an unavailable base.

## Mechanical checks and review

| Mechanically enforced | Needs independent human or agent review |
| --- | --- |
| No new undocumented declaration, parameter, return value, component or literal in the published and measured packages (`docs-coverage`) | Whether the text is correct, complete and meets the standard |
| No baseline growth except historical admissions, which are listed (`docs-guard`) | Whether a historical admission is justified |
| No unrecorded reduction of the published or measured scope, new exclusion of production specifications or removed example guide (`docs-guard`) | Whether a recorded reduction is approved (owner decision) |
| Every specification and `gpr/` project classified (`docs-inventory`, `docs-check`, `docs-guard`) | Whether the classification (library, component, application) matches actual consumers |
| Comments present on new or changed declarations, elements and specifications outside the rendered scope (`docs-guard`, lexical) | Return values and exceptions there; whether GNATdoc would attach the comments |
| Examples compile, produce their expected output, and match their guides (`test-examples`, `docs-check`) | Whether a new API needs an example |
| — | Behavior changes made only in bodies, and comments that a changed contract made stale (the guard lists changed declarations whose comment did not change) |
| — | Guide updates for changed commands, formats, HTTP endpoints and configuration |
| — | Changes to the documentation tooling, workflows and policy (listed by the guard) |

## Required checks (owner action)

Read on 2026-12-13 (read-only): `GET repos/zackboll/ada-market-framework/branches/main/protection`
returned 404 "Branch not protected", and `GET .../rulesets` returned `[]`.
No status check is required to merge into `main`, so a failing documentation
check does not block a merge. Recommended, for the owner to decide and apply
(not changed by this task): a ruleset on `main` that requires the `gnatdoc`
check (workflow "API documentation") together with `debian` and `alire`
("Offline Ada checks") and `chromium` (frontend), with "Require branches to
be up to date before merging". The last setting makes GitHub re-run the
checks on the merge with the current `main` before merging; without it, a
PR's checks describe its merge with `main` as it was when they ran.

## Qualification

Recorded in the PR for the final commit: local `make test-docs docs-check
docs-coverage docs-inventory docs-guard docs-pages test-examples test` and
`git diff --check`, and hosted CI on that commit and its merge with `main`.
`make docs-tokens` reports no changed Ada file.

## Limitations

- The source-level check is lexical. It does not show that a comment is
  correct, or that GNATdoc would attach it, and it cannot see return values,
  exceptions or behavior changed only in a body.
- A specification shape the scanner does not support fails the guard
  (fail-closed) instead of being skipped.
- A push run on a branch compares with its fork point from `main`, not with
  current `main`; the pull request run compares with the current base
  branch at the time it runs.
- Without a required-checks ruleset (above), the checks inform but do not
  block merging.

## R1 — independent review corrections

The initial qualification above is historical. R1 integrates PORTFOLIO-001
(PR #38) and corrects three findings. The source guard now compares full
profiles in their enclosing lexical scopes, checks all elements of new or
changed declarations without credit from other overloads, and rejects lost
package, declaration or element documentation even with unchanged code.
Historical admission requires unchanged specification path and text including
comments and layout, in addition to the original unchanged-code requirement;
existing gap admissions remain review items and must match rendered coverage.
Six focused regression tests exercise comment removal, element removal, new
overloads (positive and negative), historical admission and nested scope.
Existing unrelated gaps are not newly required. The source checks remain
lexical, not a semantic or renderer-level guarantee. Fresh hosted checks
qualify R1; the earlier counts and retroactive runs above are not R1 evidence.
