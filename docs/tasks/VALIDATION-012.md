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
`cash-sized-ownership`). Every funded scenario buys four A shares in fold 1
and carries them into fold 2. At the second-fold sizing release the strategy
lowers its A target from its own cash: three shares if cash ≥ $60, otherwise
two. Zero costs ($60) sell one share and hold three; the baseline ($58.60)
and $6 ($54) sell two and hold two. The $95 scenario never bought, so its
target of three is a purchase that is refused.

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
  experiment identity, change. R1 also compares, in every scenario, the live
  evidence before the modified observation. Valuations and accepted
  decisions through two releases before it, and every opening event before
  it, are identical. Moving that boundary later makes the check fail. Entry
  inspections expose no lifecycle digest and only released-prefix coverage.
  Account callbacks see their own scenario's settings.
- **Parallel test isolation (R1).** The fixture previously wrote
  `Factory_Finance` from factories, which run concurrently during parallel
  training. `Last_Seen` was likewise shared callback scratch. Both are gone:
  - each strategy instance stores the settings its own factory received;
  - callbacks use local variables;
  - the remaining fixture switches are written only by the main task
    between runs;
  - `Monitor` is protected.

  Production execution is unchanged. Fixed (four scenarios) and account-aware
  (Case C, two-candidate grid) experiments give identical identities,
  schedules, traces and evidence under Sequential, Parallel(1), Parallel(2),
  Parallel(4), Parallel(32) and Parallel(4, 10). In the fixed run the
  strategy requests nine shares unless its own settings are cost-free.
  Ordinal 2 (zero) requests 10, and ordinals 1, 3 and 4 request 9, so each
  scenario's settings demonstrably reach its strategy. Case C sizes 3, 2, 2
  and 3 shares from each scenario's own cash.
- **Analysis admission (R1).** `Adjacent` validates every ordinal, including
  a singleton, before allocating. Its input length is bounded by the
  scenario count, and repeated ordinals are rejected. Tests cover invalid
  first, middle and final ordinals, a 100,000-entry input, and repeats.
  Non-one-based inputs are also tested. `Align` checks both scenarios'
  completed release and session counts against all three budgets before
  copying either curve; each budget component one below exact is rejected.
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
  rejects 29.
- **Overflow (R1).** The earlier overflow probe used 4,096 folds against the
  default limit of 1,024. It was therefore rejected by the fold ceiling and
  never reached the arithmetic. Two shapes now pass the shape, scenario and fold
  checks, and then overflow:
  - (1, 2, 1, 1, `Work_Count'Last`, 0, 1) overflows the training
    multiplication;
  - (1, `Work_Count'Last`, 1, 1, 0, 0, 1) overflows F × (N + S) in the
    addition.

  Both raise exactly `minute_cost_sensitivity_overflow`, with zero factory and
  `Build` calls. Controls just below each overflow get the ordinary ceiling
  diagnostic instead.
- **Per-result workload (R1).** Before R1, frozen stress results reported an
  all-zero `Workload`. Each now reports its own work. In Case A each stress
  result reports 2 folds, 0 candidates and training slots, 2 evaluations and
  retained rows, 10 live slots, 10 valuations, 25 records, no warm-up and 10
  slot releases, with per-fold maxima (1, 1, 5). The baseline reports 4
  candidates, 20 training slots, 6 evaluations and rows, 10 live slots, 25
  records and 30 slot releases, with per-fold maxima (3, 3, 15). The tests
  reconcile per-result sums with `Profile` and also cover:
  - a final-ordinal baseline;
  - warm-up;
  - expanding and fixed plans;
  - two account-aware instruments with warm-up.

  The driver checks the same reconciliation before publishing an experiment.

## Oracle

`minute_continuous_sensitivity_oracle.py` simulates each generated case with
integers and half-even rounding from first principles. It covers:

- the plan and baseline training (including ties and filters);
- frozen winners;
- one funded ledger per scenario.

For each case it compares every release's cash, basis and equity, every
opening event and fee, per-fold cancellations, the final statistics,
baseline differences, and both drawdowns.

Evidence is validated before it is compared (R2). Each output record is read
by its declared layout:

- the fold count must match the plan;
- the declared opening-event count of each scenario decides how many
  five-field events follow;
- integers, ordinals, slots, dispositions, counts and flags must lie in their
  domains;
- every ratio, expected or observed, must be finite;
- no field may be missing or surplus.

A changed event count in a complete record is a financial discrepancy, so
legitimate variable-length output is compared field by field. A record with
any invalid value is reported as invalid evidence and contributes no
comparisons or executions.

Missing and surplus lines, malformed, truncated, surplus, nonfinite and
out-of-domain values, and a failed, signalled or timed-out program are
counted separately from discrepancies. Executions are credited only for
validated experiments. The oracle exits with 0 when the evidence is clean, 3
when complete, valid evidence contains a discrepancy, and 4 when any
evidence is invalid or a campaign has fewer than 1,000 validated executions.
It closes its report with one `ORACLE-COMPLETE` line.

Per optimization level, 700 seeded cases yield 623 experiments, 1,574 scenario
executions, 124,670 exact and 3,148 ratio comparisons, 39 invalid plans and 38
selection failures, with zero mismatches. All 623 experiments and 1,574
executions are validated, with no evidence errors. A coverage guard asserts that the
simulated cases include each of:

- missing, refused and filled events, sales and zero-trade outcomes;
- stale marks;
- proportional fees and slippage;
- account-aware sizing and two instruments;
- lag, warm-up and non-first baselines;
- fixed, rolling and expanding plans.

The v1 generator couples two instruments to even case numbers and
account-aware strategies to odd ones, so it never combines them. A
supplemental campaign (`generated-v2`, seed 120013, 400 cases) covers that
combination. Both instruments trade, account-aware strategies size each
target from one cash snapshot, and prices are micro-dollars, so execution
prices fall off the cent grid. Every fifth case (80 of 400) selects a
special fixture designed to drive equity to exactly zero. Plan validity, lag
and the generated parameters decide the actual result: 76 of those cases are
valid experiments, and 44 ledgers reach zero equity. For each release v2 also
compares the accepted decision per instrument, plus the undefined release and
session counts and per-fold return availability. The 400 cases yield 376
valid experiments, 1,120 executions, 142,163 exact and 2,240 ratio
comparisons, with zero mismatches.

The coverage guard requires each behavior below to occur. The R2 counts were
reproduced independently from the unchanged generator and the actual Ada
output (2,050 successful fills, cross-checked fill by fill against the
reported notionals):

- 22 competing purchases where one is funded and the other refused;
- 489 ledgers with at least one off-cent execution price, from 1,636
  off-cent fills. 841 of those fills carry positive slippage; the others
  are zero-slippage fills at off-cent micro-dollar opens;
- 518 fills whose adverse price needed rounding to the 1e-8 grid: 340
  purchases rounded up and 178 sales truncated;
- 44 zero-equity ledgers and 27 with an unavailable fold return;
- 273 ledgers with fills on both instruments;
- 56 experiments whose decisions differ between scenarios;
- all plan kinds, warm-up and lag.

R1 described the 489 ledgers as "off-grid adverse executions" and stated that
every fifth case reaches zero equity. Both statements were wrong. The
numbers and the generator are unchanged.

The v1 matrix includes 689 cancellation-bearing executions, 33 exact half-even
fee ties and 48 account-aware experiments whose fills differ across scenarios.
Fabricated numerical vectors are not counted; every compared row is an actual
minute simulation. Memory and SQLite replay give byte-identical example
output and identities at O0 and O2.

## Mutation qualification

`make mutate-validation-minute-continuous-sensitivity` validates that every
anchor is unique before it builds. Each fault (one or more edits) is applied to
an isolated copy and must compile. Detection is decided by
`minute_continuous_sensitivity_detection.py`, from positive evidence only:

- the exact named failure message;
- for golden-only faults, a changed golden and a structured identity result
  (R2) over well-formed Case A records. It must name exactly the expected
  disagreeing identities: `experiment` for omitted scenario evidence, and
  scenarios 1 to 3 for omitted costs;
- for oracle faults, an actual exact-value discrepancy in the intended
  campaign (v1 or v2), naming its case, field, expected and observed values.

Since R2, oracle detection also requires all of the following:

- the documented oracle mismatch exit status, 3;
- both complete campaign records (700 and 400 cases), each exactly once,
  followed by the closing record;
- every output line, zero evidence errors in either campaign, and every
  expected execution validated, at least 1,000 per campaign.

Invalid evidence anywhere rejects the run, even after a genuine
discrepancy. The identity reconstruction validates the Case A records
before comparing digests. It exits 3 for identity disagreements and 4 for
malformed records. A traceback, a parse error or any other failure is never
an identity result.

Timeouts, build failures, crashes, signals, unexpected exit statuses,
malformed output, insufficient executions and unrelated failures abort the
campaign; none counts as detection. A clean control runs before the
campaign and after every fault. It checks the golden, the structured
identity reconstruction and the identical full v1 and v2 oracle.

`test_minute_continuous_sensitivity_detection.py` holds 28 negative and
positive controls (the 7 R1 classifier controls plus 21 added in R2). The
end-to-end controls run the real oracle as a subprocess against a stand-in
program. That program replays the oracle's own prediction in the Ada output
format, a fault model of it, or a corruption of it. They cover:

- NaN and both infinities, expected and observed, including the complete
  all-NaN campaigns;
- perfectly matching output;
- insufficient executions;
- a genuine discrepancy followed by malformed experiments;
- a valid v1 mismatch with missing, truncated, failed, signalled or surplus
  v2 output;
- duplicate campaign records;
- termination after a valid-looking record;
- missing, extra and out-of-domain numeric fields;
- identity tracebacks that contain the word `identity`;
- the genuine event-count changes of v2 cases 61 and 237 under purchases
  before sales.

Results: [VALIDATION-012-mutations.txt](VALIDATION-012-mutations.txt).

### R1 corrections

- Proportional-fee truncation previously ran 300 cases (680 executions) and
  matched the substring `exact` in the assertion text. That was satisfied even
  when every value matched. It now runs all 700 cases. It changes 40 of them
  (1,547 values); the first difference is case 1, field 84: expected
  9,343,795,537, observed 9,343,795,538, one money quantum. This agrees with
  the independent Python prediction.
- Reused account state previously added one quantum to starting cash. It is
  now genuine cross-scenario contamination: package state carries the
  previous funded ledger's final cash into the next stress run's account
  feedback. Training clears it, so baselines stay clean. Cases A and B pass;
  Case C fails at scenario 3, whose cash-dependent sizing sees $72 instead of
  its own $54.
- The later scenario failure previously succeeded through an earlier
  construction failure. It now swallows failures only in the final stress
  scenario, after the baseline and scenario 1 completed. It is detected by the
  `Later_Construction` probe at scenario 3, fold 2.
- The driver now reconciles per-result workload before publication. Two
  existing faults, rerunning the baseline and a scenario ignored in
  admission, are therefore caught earlier, by the more specific
  `unreconciled_workload` diagnostic. The ledger records each actual message.
- New R1 faults cover:
  - stress workload omitted;
  - stress results charged for training;
  - unchecked `Adjacent` ordinals and lengths;
  - an unchecked `Align` pair budget;
  - purchases settled before sales, caught by the v2 oracle at case 2,
    field 151 (expected 1, observed 2).

  The campaign now has 30 faults; every earlier category is preserved.

### R2 corrections

Independent review found that R1 oracle and classifier evidence could pass
without being valid. R2 changes only the Python qualification and these
records; production Ada, goldens, generators, seeds and identities are
unchanged.

- **Nonfinite ratios.** `abs(float(got) - value) >= 1e-12` is false for NaN.
  With every expected ratio replaced by NaN, R1 reported 3,148 + 2,240 ratio
  comparisons, zero mismatches and exit 0. Expected and observed ratios must
  now be finite. That reproducer reports 3,148 + 2,240 `expected-nonfinite`
  errors, zero credited executions and exit 4. The 1e-12 tolerance for
  finite values is unchanged.
- **Credit before validation.** R1 credited executions before reading the
  record and considered only the first mismatch. The review reproducer
  kept case 1's genuine field-84 discrepancy, replaced the 622 other v1
  experiments with malformed text and kept a clean v2. R1 reported 1,574
  executions and 623 mismatches, and the classifier accepted detection;
  return code -9 was accepted too. R2 reports 622 `malformed` errors, 3 of
  1,574 executions validated and one exact discrepancy, exits 4, and the
  classifier rejects it. Return code -9, or stdout cut after the v1 record,
  is rejected for a signal or a missing v2 campaign.
- **Variable-length output.** Purchases before sales legitimately changes
  the opening-event counts of v2 cases 61 (14 14 14 14 to 13 13 14 14) and
  237 (12 12 13 18 to 12 12 14 18). R1 reduced each to one `shape` entry.
  R2 follows the declared counts, accepts both records as complete and
  compares them: 824 discrepancies in 36 cases instead of 685. The first
  discrepancy is unchanged (case 2, field 151, expected 1, observed 2).
- **Identity classification.** R1 accepted any failure whose stderr
  contained `identity`, which the traceback filename always does. An extra
  field in a scenario record raised `ValueError` and was accepted as
  detection. The reconstruction now reports malformed records (exit 4)
  separately from identity disagreements (exit 3). The classifier requires
  the exact expected disagreements.

Faults detected, covering:

- training and baseline handling:
  - retraining a stressed scenario;
  - rerunning the baseline;
  - the wrong baseline ordinal;
  - the wrong frozen winner;
  - baseline costs in a stress run;
  - an intraday `Apply` that drops slippage;
  - reusing account state across scenarios (cross-scenario contamination);
- carried ledger state:
  - a capital reset;
  - lost basis or marks;
  - a retained target or refusal flag;
- costs and valuation:
  - doubled fixed fees;
  - truncated proportional fees (caught by the full v1 oracle);
  - purchases settled before sales (caught by the v2 oracle);
  - double-counted slippage;
  - missing observations treated as zero;
- analysis:
  - release versus session drawdown;
  - reversed difference direction;
  - unavailable metrics treated as zero;
  - unchecked `Adjacent` ordinals and lengths;
  - an unchecked `Align` pair budget;
- admission and identity:
  - a scenario ignored in admission;
  - stress workload omitted, or stress results charged for training;
  - a premature replay identity;
  - scenario evidence or costs omitted from identities;
- a swallowed failure in the final stress scenario.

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
| 4 × 4 × 1 | 1 / 4 / 16 / 36 | 3.2 / 3.2 / 3.1 / 3.0 | 0 / 0.7 / 4.0 / 9.2 | 39,072 (all) | 18,064 / 72,256 / 289,024 / 650,304 |
| 16 × 64 × 1 | 1 / 16 | 152.0 / 161.3 | 0 / 15.3 | 1,394,688 (both) | 70,192 / 1,123,072 |

The benchmark asserts only exact, deterministic quantities: for each row
family, training slot work and retained training bytes are identical across
scenario counts. Timings are observations from one host and are not
asserted. In the R1 rerun shown above, training time varied by up to about
7% (3.0–3.2 ms and 152–161 ms) between rows that do identical training work;
this is host noise and is not checked. Stress
time and financial bytes grew roughly linearly in scenarios. Training and retained bytes are
measured from owned storage (inline rows plus `Retained_Bytes` of rankings
and ledgers); allocator overhead is excluded. Peak RSS stayed at 13.5 MB in the R1 rerun except
for the largest row (64 folds × 64 candidates × 36 scenarios × 2 instruments:
27.2 MB). The R1 probe also asserts, per row, that stress results report zero
training slots and exactly their share of live work.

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
