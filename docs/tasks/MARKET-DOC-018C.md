# MARKET-DOC-018C — Portfolio, runner, allocation and optimization internals

Third part of MARKET-DOC-018 (internal implementation documentation).
Applies the [internal documentation standard](../documentation-standard.md#internal-implementation-documentation)
to the packages that PORTFOLIO-001, PORTFOLIO-002, OPTIMIZATION-001 and
OPTIMIZATION-002 added or changed after MARKET-DOC-018A and 018B were
prepared. Ada changes are comments only.
Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-018c-portfolio-runner-allocation-and-optimization-internals).

## Identities

| Item | Value |
| --- | --- |
| Branch | `docs/market-doc-018c-portfolios` |
| Parent (stack position 6) | `docs/market-doc-018b-bodies` at `bd61446e8d6ad998951dadd2b10003a15d0ec609`, on `main` `14e7fe6` |
| `main` reviewed | `466c3147f143b3169fb5f0891c90a35a0fe0a59e` (after OPTIMIZATION-002), then `14e7fe6ae53a53d178c979379af3ec27ec2027d1` (after OPTIMIZATION-003) |
| GNATdoc, enhancer, Sparrow | 26.0.0, 0.1.9 and 1.0.0, unchanged |
| Final commit and tree | Recorded in the PR, with hosted CI |

## What the comments explain

| Unit | Private part | Body |
| --- | --- | --- |
| `Market.Backtest.Portfolios` | Every private type and component: the snapshot as a copy taken after settlement and marking; the slot ledger (`Position_State`), including why every holding has a mark and why the target is referenced by release rather than copied; the compact event row and how `Event_At` derives the rest; the exact log capacity; the 16-bit mark references; the result's ownership and finalization; the invariants checked by `Held_Value` and the exact accounting identities checked by `Verify_Identity`. | The order of the four hooks per release and the completion hook; all-or-nothing execution, deferral and retry; weighted-average basis release; why the position aggregates are recomputed at every release; the causality check; sales before purchases; the forward scan of staged targets; the end-of-run checks and the performance baseline; the trace framing. |
| `Market.Strategies.Runner` | The published batch as an owned copy in canonical slot order. | The order of work per release; why a set that broke a rule is never published, even partly; which calls share the failure handler and why `Finish (Completed)` is outside it. |
| `Market.Backtest.Allocation` | Why the slot count is bounded; the assessment and plan records. | The cautious rounding of `Scale` and `Exposure` (and why it differs from settlement); the exposure target; the unusable-price sentinel; which slots taint knowledge flags; the five phases of `Plan` and the allocation of one increase. |
| `Market.Optimization` | The policy record and why `Grid` is a fixed-size array. | The overflow-free cardinality check and the mixed-radix decoding. |
| `Market.Optimization.Sweeps` | The row vector and every experiment component. | The length-prefixed frames; what the shared assumptions hash contains; why failures keep only the exception name; the completion buffer and its ownership; the order of preflight, execution and identity; the dispatcher and the worker stack. |
| `Market.Backtest.Sizing` | (none) | The common 1e-8 grid that lets one integer division produce share ticks. |

The feature guides already document the public behaviour, so the comments
refer to them instead of repeating them:
[portfolio accounting](../portfolio-accounting.md) (rounding, basis,
identities) and [optimization](../optimization.md) (canonical identities,
the native parallel protocol, bounds). The `Sizing` specification and the
public parts of all six specifications needed no change.

## Findings

1. **Feature PRs added uncommented private parts that no check reports.**
   On `main` `466c314` these six units had 30 uncommented private
   declarations or components: 18 in `Market.Backtest.Portfolios`, 5 in
   `Market.Backtest.Allocation`, 3 in `Market.Optimization`, 2 in
   `Market.Optimization.Sweeps` and 2 in `Market.Strategies.Runner`.
   GNATdoc reported only 11 warnings, all for the private subprograms
   `Held_Value` and `Verify_Identity` and their parameters, because it does
   not warn about private types and subtypes (MARKET-DOC-018A, finding 4).
   `make docs-guard` checks public documentation only. All 30 are now
   commented. MARKET-DOC-020 evaluates a check for private parts.
2. **The feature documentation is adequate.** The public specifications and
   guides of these packages state their contracts, rounding, identities and
   concurrency rules; what was missing was the reasoning inside the private
   parts and bodies. No public comment needed correction.

## Results

| Measure | Before | After |
| --- | --- | --- |
| GNATdoc private-part warnings (coverage build) | 11 | 0 |
| Uncommented private declarations in the six units (lexical review) | 30 | 0 |
| Uncommented private declarations elsewhere in measured specifications | 23 | 23, for MARKET-DOC-018D |
| Coverage | 58 packages, 0 gaps | unchanged |

`make docs-tokens` against the parent reports 11 changed Ada files with
only comments and layout changed.

## Reconciliation with OPTIMIZATION-003

OPTIMIZATION-003 (#51) merged as `14e7fe6` after this branch was prepared.
It adds `Market.Optimization.Analysis` and `.From_Sweeps`, the private
`Fields` and `Axis_List` and the `Geometry` and `Metadata` components of
`Market.Optimization.Sweeps.Experiment`, and `To_Ordinal`. This branch
merges its reconciled parent with a merge commit. The only code conflict is
in the private part of `market-optimization-sweeps.ads`: both sides are
kept, the new declarations first.

GNATdoc reports none of the 12 new private declarations, and the
MARKET-DOC-020 guard would reject them (29 declarations and elements). A
further comment-only commit documents them:

| Unit | Private part | Body |
| --- | --- | --- |
| `Market.Optimization.Analysis` | The projected rows and their absent values for exclusions, the axis text (name at index 0), the summary set filled only by `Import`, the assessment as an owned copy with one decision per raw ordinal, and the selection's objectives, decisions and result order for both modes | Why ranking and the frontier both start from ascending raw ordinals |
| `Market.Optimization.Sweeps` | `Fields` and `Axis_List` as the axis text framed in the definition identity; `Geometry` and `Metadata` | (none) |

The rest of OPTIMIZATION-003 is adequately documented by the feature:
complete public comments, the [analysis guide](../optimization-analysis.md)
(ties, frontier order, axis order, complexity), and body comments on the
workspace, the dominance shortcut, strides and overflow-free averaging.
After this commit the lexical review finds no uncommented private
declaration in the seven units.

## Qualification

Recorded in the PR. Locally, under `alr exec` with the Debian GNAT 14.2.0
toolchain: the documentation targets as in the workflow, `make docs-tokens`
and `make docs-guard` against the parent branch, and `test-portfolio`,
`test-optimization`, `test-strategies`, `test-reference-strategies`,
`test-backtest`, `test-backtest-cli` and `test-docs`.

## Limitations

- GNATdoc 26.0.0 cannot verify these comments: a zero private-part count
  does not mean every private declaration is commented. The lexical review
  used here is a local aid, not a repository check.
- The 23 older uncommented private declarations (indicator states, the
  reference strategies, `Market.Bars`, `Market.Collection`, the Alpaca
  client, collector, JSON and request types and the export dataset) are
  left to MARKET-DOC-018D.
