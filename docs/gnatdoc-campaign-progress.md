# GNATdoc documentation campaign

Long-running work to document the public Ada API, run in parallel with feature
development. Tooling and targets: [API documentation](api-documentation.md).
Rules for comments: [documentation standard](documentation-standard.md).

## Progress

| Task | Scope | Status |
| --- | --- | --- |
| MARKET-DOC-001 | Tooling, portal, standard, inventory, coverage baseline, regression check; reconciled with REPLAY-001 (R1) | Ready for independent review |
| DOC-002 | `Market`, `Market.Bars`, `Market.Fixtures` | Proposed |
| DOC-003 | `Market.Indicators` and its six public children | Proposed |
| DOC-004 | Upstream enhancer fixes (U1–U3 below) | Proposed (ada-gnatdoc-enhancer) |
| DOC-005 | Publish and document `Market.Storage` | Blocked by DOC-004 (U1) |
| DOC-006 | Specification source browsing and pin ownership | Proposed |
| DOC-007 | Support decisions for deferred components | Proposed |
| DOC-010 | Publish and document `Market.Replay`, `Market.Collection`, `Market.Replay.SQLite` and `Market.Collection.Calendars` | Blocked by DOC-004 (U1); the deferred two also need Sparrow in the documentation build |
| DOC-008 | Compiler-verified examples in comments | Proposed |
| DOC-009 | Hosted, versioned publication | Proposed |

Update this table and the coverage section when a task merges. Coverage
numbers come from `make docs-coverage` (`build/docs/reports/coverage.md`).

## Baseline (MARKET-DOC-001, reconciled in R1)

First measured on `origin/main` commit
`26d7045e1017eee3dac5265c09526d5883b0ba76`, tree
`08cc10d2e7c8a02bb5a5df2f463b5f27cfcd1982`. MARKET-DOC-001R1 merged
`origin/main` commit `563261039a4bd658e90d540c575896253240e525`, tree
`632a18a5e78b7682bb5d6232a03da71bdfa9e22e` (REPLAY-001), and the figures
below describe that tree. Tools: GNATdoc `26.0.0 (20260415)` and
ada-gnatdoc-enhancer 0.1.9. The baseline adds documentation tooling only; no
Ada source changed.

**BACKTEST-001:** `Market.Backtest` enters measured coverage with no accepted
gaps. Its imported strategy and storage projects still prevent publication
under DOC-004 (U1). The new `Market.Replay` metadata and
`Market.Strategies.Runner` overload are also measured with no new gaps. The
historical baseline and publication configuration are unchanged.

### Inventory

`make docs-inventory` classifies all 66 tracked specifications
(`docs/gnatdoc/api-scope.json`); none is unclassified. Declaration counts are
lexical counts of visible parts (`docs/gnatdoc/ada_specs.py`), cross-checked
against GNATdoc for the measured packages.

| Class | Projects | Public units | Private units | Visible declarations |
| --- | --- | --- | --- | --- |
| Library, published | `market_framework`, `market_indicators` | 10 | 2 | 83 public (15 in private units) |
| Library, measured | `market_storage_interface`, `market_collection`, `market_replay` | 3 | 0 | 97 |
| Library, deferred | `market_storage` (SQLite), `market_replay_sqlite`, `market_session_calendar` | 3 | 3 | 21 public (19 in private units) |
| Component, deferred | filesystem, analysis, Alpaca provider and HTTPS, storage import/export, sync, data access, HTTP service | 23 | 9 | 161 public (46 in private units) |
| Application, excluded | history server, collection terminal, data service and others | 9 | 0 | 70 |
| Test file, excluded | `Alpaca.Test_Transport`, `Indicator_Fixtures`, `Probe_Routes`, `Replay_Test_Data` | 4 | 0 | 38 |

**Supported public API.** The README and architecture guide present
`market_framework` and `market_indicators` as importable libraries; both
build standalone without provider, network or persistence dependencies.
`Market.Storage` is the documented backend-independent contract
(`docs/storage.md`). The SQLite backend is a reusable library but depends on
Sparrow through Alire. Component guides describe their packages as building
blocks of this repository's services; whether any is supported for external
callers is left to DOC-007. Applications and test files are not APIs.

**Replay (R1).** `docs/replay.md` tells consumers to import
`market_replay.gpr` and use `Market.Replay` as a standalone library, and
`market_replay_sqlite.gpr` for `Market.Replay.SQLite`; `alire.toml` exports
both. Both are libraries. `Market.Replay`'s public profiles take
`Market.Collection` `Date`, `Timestamp` and `Session_Calendar` values that
the consumer supplies, and the guide names `Market.Collection.Calendars`
`Decode` and `Read_Private` as calendar sources. REPLAY-001 also added
`market_session_calendar.gpr` to `alire.toml`. `market_collection` and
`market_session_calendar` were deferred components; they are now libraries
for that reason. The replay test projects (`replay/tests/replay_tests.gpr`,
`replay/tests/sqlite/replay_sqlite_tests.gpr`) are not APIs; their only
specification, `Replay_Test_Data`, is excluded by the test-file rule.
Publication is deferred for all four libraries
([probe](#replay-publication-probe), DOC-010): `Market.Replay` and
`Market.Collection` are measured instead. `Market.Replay.SQLite` and
`Market.Collection.Calendars` import Sparrow through Alire, which the
documentation job does not fetch, so they are inventoried only.

**Private and implementation-only units** (14 `private package` units):
`Market.Indicators.Rolling`, `Market.Indicators.Smoothing`, the three
`Market.Storage.SQLite` children, `Market.Filesystem.Native`, two Alpaca HTTPS
children, and five `Market.Web` units plus `Market.Web.Assets` (`web/demo`).
Specifications with private parts: 22.

**Generated code and third-party sources.** No tracked Ada file is
generated. Alire dependencies (Sparrow JSON, HTTP and SQLite; libcurl) live
outside the tree and are not imported by the documentation projects. `web/demo/stub` and the test doubles
are classified as part of the component or as excluded tests.

**Dependencies and groupings.** `Market.Indicators` depends only on
`Market.Bars`; `Market.Storage` depends on `Market.Bars` and
`Market.Fixtures`. `Market.Replay` depends on `Market.Bars`,
`Market.Collection`, `Market.Fixtures` and `Market.Storage`;
`Market.Collection` on `Market.Storage`. The portal groups packages by
library project, and the architecture page maps guides to packages.

### Coverage by package

A cell is *documented / total*. A declaration counts as documented when GNATdoc
renders a description for it. Elements count only with their own text (an
`@param`, `@return` or attached component or literal comment). *Description*
is the package description state.

| Package | Description | Types | Constants | Exceptions | Subprograms | Instantiations | Parameters | Return values | Components | Literals |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `Market` | license-header | – | – | – | – | – | – | – | – | – |
| `Market.Bars` | shared-with-declaration | 2/6 | 0/1 | 0/1 | 2/21 | – | 0/30 | 0/19 | – | 0/9 |
| `Market.Fixtures` | license-header | 0/1 | – | 0/1 | 2/3 | 0/1 | 0/7 | 0/2 | 0/7 | – |
| `Market.Indicators` | shared-with-declaration | 1/4 | 0/1 | 0/4 | – | – | – | – | 0/3 | – |
| `Market.Indicators.ATR` | license-header | 0/1 | – | – | 0/5 | – | 0/7 | 0/2 | – | – |
| `Market.Indicators.Bollinger` | license-header | 0/2 | – | – | 0/5 | – | 0/8 | 0/2 | 0/6 | – |
| `Market.Indicators.EMA` | license-header | 0/1 | – | – | 0/5 | – | 0/7 | 0/2 | – | – |
| `Market.Indicators.MACD` | license-header | 0/2 | – | – | 1/6 | – | 0/10 | 0/3 | 0/3 | – |
| `Market.Indicators.RSI` | license-header | 0/1 | – | – | 0/5 | – | 0/7 | 0/2 | – | – |
| `Market.Indicators.SMA` | license-header | 0/1 | – | – | 0/5 | – | 0/7 | 0/2 | – | – |
| `Market.Collection` (measured) | license-header | 0/9 | 0/4 | 0/2 | 3/12 | 0/4 | 0/34 | 0/12 | 2/19 | – |
| `Market.Replay` (measured) | license-header | 0/9 | 0/3 | 0/8 | 6/12 | – | 0/21 | 0/9 | 0/15 | 0/4 |
| `Market.Storage` (measured) | license-header | 1/13 | – | 0/6 | 5/15 | – | 0/51 | 0/4 | 5/31 | 0/5 |
| **Total** | 0/13 present | 4/50 | 0/9 | 0/22 | 19/94 | 0/5 | 0/189 | 0/59 | 7/84 | 0/18 |

Types include subtypes. Summary:

| Scope | Package descriptions | Declarations | Elements | Accepted gaps |
| --- | --- | --- | --- | --- |
| Published (10 packages) | 0/10 | 8/83 | 0/145 | 230 |
| `Market.Storage` | 0/1 | 6/34 | 5/91 | 115 |
| `Market.Collection` (R1) | 0/1 | 3/31 | 2/65 | 92 |
| `Market.Replay` (R1) | 0/1 | 6/32 | 0/49 | 76 |
| Total | 0/13 | 23/180 | 7/350 | 513 |

GNATdoc's public "not documented" warnings (220 published, 500 in the
coverage build) equal the gaps minus package descriptions; `make
docs-coverage` checks this equality, and that GNATdoc renders exactly the
lexically visible declarations of each package.

### Reconciliation with REPLAY-001 (R1)

REPLAY-001 changed no specification in the previously measured scope
(`src`, `indicators/src`, `storage/interface`). After the merge the
measurement of the 11 original packages was unchanged: all 345 baseline
entries were still gaps and there were no others. The baseline was not
regenerated. The only additions are the existing gaps of the two packages
that entered the measured scope, added in one change that leaves every other
line untouched: 92 for `Market.Collection` and 76 for `Market.Replay`. Of the
`Market.Collection` entries, 87 belong to declarations that predate
REPLAY-001. The other 5 belong to its new functions: `Session_Count` has no
documentation, and `Exact_Byte_Digest` has a description but no parameter or
return-value text. These additions are submitted for reviewer approval as the
standard requires.

REPLAY-001's specification changes in deferred projects are inventoried
only: `Market.Replay.SQLite.Capture` (one subprogram) and the new
`Market.Storage.SQLite.With_Read_Snapshot` both have a leading comment, but
neither is rendered by GNATdoc here.

### Presence versus meaningful documentation

Coverage records presence only. The 14 attached descriptions were reviewed
against the code and the standard:

| Assessment | Declarations |
| --- | --- |
| Behavioral, specific to the declaration | `Bars.Bar`, `Bars.Price`, `Bars.Parse_CSV_Row`, `Fixtures.Load`, `Fixtures.Parse`, `Storage.Availability`, `Storage.Bounded_Reader`, `Storage.Import_Dataset`, `Storage.Query` |
| Behavioral, but a group comment GNATdoc attaches to one declaration only | `Bars.Validate_Symbol` (rules for timestamps, prices, volume and high/low that apply to `Validate_Timestamp` and `Create`); `Storage.List_Series` (two overloads: cursor rules shared with `List_Symbols`, callback rules shared by every callback operation); `MACD.Is_Ready` (also describes `Signal_Ready`) |
| Partial | `Indicators.Value` (states that values are approximate; precision is documented only in `docs/indicators.md`) |

R1 reviewed the 9 descriptions and 2 component comments in `Market.Replay`
and `Market.Collection` against `replay/src/market-replay.adb`,
`docs/replay.md` and the planner:

| Assessment | Declarations |
| --- | --- |
| Behavioral, specific to the declaration | `Replay.Advance`, `Replay.Key_At`, `Collection.Build`, `Collection.Exact_Byte_Digest`, components `First` and `Last` of `Collection.Window` (one same-line comment) |
| Behavioral, but a group comment GNATdoc attaches to one declaration only | `Replay.Initialize` (snapshot lifetime, plus the serialization rule for every session and batch operation) |
| Partial | `Replay.Admit` (mostly the `Read` callback contract; the exceptions the body raises, `Invalid_Request`, `Invalid_Observation`, `Limit_Exceeded`, `Incomplete_Coverage` and `Already_Admitted`, are not named); `Replay.Digest` (no encoding, which `docs/replay.md` specifies, and no `Not_Admitted`); `Replay.Observation` (does not name `Absent_Observation`); `Collection.Create_Calendar` (states the calendar's label and time-zone semantics; validation and `Session_Limit` are not described) |

`Market.Replay.SQLite` (deferred) has a single comment directly after
`package ... is`, above `Capture`; by the attribution rules below, GNATdoc
would use it both as the package description and as `Capture`'s description.

No package has a real description. `Market.Storage`, `Market.Collection`,
`Market.Replay` and eight of the published packages show the SPDX header;
`Market.Bars` and
`Market.Indicators` show their first declaration's comment.
`Market.Indicators` also has an unattached lifecycle and concurrency comment
at the end of its visible part, which is not published. Much of the missing
behavioral content already exists in tested form in `docs/indicators.md`,
`docs/storage.md` and the README's CSV contract; the follow-on tasks move it
to the specifications.

### GNATdoc attribution findings

Probed with GNATdoc 26.0.0, `--style leading` (minimal packages, no
repository code). These are the basis of the placement rules in the
standard.

- A comment after `package Name is` becomes the package description. When it
  directly precedes the first declaration, it also documents that declaration
  (the `Market.Bars`/`Market.Indicators` case).
- Without it, the comment immediately before `package` is used, and otherwise
  the file's first comment (the SPDX header).
- A leading comment documents only the next declaration.
- Comments immediately above enumeration literals and record components, and
  same-line comments after components, document them.
- `@param`, `@return` and `@exception` render as Parameters, Return Value and
  Raised exceptions.
- A comment followed by `private` is not published.
- With the trailing and `gnat` styles, the leading comment on `Market.Bars.Bar`
  was not attached; the repository uses leading style.

## Regression strategy

New public API must be documented; the existing backlog may be paid down
gradually:

1. `docs/gnatdoc/coverage-baseline.txt` lists the 513 accepted gaps (345
   from MARKET-DOC-001; 168 added in R1 when `Market.Collection` and
   `Market.Replay` entered the measured scope), one per
   line, identified by package, declaration and element. Identities use
   normalized subprogram profiles instead of line numbers, so unrelated edits
   do not disturb them and overloads stay distinct.
2. `make docs-coverage` (run by the "API documentation" workflow) fails on a
   new gap, such as a new undocumented public declaration or parameter, or
   a changed profile of an undocumented subprogram. It also fails on a stale
   entry, so the baseline only shrinks as documentation is added.
3. Adding an entry is visible in the diff and needs a reason accepted in
   review. A newly measured package's existing gaps are added in one change
   that touches no other line; `make docs-coverage-baseline` prints the
   additions by package.
4. Scope changes (new packages, new projects, a newly published project) fail
   `make docs-check` or `make docs-inventory` until `api-scope.json`, the GPRs
   and `enhance.toml` agree. A library that is not published must record the
   limitation that blocks it. REPLAY-001's new specifications failed
   `make docs-inventory` until R1 classified them.

Feature work in deferred components or applications is not affected. Feature
developers without GNATdoc rely on CI; `make test-docs` needs only Python.

## Upstream enhancer findings (DOC-004)

Proposed as a separate task in
[ada-gnatdoc-enhancer](https://github.com/zackboll/ada-gnatdoc-enhancer).
No consumer workaround is used: the affected packages are simply not
published. Each case needs only GNATdoc 26.0.0, the enhancer 0.1.9 wheel and
a project `Repro` with `src/repro.ads`, built with
`gnatdoc -P repro.gpr --backend html --generate public --style leading -O site/api`
and `gnatdoc-enhancer enhance --config docs/gnatdoc-enhance.toml --source-root . --site site`
(configuration: one package, leading style, packages navigation).

**U1: abstract, null and overriding subprograms are rejected.**

```ada
package Repro is
   type Store is limited interface;
   procedure Open (Item : in out Store) is abstract;
end Repro;
```

GNATdoc renders `procedure Open (Item : in out Store)` and the enhancer exits 2
with `native declaration profile unmatched or swapped: Repro.Open at 3;
requires unique exact or supported source-verified profile
(unsupported/ambiguous projection rejected)`. The same happens with `is null`,
and with `overriding procedure Open (Item : in out Child);` (reported at the
overriding declaration). GNATdoc omits the suffix or indicator, which the
enhancer's supported projections do not cover. Proposal: add source-verified
projections for `is abstract`, `is null` and `[not] overriding`, with tests
for overloads that differ only in those markers. Blocks `Market.Storage` and
the SQLite backend, and through project imports `Market.Collection` and
`Market.Replay` (below).

**U2: search records repeat the declaration.** With

```ada
package Repro is

   --  Starts the counter.
   procedure Start (Count : Natural);

end Repro;
```

and `[search] mode = "documentation"`, `verify` succeeds, but the record text
is `procedure Start (Count : Natural); -- Starts the counter. procedure Start
(Count : Natural);`. The rendered description is `Starts the counter.`.
In this repository, 67 of 85 records repeat their declaration. Matches and
links are correct. Proposal: build record text from the rendered signature and
rendered description.

**U3: tagged types in the native index.** For `type Base is tagged null
record;` GNATdoc 26.0.0 lists `Repro.Base` under "Tagged Types" in `index.html`
with a link to a page it does not generate. The enhancer stops with `missing
local target` (correct fail-closed behavior). This is a GNATdoc output defect.
Proposal: the enhancer recognizes this exact native shape and renders the
entry without a link, or links the type's declaration on its package page if
it can be verified, never a fabricated page. Current published packages have
no tagged types; `Market.Storage.SQLite.Connection` is tagged and would likely
be affected (not verified).

### Replay publication probe

R1 tested whether `Market.Replay` could be published. A probe aggregate
outside the repository imported `market_framework`, `market_indicators` and
`market_replay`; the enhancer configuration, which must be under the source
root, was placed in the ignored `build/docs`. GNATdoc 26.0.0 (same arguments
as `make docs`) exited 0 with
no fatal lines and generated 13 package pages: the published ten plus
`Market.Collection`, `Market.Replay` and `Market.Storage`, because GNATdoc
documents every imported project. The pinned enhancer, configured with all
13 packages, failed with `native declaration profile unmatched or swapped:
Market.Storage.Open at 16` (U1). It checks packages in source-directory order,
so every `Market.Replay` and `Market.Collection` declaration passed the
profile check first. Later enhancer stages (type links, search, verification)
were not reached, so further blockers are not ruled out. Leaving
`Market.Storage` out of the configuration failed with `unrecognized or
duplicated native package: Market.Storage`. Nothing was published and no
tracked file changed. `Market.Replay`'s own visible part has no abstract,
null or overriding declaration; its `Finalize` override is in the private part.

## Follow-on tasks

Each documentation task changes comments only. It does not change behavior or
signatures, uses this standard, removes its resolved lines from the baseline,
and records evidence for new claims in the PR.

- **DOC-002, core packages.** `Market`, `Market.Bars`, `Market.Fixtures`:
  package descriptions; `Price`/`Volume` units and decimal grid;
  timestamp format and UTC; symbol rules; `Invalid_Bar` conditions;
  per-operation validation rules (replacing the `Validate_Symbol` group
  comment); CSV contract from the README.
- **DOC-003, indicators.** Package description and lifecycle/concurrency from
  the unattached comment; `Value` precision; `Sample`; each exception; for each
  indicator the formula, warm-up and readiness, reset behavior and numerical
  limits, using `docs/indicators.md` and the indicator tests as evidence.
- **DOC-004, enhancer.** U1–U3 above, in ada-gnatdoc-enhancer, then adopt the
  release here (re-verify checksums and update `toolchain.json`).
- **DOC-005, storage contract.** Publish `Market.Storage` and document
  atomicity, snapshots, cursor semantics, bounds and exceptions from
  `docs/storage.md` and the storage tests.
- **DOC-006, source browsing.** Enable schema 1 (specifications) with a
  committed pin. Decide who refreshes the pin when a published specification
  changes, and how CI reports a stale pin without blocking unrelated work.
- **DOC-007, deferred components.** Decide which components become supported
  APIs (filesystem, data access, SQLite with Sparrow available to the
  documentation build), then publish them through `api-scope.json`.
- **DOC-008, examples.** Compile examples found in comments, or require them
  to be verbatim from compiled example programs, and enforce it in
  `docs-check`.
- **DOC-009, publication.** Host the site (for example GitHub Pages from
  `main`) and link guides to the documented commit rather than `main`.
- **DOC-010, replay.** After DOC-004 (U1) is released, publish
  `market_collection` and `market_replay` together with `Market.Storage` and
  rerun the probe through verification. Document from `docs/replay.md`,
  `docs/incremental-collection.md` and the replay tests: admission and its
  exceptions, the release clock and phases, slot order, batch ownership,
  lifetime and serialization per operation, digest encoding, and bounds.
  `Market.Replay.SQLite` and `Market.Collection.Calendars` additionally need
  Sparrow (SQLite and JSON) in the documentation job.

## Outstanding limitations

- GNATdoc is qualified for Linux x86-64 only, and only as the Alire release
  binary. The `gnatdoc` found on a developer `PATH` may be a different build.
- Search works only over HTTP(S) on loopback or a host.
- Warnings about absent object directories depend on whether the libraries
  were built first; counts in reports vary accordingly.
- Inventory counts are lexical. They agree with GNATdoc for the measured
  packages; deferred projects have not been rendered.
