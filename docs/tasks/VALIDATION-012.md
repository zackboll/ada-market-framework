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

## Chronology, identity and resource evidence

- **Isolation.** Paired perturbations of the final close, the final
  observation, an earlier later-fold price and an earlier later-fold
  observation keep every training slice digest, selection identity and
  fold-1 closing balance. Every completed trace and identity, and the
  experiment identity, change. Entry inspections expose no lifecycle digest
  and only released-prefix coverage. Account callbacks see their own
  scenario's settings.
- **Identities.** Labels are excluded. Repeated runs, and runs under
  Sequential, Parallel(1), Parallel(2), Parallel(32) (oversized) and
  Parallel(4, 10) (capacity-limited), give one experiment and schedule identity.
  Reordering keeps scenario outcomes and identities but changes the
  experiment identity. A new baseline ordinal changes both experiment and
  schedule identities. A changed fixed fee changes only that scenario's
  identity and the experiment's. A baseline-only experiment reproduces the
  VALIDATION-011 identity with six factory calls.
  `minute_continuous_sensitivity_identity.py` independently rebuilds:
  - the minute plan, scenario policy and set digests;
  - the frozen schedule;
  - all three Case A scenario identities;
  - the experiment identity.
  It takes only upstream opaque digests (selection-v2, traces, slices) from
  program output.
- **Resources.** For Case A (F=2, N=2, S=3, W=1, T=5+5, H=0, L=5+5) the
  reservations are:
  - 4 candidates, 6 lifecycles, 10 simulations;
  - 20 training, 0 warm-up and 30 live slots;
  - 30 valuations, 75 records and 15 retained rows.

  Exact limits succeed. Each of 13 components reduced by one is rejected
  before any factory or `Build`: scenarios, folds, candidates, lifecycles,
  simulations, training, live, valuations, records, rows and three per-fold
  ceilings. A separate one-session warm-up run reserves 30 warm-up slots and
  rejects 29. An overflow-scale `Reserve` request is rejected without
  allocation.

## Oracle

`minute_continuous_sensitivity_oracle.py` simulates each generated case with
integers and half-even rounding from first principles. It covers:

- the plan and baseline training (including ties and filters);
- frozen winners;
- one funded ledger per scenario.

For each case it compares every release's cash, basis and equity, every
opening event and fee, per-fold cancellations, the final statistics,
baseline differences, and both drawdowns.

Per optimization level, 700 seeded cases yield 623 experiments, 1,574 scenario
executions, 124,670 exact and 3,148 ratio comparisons, 39 invalid plans and 38
selection failures, with zero mismatches. A coverage guard asserts that the
simulated cases include each of:

- missing, refused and filled events, sales and zero-trade outcomes;
- stale marks;
- proportional fees and slippage;
- account-aware sizing and two instruments;
- lag, warm-up and non-first baselines;
- fixed, rolling and expanding plans.

The matrix includes 689 cancellation-bearing executions, 33 exact half-even
fee ties and 48 account-aware experiments whose fills differ across scenarios.
Fabricated numerical vectors are not counted; every compared row is an actual
minute simulation. Memory and SQLite replay give byte-identical example
output and identities at O0 and O2.

## Mutation qualification

`make mutate-validation-minute-continuous-sensitivity` validates that every
anchor is unique before it builds. Each fault is applied alone to an isolated
copy; it must compile and fail with its exact named message. Golden-only
faults must instead fail both the recorded golden and the independent Python
identity reconstruction. A clean control runs before the campaign and after
every fault. Results:
[VALIDATION-012-mutations.txt](VALIDATION-012-mutations.txt).

24 faults are detected, covering:

- training and baseline handling:
  - retraining a stressed scenario;
  - rerunning the baseline;
  - the wrong baseline ordinal;
  - the wrong frozen winner;
  - baseline costs in a stress run;
  - an intraday `Apply` that drops slippage;
  - reusing account state;
- carried ledger state:
  - a capital reset;
  - lost basis or marks;
  - a retained target or refusal flag;
- costs and valuation:
  - doubled fixed fees;
  - truncated proportional fees (caught by the oracle);
  - double-counted slippage;
  - missing observations treated as zero;
- analysis:
  - release versus session drawdown;
  - reversed difference direction;
  - unavailable metrics treated as zero;
- admission and identity:
  - a scenario ignored in admission;
  - a premature replay identity;
  - scenario evidence or costs omitted from identities;
- a swallowed later scenario failure.

The VALIDATION-011 campaign (22 mutations plus two failed-Finish injections)
was rerun unchanged after the private storage refactor and passes; all of its
anchors remain unique. The VALIDATION-011 benchmark instrumentation also still
builds and runs unchanged.

## Performance characterization

`make benchmark-validation-minute-continuous-sensitivity` compiles a bounded
probe at -O2 with assertions and overflow checks. It runs each of twelve
representative rows in three fresh processes, covering:

- 1, 4, 16 and 36 scenarios;
- 4, 16 and 64 folds;
- grids of 4 and 64 candidates;
- 1, 2 and 4 instruments;
- rolling and expanding plans;
- sequential and 4-worker training.

Phase timings come from the experiment's own measured `Profile`, so no
production code is instrumented. Peak RSS comes from `wait4`. The three
identities of every row must agree. Medians from one Linux host (32 CPUs,
system GNAT 14.2) are recorded in
[VALIDATION-012-benchmark.txt](VALIDATION-012-benchmark.txt). They describe
this machine only; no threshold is asserted.

| Folds × grid × width | Scenarios | Training ms | Stress ms | Training bytes | Financial bytes |
| --- | --- | --- | --- | --- | --- |
| 4 × 4 × 1 | 1 / 4 / 16 / 36 | 2.6 / 2.6 / 2.5 / 2.6 | 0 / 0.7 / 3.3 / 7.7 | 39,072 (all) | 18,064 / 72,256 / 289,024 / 650,304 |
| 16 × 64 × 1 | 1 / 16 | 142.4 / 142.7 | 0 / 12.6 | 1,394,688 (both) | 70,192 / 1,123,072 |

Training time, training slot work and retained training bytes stay constant
as the scenario count rises, which the benchmark asserts. Stress time and
financial bytes grow linearly in scenarios. Training and retained bytes are
measured from owned storage (inline rows plus `Retained_Bytes` of rankings
and ledgers); allocator overhead is excluded. Peak RSS stayed at 13.5 MB except
for the largest row (64 folds × 64 candidates × 36 scenarios × 2 instruments:
26.8 MB).

## CI integration

The hosted serial Alire step already took 27m58s of its 30-minute budget, so
none of this task's coverage was added to it. Two parallel jobs run the new
targets instead:

- `minute-cost-sensitivity` uses the same Alire 2.1.1 download hash and the
  gnat_native=14.2.1/gprbuild=25.0.1 pins and path check. It runs the core,
  external-consumer and SQLite targets.
- `minute-cost-sensitivity-debian` runs the core and external targets on
  system GNAT.

Locally the core target takes about 37 s for both optimization levels. The
existing jobs gain only the compiled example through `test-examples`. No gate,
timeout or existing coverage changed. Mutation and benchmark campaigns stay
local.
