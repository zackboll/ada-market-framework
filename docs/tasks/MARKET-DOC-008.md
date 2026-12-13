# MARKET-DOC-008 — Compiled API examples

Adds six complete Ada example programs that use the framework's public API,
shows each one verbatim with its output in a Markdown guide on the
documentation site, and adds checks that keep the programs, their output
and the pages in step. Campaign status and findings:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-008-compiled-examples);
the contract is in the build guide's
[compiled examples](../api-documentation.md#compiled-examples) section.

## Identities

| Item | Value |
| --- | --- |
| Branch | `docs/market-doc-008-examples` |
| Parent (restack 5, stack position 1) | `main` at commit `f073ff0c818d221ae863109239b443053e872c9e`, tree `8c0e871656148ffd49b46545a72d561fd1bf2982` (STRATEGY-002, PR #34, merged after MARKET-DOC-010B) |
| Integration with `main` (restack 5) | Merge commit `3f9e90f7297e95edc4b87612dd2998cfca145b89` (parents `7de609e` and `f073ff0`); outside the Makefile, CI and README, each side's changes are carried over unchanged |
| Parent before restack 5 | `main` at `b2bf0a4ef84b259a025f09a7a39b620e569f1b63`, tree `ce8caf2f18a1c88d5afa8434dbe3fa341c82f231` (MARKET-DOC-010B, PR #31, merged), incorporated by the owner's merge `7de609e` |
| Parent before restack 4 | `docs/market-doc-010b-replay` at commit `712044dd8fbb01237c3c05f86035c514f4f3838c`, the same tree; that commit is now in `main` |
| `main` before restack 4 | commit `3479ad8c8ac5a5dc036de88a8c2eda950597f4de` (MARKET-DOC-005A and 010A merged; includes BACKTEST-002) |
| Integration with the parent | Merge commit `3d987f74f08baaae618cdc8347e2dcfef8e58775` (parents `c58fe3b` and `712044d`); outside the Makefile, CI and README, each side's changes are carried over unchanged |
| Parent before restack 3 | `docs/market-doc-010b-replay` at `096e81e62348d429b12e38e7238ee29287b143a2` on `main` `698a5ae` |
| GNATdoc, enhancer | As MARKET-DOC-003; the enhancer now also installs its pinned guide renderer |
| Compiler for the examples | Debian GCC/GNAT 14.2.0 locally; hosted CI runs Debian GNAT 14 and the Alire toolchain |
| Final commit and tree | Recorded in the PR, with hosted CI |
| Merged (recorded by the campaign close-out) | PR #33 as merge commit `b744f026ae6657a74b3285eb4c8a529ea2cd203a` (parents `f073ff0` and the PR head `8cca65db5ff468182f4ed79996845354e42f7358`), 2026-12-13 UTC; its tree equals the PR head's tree `4a903363962a2d7e1ea481c82a30474ad2ba5b69`. The PR head's six runs passed against `f073ff0` (trial merge `ff61f7e`). The `main` push run 49075301414 deployed it; `verify-live` reported the site serving `b744f02` (29 URLs byte-identical) |

## Changes

| File | Change |
| --- | --- |
| `examples/ada/example_bar.adb`, `example_dataset.adb`, `example_indicators.adb`, `example_replay.adb`, `example_strategy.adb` | Example programs built by `api_examples.gpr` with plain GNAT |
| `examples/ada/example_storage.adb` | SQLite example built by `storage_example.gpr`, which needs Alire (Sparrow) |
| `examples/ada/api_examples.gpr`, `storage_example.gpr` | Consumers of the public `gpr/` projects; output under `build/` |
| `examples/ada/expected/*.txt` | Expected output of each example |
| `examples/ada/run_examples.py` | Runs each example twice and compares its output; checks that sources, projects and expected files name the same examples |
| `Makefile`, `.github/workflows/ci.yml` | `test-examples` (Debian and Alire jobs) and `test-examples-storage` (Alire job), next to BACKTEST-002's `test-portfolio` and STRATEGY-002's `test-reference-strategies` and `test-backtest-cli` |
| `docs/guides/example-*.md` | One guide per example: purpose, the program, how to run it, its output, what it shows |
| `docs/guides/architecture.md` | The architecture guide, converted from HTML with the same rows, plus the strategy, reference strategy, backtest and portfolio accounting guides and a table of the examples |
| `docs/guides/architecture.html` | Removed (replaced by the Markdown guide) |
| `docs/gnatdoc/enhance.toml`, `site-map.json` | `markdown` guide mode; six guides with an `example` source |
| `docs/gnatdoc/toolchain.json` | Pins of the renderer wheels `markdown-it-py` 3.0.0 and `mdurl` 0.1.2 |
| `docs/gnatdoc/docs.py` | Installs the renderer wheels with the enhancer (hash-checked, no dependency resolution); `docs-check` checks each example guide's output fence |
| `docs/gnatdoc/tests/test_docs.py` | Nine tests: renderer pins and substitution, the example guide check |
| `docs/index.html` | Lists the examples; corrects the claim that many declarations are undocumented |
| `docs/api-documentation.md` | Toolchain, targets, checks and the compiled examples contract; corrects the hash-pinning claim about portal inputs |
| `docs/documentation-standard.md` | Where complete examples belong |
| `README.md` | The new directory and targets |
| `docs/gnatdoc-campaign-progress.md` | MARKET-DOC-008 section, U8, DOC-008 follow-on |

## Mechanism and alternatives

The enhancer documentation for the released v0.1.9 describes three example
mechanisms. Only the first is used:

| Mechanism | Decision |
| --- | --- |
| `markdown` guide mode with a per-guide `example` source (`guides.py`) | Used. The enhancer requires the guide's only Ada fence to equal the source. Needs the pinned `guides` extra. |
| GNATDOC-027 example highlighting and lexical API links | Not used: they require `authored-markdown`, whose manifest must equal the digest of every native API page. Recorded as U8. |
| GNATDOC-033/034 compiler-verified call links | Not used: generation needs a source checkout of the enhancer, Libadalang 26, GNAT 16.1.0 and GPRbuild 26 in a qualified environment; this build uses GNAT 14 and no Libadalang. |

The renderer wheels were downloaded from PyPI into a scratch directory, and
their SHA-256 values equal PyPI's published digests:
`355216845c60…` (`markdown_it_py-3.0.0-py3-none-any.whl`) and
`84008a41e516…` (`mdurl-0.1.2-py3-none-any.whl`). Both wheels carry the MIT
licence; `mdurl` also includes the MIT-licensed Node.js `url` code.
`markdown-it-py`'s only runtime dependency is `mdurl`.

## Evidence

The example output was checked independently of the programs, not only
recorded from them:

| Example | Checked |
| --- | --- |
| Indicators | By hand from the formulas in `docs/indicators.md`: SMA(3) 101, 102.3333, 102.6667, 104.3333; EMA(3) seeded with 101, then `a = 0.5`: 102.5, 102.75, 104.375; Wilder RSI(3) from changes +2, −1, +3 (gain 5/3, loss 1/3): 83.3333, then 66.6667 and 82.4561. First ready bars 3, 3 and 4 as documented. |
| Strategy | Closes 10, 11 (warm-up), 12, 11.5, 12.5: targets 10, 0, 10 for releases 3, 4, 5; warm-up batches are not passed to `Consume`. |
| Replay | Keys passed as EXAMPLEB, EXAMPLEA are sorted into slots EXAMPLEA, EXAMPLEB; the missing EXAMPLEB bar of session 2 is absent under `Allow_Missing`; `Available_At` equals each session's eligibility instant. |
| Bar and dataset | The rejection messages are those of `market-bars.adb` and `market-fixtures.adb` for the respective rule. |
| Storage | Derived, not run locally: 4 new bars, then `ALREADY_IMPORTED` with 0; summary 1, 4, 2, 2; the manifest digest prefix `a80ab13c5d02` is `sha256sum` of the manifest text. Hosted CI runs it. |

Enforcement was tested by breaking each link of the chain:

| Change | Result |
| --- | --- |
| One literal in a guide's Ada fence | `make docs` fails: "Ada code fence differs from its authoritative example source" |
| One line of a guide's output fence | `make docs-check` fails: "the text fence differs from examples/ada/expected/example_replay.txt" |
| One line of an expected output | `run_examples.py` fails with a unified diff |
| An extra `example_*.adb` | `run_examples.py` fails: sources, expected outputs and projects must name the same examples |

The storage example cannot be built locally (Sparrow is provided only
through Alire). `gcc -c -gnatc -gnat2022 -gnatwa` of it succeeded against the
real `Market.Storage` and `Market.Storage.SQLite` specifications with a
scratch stub of `Sparrow.Sqlite.Database`, the one Sparrow type named in the
private part. Only hosted CI shows that it runs.

## Qualification

| Check | Result |
| --- | --- |
| `make test-docs` | 41 tests passed (32 before) |
| `make docs-check` | 10 packages, 26 files, 480 links and 91 search records; byte-identical regeneration |
| `make docs-coverage` | 0 gaps = baseline (no library source changed) |
| `make docs-inventory` | 82 specifications classified, including BACKTEST-002's and STRATEGY-002's (examples have no `.ads`) |
| `make docs-tokens` | Fails by design: it reports the six added example sources; no existing Ada file changed |
| `make test-examples` | 5 examples, each run twice, output equal to the expected files |
| `make test`, `test-indicators`, `test-replay`, `test-strategies`, `test-backtest`, `test-portfolio`, `test-reference-strategies` | Passed |
| Browser | Chromium at 1280 and 390 px, light and dark: no page errors; code blocks scroll inside their box; no page overflows horizontally |
| `git diff --check` | Clean |

Hosted CI on `2c47d7fa1b1ae0001a759f8ef0d07469a3fd9954` (tree `abf22d42100823e9bba29851a870adf6db812022`)
passed all three push and all three PR workflows. The PR trial merge
`8b2efd0c5cc713cfcd4c5470b19ba425edeadacd` had the identical tree.
[Offline Ada checks](https://github.com/zackboll/ada-market-framework/actions/runs/49070853272)
confirmed exact output in two executions of each of the six examples,
including SQLite; [API documentation](https://github.com/zackboll/ada-market-framework/actions/runs/49070853257)
passed all 41 documentation tests and generated 26 site files;
[Production terminal checks](https://github.com/zackboll/ada-market-framework/actions/runs/49070853264)
passed. Restack 4 incorporates the now-merged parent without changing any
example, guide, library, build script or workflow; only these task records
and the campaign ledger change. Final-head qualification is tracked in PR #33.

## Limitations

- The storage example runs only in the hosted Alire job.
- Example code is shown without highlighting or API links (U8). Prose links
  to published declarations are verified.
- The storage, replay and strategy guides link to GitHub, not API pages,
  until those packages are published (U1).
- Guides on GitHub link to the generated `.html` pages of the site, which
  do not exist in the repository; read them on the site.
