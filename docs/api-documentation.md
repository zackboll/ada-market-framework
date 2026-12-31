# API documentation

The Ada API reference is generated from library specifications with GNATdoc
and finished with [ada-gnatdoc-enhancer](https://github.com/zackboll/ada-gnatdoc-enhancer),
which adds package navigation, documentation search, syntax highlighting,
verified type links, light and dark themes, and an authored portal that
publishes the [component guides](#guides) with highlighted, API-linked Ada
examples. The guides include [compiled examples](#compiled-examples).
The documentation build needs no credentials, provider access, datasets or
private code, and writes only below `build/docs`. It does not build or change
the Ada libraries.

The reference for `main` is published at
<https://zackboll.github.io/ada-market-framework/> (see
[Publishing](#publishing-on-github-pages)).

How to write the comments: [documentation standard](documentation-standard.md).
Coverage and planned work: [campaign progress](gnatdoc-campaign-progress.md).

## Toolchain

| Tool | Pin | Verification |
| --- | --- | --- |
| GNATdoc | Alire `gnatdoc_bin=26.0.0` (`gnatdoc-x86_64-linux-26.0.0-1.tar.gz`) | `--version` must print `GNATdoc 26.0.0 (20260415)` and the executable's SHA-256 must match `docs/gnatdoc/toolchain.json` |
| ada-gnatdoc-enhancer | v0.1.10 wheel from the GitHub release | SHA-256 from the release's `SHA256SUMS`, installed with `pip --require-hashes --no-deps --no-index` |
| Guide renderer | `markdown-it-py` 3.0.0 and `mdurl` 0.1.2 wheels from PyPI (MIT licence), the exact versions the enhancer's `guides` extra requires | SHA-256 recorded in `toolchain.json` from PyPI, installed together with the enhancer |
| Python | 3.11 or newer, with `venv` (`python3-venv` on Debian) | the standard library only, outside the enhancer's environment |
| GNAT | the compiler used for the regular build (Debian `gnat` 14 or Alire), with the `gcc` driver on `PATH` (Debian package `gcc`) | GNATdoc locates the Ada runtime through `gcc`; nothing is compiled |

GNATdoc is not downloaded by the build. Fetch the release with Alire into a
tools directory and pass the binary in `GNATDOC`. Three published libraries
import Sparrow, so resolve it once and build under `alr exec` (see
[Documentation environment](#documentation-environment)):

```sh
mkdir -p ~/tools && cd ~/tools && alr get gnatdoc_bin=26.0.0
cd /path/to/ada-market-framework
alr -n build --stop-after=generation
export GNATDOC=$HOME/tools/gnatdoc_bin_26.0.0_<suffix>/bin/gnatdoc
alr -n exec -- make docs
```

Alire checks the archive against the community index. The build then checks
the version string and the binary digest. Another build that also reports
26.0.0 (for example a `gnatdoc` already on `PATH`) is rejected even if its
output looks identical. Only the Linux x86-64 binary is qualified; other
platforms stop with "no qualified GNATdoc binary".

`make docs-tools` downloads the enhancer and renderer wheels into
`build/docs/tools/downloads/` and installs them into a private virtual
environment there; nothing else is resolved or installed. Without network
access, set `ENHANCER_WHEEL` to a copy of the release wheel with its published
file name, and place the two renderer wheels in `build/docs/tools/downloads/`
under their published names. Every digest is checked either way; a supplied
file is never modified, and a downloaded file with a wrong digest is deleted.

## Targets

Run from the repository root. The targets that run GNATdoc (`docs`,
`docs-check`, `docs-coverage`, `docs-coverage-baseline`, `docs-source-pin`
and `docs-source-pin-adopt`) and `test-examples-storage` need the pinned
Sparrow projects: run them as `alr -n exec -- make <target>` (see
[Documentation environment](#documentation-environment)). The others do not.

| Target | Result |
| --- | --- |
| `make docs` | Builds `build/docs/site`: pristine GNATdoc output in `build/docs/native/api`, an enhanced copy, and the enhancer's own verification. Writes `build/docs/reports/build.json`. |
| `make docs-check` | Runs the tooling tests and `make docs`, then the independent checks below and a second full build into `build/docs/repro` that must be byte-identical. Writes `check.json`. |
| `make docs-coverage` | Measures documentation of the published and measured packages and compares the gaps with `docs/gnatdoc/coverage-baseline.txt`. Fails on any undocumented private-part item GNATdoc reports and on a dotted `@exception` name. Writes `coverage.json` and `coverage.md`. |
| `make docs-coverage-baseline` | Rewrites the baseline from the current measurement. Review the diff. |
| `make docs-inventory` | Classifies every tracked `.ads` and `.adb` file by `docs/gnatdoc/api-scope.json`, gives it a [documentation treatment](#documentation-treatment) and counts its declarations, or its code and comment lines. Fails if a specification or body is unclassified. Writes `inventory.json` and `inventory.md`. |
| `make docs-pages` | Copies the site that `docs-check` verified for the current commit into `build/docs/pages` and adds `publication.json`. Refuses stale or failed checks, a site that differs from the verified build, hidden files, root-absolute URLs and uncommitted changes (`PAGES_ARGS=--allow-modified` stages a local preview). |
| `make docs-live` | Compares the live site at `PAGES_URL` (default the published URL) byte for byte with `build/docs/pages/publication.json`, retrying while a deployment propagates. |
| `make docs-tokens` | For comment-only changes: compares the Ada lexical tokens of every changed `.ads`/`.adb` file with `TOKEN_BASE` (default `origin/main`), ignoring comments and layout but not string or character literals. Fails if code changed or an Ada file was added or deleted. Needs only git and Python. Writes `tokens.json`. |
| `make docs-guard` | Compares the working tree with the merge base of `HEAD` and `DOCS_BASE` (default `origin/main`) and fails on documentation regressions: gap-baseline additions other than historical admissions, unrecorded reductions of the published or measured scope, unclassified new specifications or `gpr/` projects, new or changed declarations outside the rendered scope without comments, new private-part declarations or elements without comments in any classified specification, loss of existing documentation (lexical checks), stale [source-view evidence](#source-browsing) or [guide evidence](#guides), and unclassified Markdown in `docs/`. Needs only git and Python. Writes `guard.json`. See the [documentation standard](documentation-standard.md#coverage-regression-checks-and-review). |
| `make docs-source-pin` | Writes candidate [source-view evidence](#source-browsing) with the enhancer's official utility, and the candidate [guide contract](#guides), into `build/docs/source-pin`; checks both independently and lists the files they would newly authorize or change. Writes `source-pin.json`. `SOURCE_SCHEMA=1` or `2` chooses the source-view schema. |
| `make docs-source-pin-adopt` | The same, then writes the evidence, the guide contract and their digests into `docs/gnatdoc/`. A developer runs it and the pull request is reviewed; it refuses to run in CI. |
| `make docs-browser` | Follows source navigation and reads the guides in the built site with Chromium (see [Source browsing](#source-browsing) and [Guides](#guides)). Needs `npm ci` and `npm exec -- playwright install chromium` in `web/frontend`. |
| `make docs-tools` | Checks GNATdoc and installs the enhancer and its guide renderer only. |
| `make test-docs` | Offline tests of the tooling; no GNATdoc required. |
| `make test-examples` | Builds `examples/ada/api_examples.gpr` with GNAT, runs each example twice and compares its output with `examples/ada/expected/`. See [Compiled examples](#compiled-examples). |
| `make test-examples-storage` | The same for the examples that use SQLite, and a check of the tutorials' datasets; needs Alire (`alr exec -- make test-examples-storage`). |
| `make test-getting-started`, `make test-getting-started-alire` | Build the application of the getting-started guide in a new directory outside the source tree, with GPRbuild or Alire, and compare its output. The directory is removed after success; `KEEP_APP=1` keeps it, and a failure always does. |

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

- The site holds exactly the expected files: the portal, the guide pages, the
  enhancer assets, one page per published package and one source page per
  file in the source-view evidence.
- The [guides](#guides) match their Markdown and their links name their
  destinations (`docs/gnatdoc/guide_check.py`), and each example guide's
  output fence equals its example's expected output.
- The set of package pages equals the public units of the published projects.
  No other tracked unit (private, deferred, application or test) has a page.
- Each page shows exactly the declarations of the unit's visible part and a
  generic package's formals. Package renamings, which GNATdoc does not render,
  need a comment in the source instead.
- Every local link and fragment resolves. External links go only to files of
  this repository on GitHub (`docs/gnatdoc/api-scope.json`, `guide_url_prefix`)
  that exist in the checked-out tree.
- Every search record resolves; the index digest and count match the values
  published in `api/index.html`.
- No host paths (`/home/`, `/tmp/`, `file:` URLs and the repository location) appear.
- The scope, GPR imports and enhancer configuration agree, and the
  published libraries import no other project except those that
  `publication_dependencies` records for them.
- Every GNATdoc diagnostic has a known shape (see Warnings).
- The source-view evidence matches the tree and the pristine GNATdoc output,
  and the source pages and their links are as described in
  [Source browsing](#source-browsing) (`docs/gnatdoc/source_check.py`). No
  other evidence file is left in `docs/gnatdoc/`.

## Guides

Every Markdown file directly in `docs/` is either published as a page of the
site or listed with a reason under `unpublished_guides` in
`docs/gnatdoc/api-scope.json`; `make docs-guard` and `make docs-check` fail on
any other. 88 guides are configured for publication: 53 tutorials, overviews and component
guides, and the 35 [compiled examples](#compiled-examples). The unpublished files are the
contributor documents (this page, the documentation standard and the campaign
record) and six operator guides that show screenshots, which published
guides cannot carry. The landing page (`docs/index.html`) links every guide
and every package page, and groups the guides by what a reader wants to do;
put a new guide under one of those goals. It also links the unpublished
operator guides on GitHub. The guide layout (`docs/gnatdoc/guides.css`) only
arranges the page; colours come from the enhancer theme, so guides follow the
light and dark schemes.

The enhancer renders the guides in its `authored-markdown` mode from a
contract, `docs/gnatdoc/authored.json`, whose SHA-256 is pinned in
`enhance.toml`. It lists each guide's label, page and API entry points, the
example programs, and the digest of every input: the landing page, the
layout, each guide, each example and each pristine GNATdoc page a link can
target. Ada fences are highlighted, and names in them link to the declaration
they denote where the enhancer can resolve it. Writing a guide:

- The first line is `# ` followed by the guide's label; heading levels do not
  skip.
- Link another guide as `name.md`. Link any other repository file with an
  absolute `https://github.com/zackboll/ada-market-framework/blob/main/...`
  URL. The site does not accept links to directories (`/tree/main/`): link a
  file in it. Relative paths, raw HTML, images and
  indented code blocks are rejected.
- Link a declaration of a published package with `api:` and its full name,
  for example `` [`Create`](api:Market.Bars.Create) ``. Packages, types,
  subtypes, subprograms and constants resolve; exceptions do not (campaign
  finding U11), so name the package that declares them. The link text must
  name the destination: its full name or a dot-separated suffix of it.
- Fences are `ada`, `sh`, `shell`, `text` or unlabelled. No `{{` or `}}` may
  appear anywhere, and tables cannot set column alignment.
- In an Ada fence, only qualified names of published packages, calls followed
  by `(` and type marks get links. A renaming (`package B renames ...`) is
  not followed, and any `use type P.T` clause suppresses every link in its
  fence (campaign finding U12): write such examples with full names.

| Check | What it requires |
| --- | --- |
| The enhancer, during `make docs` | The contract, its digest and every input digest; the authored Markdown rules above; each listed example appears verbatim (final newline included) in a guide; every `api:` link resolves. |
| `make docs-guard` | Every input digest matches the tree, before GNATdoc runs; every Markdown file in `docs/` is classified. A changed contract is listed for review; removing a guide or switching off highlighting or example links is a [scope reduction](#publication-boundaries). |
| `make docs-check` | Reads the pages independently (`docs/gnatdoc/guide_check.py`): each guide's single heading is its label; each highlighted block holds exactly its fence's text and only the enhancer's token markup; each example, prose and entry-point link reaches a declaration whose name the link text gives; the landing page links every guide and package page. |
| `make docs-browser` | In Chromium: the keyboard path from the landing page into a guide; every highlighted block takes focus and copies exactly its fence; every token class keeps 4.5:1 contrast in the light and dark schemes; an example link opens its declaration and Back returns; no page scrolls sideways at 375 px. |

**Refreshing the guide evidence.** Any edit to a published guide, an example,
the landing page or the layout, and any change to a published package's
pristine GNATdoc page, makes the contract stale. `alr -n exec -- make
docs-source-pin` prints the inputs, guides and entry points it would change,
and `alr -n exec -- make docs-source-pin-adopt` writes `docs/gnatdoc/authored.json` and its digest in
`enhance.toml`. Commit both and list the report
(`build/docs/reports/source-pin.json`) in the pull request. The labels,
paths and entry points of the guides are edited in the contract by hand;
adoption keeps them and recomputes only the digests.

### Tutorials and tables

Some guides quote a program in pieces or repeat facts from project files.
`make docs-check` and `make test-docs` compare them with the source:

| Guide | Check |
| --- | --- |
| `getting-started.md` | Each `ada` and `text` fence is a verbatim run of lines from a file in `examples/consumer/`. `make test-getting-started` and `make test-getting-started-alire` build that application outside the source tree and compare its output |
| `tutorial-daily.md`, `tutorial-minute.md` | Each `ada` fence is a verbatim run of lines from the tutorial's program in `examples/ada/`, and each `text` fence from its expected output, not from code |
| `library-selection.md` | The dependency table lists each supported library once, with exactly the projects that its GPR imports and the Sparrow crate it needs; every arrow in the picture is one of these imports |

In these guides a fence must have exactly the form `` ```ada ``, `` ```text ``, `` ```sh `` or
no language, and must not be empty. Commands and blocks without a language are
not compared, and neither is the order of the excerpts; a reviewer checks them.
Blocks without a language are counted: the tutorials have none and `getting-started.md`
has two (a directory layout and a pin with a commit). The datasets of the tutorials are generated by
`examples/data/generate.py`; `make test-examples-storage` fails if a file
differs from what the script writes.

### Compiled examples

Each of the 40 programs in `examples/ada/` is shown in full by one guide: 35 have
a page of their own, and five are part of a component guide. Three checks keep
each page, its program and the behavior of the program in step:

| Check | What it requires |
| --- | --- |
| The enhancer, during `make docs` | Each program listed in the contract appears as an exact Ada fence in a guide. |
| `make docs-check` | Every `examples/ada/example_*.adb` is shown by exactly one guide, as that guide's only Ada fence, and the guide's only `text` fence equals `examples/ada/expected/<name>.txt`. |
| `make test-examples`, `make test-examples-storage` | The examples compile against the public library projects (`gpr/`), with all warnings enabled. Each runs twice from the repository root, exits with status 0, writes nothing to standard error and prints exactly the expected file. The programs that use SQLite get a new database in a new owner-only temporary directory each time. |

Hosted CI runs `make test-examples` in the Debian job and both targets in the
Alire job. The five programs of `storage_example.gpr` need the Sparrow SQLite
binding, which only Alire provides, so they are not built by plain GNAT. The data are invented and
the examples use no network, credentials or downloaded datasets.

To change an example, edit the program, run `make test-examples`, update
both its expected output and the guide's Ada and `text` fences (copied
exactly), then refresh the guide evidence.

Limitations:

- Example links are lexical. The enhancer's compiler-verified links need
  Libadalang and a GNAT 16 toolchain that this build does not use, so names
  of `Market.Optimization` packages, overloaded subprograms, enumeration
  literals and names reached through `use` clauses stay unlinked.

## Publication boundaries

The scope is recorded in `docs/gnatdoc/api-scope.json`, which classifies every
GPR project as `library`, `component` or `application` and assigns a
publication state. Test drivers, doubles and example programs (their
specifications and bodies) are excluded by path.

| State | Projects | Treatment |
| --- | --- | --- |
| published | The libraries `market_framework`, `market_indicators`, `market_storage_interface`, `market_storage`, `market_collection`, `market_session_calendar`, `market_replay`, `market_replay_sqlite`, `market_strategies`, `market_reference_strategies`, `market_backtest` and `market_validation` | Public units in the site, measured by coverage. |
| measured | The library `market_optimization` (see [Limitations](#limitations)) and the internal components `market_research`, `market_alpaca_provider`, `market_alpaca_http`, `market_storage_alpaca`, `market_storage_export`, `market_sync`, `market_filesystem`, `market_data_access`, `market_analysis`, `market_http` and `market_web_private` | Measured by coverage only. |
| deferred | None since MARKET-DOC-017A | Inventory only, with the source-level checks of `make docs-guard`; their APIs would not be supported for external use. |
| excluded | Application projects and test files | Inventory only. Their service-internal specifications and main procedures carry maintainer comments (MARKET-DOC-016, MARKET-DOC-017B) that are not rendered or measured. |

Within published projects GNATdoc runs with `--generate public`, so the API
pages render visible parts only. The complete specification and body files
of the published packages, private parts included, are published as source
pages ([Source browsing](#source-browsing)); private library units, such as
`Market.Indicators.Rolling` and `Market.Validation.Training`, are not.

To publish another library: add its GPR to `docs/gnatdoc/market_api_docs.gpr`,
set it to `published` in `api-scope.json`, and add its source directory and
packages to `docs/gnatdoc/enhance.toml`. `alr -n exec -- make docs-check`
fails until the three agree. GNATdoc documents every project the root imports, so `docs.py`
excludes each one that is not published (Sparrow, `market_filesystem` and
`market_optimization`); a new import of such a project is recorded under
`publication_dependencies` in `api-scope.json`, with its importer and a
reason. Source browsing then also publishes the library's complete
specifications and bodies: review them, refresh the evidence (`alr -n
exec -- make docs-source-pin-adopt`) and describe both in the PR.

## Documentation treatment

`make docs-inventory` derives a treatment for every tracked Ada file from its
project's support class and publication state, or from the exclusion rule
that covers it; an exclusion rule decides even inside a project (the
compiled examples of `examples/ada/api_examples.gpr` are examples, not
application code). The treatment states how the file is documented and what checks it.
Counts at MARKET-DOC-CAMPAIGN-008-PREP (187 specifications, 322 bodies):

| Treatment | Specifications | Bodies | Documentation | Checked by |
| --- | --- | --- | --- | --- |
| published library API | 91 | – | API site, source pages, guides and compiled examples | `docs-check`, `docs-coverage`, `docs-guard`, `docs-browser`, `test-examples` |
| library API awaiting publication | 7 | – | Comments to the public standard, guides | `docs-coverage`, `docs-guard`; publication is blocked (see [Limitations](#limitations)) |
| measured engineering interface | 29 | – | Comments to the public standard; component guides | `docs-coverage`, `docs-guard` |
| application-internal interface | 15 | – | Maintainer comments in the specifications of the service compositions | `docs-guard` source-level checks of new and changed declarations |
| private implementation unit | 24 | – | The [internal standard](documentation-standard.md#internal-implementation-documentation) | `docs-guard` source-level checks; GNATdoc private-unit warnings, reported but not gated (22 are in measured or published projects; the web service has two) |
| implementation | – | 160 | The internal standard, where a body's reasoning is not evident; a subunit counts with its parent. The 65 bodies of published packages that are not generic are also published as source pages | Review; `docs-tokens` for annotation-only changes; source-view evidence for the 65 published bodies |
| application entry point | – | 11 | A leading comment with purpose, usage, defaults, guide and exit statuses | Review |
| test or example | 21 | 151 | Examples are compiled guides; tests need no documentation | `test-examples`, `test-examples-storage`, `test-getting-started`, the component tests |

In every row except the last, `docs-guard` also checks the private parts of
the specifications: new private declarations and added elements need
comments.

No tracked Ada source is generated: the terminal asset bodies are generated
under `build/`, and the tracked `web/demo/stub` body is ordinary source.

## Source browsing

Every published package can be read as source (MARKET-DOC-021A/B). The
package page's heading and each declaration have a **View specification**
link to the line in a static, highlighted copy of the complete `.ads` file
under `api/source/`, and subprograms with a verified implementation have a
**View body** link into the complete `.adb` file. Each source page lists its
corresponding operations in both directions, every line has a `#L<n>`
anchor, and the pages need no JavaScript. Browser Back returns to the API.

**What is published.** The enhancer's schema 2
(`public-specifications-and-bodies`) publishes the whole file, comments,
private parts and private helpers included, of each public package
specification in the published projects (91) and of each body of a package
that is not generic (65). It publishes no body of a generic package. Private
units (`Market.Indicators.Rolling`, for example) and files outside the
configured directories are never published. MARKET-DOC-021A/B and
MARKET-DOC-029 reviewed the files for publication: original Apache-2.0
framework code, with no credentials, host paths, account data or datasets.
The repository is public, so this is not a confidentiality decision, but
each later change to these files is published whole and is reviewed the same
way.

**Links.** The enhancer links only what it can establish. Types, subtypes,
constants and named subprograms link to their specification line; exceptions,
named numbers, package instantiations, generic formals and operator functions
do not. A body link needs one direct body with the same kind, name and
profile. `docs-check` compares every link with its own reading of the source
(`docs/gnatdoc/ada_names.py`). It resolves each name of the two profiles where
the profile stands: a declaration, package renaming or `use` clause counts
only after its own place, inner declarations hide outer ones, and private
parts count only where Ada lets them. A name that it cannot decide never
matches. The operations without a body link are grouped by the reason that the
source shows, and the enhancer must have recorded a matching reason.

Two lists in `api-scope.json` hold the reviewed exceptions:
`unresolved_body_links`, the operations whose published body has no link, and
`unlinked_declarations`, any type, constant or subprogram without a
specification link. An entry identifies one declaration, not only its name: a
subprogram by its kind, full name and profile with every subtype by its full
name, for example `function market.replay.initialize (input : not null access
constant market.replay.snapshot) return market.replay.session`. A missing,
stale or repeated entry fails `docs-check`, which prints the identity, so a
link cannot disappear unreviewed even if another overload gains one. Update a
list only after reviewing the difference:

| Category | Operations |
| --- | --- |
| generic package without a published body | 148 |
| unsupported or unresolved profile | 46 |
| abstract declaration | 23 |
| null procedure as body | 2 |
| renaming | 1 |
| null or specification-only declaration, package without a body | 0 |

The 46 unresolved profiles mostly have class-wide or anonymous access
parameters, or name a type through a parent's declarations or a type of the
unpublished `Market.Optimization`. Neither tool
guesses a destination; the bodies are on the linked body page. The enhancer does
not link a body that is a null procedure or an expression function. Its reason
counts only where `docs-check` finds that form in the one matching body.

**Evidence.** The enhancer publishes source only against reviewed input
evidence: `docs/gnatdoc/source-native-bodies.json` lists the SHA-256 of
every pristine GNATdoc file and of every eligible specification and body,
and `docs/gnatdoc/enhance.toml` pins the SHA-256 of that file. Any change to
a published file, or to GNATdoc's output for a published package (a comment
in a visible part, for example), makes the evidence stale:

| Check | Detects | Needs |
| --- | --- | --- |
| `make docs-guard` | A published specification or body whose digest differs from the evidence; an eligible file missing from it, or a listed file no longer eligible; evidence that the configuration does not pin. Lists changed evidence, with the newly authorized and changed files, for independent review. Disabling source browsing or returning to schema 1 is a [scope reduction](#publication-boundaries). | Python and Git |
| `make docs` | The same, and pristine GNATdoc output that differs from the evidence (named by package), before the enhancer runs. The enhancer refuses the same inputs. | GNATdoc |
| `make docs-check` | The above, then reads the published pages independently (`docs/gnatdoc/source_check.py`): exactly one page per listed file, page text identical to the file, anchors `L1` to the last line, each specification link on the line where the repository's scanner finds the declaration shown under that heading (so overloads cannot be swapped), each body link on the only body with that kind, name and resolved profile, source-page navigation limited to verified pairs, and one return link from each source page to its package page. Lists unlinked declarations and operations in `check.json`. | GNATdoc |
| `make docs-browser` | In Chromium: the journey from the API frame to the specification, the body and back; every source link reaches its line; page text equals the file; anchors work without JavaScript; search still works; nothing leaves loopback. | Node.js and Playwright from `web/frontend` |

**Refreshing the evidence.** After reviewing the changed files:

```sh
alr -n build --stop-after=generation         # once: gets the pinned Sparrow projects
alr -n exec -- make docs-source-pin          # candidate in build/docs/source-pin, with what it changes
alr -n exec -- make docs-source-pin-adopt    # writes the evidence and its digest into the tree
git add docs/gnatdoc/source-native-bodies.json docs/gnatdoc/enhance.toml
```

`docs-source-pin` builds fresh pristine GNATdoc output and runs the
enhancer's own `pin_source_view.py`, which v0.1.10 ships only in its source
distribution (pinned with the wheel in `toolchain.json`; the archive and the
script are digest-checked). It then recomputes every entry independently and
refuses a candidate that disagrees, and prints the specifications, bodies
and GNATdoc files it would newly authorize or change. Adoption is a
developer action in a pull request: it refuses to run in CI, and neither the
build nor publication ever writes evidence. The reviewer checks that every
listed file may be published whole and that the pull request shows the
report (`build/docs/reports/source-pin.json`). `SOURCE_SCHEMA=1` writes
specification-only evidence to `docs/gnatdoc/source-native.json`; switching
schemas is a scope decision for the owner.

## Warnings

GNATdoc runs with `--warnings`. Warnings are recorded, never suppressed, and
classified in the reports:

| Class | Meaning | Publication build |
| --- | --- | --- |
| public | Undocumented public declaration or element. Equals the coverage gaps except package descriptions. | 0 |
| private unit | Undocumented declaration in a private library unit; not published. | 0 |
| private part | Undocumented declaration in a private part, shown on the source page. Any such warning fails `docs-coverage`. | 0 |
| project environment | `object directory ... not found`: the documentation build does not compile, so object directories may be absent. The count varies with the host. | varies |
| package renaming (not rendered) | GNATdoc's `<PackageRenamingDecl ...>` trace for a declared package renaming (see [Documentation environment](#documentation-environment)). | 13 |

The coverage build measures all published and measured packages (127 at
MARKET-DOC-CAMPAIGN-006-R3): 0 public, 0 private-unit, 0 private-part and 27
package-renaming lines, plus environment warnings that depend on which object
directories exist. GNATdoc does not warn about undocumented private types and
subtypes, so a zero private-part count does not prove that every private
declaration is commented (see the
[documentation standard](documentation-standard.md)).
Any other diagnostic fails the check.

## Documentation environment

`make docs` builds `docs/gnatdoc/market_api_docs.gpr` and `make docs-coverage`
measures `docs/gnatdoc/market_api_coverage.gpr`. The published libraries
`market_storage`, `market_replay_sqlite` and `market_session_calendar`, and
most measured components, import the Sparrow 1.0.0 SQLite, JSON and HTTP
bindings that `alire.toml` pins, directly or through other projects, so both
run in the crate's Alire environment. From the repository root:

```sh
alr -n build --stop-after=generation   # once: fetch Sparrow, generate its configuration projects
alr -n exec -- make docs-check
alr -n exec -- make docs-coverage
```

The first command compiles nothing and writes only the ignored `alire/`
directory. It uses the Alire toolchain already selected; on a host that has
only the Debian GNAT, run `alr -n settings --global --set
toolchain.assistant false` first so that Alire uses that compiler instead of
downloading one, as the workflow does. Alire also needs the system SQLite,
curl and OpenSSL development packages that `alire.toml` depends on.

`docs.py` follows the `with` clauses of the root project (beside each project
file, then on `GPR_PROJECT_PATH`) and passes every project in that closure
that the build must not show to GNATdoc's
`Documentation'Excluded_Project_Files` through
`MARKET_DOCS_EXCLUDED_PROJECTS`. GNATdoc then renders exactly the published
or measured packages; `build.json` and `coverage.json` list the excluded
projects. Without Sparrow on `GPR_PROJECT_PATH`, the build stops and names
the imports it cannot resolve. Sparrow is never documented or published.

`publication_dependencies` in `api-scope.json` records the only projects
outside the published libraries that they may import, external or internal,
each with its importers and a reason. `make test-docs` and `make docs-check`
fail on any other import, also of a recorded project by another library, and
on a record that is not needed. `make test-docs` and `make docs-guard` need
neither Alire nor Sparrow.

GNATdoc 26.0.0 prints `<PackageRenamingDecl [...]>` for each package
renaming and renders nothing for it. Coverage accepts that line only for a
renaming declared in a measured package, leaves package renamings out of the
comparison of rendered and visible declarations, and requires a comment
above each one instead.

## Publishing on GitHub Pages

The "API documentation" workflow publishes the reference for `main` only:

1. The `gnatdoc` job runs `make docs-guard`, resolves Sparrow (`alr -n build
   --stop-after=generation`), and runs `make docs-check` and
   `make docs-coverage` under `alr -n exec`, then `make docs-inventory` and `make docs-pages`
   for every push and pull request, so pull requests also check the staging
   rules. A pull
   request run checks out the merge of the pull request into its base branch
   and guards against that base; a push to `main` guards against the
   previous `main`, and other pushes against their fork point from `main`.
   Only for a push to `main` does it upload `build/docs/pages` as the Pages
   artifact.
2. The `browser` job (read-only) downloads the site that run verified and
   runs `make docs-browser` in Chromium, for every push and pull request.
3. The `deploy` job deploys the artifact after both jobs succeed. It is the only
   job with `pages: write` and `id-token: write`, it runs only for pushes to
   `main`, and the `github-pages` environment accepts only `main`. Pull
   requests never deploy.
4. The `verify-live` job (read-only) fetches every published file, the site
   root and a direct package link (`api/index.html?package=Market`) and
   compares them byte for byte with this run's `publication.json`. It retries
   for up to 15 minutes while the deployment propagates, then uploads its
   result as the `live-publication` artifact.

Published files are exactly the verified site (346 files at
MARKET-DOC-CAMPAIGN-007, 156 of them source pages) plus `publication.json`. It records the source
commit and tree, the workflow run, the GNATdoc and enhancer pins, and the
SHA-256 of every file, source pages included, so `verify-live` compares them
too; the GitHub deployment also records the commit. Reports, logs, native
GNATdoc output, the evidence and any source file outside the evidence are not
published. The site uses only relative links, so it works
under the `/ada-market-framework/` path; `make docs-pages` rejects
root-absolute URLs. To preview that path locally, serve a directory that
contains the staged site as `ada-market-framework/`:

```sh
alr -n exec -- make docs-check docs-pages PAGES_ARGS=--allow-modified
mkdir -p /tmp/pages && cp -r build/docs/pages /tmp/pages/ada-market-framework
python3 -m http.server --bind 127.0.0.1 8000 -d /tmp/pages
# open http://127.0.0.1:8000/ada-market-framework/
```

The repository's Pages source must be "GitHub Actions" (Settings → Pages →
Build and deployment → Source). A concurrent push to `main` does not cancel a
publication that has started; the newer run deploys after it.

## Limitations

- `gpr/market_optimization.gpr` (`Market.Optimization`, `.Sweeps`,
  `.Intraday_Sweeps`, `.Analysis`, `.Intraday_Analysis` and the two
  `.From_Sweeps` packages) is a supported library that is measured but not
  published. ada-gnatdoc-enhancer 0.1.10 takes the private generic package
  `Market.Optimization.Selection_Order` for a public one and stops with
  `public package inventory mismatch` (finding [U13](tasks/ENHANCER-U13.md)).
  0.1.11 does the same. GNATdoc renders the library correctly.
  `Market.Validation`, which imports it, is published without links into it.
  A new release is tested with the
  [acceptance matrix](tasks/ENHANCER-ACCEPTANCE.md) before it replaces the pin.
- The research components, the Alpaca provider and HTTPS transport,
  synchronization, the two storage importers, local data access, the HTTP
  server, the filesystem policy and the indicator analysis are internal
  components of the collectors, the storage command, the local market-data
  service and the server executables, not a supported API. They are measured
  but not published.
- GNATdoc 26.0.0 does not render package renamings, such as the four in
  `Research_Config`, `Alpaca.JSON.J`, `Market.Data_Access.Protocol.J` and
  the two in `Alpaca.Sync`; their
  comments are checked lexically, not as rendered text.
- Links from a guide to repository files that are not published (sources,
  task records, unpublished guides) point at GitHub's `main` branch, not the
  commit being documented (`publication.json` names that commit). The links
  are written in the committed sources, and a commit cannot name itself in
  its own files; rewriting the links after the build would publish a site
  that differs from the verified one. Revision-pinned links need enhancer
  support (campaign finding U6).
- Search result text repeats each declaration and includes raw comment
  markers. This is an enhancer presentation defect; matches and links are
  correct.
- Search finds packages, types, subtypes and subprograms, but not
  exceptions, constants or generic instances (campaign finding U7); their
  package pages document them.
- Without the `gcc` driver GNATdoc 26.0.0 still exits successfully, but it
  skips bodies ("ignore file due to missing dependencies") and fails generic
  instantiations ("internal error"). The build treats these lines as fatal.
- Only `main` is published, and only its latest build; older revisions are
  not kept. Pull requests can download the `api-documentation` artifact.
- Coverage measures whether text is attached, not whether it is correct or
  complete. Outside the measured packages, and in private parts everywhere,
  `make docs-guard` checks only that new and changed declarations have
  comments, lexically.
- Source browsing links only what the enhancer establishes. Exceptions, named
  numbers, package instantiations, generic formals and the two `"="` functions
  (finding [U14](tasks/ENHANCER-U14.md)) have no specification link, and generic packages have
  no body page. The constant `Market.Validation.Statistics.No_Origin` has no
  specification link either. `make docs-check` lists every omission in `check.json`.
- The independent link checks are lexical: a body link must reach the only
  body in the file with the same kind, name and profile, which the
  compiled functional builds make unambiguous. They are not an Ada compiler.
- The enhancer fails closed if it cannot establish a published body's unit
  boundary. A body with such syntax stops the build; the remedy is an
  enhancer release or an owner-approved return to schema 1, recorded as a
  scope reduction.
- Every change to a published file needs refreshed, reviewed evidence in the
  same pull request; CI does not refresh it.
- A pull request's checks ran on its merge with the base branch as it was
  when the run started. If the base branch moves before merging, the merged
  result has not been checked unless the checks are rerun.
