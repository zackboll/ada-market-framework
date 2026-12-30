# Intraday parameter stability

Use these diagnostics to see whether the parameters chosen by a completed
minute validation stay the same from one training window to the next, whether
neighboring configurations performed similarly, and whether a previous winner
is still competitive. The analysis reads completed evidence. It runs no
strategy, sweep, portfolio or replay, ranks nothing again and recommends
nothing. It is an offline Ada API; there is no command, endpoint or storage.
For daily data see [parameter stability](parameter-stability.md).

## Analyze a completed validation

Import `market_validation.gpr`. Instantiate the child that matches the
funding of your result:

| Completed result | Instance | Call |
| --- | --- | --- |
| [Independent folds](intraday-walk-forward.md) | [`Holdouts.Walk_Forward.Stability`](api:Market.Validation.Intraday.Holdouts.Walk_Forward.Stability) | `Describe` |
| [One continuous account](intraday-continuous.md) | [`Holdouts.Continuous.Stability`](api:Market.Validation.Intraday.Holdouts.Continuous.Stability) | `Describe` |
| [Cost scenario](intraday-continuous-cost-sensitivity.md) | `Holdouts.Continuous.Stability` | `Describe` or `Scenario` inside `Sensitivity.Visit` |

Fixed-share and account-aware runs use the same calls. The result holds a
`Report` of type [`Market.Validation.Intraday.Stability.Report`](api:Market.Validation.Intraday.Stability.Report) and the typed
winners. Both stay usable after the validation, sweep, strategies and replay
are finalized. See the [compiled example](example-minute-stability.md).

The policy is fixed before you look at results: the top-set size `K`, one
diagnostic metric with its direction, an inclusive threshold in that metric's
own representation, and optionally a line axis and a second axis for a plane.
It does not change the original objectives.

## Read the selection history

`Rows` holds every scheduled fold in order, with its original boundaries,
training and selection identities, candidate counts and unchanged ranking. A
fold without an eligible candidate stays in the list with `Selected = False`.

- **Frequencies.** Compare counts in `Frequency` with `Selected`, not with
  `Scheduled`. Every parameter for which `Is_Mode` is true is a mode.
- **Change rate.** `Changes` divided by `Adjacent`, the neighboring pairs that
  both have a winner. Without such a pair the rate is absent, not zero.
- **Longest run.** A missing winner ends the run. Nothing is compared across it.
- **Ties.** `Tied` counts the candidates with the winner's exact objective
  values, including the winner, before the ordinal decided.

A change means a different *effective parameter identity*. The raw ordinal is
only a position: the same parameters can sit at another ordinal in another
grid, and another parameter can sit at the same ordinal.

### Worked example

The example validates a rule that trades a session's price change against a rule
that stays in cash. Every separately funded test starts with $100.

| Plan | Winners | Distinct | Longest run | Changes | Held-out equity |
| --- | --- | --- | --- | --- | --- |
| Rolling | 1, 2, 2, 1 | 2 | 2 | 2 of 3 | $95, $100, $100, $98 |
| Expanding | 1, 1, 1, 1 | 1 | 4 | 0 of 3 | $95, $101, $103, $98 |
| Rolling, training profit at least $1 | 1, none, none, 1 | 1 | 1 | no pairs | $95, none, none, $98 |

Rolling training forgets the early gains and switches to cash. Expanding
training keeps them and never switches. The third plan has winners only in its
first and last folds, so it has no change rate.

## Compare adjacent training windows

`Edges (I)` compares folds I and I + 1. `Compare` does the same for any two
completed minute rankings.

| Status | Meaning |
| --- | --- |
| `Gap` | At least one side has no winner. |
| `Incompatible` | Both have winners, but the axis order, names, ordered values, extents or the parameter at some ordinal differ. |
| `Comparable` | The grids and their effective parameters agree at every ordinal. |

Equal candidate counts do not make two grids comparable. A manual `Import` has
no parameter identities, so it is never `Comparable`. On incompatible grids
read only `Known` and `Changed`.

For a comparable pair, `Axes`, `Manhattan` and `Maximum` count grid positions,
with the last axis varying fastest. They are not economic distances: one step
from a 5-minute to a 60-minute window counts as much as one from 5 to 6.

`Overlap` is the intersection of the actual top sets, which are smaller than K
when fewer candidates qualify. `Fraction` divides it by the smaller set and
`Jaccard` by the union. `Rank` is the previous winner's current rank. When it
is zero, `Decision` says whether that candidate was excluded, filtered or
lacked an objective. No worst rank is invented.

## Inspect the training surface

`Local` describes the immediate neighbors of the winner on every axis, as in
[intraday optimization analysis](intraday-optimization-analysis.md). An excluded
neighbor stays a neighbor: it is counted in `Potential`, not in `Executed`, and
no farther candidate replaces it. `Usable` is the denominator of the mean and of
`Fraction_Meeting`; at zero both are absent. `Lead` is the winner's metric minus
the second-ranked candidate's. On a metric that was not an objective, or one to
minimize, a negative lead is ordinary.

Money and counts are compared and subtracted exactly. Ratios keep the engine's
approximate values and are compared directly, without a tolerance.

Release and session metrics are different names. A release metric uses every
scheduled evaluation, a session metric the last one of each trading day. A
position can lose 2% during a session and still show no session drawdown.

There is no combined robustness score.

## Keep training and held-out results apart

Everything above describes training. `Held_Out` is what the frozen winner then
earned. It is copied into the report and never read by a selection, comparison
or training identity.

- **Independent funding.** Each fold has its own account and starting capital.
  Do not join these results into one curve.
- **Continuous funding.** `Opening` and `Closing` are the one account's actual
  balances, including inherited shares, basis and costs. In the fixture of the
  [continuous guide](intraday-continuous.md) the account runs $100, $110, $121,
  10% in each fold. The separately funded second test cannot afford the
  purchase and ends at $100, although training selected the same winner.
- **Zero equity.** With no equity at entry, `Change` is absent.

Stable parameters do not show that a strategy is profitable. A rule can win
every training window and lose every test, and repeated selection on the same
history stays biased however stable it looks. See
[overfitting diagnostics](overfitting-diagnostics.md).

## Cost scenarios

Every scenario of a cost experiment shares one frozen training schedule. Describe
one result, normally the baseline. For the others call `Scenario`, which returns
their actual fold outcomes and identities without copying a ranking. It raises
`Schedule_Mismatch` for a result of another schedule. `Evidence_ID` is equal for
all scenarios; `Parent` and `ID` differ.

## Limits, cost and identity

Every ceiling in `Limits` is cumulative and inclusive. All are checked before the
first ranking is copied, and folds without a winner are charged like the others.

| Limit | Charge per fold |
| --- | --- |
| `Folds` | 1 |
| `Candidates` | raw grid size, including exclusions |
| `Transitions` | 1, except for the first fold |
| `Queries` | 1 neighborhood, plus 1 for a line and 1 for a plane |
| `Cells` | min (K, raw size) + 2 per axis + line and plane cells + 2 per continuous instrument |

`Used` reports the exact charges and `Reserve` computes them for a planned
history. An excess raises `Limit_Exceeded`. Time is linear in raw rows and slice
cells, plus a logarithmic step per selection for the frequencies. A report keeps
one ranking per fold, about 1.3 KB per raw row, and no candidate's portfolio
journal. `Retained_Bytes` estimates its size.

`market-intraday-parameter-stability-v1` binds the funding mode, the validation
or scenario identity, and `Evidence_ID`. That digest binds the policy, each
fold's selection identity and grid mapping, and each winner. An approximate
threshold is hashed by its machine digits. Timing, worker count, spare capacity
and paths are not inputs, and no other identity changes.

The completed result is borrowed for the call; do not change it meanwhile.
Reports are ordinary values, so serialize access to one copy. Copying a typed
winner runs your parameter type's own `Adjust`, if it has one.

Run `make test-validation-minute-stability` for the checks,
`make demo-validation-minute-stability` for the example and
`make benchmark-validation-minute-stability` for measurements on your machine.
The [qualification record](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/VALIDATION-015.md)
lists their coverage.
