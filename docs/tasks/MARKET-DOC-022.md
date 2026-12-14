# MARKET-DOC-022 — Source-view evidence lifecycle

Source navigation should stay enabled while features change the published
files, without a documentation agent repairing each feature pull request.
The evidence that authorizes publication is therefore produced by a
documented command and checked by CI. A developer adopts it and an
independent reviewer reviews it, both in the pull request that changes the
files. Nothing in the build, CI or publication writes or accepts evidence by
itself. Guide: [Source browsing](../api-documentation.md#source-browsing).
Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-campaign-004).

## Lifecycle

1. **Change.** A feature edits a file in `src/` or `indicators/src/`, or
   anything that changes GNATdoc's output for a published package.
2. **Detection.** `make docs-guard` needs only Python and Git; it is the
   first CI step and runs before GNATdoc is fetched. It fails with
   `source-view evidence: src/….ads: changed since the evidence was
   reviewed`, or names an eligible file that is missing from the evidence
   or a listed file that is no longer eligible. It then prints how to
   refresh. `make docs` and `make docs-check` repeat the check and also
   compare the pristine GNATdoc output. A change there is reported by
   package (`api/….html (Market.Bars) changed`), or as a file that is new or
   gone. The enhancer independently refuses the same inputs.
3. **Candidate.** `make docs-source-pin` builds fresh pristine output in
   `build/docs/source-pin` and runs the enhancer's own
   `pin_source_view.py`. The script comes from the pinned source
   distribution, and the archive and the script are checked against their
   SHA-256 in `toolchain.json`. The candidate's digest must equal the one
   the script prints, and every entry is recomputed independently. The
   target then prints, and writes to `build/docs/reports/source-pin.json`,
   the specifications, bodies and GNATdoc files that the candidate newly
   authorizes, changes or drops.
4. **Review and adoption.** The developer reads each listed file as
   published text and runs `make docs-source-pin-adopt`. It writes the
   evidence and its digest into `docs/gnatdoc/enhance.toml`, and the
   developer commits both. The target refuses to run when `GITHUB_ACTIONS`
   is set.
5. **Independent review.** `make docs-guard` lists the evidence change for
   review, with the newly authorized and changed files, for example:

   > source-view authorization evidence changed (independent review: each
   > listed file is published whole, private parts and bodies included;
   > compare with the `make docs-source-pin` report): disabled ->
   > public-specifications-and-bodies; specifications newly authorized: …;
   > bodies newly authorized: …; 12 pristine GNATdoc files added or changed

   The evidence file and `enhance.toml` are also listed as changed checks
   or policy. The reviewer confirms each file may be published whole.
6. **Publication.** The workflow builds from the committed evidence only.
   `browser` and `deploy` run after `gnatdoc` has verified it, and
   `verify-live` compares every published file, source pages included,
   with `publication.json`.

Turning source browsing off, or returning from schema 2 to schema 1, is a
[scope reduction](../documentation-standard.md#coverage-regression-checks-and-review):
it fails unless `api-scope.json` records it with the owner's approval
(`{"source_view": "public-specifications-and-bodies", "to": "disabled",
"reason": "…"}`). Disabling browsing therefore cannot be used to make a
failing check pass. The feature checklist (item 7) and `AGENTS.md` describe
the steps for feature authors.

## Design decisions

- **No automatic authorization.** A stale digest might be harmless, such as
  a comment fix, or it might publish new private code. The tools cannot
  tell which, so they report the files and leave the judgement to review.
  CI and publication only verify.
- **The official tool makes the candidate.** The evidence the enhancer
  consumes is produced by the enhancer's own utility, and the repository
  checks it independently. A defect in either one is detected rather than
  inherited.
- **Fail early and cheaply.** The guard detects stale specifications and
  bodies without GNATdoc, so a feature author sees the problem in seconds
  and locally. Changes that only affect GNATdoc's output, such as a comment
  on a visible declaration, are caught by `make docs`, which the same CI
  job runs.
- **Unrelated work is not blocked.** Only changes to published files, or to
  their pages, make the evidence stale. Other features are unaffected.

## Regression tests

In `docs/gnatdoc/tests/test_docs.py`:

- **`SourceViewTests.test_missing_stale_and_mismatched_evidence`.** 10
  cases:
  - missing evidence; evidence the configuration does not pin;
  - a stale specification; a stale body;
  - an eligible specification that is not listed; a listed file that is
    not eligible;
  - a wrong package; an unexpected key;
  - a changed GNATdoc page (named by package); a new or vanished GNATdoc
    file.
- **`test_settings_require_a_supported_pinned_table`** and `test_configuration_table_is_replaced_not_duplicated`.
- **`test_ci_never_adopts_evidence`** and
  **`test_pin_utility_comes_from_the_reviewed_source_distribution`**: a wrong archive
  digest, and an archive with the right digest but a substituted script,
  are both refused.
- **`test_repository_evidence_matches_the_tree`**: the committed evidence
  is current.
- **`GuardTests`.**
  - `test_stale_source_view_evidence_fails_before_gnatdoc`;
  - `test_newly_authorized_files_are_listed_for_review`;
  - `test_disabling_source_browsing_is_a_scope_reduction`, which also
    covers lowering the schema and recording the reduction.

Each test was checked against its check, in a scratch copy of the tree.
Disabling each of nine checks made its tests fail: the stale digest, the
missing eligible file, the native output comparison, the settings
validation, the configuration table replacement, the CI refusal, the pin
script digest, the review listing and the scope reduction. The unmodified
suite passes (95 tests).
