# VALIDATION-016 — intraday regime attribution

## Design before implementation

Base: refreshed main `1a7236cfe2b2a7c63af048ccdf6edf5eccb861f8`.
No pending feature branch is a dependency. #92 shares CI, Make, examples
and guide inventories; #96 shares guide pins and build files; #97 changes
documentation scope and tooling; #98 shares Make. Reconcile authored inputs
before regenerating publication evidence. Keep all four worktrees untouched.

* REPLAY-002: consume the admitted one-minute clock, not storage or a UTC
  date projection. Require inclusive original evaluation ordinals and an
  explicit represented-endpoint convention: even a sliced reference has
  scheduled endpoints, not necessarily official market closes. Exclude the
  entire current Day from both windows. Never skip a missing endpoint.
* VALIDATION-007: reuse daily policy, enums, coverage, optional metrics,
  exact price-grid tests and arbitrary precision contribution types. Use a
  bounded rolling centered-moment queue rather than rescanning history.
  Frame the full evaluation clock separately so validation needs no retained
  minute tape. Reference replay digest plus canonical slot selects the key.
* VALIDATION-008 through 010: never consult training or selection; no
  adapter from independently funded folds. VALIDATION-011 through 014:
  use typed children like Sources to reach completed continuous ledgers
  and comparisons (also inside sensitivity visitors), retaining origin IDs.
  Statistics.Intraday supplies uninterrupted returns and endpoint indexes.
  Difference ledger balances only there. Paired evidence lacks session costs.
* PORTFOLIO-006/007: reconcile session drawdown against the existing
  performance summary; compare active numerators before rounding. Keep
  all seven buckets, original funding and owned session assignments.
  Admission precedes variable allocation; episode limits apply at onset.
* Qualify with real fixed/account and passive simulations, independent
  chronological Fraction/Decimal and identity reconstruction, malformed
  evidence controls, isolated compiling mutations and density measurements.
  No historical result is assumed to qualify this change.