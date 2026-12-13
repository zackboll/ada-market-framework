# MARKET-DOC-009 — Publish the API reference on GitHub Pages

Publishes the documentation site verified for `main` at
<https://zackboll.github.io/ada-market-framework/>. Part of
MARKET-DOC-CAMPAIGN-002, stack position 1
([campaign stack](../gnatdoc-campaign-progress.md#campaign-stack-and-resume-point)).
How the publication works: [API documentation](../api-documentation.md#publishing-on-github-pages).

## Identities

| Item | Value |
| --- | --- |
| Branch | `docs/market-doc-009-pages` |
| Base (`origin/main`, MARKET-DOC-002 merged as PR #25) | commit `7b2aace712694919778896dd4aa581b356fde149`, tree `2935f5f7c64151af40383567ba7196aa3aa638d0` |
| Head commit and tree, hosted CI | Recorded in the PR |
| Tools | GNATdoc 26.0.0 and enhancer 0.1.9, unchanged |

## Changes

| File | Change |
| --- | --- |
| `docs/gnatdoc/pages.py` (new) | Staging rules, publication record, live verification |
| `docs/gnatdoc/docs.py`, `Makefile` | `make docs-pages` and `make docs-live` |
| `docs/gnatdoc/tests/test_docs.py` | 9 tests: staging, refusals, live verification over loopback HTTP |
| `.github/workflows/docs.yml` | Staging on every run; Pages artifact, `deploy` and `verify-live` for pushes to `main` |
| `README.md` | Link to the published reference |
| `docs/api-documentation.md` | Publishing section, targets, limitations |
| `docs/gnatdoc-campaign-progress.md` | MARKET-DOC-002 merged; campaign stack and resume point; MARKET-DOC-009; U6 |

No Ada source, GPR, tool pin, enhancer configuration or authored portal file
changed. The published site is byte-identical to the one `docs-check`
already verifies.

## Design

Modeled on the ams-gra-mel-bridge documentation workflow (build, a
main-only Pages artifact, an isolated deploy job, live verification) without
its bundle sealing and multi-language qualification.

- **Staging.** `make docs-pages` copies `build/docs/site` to
  `build/docs/pages` and adds `publication.json`. It refuses:
  - reports (`build.json`, `check.json`) of another commit or tree;
  - a failed or unreproducible `docs-check`;
  - a site whose file set or digests differ from `build.json`;
  - hidden files, which `upload-pages-artifact` would silently drop;
  - root-absolute URLs, which break under `/ada-market-framework/`;
  - uncommitted changes (`--allow-modified` stages a local preview and
    records `"modified": true`).
- **Record.** `publication.json` holds the commit and tree, the workflow run
  (repository, workflow, event, ref, run id and attempt), the GNATdoc and
  enhancer pins (versions and digests, no local paths), the site and native
  digests, and the SHA-256 of all 20 site files.
- **Workflow.**
  - The `gnatdoc` job stages on every event, so pull requests test the rules.
    Only a push to `main` uploads the Pages artifact.
  - The `deploy` job deploys that artifact from the same run. It is the only
    job with `pages: write` and `id-token: write`, and it runs only for pushes
    to `main`. The repository's `github-pages` environment allows only `main`.
  - The `verify-live` job, read-only, fetches all 23 URLs and compares them
    byte for byte with this run's record: the 20 files, `publication.json`,
    the site root and `api/index.html?package=Market`. It uses a cache-busting
    query string and retries for up to 15 minutes.
  - A running `main` publication is no longer cancelled by a newer push; other
    refs still supersede each other.
- **Actions.** Pinned by commit SHA, verified against their tags:
  - `upload-pages-artifact` v5.0.0 `fc324d3547104276b827a68afc52ff2a11cc49c9`;
  - `deploy-pages` v5.0.0 `cd2ce8fcbc39b97be8ca5fce6e763baed58fa128`;
  - `download-artifact` v4.3.0 `d3f86a106a0bac45b974a628896c90dbdf5c8093`.

  The first two are the same pins ams-gra-mel-bridge deploys with.
- **Pages settings.** Checked through the API: `build_type` is `workflow`
  (GitHub Actions source), there is no previous deployment, and the
  `github-pages` environment has a branch policy for `main` only. No owner
  action is needed.

### Guide links to the documented revision (U6)

The authored portal (`docs/index.html`, `docs/guides/architecture.html`)
links guides to `blob/main`. Enhancer 0.1.9 verifies authored pages against
committed inputs pinned by SHA-256. No committed file can contain the
identifier of its own commit, so pinning the links needs a build-time value.
Substituting it into the portal after the enhancer has verified it would be
exactly the unverified post-processing step the campaign excludes.
Substituting it before the enhancer runs would need a generated copy of the
source root, which changes what the enhancer's input hashes attest. The link
target stays `main`. `publication.json` names the revision, and the
upstream proposal is U6 in the campaign notes.

## Verification

- **Under the repository path.** The staged site was served locally as
  `http://127.0.0.1:8767/ada-market-framework/`.
  - `docs.py live` verified all 23 URLs on the first attempt.
  - The MARKET-DOC-001 Chromium check passed 24/24 (landing page, directory,
    navigation, guide page, package navigation and reload, type links,
    search, themes, narrow viewport, no external requests or console errors).
  - The MARKET-DOC-002 check passed 53/53 (core package pages, search, type
    links, themes).
  - The server logged no 404.
- **Unit tests.**
  - Staging of an exact copy, with no build-host paths in the record.
  - Refusal of another commit, uncommitted changes, changed files, hidden
    files, root-absolute URLs and failed checks.
  - Live verification of a site served under `/ada-market-framework/` over
    loopback HTTP, with detection of a tampered file and of a stale record.
  - The https requirement outside loopback.
- **Live site.** Not observable before merge: the deploy and `verify-live`
  jobs run only for pushes to `main`. **Observed after merge** (recorded by
  MARKET-DOC-003): PR #26 merged as `a53ec94762d3d7675f2141468e6a5105ec975728`, and push run
  [49065573070](https://github.com/zackboll/ada-market-framework/actions/runs/49065573070)
  passed `gnatdoc`, `deploy` and `verify-live`. The last reported that
  <https://zackboll.github.io/ada-market-framework/> "serves `a53ec94762d3d7675f2141468e6a5105ec975728` (23 URLs
  byte-identical after 1 attempts)". A separate fetch of the 20 files
  listed in the live `publication.json` matched their SHA-256 values.

## Qualification

| Check | Result |
| --- | --- |
| `make test-docs` | 32 tests passed (23 before) |
| `make docs-check` | 10 packages, 20 files, 339 links, 85 search records; regeneration byte-identical; site `9546361d5ac7777ccdfcbacbbc3155977d1701c078c23959fc632ce5098d95b0` (unchanged) |
| `make docs-coverage` | 407 gaps = baseline |
| `make docs-inventory` | 69 specifications classified |
| `make docs-pages` (clean tree) | 20 verified files and `publication.json` |
| `make docs-tokens` | No Ada file changed |
| `make test` | 43 market checks and CLI checks passed (Makefile changed) |
| `git diff --check` | Clean |
| Workflow | Parsed with PyYAML. `deploy` and `verify-live` can run only after merge to `main`; pull request CI exercises the `gnatdoc` job including `make docs-pages`. |

## Limitations

- Only the latest `main` build is published; earlier revisions are replaced.
- Guide links target `main` (U6).
- The live check compares bytes. A browser check of the live site was run
  only locally against the staged copy; after the first deployment the same
  Chromium checks can be run against the live URL.
