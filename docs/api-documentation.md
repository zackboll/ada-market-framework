# API documentation

The Ada API reference is generated from library specifications with GNATdoc
and finished with [ada-gnatdoc-enhancer](https://github.com/zackboll/ada-gnatdoc-enhancer),
which adds package navigation, documentation search, syntax highlighting,
verified type links, light and dark themes, and an authored portal. The build
needs no credentials, provider access, datasets or private code, and writes
only below `build/docs`. It does not build or change the Ada libraries.

How to write the comments: [documentation standard](documentation-standard.md).
Coverage and planned work: [campaign progress](gnatdoc-campaign-progress.md).

## Toolchain

| Tool | Pin | Verification |
| --- | --- | --- |
| GNATdoc | Alire `gnatdoc_bin=26.0.0` (`gnatdoc-x86_64-linux-26.0.0-1.tar.gz`) | `--version` must print `GNATdoc 26.0.0 (20260415)` and the executable's SHA-256 must match `docs/gnatdoc/toolchain.json` |
| ada-gnatdoc-enhancer | v0.1.9 wheel from the GitHub release | SHA-256 from the release's `SHA256SUMS`, installed with `pip --require-hashes --no-deps --no-index` |
| Python | 3.11 or newer, with `venv` (`python3-venv` on Debian) | the standard library only |
| GNAT | the compiler used for the regular build (Debian `gnat` 14 or Alire), with the `gcc` driver on `PATH` (Debian package `gcc`) | GNATdoc locates the Ada runtime through `gcc`; nothing is compiled |

GNATdoc is not downloaded by the build. Fetch the release with Alire into a
tools directory and pass the binary in `GNATDOC`:

```sh
mkdir -p ~/tools && cd ~/tools && alr get gnatdoc_bin=26.0.0
cd /path/to/ada-market-framework
make docs GNATDOC=$HOME/tools/gnatdoc_bin_26.0.0_<suffix>/bin/gnatdoc
```

Alire checks the archive against the community index. The build then checks
the version string and the binary digest. Another build that also reports
26.0.0 (for example a `gnatdoc` already on `PATH`) is rejected even if its
output looks identical. Only the Linux x86-64 binary is qualified; other
platforms stop with "no qualified GNATdoc binary".

`make docs-tools` downloads the enhancer wheel into `build/docs/tools/` and
installs it into a private virtual environment there. Without network access,
set `ENHANCER_WHEEL` to a copy of the release wheel with its published file name;
the digest is checked either way and the file is never modified.

## Targets

Run from the repository root.

| Target | Result |
| --- | --- |
| `make docs` | Builds `build/docs/site`: pristine GNATdoc output in `build/docs/native/api`, an enhanced copy, and the enhancer's own verification. Writes `build/docs/reports/build.json`. |
| `make docs-check` | Runs the tooling tests and `make docs`, then the independent checks below and a second full build into `build/docs/repro` that must be byte-identical. Writes `check.json`. |
| `make docs-coverage` | Measures documentation of the published and measured packages and compares the gaps with `docs/gnatdoc/coverage-baseline.txt`. Writes `coverage.json` and `coverage.md`. |
| `make docs-coverage-baseline` | Rewrites the baseline from the current measurement. Review the diff. |
| `make docs-inventory` | Classifies every tracked `.ads` file by `docs/gnatdoc/api-scope.json` and counts its declarations. Fails if a specification is unclassified. |
| `make docs-tokens` | For comment-only changes: compares the Ada lexical tokens of every changed `.ads`/`.adb` file with `TOKEN_BASE` (default `origin/main`), ignoring comments and layout but not string or character literals. Fails if code changed or an Ada file was added or deleted. Needs only git and Python. Writes `tokens.json`. |
| `make docs-tools` | Checks GNATdoc and installs the enhancer only. |
| `make test-docs` | Offline tests of the tooling; no GNATdoc required. |

To read the site, serve it on loopback, then open `http://127.0.0.1:8000/`:

```sh
python3 -m http.server --bind 127.0.0.1 8000 -d build/docs/site
```

Search needs HTTP from `localhost` or HTTPS: the page checks the index's
SHA-256 with Web Crypto, which browsers do not offer to `file:` pages.
Navigation and links also work from files.

![API reference for Market.Indicators.SMA in the dark theme, with package navigation, search box, highlighted declarations and type links](images/market-doc-001-api-reference.png)

## What `docs-check` verifies

Independently of the enhancer (`docs/gnatdoc/site_check.py`):

- The site holds exactly the expected files: the portal, the guide page, the
  enhancer assets and one page per published package.
- The set of package pages equals the public units of the published projects.
  No other tracked unit (private, deferred, application or test) has a page.
- Each page shows exactly the declarations of the unit's visible part.
- Every local link and fragment resolves. External links go only to files of
  this repository on GitHub (`docs/gnatdoc/api-scope.json`, `guide_url_prefix`)
  that exist in the checked-out tree.
- Every search record resolves; the index digest and count match the values
  published in `api/index.html`.
- No host paths (`/home/`, `/tmp/`, `file:` and the repository location) appear.
- The scope, GPR imports and enhancer configuration agree.
- Every GNATdoc diagnostic has a known shape (see Warnings).

## Publication boundaries

The scope is recorded in `docs/gnatdoc/api-scope.json`, which classifies every
GPR project as `library`, `component` or `application` and assigns a
publication state. Test drivers and doubles are excluded by path.

| State | Projects | Treatment |
| --- | --- | --- |
| published | `market_framework`, `market_indicators` | Public units in the site, measured by coverage. |
| measured | `market_storage_interface`, `market_collection`, `market_replay`, `market_strategies`, `market_backtest` | Measured by coverage only (see Limitations). |
| deferred | The libraries `market_storage`, `market_replay_sqlite` and `market_session_calendar`, and the components (provider, filesystem, analysis, data access, HTTP service and others) | Inventory only. The libraries need Sparrow through Alire; the components' APIs are not yet supported for external use. |
| excluded | Application projects and test files | Inventory only. |

Within published projects GNATdoc runs with `--generate public`: private
library units (`Market.Indicators.Rolling`, `Market.Indicators.Smoothing`),
private parts and bodies are not published. Ada source files are not
published (see below).

To publish another library: add its GPR to `docs/gnatdoc/market_api_docs.gpr`,
set it to `published` in `api-scope.json`, and add its source directory and
packages to `docs/gnatdoc/enhance.toml`. `make docs-check` fails until the
three agree. Then rebaseline coverage and describe the change in the PR.

## Source browsing

The enhancer can publish highlighted specifications (source view schema 1) or
specifications and bodies with operation links (schema 2). Both were evaluated
for MARKET-DOC-001 and both verified. The spec-only view had 10 pages, each
showing the whole file including private parts. The spec-and-body view added
9 bodies with 47 operation links, but omitted 8 operations whose profiles it
could not resolve. Neither view published private units.

Source browsing is **not enabled**. The enhancer requires a committed,
reviewed pin of the exact native output and source files. Any change to a
published specification or its comments (and for schema 2, to a body)
invalidates that pin, so feature PRs touching these libraries would also
have to update documentation pins. Generating the pin inside the build would satisfy the tool without the
review it exists for. The repository is public, so this is not a
confidentiality decision. A follow-on task (DOC-006 in the campaign) defines
pin ownership before enabling spec browsing. Bodies stay unpublished until
the omitted operations are supported.

## Warnings

GNATdoc runs with `--warnings`. Warnings are recorded, never suppressed, and
classified in the reports:

| Class | Meaning | Publication build |
| --- | --- | --- |
| public | Undocumented public declaration or element. Equals the coverage gaps except package descriptions. | 220 |
| private unit | Undocumented declaration in a private library unit; not published. | 48 |
| private part | Undocumented declaration in a private part; not published. | 23 |
| project environment | `object directory ... not found`: the documentation build does not compile, so object directories may be absent. The count drops after a regular build. | 12 |

The coverage build adds `Market.Storage`, `Market.Collection` and
`Market.Replay`: 500 public, 48 private-unit, 25 private-part and, in a clean
checkout, 22 environment warnings. Any other diagnostic fails the check.

## Limitations

- `Market.Storage` and the SQLite backend are not published. GNATdoc 26.0.0
  omits `is abstract`, `is null` and `overriding` from rendered profiles, and
  the enhancer rejects the resulting declarations instead of guessing. An
  upstream task is proposed in the campaign document. The SQLite GPR also
  imports Sparrow through Alire.
- `Market.Replay` and `Market.Collection` are measured but not published.
  GNATdoc 26.0.0 documents every project a root imports, so publishing
  `market_replay` also publishes `Market.Collection` and `Market.Storage`, and
  the enhancer stops at `Market.Storage` (see the
  [replay probe](gnatdoc-campaign-progress.md#replay-publication-probe)).
  `Market.Replay.SQLite` and the `Market.Collection.Calendars` decoder import
  Sparrow through Alire and are deferred.
- Most package descriptions show the SPDX header (see the standard).
- Guide links point at the Markdown guides on GitHub's `main` branch, not the
  commit being documented.
- Search result text repeats each declaration and includes raw comment
  markers. This is an enhancer presentation defect; matches and links are
  correct.
- Without the `gcc` driver GNATdoc 26.0.0 still exits successfully, but it
  skips bodies ("ignore file due to missing dependencies") and fails generic
  instantiations ("internal error"). The build treats these lines as fatal.
- The site is built locally and as a CI artifact; it is not deployed.
- Coverage measures whether text is attached, not whether it is correct or
  complete.
