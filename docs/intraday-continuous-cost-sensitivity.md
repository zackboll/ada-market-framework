# Continuous intraday cost sensitivity

For [regime attribution](intraday-market-regimes.md), pass a completed
scenario to the continuous attribution adapter inside its visitor.

Import `market_validation.gpr`. Instantiate [`Market.Validation.Intraday.Holdouts`](api:Market.Validation.Intraday.Holdouts)
with a typed minute sweep, then its `Continuous` child, then that child's
`Sensitivity` child and, optionally, `Sensitivity.Analysis`. This is an offline
Ada API with no command, endpoint, broker or data client. See the
[compiled synthetic example](example-minute-continuous-sensitivity.md).

## Select once, then replay every cost scenario

Define ordered scenarios with [`Market.Validation.Sensitivity.Scenarios`](api:Market.Validation.Sensitivity.Scenarios), either
explicitly or as a grid where fixed commission varies slowest and slippage
fastest. Name the baseline by ordinal. It can appear anywhere and can have
nonzero costs; zero costs are valid. Duplicate policies or identifiers are
rejected, and labels are display-only. Only `Commission` and `Slippage` vary.
Funding, target ceiling, execution model, replay, calendar, availability,
annualization, axes, provenance and selection policy are shared. The intraday
`Apply` overload replaces just the two cost fields of a minute configuration;
the daily overload is unchanged.

`Run_Fixed` and `Run_Account` first run the ordinary
[continuous intraday validator](intraday-continuous.md) once, at the baseline
costs, whatever the baseline's position. That run trains every fold
chronologically, ranks candidates, applies exclusions and filters, and executes
the baseline ledger. Its trace and identity are byte-identical to a direct
`Continuous.Run_Fixed` or `Run_Account` call with those costs. An empty,
excluded or ineligible fold raises `Selection_Failure` unchanged, and no
experiment is published.

The baseline's training evidence becomes a **frozen schedule**: geometry, full
rankings, typed winners, raw ordinals, parameter and configuration identities,
training slice digests and selection-v2 digests. It is stored once and shared by
reference among the scenario results. Every other scenario reuses these winners
in order. It never retrains, reranks, reapplies exclusions or picks other
winners, and the baseline is never rerun. The scenarios then execute one at a
time.

## Each scenario is a real portfolio

Each stress scenario passes through the same `Run_Segmented` engine and
boundary checks as the baseline, with nothing subtracted from baseline equity.
Each scenario:

- is funded once;
- constructs a fresh strategy per fold, whose factory receives the frozen winner
  and this scenario's effective settings;
- carries holdings, cash, basis, marks and realized profit across replacements;
- retires outgoing targets and clears refusal flags before the next opening;
- keeps outstanding intentions at EOF;
- isolates strategy warm-up.

Commissions apply only to successful fills. The adverse execution price is
rounded on the price grid; slippage is embedded in notional and is not deducted
again. Missing openings and cash deferrals stay distinct. Account-aware
strategies see their own scenario's actual cash, exposure, refusals and
holdings, so their decisions can differ between scenarios.

Costs need not degrade results monotonically. In the test fixture, a
cash-sizing variant carries four shares into the second fold and then sets a
lower target from its own cash: three shares when cash is at least $60,
otherwise two. With zero costs it has $60, so it sells one share at $12 and
holds three. Under the $1 plus 100 bps baseline it has only $58.60, so it sells
two and holds two. The baseline therefore keeps less exposure to the final
$9 mark and ends at $99.36, above the zero-cost run's $99.00. Under a $95
fixed fee the first purchase is never affordable, so the account stays flat
and equity stays at $100. The analysis layer reports such outcomes without
inferring a threshold or a score.

## Comparisons

`At_Ordinal` returns an owned `Outcome`. It contains the definition, the
effective settings, exact `Evidence` and the observed-minus-baseline
`Difference`. `Evidence` includes:

- final equity and net profit;
- fees and slippage;
- buy and sell notional;
- realized and unrealized profit, basis and cash;
- fill, deferral, missing-opening, cancellation, unresolved, stale and
  intention counts;
- both performance views.

Money differences use `Validation.Sensitivity.Exact_Change`; operands are
widened before subtraction. A ratio difference is available only when both sides
are. A positive drawdown difference means a deeper drawdown.

`Compare_Fold` pairs one fold of a scenario with the same baseline fold. It
reports:

- the frozen winner and its provenance;
- actual opening and closing balances;
- incremental profit, fees, slippage, notional and activity;
- retirements and unresolved exits;
- period returns.

`Visit` borrows the scenario's complete continuous result (folds, ledger, trace
and `Describe`) without executing anything.

`Analysis.Align` pairs a scenario's release and session paths with the
baseline's. It uses the observations overload of
[`Market.Backtest.Intraday.Performance.Relative`](api:Market.Backtest.Intraday.Performance.Relative) with explicit funding and
frequency, because the portfolio overload requires matched costs; that contract
and the passive benchmark checks are unchanged. Funding, chronology, session
geometry, availability and annualization must agree. Nothing is interpolated or
forward filled. Before copying either curve, `Align` checks both scenarios'
completed release and session counts against all three `Relative.Budget`
fields; when any is exceeded it raises `Relative.Limit_Exceeded` and copies nothing.

`Adjacent` accepts ordinals with any index bounds. Before allocating, it
rejects input longer than the experiment's scenario count, any ordinal above
that count, and repeated ordinals. Each raises `Constraint_Error`. Empty and
singleton inputs return no pairs once validated. `Describe`, `Line`,
`Adjacent` and `Table` report:

- profitability transitions;
- best and worst observed outcomes;
- neighboring tested points;
- sparse two-axis slices.

## Chronology and identities

Factories and strategies never receive future replay identities, future
coverage, future observations or winners, baseline financial results, or other
scenarios' state. Entry inspections expose released-prefix coverage only.
Lifecycle digests appear after a successful Finish.

Three new framed SHA-256 identities reuse the existing encoders:

- `market-validation-minute-frozen-schedule-v1` binds:
  - the source replay and minute plan;
  - per-fold geometry;
  - training slice and selection-v2 digests;
  - raw and excluded counts;
  - the winner's ordinal, parameter and configuration identities.
- `market-validation-minute-cost-scenario-v1` binds:
  - the baseline validation identity and the schedule;
  - the scenario identity;
  - every effective financial setting;
  - annualization and the replay;
  - the scenario's trace and continuous validation identity.
- `market-validation-minute-cost-sensitivity-v1` binds:
  - the baseline validation identity and the schedule;
  - the ordered scenario-set identity, including the baseline ordinal;
  - the count and baseline ordinal;
  - every scenario identity in order.

Labels, timings, addresses, spare capacity and worker scheduling are never
hashed. Reordering scenarios keeps each scenario's financial outcome but changes
the experiment identity. Moving the baseline changes it too, and also changes
the schedule because training costs change.

The schedule identity binds the whole source digest. A change to any later
observation therefore changes it, while every per-fold training digest and
selection identity whose window is unaffected stays equal.

## Admission, memory and runtime

Let F be folds, N raw candidates, S scenarios and W instruments. Per fold, let T
be training releases (including history), H the isolated warm-up releases and L
the live releases. `Reserve` checks every product and sum in wide arithmetic
before any factory or training runs:

| Field | Reservation |
| --- | --- |
| Candidates | F × N |
| Lifecycles | F × S |
| Simulations | F × (N + S) |
| Training | W × sum(max(1, N) × T) |
| Warm_Up | S × W × sum(H) |
| Live | S × W × sum(L) |
| Valuations | S × sum(L) |
| Records | S × (2 W sum(L) + W (3F − 1)) |
| Retained_Rows | F N + F + S + S F |

`Reserve` rejects an overflowing product or sum with the diagnostic
`minute_cost_sensitivity_overflow`, before any factory call or allocation. The per-fold `Budget` and per-sweep worker capacity checks are reused. `Profile`
reports actual reservations, measured retained bytes and optional timings.

Each completed result returned through `Visit` reports its own
`Continuous.Workload`. The baseline reports its training (F × N candidates,
W × sum(max(1, N) × T) training slots, N + 1 evaluations and rows per fold) and
its own live work. A stress result never trains, so it reports zero candidates
and training slots, one evaluation and one retained lifecycle row per fold,
and its own live, warm-up, valuation and record work. Its per-fold maxima are
one evaluation, one row and W × (L + H) slot releases. Baseline training is
therefore charged exactly once. Before an experiment is published, the
per-result sums are reconciled with `Profile`:

| Profile field | Sum over results |
| --- | --- |
| Candidates, Training | baseline only |
| Lifecycles | folds of every result |
| Simulations | evaluations of every result |
| Warm_Up, Live, Valuations, Records | every result |
| Retained_Rows | every result, plus F shared winners and S scenario rows |

A mismatch raises `Scenario_Failure` with `unreconciled_workload`. In Case A
(F = 2, N = 2, S = 3, W = 1, five live releases per fold), each stress result
reports 2 folds, 0 candidates and training slots, 2 evaluations and retained
rows, 10 live slots, 10 valuations, 25 records and no warm-up.

Runtime is roughly the training cost, plus S times the live cost, plus linear
evidence work. Training rankings are stored once: retained training bytes and
training slot work do not grow with S, which the benchmark verifies. Financial
storage grows linearly in S × W × sum(L). Analysis is linear per call. There is
no scenario-by-scenario matrix, and `Align` heap-allocates its two observation
copies instead of using the stack.

## Ownership, failures and limitations

The experiment owns every scenario ledger and the shared schedule. It stays
valid after the replay, scenario set, axes and factory state are gone.

After admission, failures raise `Scenario_Failure` with deterministic text
naming the scenario ordinal, phase (`baseline`, `stress` or `evidence`) and, from
the engine, the fold and stage. The text of a callback exception is never
included. Every started strategy finishes exactly once, and no partial
experiment escapes, even after earlier scenarios completed.

These are historical simulations with modeled costs on synthetic or replayed
bars. They do not model market impact, partial fills, queue position or
borrowing, and they make no statistical claim.

To ask whether a completed scenario beat cash or a passive investment paying
the same costs, pass it to
[continuous intraday passive benchmarks](intraday-continuous-benchmarks.md)
through `Visit`.
To resample a scenario's trading sessions, capture it inside `Visit` with
[session statistics](intraday-statistical-robustness.md); nothing is rerun.
Every scenario shares one training schedule, so describe its
[parameter stability](intraday-parameter-stability.md) once and attach the other
scenarios' outcomes.
