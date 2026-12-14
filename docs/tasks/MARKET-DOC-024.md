# MARKET-DOC-024 — Documentation quality audit

Coverage and the regression guard show that comments exist; they cannot
show that the comments are true. This audit reviewed a sample of interfaces
for semantic accuracy against the code, starting with the areas the
campaign specification names: replay, financial accounting, optimization
and walk-forward validation. It corrected every substantive difference.
Only comments and Markdown changed (`make docs-tokens`). Campaign status:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-campaign-004).

## Method and sample

There were four independent reviews, one per area. Each read the
specifications, the bodies, the guides, the compiled examples and the tests
on `main` `8ff2e93`. Each finding was then checked against the code before
it was fixed. Where a finding depends on arithmetic, the reviewer
recomputed it: the replay digest of the replay guide's example, and the
figures in both portfolio guides.

| Area | Interfaces | Guides |
| --- | --- | --- |
| Replay | `Market.Replay` (admission, digest, `Slice`, `Visit_Observation`, sessions), `Market.Replay.SQLite` capture | `docs/replay.md`, replay lines of `docs/guides/architecture.md`, replay example guide |
| Financial accounting | `Market.Backtest`, `.Money`, `.Costs`, `.Sizing`, `.Allocation`, `.Performance`, `.Portfolios` | `docs/portfolio-accounting.md`, `docs/backtest-performance.md`, both portfolio example guides |
| Optimization | `Market.Optimization`, `.Sweeps`, `.Analysis`, `.Analysis.From_Sweeps` | `docs/optimization.md`, `docs/optimization-analysis.md`, three optimization example guides |
| Walk-forward validation | `Market.Validation`, `.Windows`, `.Walk_Forward`, `.Analysis`, `.Sensitivity`, `.Sensitivity.Scenarios`, `.Sensitivity.Runs`, `.Sensitivity.Analysis` | `docs/validation.md`, `docs/cost-sensitivity.md`, validation example guides |

## Findings and corrections

| # | Where | What the documentation said | What the code does | Correction |
| --- | --- | --- | --- | --- |
| 1 | `docs/replay.md`, clock section | Snapshot accessors expose only identities and calendar metadata | `Visit_Observation` (BACKTEST-003) and `Slice` (VALIDATION-001) let the snapshot's owner read any admitted bar, released or not | States both owner capabilities. The causality boundary excludes holders of the snapshot as well as of a database or source |
| 2 | `Market.Replay`: `Not_Admitted`, `Snapshot`, `Digest`, `Snapshot_Data.Digest`, `Snapshot_Pointer` | Only `Admit` fills a snapshot and computes its digest | `Slice` returns a filled snapshot with its own request, calendar span and digest, built inside an extended return | Each comment names `Slice` too; the pointer comment states how `Slice` keeps the all-or-nothing property |
| 3 | `docs/replay.md`, admission | "Only `1Day` is qualified" | Any other timeframe is rejected (`Invalid_Request`, `invalid_daily_series`) | "Only `1Day` is accepted", with the exception |
| 4 | `Walk_Forward.Run_Fixed` (and `Run_Account`, which refers to it); `Sensitivity.Runs.Walk_Fixed` | Exceptions listed without the following | A parallel policy that cannot hold one training run raises `Market.Optimization.Invalid_Execution_Policy` during preflight. Oversized axes raise `Market.Optimization.Limit_Exceeded`. An unstable `Shape` raises `Sweep.Invalid_Definition` (`validation_shape_changed`) | Added; `docs/validation.md` names the policy exception |
| 5 | `Windows.Generate` | `Invalid_Plan` for "training/test overlap" | Training and testing cannot overlap (testing starts after the gap). The checks reject `Step < Testing`, where tests would overlap, and a `Drop` plan with no complete fold | Lists the actual conditions |
| 6 | `Market.Validation` | `Limit_Exceeded` for fold, workload or row ceilings; the package description omitted cost sensitivity | The sensitivity packages also raise it for the scenario-count and evaluation ceilings | `Limit_Exceeded` updated. The description is deferred: VALIDATION-003 (#55, open) rewrites the same line for continuous-capital validation, and should name cost sensitivity as well |
| 7 | `Sensitivity.Analysis.Neighbors` | "indexed from one" | Indexed from `Ordered'First` of the caller's line | States the rule; it is one for the lines this package's functions return |
| 8 | `Market.Backtest.Portfolios.Run` | Exceptions listed without `Invalid_Decision` | `Run` dispatches through `Strategies.Runner`, which raises `Invalid_Decision` and propagates callback exceptions, as `Run_With_Account` documents | Added |
| 9 | `Performance.Summary.CAGR` | Unavailable when "the ratio is outside the floating-point range" | Only overflow is unavailable; underflow gives −1.0 | States overflow and underflow separately; `docs/backtest-performance.md` adds the underflow case |
| 10 | `Portfolios` event `Slippage` | "Actual cost versus rounded stored-open notional" | The absolute notional difference, without commission; for a sale it is lost proceeds | States all three (`docs/portfolio-accounting.md` was already correct) |
| 11 | `docs/optimization.md`, identity table | "Assumptions (internal)" | `Assumption_Identity`, `Parameter_Identity` and `Schedule_Digest` are public (VALIDATION-002 uses them) | The table names the functions; the failure paragraph notes ordinal zero for `Parameter_Identity` |
| 12 | `docs/optimization.md`, `Sweeps.Invalid_Definition` | Duplicate "canonical axis values" are errors | Values are unique within one axis only; names are unique across axes | States the scope |
| 13 | `docs/guides/example-optimization-fixed.md` | The admission rule excludes fast periods not shorter than slow ones | `Valid` also excludes targets above the ceiling, which is 10,000 shares in the example, so it never binds there | States both halves and why only one excludes here |

No finding was a defect in the code. Each was an explanation that had become
stale as later features added capabilities (findings 1, 2, 4, 6 and 11), or
an imprecise statement of an edge case.

## Reviewed and found accurate

- **Replay.** The admission order and limits, the digest encoding
  (recomputed), the SQLite capture and the example guide fences.
- **Accounting.** Money rounding, costs, sizing, allocation, the portfolio
  identities and both portfolio guides (recomputed).
- **Optimization.** Limits, execution policies, grid order, determinism
  under parallel execution (including which failure is reported), and
  ranking and Pareto analysis.
- **Validation.**
  - window semantics and the absence of lookahead in walk-forward
    selection;
  - tie handling, budgets and cross-fold analysis;
  - sensitivity comparisons and identity encodings;
  - both guides.

## Assumptions now documented

The findings and MARKET-DOC-020R1 also record assumptions that were
previously implicit:

- A sensitivity walk recomputes the window plan. It agrees with the
  original validation because `Windows.Generate` is deterministic.
- Sensitivity rows commit to the trace digest, not to the sweep outcome's
  placeholder identity.
- A validation result is published only whole.
- A snapshot's owner is outside the replay's causality boundary.

## Not reviewed

The sample does not cover the collection, storage, HTTP, terminal or Alpaca
packages, whose documentation was written or reviewed in MARKET-DOC-005A to
018D. They are candidates for a later sample.
