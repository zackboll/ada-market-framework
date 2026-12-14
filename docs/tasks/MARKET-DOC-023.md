# MARKET-DOC-023 — Documentation enforcement review

Reviews the permanent checks that keep feature work documented, shows that
each one rejects what it is meant to reject, and recommends which GitHub
checks should be required. Branch protection was not changed: `main`
currently has no protection rule and no ruleset, and changing that needs
the owner. Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-campaign-004).

## What each class is checked by

| A feature cannot silently introduce | Check | CI job (workflow) |
| --- | --- | --- |
| Undocumented public declarations in published or measured packages | `make docs-coverage`: gaps must equal the empty baseline, and `make docs-guard` rejects baseline additions | `gnatdoc` (API documentation) |
| Undocumented public declarations elsewhere (application-internal interfaces, private units) | `make docs-guard`: new or changed visible declarations and their elements need comments | `gnatdoc` |
| Undocumented new private declarations | `make docs-guard`: private parts of every classified specification except tests and examples | `gnatdoc` |
| Unclassified specifications or bodies | `make docs-guard` (new specification or `gpr/` project) and `make docs-inventory` (every tracked `.ads` and `.adb`) | `gnatdoc` |
| Stale compiled examples | The enhancer, in `make docs`: a guide's Ada fence must equal its example program. `make docs-check`: every example has one guide, whose output fence equals `expected/<name>.txt`. `make test-examples` and `test-examples-storage`: the program prints exactly that file | `gnatdoc`; `debian` and `alire` (Offline Ada checks) |
| Invalid source navigation evidence | `make docs-guard` (specifications and bodies), `make docs` (pristine GNATdoc output; the enhancer refuses too), `make docs-check` (pages and links), `make docs-browser` | `gnatdoc`, `browser` |
| Unreviewed reductions of the publication scope | `make docs-guard`: a published or measured package leaving its scope, a specification newly excluded, an example guide removed, or source browsing disabled or lowered. Each fails unless `api-scope.json` records it, and the record is itself listed for review | `gnatdoc` |

`make docs-check` runs `make test-docs`, the unit and negative tests of all
of these checks, so CI runs them on every pull request.

## Demonstrations

Each case was applied to the tree at this change, run through the check, and
undone. The failure message is quoted. The unmodified tree passes every
check.

| Case | Check | Result |
| --- | --- | --- |
| Uncommented public function in `Market.Validation.Windows` (measured) | `docs-coverage` | Fails: 3 new gaps (description, parameter `Item`, return value) |
| Uncommented public function in `Market.Data_Access.Coordinator` (application-internal) | `docs-guard` | Fails: `new subprogram Spare has no comment above it` |
| Uncommented private constant in `Market.Validation.Walk_Forward` | `docs-guard` | Fails: `new private constant Spare has no comment above it` |
| Existing private comment deleted | `docs-guard` | Fails: `existing documentation removed from private Reports` |
| New `extra/src/extra.ads` in no project | `docs-guard`, `docs-inventory` | Fail: `extra/src/extra.ads (Extra) is not classified`; `missing from docs/gnatdoc/api-scope.json` |
| New `extra/src/extra.adb` | `docs-inventory` | Fails: `missing from docs/gnatdoc/api-scope.json: extra/src/extra.adb` |
| Example program changed, guide not | `docs` (enhancer) | Fails: `Ada code fence differs from its authoritative example source` |
| Expected output changed, guide not | `docs-check` | Fails: `the text fence differs from examples/ada/expected/example_bar.txt` |
| Program output differs from the expected file | `test-examples` | Fails: `example_bar: output differs from expected/example_bar.txt` |
| New example program without a guide | `docs-check` | Fails: `examples/ada/example_unshown.adb is not the example of any guide` |
| Comment added to `src/market-bars.adb` | `docs-guard` | Fails: `src/market-bars.adb: changed since its source-view evidence was reviewed`, with the refresh instructions |
| Evidence digest in `enhance.toml` altered | `docs-guard` | Fails: `enhance.toml pins source-view evidence 146b…, but … has SHA-256 046b…` |
| `[source_view]` removed | `docs-guard` | Fails: `documentation scope reduced: source browsing: public-specifications-and-bodies -> disabled` |
| `market_indicators` set from published to measured | `docs-guard` | Fails: `documentation scope reduced: Market.Indicators.ATR: published -> measured` (one per package) |
| Example guide removed from the site map | `docs-guard` | Fails: `compiled example guide example-bar: published -> removed` |

MARKET-DOC-021A shows that the source-page checks detect tampering, both in
unit tests and with `make docs-browser` against an altered site.
MARKET-DOC-022 shows that each evidence check's unit test fails without the
check.

## Gaps

The checks themselves have no gap in these classes. The gaps are in how
results reach `main`:

1. **Failing checks do not block a merge.** `main` has no required status
   checks, so a red documentation job only advises.
2. **A pull request's result can be stale.** The guard compares a pull
   request with its base as it was when the run started. VALIDATION-002
   (#54) passed against a `main` that did not yet have the private-part
   check. It merged three minutes after #52 added that check, and the push
   to `main` then failed ([MARKET-DOC-020R1](MARKET-DOC-020R1.md)). Any
   check whose result depends on the base has this window.
3. **Review entries are listed, not enforced.** Changed evidence, tooling,
   scope records and comments that stayed the same on changed declarations
   are listed for independent review in the job log and `guard.json`. They
   do not fail. This is deliberate: the reviewer judges them.
4. **Inventory counts and the guard are lexical.** They show that comments
   are present, not that they are true. MARKET-DOC-024 shows that semantic
   drift needs periodic review.

## Recommended GitHub settings (for the owner)

Require these status checks on `main`, under a branch protection rule or a
ruleset:

| Check (job) | Workflow | Why |
| --- | --- | --- |
| `gnatdoc` | API documentation | Guard, documentation unit tests, site build and verification (source pages included), coverage, inventory, Pages staging |
| `browser` | API documentation | Source navigation in a real browser; deployment already depends on it |
| `debian` | Offline Ada checks | Functional suites and `test-examples` with the Debian toolchain |
| `alire` | Offline Ada checks | Functional suites, `test-examples` and `test-examples-storage` with the Alire toolchain and Sparrow |
| `chromium` | Production terminal checks | The terminal's browser checks |

Do not require `deploy` or `verify-live`. They run only for `main` and
are skipped on pull requests.

Also:

- **Require branches to be up to date before merging** (strict status
  checks), or use a merge queue. This closes gap 2: a pull request's checks
  then run against the `main` it will merge into. It is the change that
  would have prevented the red `main` after #54.
- **Do not require approving reviews** while the owner is the only
  collaborator. GitHub does not let authors approve their own pull
  requests, so the rule would block every merge. Independent review
  remains a request in the pull request body. If reviewers join, a
  `CODEOWNERS` entry for `docs/gnatdoc/` (tooling, evidence,
  `api-scope.json`, `coverage-baseline.txt`, `enhance.toml`) with code
  owner review would turn gap 3 into an enforced review.
- Leave auto-merge disabled (the current setting).

These recommendations change no file in the repository. The owner applies
them in the repository settings.
