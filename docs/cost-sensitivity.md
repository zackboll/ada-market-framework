# Transaction cost and execution sensitivity

This guide covers independent-reset sensitivity. To carry marked cash,
holdings and basis across folds, use [continuous cost sensitivity](continuous-cost-sensitivity.md).

Walk-forward cost scenarios use independently funded held-out runs. They do
not stress [continuous-capital results](validation-continuous.md) or change
their boundary cancellation and carry-forward policies.

Import `market_validation.gpr` and instantiate
[`Market.Validation.Sensitivity.Runs`](api:Market.Validation.Sensitivity.Runs) with your typed `Market.Optimization.Sweeps`
instance. Create a `Scenarios.Scenario_Set` from explicit definitions or
`Scenarios.Grid`. The grid preserves caller order with fixed commissions
slowest and slippage fastest. Designate an ordinal explicitly: zero cost is
valid but isn't selected automatically. Fixed fees are exact USD quanta of
0.00000001; proportional fees and adverse slippage are integral basis points
(one basis point is 0.01%). IDs can derive from effective cost settings or
from a bounded, explicit identifier. Labels are separate display text.
Admission rejects an empty set, invalid fee or baseline, duplicates and
oversized sets.

## What runs

`Run_Fixed` and `Run_Account` evaluate a supplied typed parameter value on an
admitted replay. Baseline runs first; output follows declared scenario order.
`Walk_Fixed` and `Walk_Account` train and test the plan once at the designated
baseline. Each fold freezes the typed winner and carries the original training
ranking evidence. Only that winner is tested under each additional scenario,
with the original test boundaries, opening schedule and explicit warm-up.
The baseline held-out simulation isn't repeated. A no-winner fold publishes
an unevaluated row for every scenario, not a zero return. A successful zero-trade
run is evaluated. Strategy code is responsible for determinism and for not
using external state or information that the replay has not released.

Every simulation constructs a fresh strategy and a fresh portfolio. The
factory receives the effective portfolio configuration; account-aware sizing
can use those exact settings and causal cash/position feedback. Only costs
override the caller's finance settings. The portfolio engine still settles full
next-open changes, applying adverse price-grid rounding and charging commissions
once per successful fill. It retains normal cash deferrals, missing openings,
unresolved targets and closing marks. It does not liquidate at the end. The
model does not infer spread, liquidity, impact, latency or partial fills.

## What the comparisons mean

Read the owned ordered rows, or a scenario's rows across chronological folds.
Each evaluated row includes the original exact accounting and optional
performance metrics. Differences are **observed minus reference** in USD
quanta, counts, or approximate fractions (not percentages). Positive drawdown
change means a deeper drawdown. A Sharpe change requires both Sharpes. Direct
fees and modeled slippage are already in the ledger: don't subtract them
again. A change in equity also reflects changed exposure, executions, timing
and later decisions. It is not wholly attributable to direct costs.

`Analysis.Describe` reports coverage, best/worst, mean and median observed
returns and worst drawdown. Profit classes use exact net P&L, not displayed
returns. A falling return is not guaranteed as costs rise: higher fees can
prevent a losing purchase, or change account-aware sizing. `Line` holds two
cost assumptions fixed; `Adjacent` describes neighboring observed transitions
in the supplied order, without skipping missing evaluations. `Table` varies
two axes at one fixed level of the third; untested cells are absent. A sign
change identifies two tested outcomes, not a continuous break-even threshold.
No robustness score or production recommendation is provided.

For cross-fold results, describe `Scenario_Rows` for one scenario. Its paired
return degradation is baseline minus observed return for the same fold;
improvement and loss of profitability use exact P&L. Fee and slippage totals
are over independent runs. Never compound these returns, treat the folds as
continuously funded, or interpret an average Sharpe as portfolio Sharpe.

## Admission, ownership and identity

Supply a `Budget` for scenarios, folds, evaluations, slot releases and retained
rows. For `F` folds, `C` raw training candidates and `S` scenarios, the charge
is `F × (C + S)` possible evaluations and `F × (C + 1 + S)` retained rows.
Charge each fold `series × (max(1,C) × training releases + S × test replay
releases)` including warm-up, exclusions and potential no-winner tests.
Standalone charges `S` evaluations and rows and `S × max(1, series × releases)`
slot releases. Checks run before any factory; inherited validation and
per-sweep bounds still apply. Limits reject instead of truncating. A row is not
a byte allowance for caller-owned parameter internals.

Run inputs are borrowed immutably for the call. Results own their data and
outlive the input replay and schedule. No report is published on unexpected
failure. Only baseline training may use the existing bounded worker pool;
stress runs are sequential and release each portfolio trace after hashing and
capture. Retained storage is `O(F × (C + 1 + S))` report rows, plus bounded
workspace for one training sweep or one stress ledger at a time. Execution
scales with charged slot-release work plus strategy, encoding and training
ranking work. Scenario admission uses `O(S log S)` time/`O(S)` space. A
descriptive summary over `N` rows uses `O(N log N)` time and `O(N)` space;
axis and table projections are linear in the supplied row count.

New SHA-256 identities use versioned length-prefixed ASCII framing. Ordered
scenario definitions and baseline designation enter result identities; rows
commit to effective financial assumptions, scoped replay and opening schedule,
status, and available typed parameter and exact financial trace identities.
Walk results also commit to original validation identity and corresponding
fold evidence (including approximate training metrics used by validation).
Standalone and stress metrics themselves, profiling, paths, worker schedules
and labels do not enter identities. Existing trace and experiment formats are
unchanged.

## Build and run

From the repository root:

```sh
make test-validation-sensitivity test-external-validation-sensitivity
make demo-validation-sensitivity
make benchmark-validation-sensitivity
```

For deliberate fault checks, run `python3 -B validation/tests/mutate_sensitivity.py`
from a tracked checkout with GNAT and GPRbuild on `PATH`. The script builds a
disposable copy and requires each incorrect implementation to fail its oracle.

The [compiled example](example-sensitivity.md) is entirely synthetic.
The Linux benchmark compares baseline-only, sequential and parallel training
with the same 24 folds, checks baseline and result identities, and reports
throughput and peak RSS without timing thresholds. No CLI, HTTP or GUI
feature is added.