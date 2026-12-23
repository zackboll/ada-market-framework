# VALIDATION-015 — Intraday parameter stability and training-surface diagnostics

## Preflight

- PR #82 (VALIDATION-014) had merged. The base is `origin/main` at
  `f588e7c625e7dc2ec72ca34d9bc8a74b6cb9785c`. Worktree `/tmp/v015`, branch
  `feature/validation-015-intraday-parameter-stability`.

## Design decision (recorded before coding)

### What is reused, shared or adapted

| Existing unit | Decision |
|---|---|
| `Market.Optimization.Intraday_Analysis` | Reused directly: retained ranking, decisions, `Assessed`, `Neighborhood`, `Along`, `Slice`, `Value_At`, `Status_At`, `Objectives_Equal`. No second ranking. |
| `Market.Validation.Training` framing | Reused directly: `Frame` and the lossless `Ratio_Field`. |
| `Holdouts.Walk_Forward`, `Holdouts.Continuous` | Read only. Their private evidence is visible to generic children, so no accessor is added. |
| `Continuous.Sensitivity.Visit` | Reused directly to reach each completed scenario. |
| `Market.Validation.Stability` (daily) | Semantics kept, code not shared. It is generic over daily sweep, reset and funded instances, and its metric, ranking, window and outcome types are all daily. |

Generalizing the daily unit would change a published generic profile. The
minute unit therefore restates its accounting over minute types, and the
independent oracle checks that accounting.

### Units

| Unit | Role |
|---|---|
| `Market.Validation.Intraday.Stability` | Not generic. Policy, limits, fold evidence, transitions, report, `Compare` for two completed rankings, `Reserve` for admission. |
| `Market.Validation.Intraday.Stability_Builder` | Private. The only construction, accounting and identity code. |
| `...Holdouts.Walk_Forward.Stability` | Generic child without formals. `Describe` for independently funded folds. |
| `...Holdouts.Continuous.Stability` | Generic child without formals. `Describe` for one funded ledger, and financial evidence for another result of the same frozen schedule. |

- Only the typed winner depends on the sweep. The generic children pair the
  common report with owned typed winners; everything else is an ordinary type.
- This follows VALIDATION-012 to 014, where children without formals read
  private evidence. A single generic would need the sweep, holdout,
  walk-forward and continuous packages as formals.
- Fixed-share and account-aware runs produce the same result types, so they
  need no separate path.

### Semantics

- **Change.** Compared by effective parameter identity, never by ordinal, and
  reported as unknown when an identity is not available.
- **Gap, Incompatible, Comparable.** A gap has no winner on at least one side.
  Two grids are comparable only if axis order, names, ordered values, extents
  and the parameter identity at every raw ordinal agree. A manual import has no
  verified mapping and is never comparable.
- **Previous winner.** Its current rank, or the reason it has none. No
  substitute worst rank.
- **Held-out evidence.** Copied after selection and never read by a selection
  or comparison. Independent folds keep their own funded outcome. Continuous
  folds keep actual entry and exit balances, positions and costs.
- **Availability.** Rates, fractions and returns without a denominator are
  absent, not zero.

### Identities

- The training evidence has its own digest: policy, ordered selection
  identities, grid mappings and winners. Results that share a frozen schedule
  and a policy share it.
- `market-intraday-parameter-stability-v1` binds the funding mode, the parent
  validation identity and that training digest.
- Approximate thresholds are framed by machine digits. Timing, workers, spare
  capacity and paths are not inputs. No existing identity changes.

### Admission

Separate cumulative ceilings cover folds, raw candidate rows, transitions,
surface queries and retained cells. Cells are top-set members, inspected
neighbors, slice cells and boundary positions. All are charged from fold counts
and grid shapes, with checked arithmetic, before any ranking is copied.
Top-set intersection uses a flag per raw ordinal, so each transition is linear
in the grid.

### Cost scenarios

The baseline is described once. Another scenario is accepted against that
report only if its frozen schedule digest is equal. It then contributes its own
parent identity, report identity and financial rows, and no ranking copy.
