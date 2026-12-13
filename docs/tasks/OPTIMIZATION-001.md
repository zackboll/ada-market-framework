# OPTIMIZATION-001 — Typed strategy parameter sweeps

## Baseline and scope

`git fetch origin main` returned 0. The starting revision is
`c1ec060967ea48de950d955e9ff693cac5ee37ec` (PR #43, with #38 already merged),
tree `e51a1fa5abc665abd64de37f6d7ec45f4b297696`. At inspection PRs #41 and #42
were open; this implementation does not depend on their branches.

See the [public guide](../optimization.md) for ownership, bounds and canonical
framing, and the [fixed-share](../guides/example-optimization-fixed.md) and
[account-aware](../guides/example-optimization-account.md) examples. The core
uses the existing engines and exact trace writer, with no JSON, persistence,
provider, brokerage or parallel path. Replay v1 identity is computed at
admission instead of on each call. Portfolio configuration preflight uses the
engine's own validation. No existing report, REST endpoint or frontend
contract changes.

## Independent checks

- The Ada test uses nested loops for the Cartesian oracle, typed exact shares,
  integers, Boolean and enumeration values, explicit exclusions and alternative
  ordering. It checks bounds and duplicates, repeats sweeps against one snapshot,
  compares exact reports and streamed trace digests to direct portfolio runs,
  and checks stale marks, missing openings and undefined risk values.
- The fixed and account-aware comparisons use the corresponding portfolio
  entry points directly. Distinct account configurations alter the trace when
  allocation or reserve changes. A 1,024-candidate sweep exercises summary
  storage; the separate benchmark executes 1,024 account-aware candidates
  on four series × 96 releases.
- Resource lifecycle checks count controlled construction and deallocation,
  and exercise failures during parameter construction, admission, strategy
  configuration, `Start`, release processing and `Finish`. The available
  candidates after a successful run have no live strategy instances. The
  second-candidate failures identify ordinal 2 and return no experiment.
- The Python oracle independently frames both layer identities and ordered
  outcomes, checking unchanged schedule framing and a known replay digest.
  Changed replay contents, openings, order and annualization affect the
  corresponding identities; timing does not. The external test builds a
  separate Ada project by name and compares both synthetic outputs.

The final qualification evidence and exact delivery revisions are recorded
separately from the implementation so the record need not embed its own hash.