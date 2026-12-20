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
