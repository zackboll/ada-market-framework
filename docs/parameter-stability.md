# Parameter stability

This guide reports whether the parameters chosen in successive training windows stay the same, and
how their neighbours performed. The [daily tutorial](tutorial-daily.md) reads such a report in step 11.

For minute validations use [intraday parameter stability](intraday-parameter-stability.md).

To report [selection bias](overfitting-diagnostics.md) alongside this
training evidence, project the report's `ID`, `Selected` and `Changes` into
`Overfitting.CSCV.Stability_Evidence`. This is a caller-declared link, not
proof of shared provenance or a statistical correction.

Import `market_validation.gpr` and instantiate [`Market.Validation.Stability`](api:Market.Validation.Stability)
with the same typed sweep, reset and continuous instances as the completed
experiments. `Describe` reads the training order, never calls a strategy
factory and never uses held-out profits to replace a choice. See the
[compiled synthetic example](example-regimes.md).

## Read the history

`Rows` follows the original fold schedule. Start with `Selected`. A failed
selection still has boundaries, counts, `Selection_ID`, original `Ranking`
and its filters and objectives (`Rules_Of` and `Objectives_Of`). No dummy
parameter or held-out return fills the gap. Successful rows carry the typed
`Winner`, its parameter and configuration identities, training summary,
raw ordinal and objective tie count including the winner. `Held_Out` holds
the independently funded test summary for resets; `Profit` and `Change`
describe actual test results for either funding model. Zero entry equity
leaves the return absent. Never splice independent summaries into a ledger.

Compare `Frequency` counts to `Selected`. Every key matching `Mode_Count`
is a mode, not a recommendation. `Distinct` counts canonical parameter IDs.
The longest run resets at a missing choice. `Edges (I)` joins rows I and
I+1 only. `Changed` compares parameter digests independently of grid position.
`Adjacent` counts all pairs with both winners; `Change_Rate` divides changes
by that count and is absent at zero. Empty plans are rejected upstream.

## Coordinates are not parameter distances

`Grid_Of` and `At_Ordinal` recover the selected position vector. `Axis_Field`
returns canonical text without interpreting it numerically. `Frequency_At`
counts the specified value and either endpoint among selections on the same
grid. A singleton counts once. Compare only grids with matching axis order,
names, ordered values, extents and effective parameter IDs at every raw
position. Coordinates use the optimizer's last-axis-fastest convention.
The sweep rejects duplicate admitted configurations within one experiment;
the same parameter can still occur at different ordinals across grids.

`Compare` also accepts two completed training rankings. A missing winner
gives `Gap`; differing grids or a manual import without a verified mapping
give `Incompatible`. Do not interpret zero movement or overlap in either case.
For `Comparable` edges, `Axes`, `Manhattan` and `Maximum` describe changed
axes, total and largest absolute position steps. `Shared` counts jointly
eligible positions. `Top` contains the actual first min(K, Eligible) ordinals
on each side. `Overlap` counts their intersection, `Fraction` divides it by
the smaller actual size and `Jaccard` divides by the union. `Rank` is the
previous winner's current rank; zero directs you to `Decision` for exclusion,
filter rejection or unavailable objectives. It is not a numeric penalty.

## Inspect the local training surface

Choose a metric, direction and inclusive native threshold before inspecting
results. Counts and USD quanta stay exact; ratios use the existing approximate
metric semantics. `Local` reports immediate in-bounds positions, execution,
filter eligibility, metric availability and their usable intersection. Divide
`Meeting` by `Usable`, not by executed candidates; `Fraction_Meeting` is absent
at zero usable. Compare extrema, `Maximum_Adverse`, ties and `Gap` (selected
minus second-ranked, signed even for minimization). An absent metric does not
become zero. A winner need not lead on a secondary measure.

Request `Axis` for a line and optionally `Second` for a plane through the
winner. For individual cells, take `Assessed` once and call `Neighbors`,
`Along` or `Slice` as in [optimization analysis](optimization-analysis.md).
Ordinal zero marks an edge. Neither a missing neighbor nor an exclusion
causes a search farther along the axis. Inspect the ranking's `Status_At`
separately for objective eligibility. No combined robustness score is implied.

## Ownership, limits and evidence

Pass a matching [regime timeline](market-regimes.md) to the funded overload
to count actual test sessions by label, including Unknown. Compare rows
with the same `Winner.Parameter_ID` by `Composition`, `Profit` and `Change`.
Composition was not knowable at the start of a fold. For cost experiments
analyze the frozen schedule once via the baseline visitor. Attribute each
scenario's actual ledger separately. Serialize access; reports own their
copies after the validation and timeline are finalized.

Limits cover scheduled folds, cumulative raw rows, adjacent records, optional
evaluation rows and one neighborhood plus requested slices per scheduled
fold. Budgets count objects, not arbitrary caller-owned parameter bytes.
With bounded axis and metric counts, work and storage are linear in retained
rows and axis text plus ordered frequency updates taking logarithmic time per
selection. Composition adds linear time in evaluation sessions. The report
retains one ranking per fold, not per scenario. A frequency query scans folds.

`market-parameter-stability-v1` frames the validation identity, K, local policy
(including the full machine threshold), optional calendar, training selection
evidence, grid digests and effective winners. The original training evidence
includes approximate metric coordinates. Timing, worker choice, paths and
display names are not inputs. Run `make test-validation-stability`.
