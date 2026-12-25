# MARKET-DOC-031 — Reconcile library contracts with the code

A semantic audit of the public contracts in the newly published libraries,
which include the intraday, validation and optimization work merged since
CAMPAIGN-005. Four audits compared comments with bodies, callees and tests,
and an independent review then rechecked every change. Each finding was
checked against the code before it was applied.

40 Ada files changed, comments only: `make docs-tokens` shows that no
code token differs. Most corrections name exceptions that callers can
receive but the contract omitted, with their declaring package. Others
correct bounds, preconditions and the conditions under which an error
applies.

## Behavior worth a decision

These are observations about code. Nothing was changed.

- `Market.Validation.Intraday.Holdouts.Walk_Forward.Result` is `limited
  private` without unknown discriminants, so a caller can declare a default
  object whose identity is not set.
- `Market.Optimization.Intraday_Sweeps.Validate` rejects `Capture.Max_Cells`
  above the ceiling with `Limit_Exceeded` even when capture is disabled.
- `Market.Storage.SQLite.Import_Dataset`: the same bar twice in one dataset
  raises `Database_Failure`; two different bars at one timestamp raise
  `Conflict`.
- `Market.Backtest.Intraday.Portfolios.Run_Segmented` replaces the identity
  of an exception raised while a segment runs; the daily segmented engine
  propagates it unchanged. A test asserts this, so it is deliberate.
