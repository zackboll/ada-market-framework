# MARKET-DOC-020R1 — Final audit refresh after VALIDATION-001 and 002

Refreshes the [MARKET-DOC-020](MARKET-DOC-020.md) audit on `main`
`8ff2e936479c5e8e82ae1202d5a414790ef3d2f2`. That revision has the
consolidated CAMPAIGN-003 work (#52, `26c9e05`), VALIDATION-001 (#53,
walk-forward validation, `b1de501`) and VALIDATION-002 (#54, cost
sensitivity, `8ff2e93`). The task documents the validation internals that
those features left undocumented and recounts every figure. Only comments
changed: `make docs-tokens` against `8ff2e93` reports that every
non-comment Ada token is unchanged. Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-campaign-004).

## Why `main` was red

#52 added the private-part check to `make docs-guard` and merged at 01:16
UTC. #54 merged three minutes later. Its own checks had run before #52 was
on `main`, so they used the old guard. The push to `main` then ran the new
guard against `26c9e05`, which failed (run 49190915780) on 11 uncommented
private declarations (28 messages). The deploy was skipped, so the live
site still shows `26c9e05`. Replaying both merges through the current
guard, each against its first parent, gives:

| Merge | Rejected private declarations | Messages |
| --- | --- | --- |
| VALIDATION-001 (`b1de501` against `14e7fe6`) | `Walk_Forward.Reports` and `Result` (with `Data` and `Digest`) | 4 |
| VALIDATION-002 (`8ff2e93` against `26c9e05`) | `Sensitivity.Trim` and `Frame`; in `Scenarios`, `Labels`, `Scenario`, `Rows` and `Scenario_Set`; in `Runs`, `Rows`, `Result`, `Baseline_Pointer`, `Walk_Result` and `Finalize` | 28 |

This change comments all 13. `make docs-guard` passes against `26c9e05`
(21 declarations checked at source level) and against `14e7fe6`, the base
before both features (24). The next push to `main` compares with `8ff2e93`
and deploys again. MARKET-DOC-023 recommends merge settings that prevent
this race.

## Validation internals documented

Each comment was written from a reading of the body.

**`Market.Validation.Walk_Forward` (specification).**

- **`Result`.** Only the run functions create a result, which has unknown
  discriminants. It is assembled inside an extended return, so a failing
  fold never leaves a partial result. `Data` holds one report per fold,
  where index I is fold ordinal I; `Fold_At` and the sensitivity walks
  rely on this. `Digest` hashes the plan configuration, the fold count and
  each fold identity in order.
- **`Reports`.**

**`Market.Validation.Walk_Forward` (body): deferred.** The body was
reviewed. Its invariants are:

- preflight completes before any factory runs;
- folds run sequentially;
- the result is published whole;
- the testing slice is created only after selection.

They are not annotated here, because VALIDATION-003 (#55, open while this
task was prepared) moves the training, ranking and selection-evidence code
of this body into a new `Market.Validation.Training` package. A trial merge
of #55's head (`d0326d6`) conflicted with the annotations. Following the
campaign rule for packages under concurrent feature development, the body
comments are deferred until #55 merges, and are then written against the
merged code. The specification comments above are unaffected: #55 does not
change `market-validation-walk_forward.ads`.

**`Market.Validation.Sensitivity.Runs` (specification).**

- **`Result`.** The fold-major row layout, row `(F - 1) * Width + S`; a
  standalone report is one fold. ID and Charge are set after the last row.
- **`Walk_Result` ownership.**
  - `Original` is allocated inside `Walk`'s extended return, before any
    stress run. It is therefore non-null in every object a caller can
    receive, and the accessors dereference it without a check.
  - `Finalize` frees it, including when `Walk` fails after allocating it.
  - The matrix is built from the same deterministic plan as the original
    validation, so `Fold_Count` times `Width` is the number of rows.
- **`Baseline_Pointer`.** Why a pointer: `Baseline.Result` is limited and
  has unknown discriminants.

**`Market.Validation.Sensitivity.Runs` (body).**

- **`Free`.** The single owner.
- **`Extract`.** The outcome's identity is a blank placeholder, and rows
  commit to the trace instead.
- **`Row`.** Fold zero means a standalone run.
- **`Standalone`.** The baseline runs exactly once, after every charge is
  checked.
- **`Walk`.** Selection never sees the stress scenarios. The baseline row
  reuses the validation's own test. A fold without a winner still yields
  one row per scenario.

**`Market.Validation.Sensitivity.Scenarios`.**

- **`Scenario`.** A default object has the all-blank identity, which
  `Create_Set` rejects as uninitialized. The label is never hashed.
- **`Scenario_Set`.** Construction guarantees at least one scenario,
  unique identities and policies, and a baseline within the set. The
  identity framing is described.
- **`Labels`** and **`Rows`.**

**`Market.Validation.Sensitivity`.** `Trim` and `Frame`, the length-prefixed
framing of every sensitivity identity.

The remaining validation bodies (`Windows`, `Analysis`, the sensitivity
`Compare` and `Scenarios`, and `Sensitivity.Analysis`) were reviewed without
change: their logic is short, and the specifications state their
contracts. The audit corrections of MARKET-DOC-024 to the validation
interfaces are made in the same commit.

## Refreshed accounting

`make docs-inventory`: 105 specifications and 169 bodies, all classified.

| Treatment | Specifications | Bodies |
| --- | --- | --- |
| published library API | 10 | – |
| library API awaiting publication | 32 | – |
| measured engineering interface | 26 | – |
| application-internal interface | 12 | – |
| private implementation unit | 15 | – |
| implementation | – | 89 |
| application entry point | – | 11 |
| test or example | 10 | 69 |

Compared with MARKET-DOC-020 (95 specifications, 156 bodies):

- **Library specifications: 8 new.** `Market.Validation` and
  `Market.Validation.Windows`, `.Walk_Forward`, `.Analysis`,
  `.Sensitivity`, `.Sensitivity.Scenarios`, `.Sensitivity.Runs` and
  `.Sensitivity.Analysis`.
- **Bodies: 7 new.** `Market.Validation` has no body.
- **Tests and examples: 2 new specifications, 6 new bodies** (8 to 10, and
  63 to 69).

The 100 production bodies have 14,922 code lines and 884 comment lines.

`alr -n exec -- make docs-coverage`:

- 68 packages with 68 descriptions;
- 772 of 772 declarations and 1,904 of 1,904 elements documented;
- 0 gaps, with an empty baseline;
- GNATdoc reports no public, private-unit or private-part warnings, only
  the 8 package-renaming lines.

A lexical scan finds no uncommented private declaration in any classified
production specification. The only uncommented ones are in the excluded
example `strategies/examples/example_averages.ads`.

**Publication.** The ten published packages are unchanged. With
MARKET-DOC-021B the site has 53 files, 19 of them source pages.

## Completion criteria

| Criterion | Result |
| --- | --- |
| No unclassified specifications or bodies | Met: 105 and 169 classified |
| Zero gaps in the measured scope | Met: 68 packages, 0 gaps |
| No new documentation debt | Met: the guard passes against the bases before VALIDATION-001 and 002; no uncommented production private declaration remains |
| Significant internals documented | Met for the validation specifications and the sensitivity bodies, in addition to MARKET-DOC-018A–D. The walk-forward body is deferred until VALIDATION-003 merges (above) |
| Guides current | The validation, replay, optimization and accounting guides were checked against the code in MARKET-DOC-024, which corrected the differences |
| Compiled examples verified | `make test-examples` passes |
| Publication scope and limitations accurate | Updated in the API documentation guide for source browsing (MARKET-DOC-021A/B) |
| Feature PRs keep their documentation | Public documentation: met by VALIDATION-001 and 002, which documented every public declaration and added guides and examples. Private parts: not met by either feature; the guard now makes this a merge-blocking failure once the checks are required (MARKET-DOC-023) |
