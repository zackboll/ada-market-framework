# MARKET-DOC-001 — Ada API documentation foundation

Started on `docs/market-doc-001-gnatdoc-foundation` (separate worktree) from
`origin/main` commit `26d7045e1017eee3dac5265c09526d5883b0ba76` (PR #21), tree
`08cc10d2e7c8a02bb5a5df2f463b5f27cfcd1982`. Adds documentation tooling,
an authored portal, a standard, an inventory and a coverage baseline. No Ada
source, GPR project of the build, Alire manifest, test or production behavior
changed; the Makefile only gains documentation targets.

See [API documentation](../api-documentation.md),
[documentation standard](../documentation-standard.md) and
[campaign progress](../gnatdoc-campaign-progress.md).

[MARKET-DOC-001R1](MARKET-DOC-001R1.md) reconciled this branch with
REPLAY-001. The campaign document has the current figures; the
qualification below is the original run.

## Toolchain provenance

- GNATdoc: Alire community index `gnatdoc_bin=26.0.0`, archive
  `gnatdoc-x86_64-linux-26.0.0-1.tar.gz` (SHA-256 `a3a91ecf48c2eba1d6a8c0a98397f5ccc98482f7b9370f18b5e37f86dce1d96c`,
  equal to the index). Binary `GNATdoc 26.0.0 (20260415)`, SHA-256
  `d256f0ece2f181046dfeb3ce490d7aa5c994992550c78da14e9065d453aa52c5`.
  A different `gnatdoc` on the development host's `PATH` also reports 26.0.0
  but is rejected.
- ada-gnatdoc-enhancer v0.1.9, published from its `main` commit
  `39198ef71aa15b1b237c26742cd2bcf98d1ba008`: wheel SHA-256
  `62089381b58853a2737c53ad7c3207bc7b6e0e2ff4f006167faa357250e9d811`, checked
  against the release's `SHA256SUMS`, installed with `--require-hashes`.
- Debian 13, Python 3.13.5, system GNAT 14.2.0. Alire 2.1.1 in CI.

## Design

- `docs/gnatdoc/api-scope.json` classifies every GPR project and excludes test
  files. `market_framework` and `market_indicators` are published;
  `market_storage_interface` is measured only, because the enhancer rejects
  abstract and null profiles; everything else is deferred or excluded.
- `market_api_docs.gpr` (publication) and `market_api_coverage.gpr` (adds
  `Market.Storage`) are source-less aggregates under `docs/gnatdoc`.
- `docs/gnatdoc/docs.py` (standard library only) verifies the tools, builds
  pristine GNATdoc output, enhances a copy, checks that the pristine copy is
  unchanged, and runs the enhancer's verification. `site_check.py` verifies the
  site independently; `ada_specs.py` scans specifications lexically;
  `coverage.py` measures rendered documentation and the gap baseline.
- Enhancer features: package navigation, documentation search, theme,
  highlighting, type links, HTML guides (`docs/index.html`,
  `docs/guides/architecture.html`). Source view is not enabled
  ([reasons](../api-documentation.md#source-browsing)).
- The "API documentation" workflow runs `docs-check`, `docs-coverage` and
  `docs-inventory` with no secrets and uploads the site and reports.

## Qualification

| Check | Result |
| --- | --- |
| `make test test-indicators`, `make check` | Passed (unchanged targets) |
| `make test-docs` | 19 offline tests passed |
| `make docs` | 10 packages, 20 files; enhancer: 83 declaration snippets, 83 verified local type links, 338 links |
| `make docs-check` | 338 links and 85 search records verified; regeneration byte-identical; scope, file set, declaration set and exclusions verified |
| `make docs-coverage` | 345 gaps equal the baseline; warnings equal the gaps |
| `make docs-inventory` | 63 specifications classified |
| Negative cases | An undocumented new function, a newly documented gap left in the baseline, and an unscoped new package each fail; a fully documented new function passes. The PATH `gnatdoc` and a missing binary are rejected. |
| CI "API documentation" (Debian 13 container, Alire 2.1.1) | `alr get gnatdoc_bin=26.0.0` binary passed the version and digest pins; all targets pass with the same counts; the uploaded site and native output are byte-identical to the local build |
| Browser (Chromium via Playwright 1.65.2, loopback HTTP) | 24 checks: portal and directory links, package navigation with URL restore, highlighting, cross-package type link, search and result navigation, light/dark, 390 px width, no external requests or console errors |

Warnings are recorded, not suppressed: publication build 220 public, 48
private-unit, 23 private-part and 12 object-directory warnings.

The first CI run found that GNATdoc 26.0.0 locates the Ada runtime through the
generic `gcc` driver. Without it, GNATdoc still exits 0 but skips bodies and
fails generic instantiations. The build rejected that output. CI now installs
`gcc`, and the requirement is documented. Hiding `gcc` locally reproduces the
failure.

## Limitations and follow-up

`Market.Storage` and the SQLite backend cannot be published until the
enhancer supports `is abstract`, `is null` and `overriding` (upstream U1 in the
campaign). Search record text repeats declarations (U2). Tagged types produce
a dangling native index link (U3). The GNATdoc binary is qualified for Linux
x86-64 only. Locally the operator-installed release binary was used; CI
fetches the same binary (identical digest) with `alr get`.
Follow-on tasks DOC-002 to DOC-009 are listed in the campaign document.
