# VALIDATION-012 — Continuous intraday cost sensitivity with frozen training selections

## Preflight

- Base: `origin/main` at `95f3fc51b35911c70870c4ec566d7cbd18532e50`
  (tree `712312a6977e8cc969c088d316ad43b9c5cbdb1e`), the merge of PR #79
  (VALIDATION-011-R1). Isolated worktree `/tmp/v012` on branch
  `feature/validation-012-intraday-cost-sensitivity`. The primary checkout and
  its unrelated changes were left untouched.
- The previous PR's hosted `alire` jobs took 21m30s and 27m58s against a
  30-minute timeout (run 50656286700: 17:24:18 to 17:51:33 for the single
  build-and-test step). Adding more to that serial step is not safe.

## Reuse strategy (recorded before coding)

- **Scenarios.** `Market.Validation.Sensitivity.Scenarios` already owns the
  ordered definitions, the explicit baseline, grid ordering (fixed slowest,
  slippage fastest), duplicate checks and label-free identities. Its `Apply`
  accepts only daily configurations. Add an overload for
  `Market.Backtest.Intraday.Portfolios.Configuration` that replaces only
  `Commission` and `Slippage`. Overload resolution is by the `Settings` type,
  so every daily caller still compiles unchanged.
- **Baseline.** Run the existing `Holdouts.Continuous` validator exactly once at
  the baseline costs. Its result, identity and trace stay byte-identical to
  VALIDATION-011 for identical inputs.
- **Shared training evidence.** `Continuous.Fold` currently stores the ranking
  and winner inside every result row. Split private storage into:
  - a reference-counted `Frozen_Schedule` holding per-fold geometry, ranking,
    winner and training identities;
  - per-result `Lifecycle` rows holding only financial boundary evidence.

  `Fold_At` composes the unchanged public `Fold` on read. Stress results share
  the baseline schedule and retain no ranking copy. This mirrors the daily
  `Market.Validation.Continuous` design.
- **Stress execution.** Add a private frozen entry point to `Continuous`. It
  reuses the same `Run` body, `Run_Segmented`, `Inspect`, boundary checks,
  `Write_Trace` and `Describe`, but `Prepare` performs no training. Each
  scenario gets a fresh ledger funded once, fresh strategies per fold, and its
  own effective configuration. There is no second settlement engine.
- **Analysis.** Use exact `Validation.Sensitivity.Exact_Change` differences. For
  release/session alignment, use the observations overload of
  `Backtest.Intraday.Performance.Relative`. The portfolio overload requires
  equal costs and is left unchanged.

## Implementation risks

- Refactoring `Continuous` private storage could change trace bytes or
  identities. Mitigation: the VALIDATION-011 goldens, trace reconstruction and
  22 mutations are rerun.
- Mutation and benchmark instrumentation anchors in the continuous body must
  remain unique or be repaired in this task.
- Frozen schedules must outlive the baseline's own result. Reference counting
  happens only on the caller task; workers never see the schedule.
- Exceptions from user callbacks must stay sanitized; baseline
  `Selection_Failure` must propagate unchanged.
- CI duration: new coverage goes into a focused parallel job instead of the
  existing serial Alire step.

## Implementation

- `Market.Validation.Intraday.Holdouts.Continuous` private storage now splits
  into a shared, reference-counted `Frozen_Schedule` (geometry, ranking, typed
  winner, counts, training and selection-v2 digests) and per-result
  `Lifecycle` rows. The public `Fold`, `Fold_At` and all other public
  subprograms are unchanged; `Fold_At` composes the row on read. A private
  `Run` driver with an optional frozen schedule performs no training. It shares
  `Run_Segmented`, `Inspect`, boundary checks, `Write_Trace` and the identity.
- `Scenarios.Apply` gains an intraday overload; the daily overload is unchanged.
- New generic children `...Continuous.Sensitivity` and `.Sensitivity.Analysis`
  (guide: [intraday-continuous-cost-sensitivity.md](../intraday-continuous-cost-sensitivity.md)).
- No production Python, SQLite, network, CLI or web dependency was added.

## Independent financial calculations

All values below were derived by hand and with exact Python fractions before
being asserted; Ada output was never used to generate them.

**Case A** (the VALIDATION-011 fixture: $100, two folds, two candidates, ten
shares requested at the first eligible $10 open).

| Scenario | Proposed buy | Fills | Deferrals | Cancelled / unresolved | Equity | vs baseline |
| --- | --- | --- | --- | --- | --- | --- |
| 1: $1 fixed | 10 × $10 + $1 = $101 | 0 | 6 | 0 / 0 | $100.00 | −$21.00 |
| 2: zero (baseline) | $100 | 1 buy | 0 | 1 / 1 | $121.00 | 0 |
| 3: 100 bps | 10 × $10.10 = $101 | 0 | 6 | 0 / 0 | $100.00 | −$21.00 |

Each expensive scenario retries three openings per fold, giving six
deferrals. Its zero target at minute 34 then matches actual shares, so nothing
is cancelled or left unresolved. No commission or slippage is charged.

The baseline reproduces VALIDATION-011 exactly: identity `8d8ed296…` and trace
`99c98002…`. Factory calls are 4 training + 2 baseline + 4 stressed = 10;
starts and finishes are 10 each.

Ranking-reversal control (maximize final equity, then minimize deferrals):

- Retraining independently at $1 makes both candidates tie at $100 in each
  training window. The inactive candidate wins with zero deferrals.
- The frozen experiment keeps the active candidate under $1, with six deferrals.

**Case B** (VALIDATION-011 account fixture), comparing the baseline at $1 +
100 bps with zero costs.

Baseline releases: 100, 98.60, 138.60, 130.60, 130.60, 130.60, 106.60, 105.36,
97.36, 99.36.

- Final cash 81.36, basis 20.70, realized 2.06, unrealized −2.70.
- Fees 2.00, slippage 0.40 + 0.24, two boundary cancellations.
- Release drawdown 41.24/138.60; session drawdown 31.24/130.60.

Zero-cost releases: 100, 100, 140, 132, 132, 132, 108, 108, 100, 102.

- Buy 4 A at $10 (cash 60). B at $100 is refused. Both targets retire.
- Fold 2 sells 2 A at $12: cash 84, released basis 20, realized 4.
- Mark 2 A at $9: unrealized −2, equity 102, which is +2.64 versus the baseline.
- Release drawdown 40/140; session drawdown 30/132.

**Case C** (account-aware variant with distinct provenance
`cash-sized-ownership`: three shares at the second-fold A sizing release if
scenario cash ≥ $60, otherwise two).

| Scenario | Fold-1 exit | Cash at sizing | Target | Cash | Basis | Realized | Unrealized | Fees | Equity |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1: zero | 132.00 | 60.00 | 3 | 72.00 | 30.00 | 2.00 | −3.00 | 0 | 99.00 |
| 2: $1 + 100 bps (baseline) | 130.60 | 58.60 | 2 | 81.36 | 20.70 | 2.06 | −2.70 | 2.00 | 99.36 |
| 3: $6 | 126.00 | 54.00 | 2 | 72.00 | 23.00 | −5.00 | −5.00 | 12.00 | 90.00 |
| 4: $95 | 100.00 | 100.00 | 3 | 100.00 | 0 | 0 | 0 | 0 | 100.00 |

The $95 scenario never fills. It records six deferrals, one boundary
cancellation and one final unresolved target. Every scenario keeps the
missing-opening diagnostic. Higher modeled costs leave more equity than zero
costs in two of the three costlier scenarios (baseline 99.36 and $95 at 100.00
versus 99.00).
