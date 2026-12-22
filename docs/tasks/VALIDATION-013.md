# VALIDATION-013 — Continuous intraday passive benchmarks and fold-level relative performance

Independent review of `a939c02` found errors in this record and in its
qualification. Wrong statements below are corrected in place and marked (R1);
counts and timings describe the original revision unless marked. See
[R1](#r1--corrective-review). Independent review of R1 found remaining gaps in
its evidence validation, one coverage definition and one statement about zero
equity. See [R2](#r2--evidence-validation-and-coverage-accounting).

## Preflight

- Base: `origin/main` at `4437ab43de2ba674ce167222651bc8ef3711cb63`
  (tree `6f025acee0429c9beab85c35ca9d803ab5bb4eb0`), the merge of PR #80
  (VALIDATION-012-R2), matching the expected commit and tree. There were no
  open PRs with overlapping work. Isolated worktree `/tmp/v013` on branch
  `feature/validation-013-intraday-benchmarks`. The primary checkout and
  unrelated worktrees were left untouched.
- Baseline qualification before any change: `make test-benchmarks-minute-core
  test-validation-minute-continuous test-validation-minute-continuous-sensitivity`
  passed in 1m37s under system GNAT 14.2.0.
- Read `AGENTS.md`, `docs/documentation-standard.md` and the VALIDATION-004,
  VALIDATION-011, VALIDATION-012 and PORTFOLIO-007 records. Studied
  `Market.Validation.Benchmarks`, `Holdouts.Continuous`,
  `Continuous.Sensitivity`, `Market.Backtest.Intraday.Benchmarks`,
  `Performance.Relative`, `Intraday.Portfolios` and `Market.Backtest.Sizing`.
- CI: PR #80's original Alire job took 25m30s of its 30-minute budget, while
  the focused minute-sensitivity jobs finished in 5m26s or less.

## Reuse (recorded before coding)

Reused unchanged:

- **Settlement, sizing and costs.** `Intraday.Portfolios.Run` with the
  existing `Passive` strategy inside `Intraday.Benchmarks.Compare`; cash
  budget sizing; adverse rounding; fixed and proportional fees.
- **Whole-run analysis.** `Performance.Relative.Analyze` through the same
  `Compare`: relative wealth, drawdown, tracking error, information ratio,
  streaks, undefined counts and both clocks.
- **Identities.** `market-passive-benchmark-minute-v1`,
  `market-benchmark-comparison-minute-v1`, `market-relative-minute-v1`, the
  VALIDATION-011 validation identity and the frozen schedule digest.
- **Active evidence.** The completed ledger, read directly from the parent
  package's private `Result` (R1: not through `Visit_Portfolio`), the frozen
  selections, and the lifecycle rows already in `Continuous`.

The one internal extension, justified: `Benchmarks.Compare` keeps the passive
ledger as a local and discards it before return. Fold attribution needs that
ledger's events and valuations, so `Compare` gained an optional trailing
`Inspect : access procedure (Ledger : Portfolios.Result) := null`. It is
called once, synchronously, after the analysis and every identity are
complete, and before `Profile` is written. It cannot change evidence or
identities, and every existing caller compiles and behaves identically. Two
alternatives were rejected:

- retaining a second copy of the passive journal in the result, which
  contradicts the "no unnecessary journal" requirement;
- reimplementing passive settlement, which would be a second engine.

## Implementation risks

- **Child-package access.** The child reads the continuous result's private
  ledger, frozen schedule and lifecycle rows. This is a read-only view inside
  the generic hierarchy; nothing is mutated.
- **Warm-up openings.** Passive openings during warm-up appear in the engine's
  event log and `Missing_Openings` counter. They are skipped and counted
  separately in `Diagnostics.Warm_Up_Missing`.
- **Delayed publication.** With a lag, an opening can settle before the
  previous release publishes. Openings are attributed by their scheduled
  opening sequence, matching the active lifecycle evidence; reconciliation
  against the original lifecycle rows checks this.
- **CI budget.** New coverage runs in the existing parallel minute
  cost-sensitivity jobs, not the serial Alire step.

## Design

- `Market.Validation.Intraday.Holdouts.Continuous.Benchmarks`, a generic child
  without formals. `Compare` takes the completed `Result`, an admitted passive
  replay, a `Definition`, the effective passive `Configuration`, sessions per
  year, `Limits` and `Measure`.
- **Admission** happens before any passive start:
  - completed folds;
  - finance (capital, commission, slippage, model);
  - frequency equal to the validation's own `Rate`;
  - `Reserve`, with checked multiplication and addition;
  - the existing `Check_Configuration`;
  - the complete key and share ceiling;
  - a full walk of the passive clock (day, label and `Available_At` against
    every active valuation, in order, with equal counts).
- **Execution.** Exactly one `Benchmarks.Compare` call. Its `Inspect` visitor
  runs `Attribute`, one forward pass over each ledger's events and valuations.
  `Fold_Report` holds the exact side evidence, carried-entry returns, excess
  profit and passive pending flags.
- **Reconciliation.**
  - Active side: each fold matches the lifecycle row (equities, profit,
    costs, fills, deferrals, missing, stale).
  - Both sides: event costs equal the change in cumulative balances; every
    evaluation is covered once; both event cursors reach the end.
  - Totals: increments sum to the whole-run net profits; passive counters
    plus warm-up missing equal `Execution.Account`.
  - After construction: profits and excess against the unchanged
    `Relative.Comparison`, one passive run, and the fill sequence.
- **Identity:** `market-validation-minute-benchmark-comparison-v1`. The
  framing is documented in `docs/intraday-continuous-benchmarks.md` and
  reconstructed independently by `minute_continuous_benchmarks_identity.py`.

## Financial acceptance (actual simulations)

Every expected value was derived independently with Python `fractions`
before the Ada assertion was written. All money is in exact USD ticks. The
VALIDATION-011 and VALIDATION-012 fixtures are reused byte-for-byte (copied
into the driver, not edited), and both identities are asserted:
`8d8ed296…f38f` (rolling) and `28a4e58c…6a67` (account).

**Case A** — ten-share strategy, $100, zero costs, two five-release folds.
The active side ends at $121 (fold exits $110 and $121).

| Passive | Final | Excess | Arith. excess | Rel. wealth | Cum. relative | Folds (excess) |
|---|---|---|---|---|---|---|
| A1 cash | $100 | $21 | 21% | 1.21 | 0.21 | $10, $11 |
| A2 10 A | $121 | $0 | 0% | 1 | 0 | $0, $0 |
| A3 5 A | $110.50 | $10.50 | 10.5% | 242/221 | 21/221 | $5, $5.50 |

More A-case evidence:

- **A1.** Active fold returns are 10% and 10%, with no passive fills.
- **A2.** One buy, no sale and zero relative drawdown. There are ten
  release ties and two session ties. Tracking error is 0 on both clocks, so
  the information ratio is unavailable. The active side still shows one
  boundary cancellation (its order evidence differs).
- **A3.** Passive cash after the buy is $50, and the passive fold exits are
  $105 and $110.50. Session active returns are 1/20 and 1/21.

**Case B** — VALIDATION-011 account fixture, $1 fixed fee plus 100 bps,
against four passive shares of A under the same costs.

- **Purchase.** Four shares fill at $10.10 with a $1 commission, leaving
  $58.60 in cash. Nothing is sold.
- **Equity.** The fold 1 exit is $130.60 and the final equity is $94.60; the
  active side ends at $99.36.
- **Passive release equities:** 100.00, 98.60, 138.60, 130.60, 130.60,
  130.60, 106.60, 106.60, 90.60, 94.60 (asserted one by one).
- **Excess.** Excess profit is $4.76 (4.76% arithmetic) and the cumulative
  relative return is 119/2365. Fold excess is $0 and then $4.76.
- **Relative drawdown.** The release drawdown is 13015/575641, with the peak
  at evaluation 9, the trough at 10 and no recovery. The session drawdown is
  0. The test also asserts that this value differs from the difference
  between the absolute drawdowns.

**Case C** — pending acquisition across a fold boundary. Case A's active
strategy is compared with ten shares of a passive-only instrument P.

- **Prices.** P closes at $10 throughout. Openings 3–5 are $11 and opening 6
  (the first of fold 2) is $9.
- **Fold 1.** The target is accepted at release 1. Opening 2 ties with its
  availability, so it is ineligible. Openings 3–5 give exactly three cash
  deferrals and no purchase.
- **Boundary.** The target is still pending at the fold 1 exit and at the
  fold 2 entry; the boundary does not retire it.
- **Purchase.** It fills at opening 6 at $9, with origin sequence 1, leaving
  cash of $10 and ten shares.
- **Result.**
  - Passive fold exits are $100 and $110; the active side ends at $121.
  - Excess is $11 and terminal relative wealth is 1.10.
  - The release drawdown is 1/11 (peak 5, trough 6, recovery 10); the
    session drawdown is 0.
- **Both policies.** Results are identical for `Fixed_Shares` (10.0) and
  `Allocated_Capital` (10000 bps). Their passive traces match and their
  definitions and identities differ.

**Case D** — the four VALIDATION-012 Case C scenarios, each visited with
`Sensitivity.Visit` and compared with four passive A shares at that
scenario's own `Settings`:

| Scenario | Active | Passive | Excess |
|---|---|---|---|
| Zero costs | $99.00 | $96.00 | $3.00 |
| $1 + 100 bps | $99.36 | $94.60 | $4.76 |
| $6 fixed | $90.00 | $90.00 | $0.00 |
| $95 fixed | $100.00 | $100.00 | $0.00 |

At $95 the target stays unresolved, with no buy and zero commission. Factory
calls, the monitored activity counts and the experiment identity are
unchanged across all four comparisons, and every validation identity is the
scenario's own.

Every comparison also passes the driver's reconciliation:

- each fold starts at the previous fold's exit;
- active, passive and excess increments sum to the whole-run summary;
- folds partition the evaluations.

## Edge cases

Covered by real simulations:

- **Plans.** Fixed (one fold, with a full-length passive clock rejected as
  truncation), rolling and expanding plans; single-fold and multi-fold runs.
- **Warm-up and universe.** A passive replay with five warm-up releases gives
  identical fold evidence. A three-instrument passive universe holds an
  instrument outside the active universe.
- **Missing data.**
  - An absent instrument produces five missing warm-up openings, reported
    apart from the five missing openings in each fold.
  - The missing-acquisition-opening fixture (`Later_Gap`) is attributed to
    fold 2 on both sides.
- **Sizing.** Fractional shares (2.5); zero allocation (target 0 with no
  pending exit); 3333 bps sizing to 3.333 shares.
- **Unaffordable target.** Fifty shares never become affordable: eight
  deferrals (opening 2 ties with the decision's availability), unresolved at
  EOF.
- **Rejections.** Each rejection checks its exact diagnostic and zero
  passive starts:
  - incompatible commission, slippage or capital;
  - a frequency of 252;
  - shares above the ceiling, an unknown symbol, or a different `Asof`;
  - shorter, longer and lagged clocks.
- **Indexes.** Invalid fold, session and release indexes raise
  `Constraint_Error`.
- **Failure and reuse.** A poisoned passive instrument makes the allocation
  reference price invalid during passive execution. The comparison raises
  `Invalid_Execution_Price`, counts one started execution and publishes no
  result. The same validation then compares successfully.
- **Execution policies.** Sequential, `Parallel` with 1, 2, 4 and 32 workers,
  and capacity-limited (4, 10) training all give identical identities and an
  unchanged active validation and trace.
- **Generated campaign.** It covers zero active entry equity (unavailable
  fold returns), stale-held and stale-flat marks, delayed publication and
  short final folds. (R1) The original text called zero passive equity
  unreachable because the investment never sells and closes are positive.
  That was wrong: a small holding's value can round to zero ticks. R1 adds
  real executions of it.

## Identity and determinism

The new identity, `market-validation-minute-benchmark-comparison-v1`, is
reconstructed from its documented framing by
`minute_continuous_benchmarks_identity.py`. It rebuilds Case A3 from the
fixture's exact fold equities, costs, fills and flags. Only these opaque
upstream digests are taken from program output:

- the VALIDATION-011 validation identity and the schedule digest, each
  checked against its known value;
- `Financial_ID` and `Benchmark_ID`;
- the per-fold training, selection, parameter, configuration and lifecycle
  digests.

Identities are equal under these conditions:

- repeated runs;
- every execution policy above;
- O0 and O2 (`test-validation-minute-benchmarks` compares both builds with
  the same golden output);
- memory and SQLite replays at O0 and O2 (`minute_continuous_benchmarks_sqlite.py`:
  three identical comparison identities, active and passive replays both
  admitted from SQLite);
- every benchmark row across three fresh processes.

Passive inputs never alter the active validation's identity or trace. All
existing goldens (VALIDATION-011, VALIDATION-012, PORTFOLIO-007) are
unchanged.

## Independent oracle

`minute_continuous_benchmarks_oracle.py` uses seed 130013 and 1,300
generated cases. It reuses the VALIDATION-012 active ledger model (itself
independently qualified). Everything else is first-principles Python
integer arithmetic:

- the passive ledger and the passive warm-up prefix with independent
  publication lag;
- the micro-dollar off-cent passive prices and non-round capital;
- all three policies, including all-in `Cash_Budget` sizing on the slipped
  close;
- the relative path statistics and fold attribution.

Each case's record (folds, winners, whole-run values, both views, the
passive decision and fill, every release pair, session endpoints, every fold
report and the diagnostics) is structurally validated from its declared
layout before any comparison. Exact money and counts are compared as
integers; ratios must be finite and within an absolute tolerance of 1e-12.

Clean result, identical at O0 and O2:

- **Records:** 1,111 validated comparison executions (expected 1,111), with
  204,970 exact and 13,469 ratio comparisons.
- **Outcomes:** 77 invalid plans, 75 selection failures and 37 clock
  rejections, each checked as an exact outcome.
- **Findings:** 0 mismatches and 0 evidence errors.

The coverage guard requires every behavior below in the generated set:

- all three passive policies and all three plan kinds;
- account-aware strategies, two active instruments, lag and passive warm-up;
- missing, deferred and filled passive events, including missing warm-up
  openings;
- cross-boundary acquisition and unresolved-at-EOF targets;
- fractional fills, off-cent execution prices and non-round allocation
  budgets;
- stale-held and stale-flat marks, zero targets, commission and slippage;
- zero active entry equity;
- invalid, selection and clock outcomes;
- single-fold and multi-fold runs.

Negative controls (`test_minute_continuous_benchmarks_detection.py`, 10
tests) run the real oracle against a stand-in program printing the oracle's
own rendered prediction:

- the clean prediction is certified;
- a one-tick change is an exact discrepancy;
- these are always `INVALID` and never a detection, even beside a genuine
  difference: truncated records, surplus fields, missing or surplus lines,
  malformed or nonfinite values, empty output, exit statuses 1, 2 and 139,
  and fewer than 1,000 executions;
- an outcome-only mismatch is not an exact discrepancy;
- a one-tick passive valuation fault model is detected;
- identity reconstruction matches the golden output, names exactly the
  disagreeing component, and rejects malformed records.

## Mutation qualification

`make mutate-validation-minute-benchmarks` compiled and detected all 29
faults, in 4m40s. It reuses the VALIDATION-012 classifier unchanged. Before
the campaign and after every fault, a clean control rebuilt the tree and
checked the golden output, the identity reconstruction and the full
1,300-case oracle.

Detection modes:

- **23 by exact named assertions.** Examples:
  - `no active work, one passive run each` (passive execution repeated per
    fold);
  - `minute_benchmark_reconciliation` (passive capital reset);
  - `case c boundary` (pending acquisition retired at the boundary);
  - `WARM_UP_TARGET` (warm-up purchase);
  - `zero passive starts minute_benchmark_{definition,finance,frequency,clock}`
    (wrong key and accepted mismatches);
  - `minute_benchmark_fold_costs` (ignored commission, double slippage);
  - `a3 whole run` (relative return confused with arithmetic excess);
  - `case b drawdown` (relative drawdown from absolute drawdowns);
  - `case d 2` (sensitivity scenario costs);
  - `poisoned passive accepted` (failure swallowed);
  - `training fold 1` (an equal-time opening settles after publication);
  - `unaffordable through EOF` (a pending target lost after its first
    refusal).
- **3 by exact oracle discrepancies in valid evidence:**
  - allocated-capital sizing: 1,458 values in 39 cases;
  - adverse rounding: 2,470 values in 72 cases;
  - an unavailable fold return converted to zero: 23 values in 8 cases.
- **3 by a changed golden plus an independent identity mismatch on
  `comparison`:** provenance omitted, passive fold evidence omitted, and the
  release and session clocks confused.

The full list is in `VALIDATION-013-mutations.txt`. One prescribed fault,
"active strategy rerun", is not expressible as a compiling mutation (see
Limitations); its guarantee is asserted directly by the monitor counts.

(R1) Two of these descriptions were untrue. The "passive execution repeated"
fault only incremented a counter, and the equal-time fault was caught during
active training, not by a passive opening. R1 replaces both.

## Performance

See `VALIDATION-013-benchmark.txt` (12 representative rows, O2, three
fresh processes each). Storage assertions are deterministic; the timings are
observations only.

- Attribution is linear in folds and evaluations: 0.03 ms at 4 folds and
  1.4 ms at 250 folds.
- Passive execution grows with passive slots.
- The unchanged relative analysis dominates.
- Retained storage is the relative analysis plus 720 bytes per fold report.
- Peak RSS stayed at or below 31 MiB, including the compared validation.

## Toolchains and regressions

- **System GNAT 14.2.0** (`/usr/bin/gnat`, GPRBUILD Pro 18.0w). All 29
  targets passed:
  - `test-validation-minute-benchmarks` (O0 and O2: golden, identity, oracle
    and detection controls) and `test-external-validation-minute-benchmarks`;
  - portfolio, account, performance and benchmark minute core and external;
  - validation minute core and external; minute walk and its external;
  - VALIDATION-011 and VALIDATION-012 with their externals;
  - daily `test-validation`, `test-validation-sensitivity`,
    `test-validation-continuous`, `test-validation-benchmarks` and
    `test-validation-continuous-sensitivity`, each with its external;
  - `test-examples`.
- **CI-pinned Alire toolchain.** After `alr -n update`, `gnat_native` 14.2.1
  (`.../toolchains/gnat_native_14.2.1_06bb3def/bin/gnat`, reporting GNAT
  14.2.0) and `gprbuild` 25.0.1 (`.../gprbuild_25.0.1_9a2e6cfb`, reporting
  GPRBUILD 25.0.0). Passed:
  - `test-validation-minute-benchmarks` and its external and `-sqlite`
    targets;
  - the VALIDATION-012 minute targets and their SQLite target;
  - `test-benchmarks-minute` (with SQLite);
  - `test-validation-minute-continuous-sqlite` and `test-minute-walk-sqlite`.
- All assertions and overflow checks (`-gnata -gnato`) are enabled at O0 and
  O2.

## CI

The new focused checks were added as one extra step to the existing parallel
`minute-cost-sensitivity` (Alire) and `minute-cost-sensitivity-debian` jobs.
Those jobs took 5m26s or less for PR #80. The new targets took 42 s, 18 s
and 25 s locally under Alire. The serial `alire` job, at 25m30s of its 30
minutes, is unchanged. Checks, timeouts, permissions and toolchain pins are
unchanged. The mutation and benchmark campaigns stay local:
`make mutate-validation-minute-benchmarks` and
`make benchmark-validation-minute-benchmarks`.

## Documentation

New pages:

- `docs/intraday-continuous-benchmarks.md`, the guide. It covers the
  policies, continuous funding, choosing the benchmark first, costs and
  eligibility, alignment, whole-run versus fold statistics, release versus
  session drawdown, staleness and unavailability, cost-sensitivity
  integration, the identity framing, admission and limitations.
- `docs/example-minute-continuous-benchmarks.md`, the example page.

Updated:

- `README.md` and `docs/architecture.md`;
- `docs/intraday-continuous.md`, `docs/intraday-continuous-cost-sensitivity.md`,
  `docs/intraday-benchmarks.md` (the `Inspect` visitor) and
  `docs/validation.md`;
- `docs/index.html`;
- `docs/gnatdoc/api-scope.json`, `authored.json`, `enhance.toml`,
  `source-native-bodies.json` and `docs/gnatdoc/tests/test_docs.py`.

The example `examples/ada/example_minute_continuous_benchmarks.adb` has its
expected output and is registered in `api_examples.gpr` and
`run_examples.py`.

Publication pins were refreshed with `make docs-source-pin-adopt` using
GNATdoc 26.0.0 (20260415), the Alire `gnatdoc_bin` release:

- newly authorized: `docs/example-minute-continuous-benchmarks.md`,
  `docs/intraday-continuous-benchmarks.md`,
  `examples/ada/example_minute_continuous_benchmarks.adb`;
- changed: `docs/architecture.md`, `docs/index.html`,
  `docs/intraday-benchmarks.md`, `docs/intraday-continuous-cost-sensitivity.md`,
  `docs/intraday-continuous.md`, `docs/validation.md`.

Gate results:

- `make test-docs`: 113 tests OK.
- `make docs-guard`: no regressions; 4 new declarations checked; authored
  evidence and policy files listed for review.
- `make docs-check`: 10 packages, 115 files, regeneration byte-identical.
- `make docs-inventory`: 158 specifications classified.
- `alr -n exec -- make docs-coverage`: 0 gaps (113/113).
- `make docs-browser` (Chromium, with `PLAYWRIGHT_MODULE` pointing at the
  primary checkout's installed `@playwright/test`; nothing installed in
  the worktree): 141 source links, 75 guides and 38 highlighted examples
  verified, with no request leaving loopback.

## Limitations and deferred work

- The passive investment is the existing price-return simulation: one
  instrument and one decision; no dividends, interest, corporate actions,
  liquidity or partial fills; no EOF liquidation.
- (R1, corrected in R2) Zero passive equity is reachable through tick
  rounding, although the investment never sells. It makes the relative drawdown
  of every clock that observes it unavailable for the whole run, even if the
  price recovers. It makes that clock's mean, tracking error and information
  ratio unavailable only if another observation follows on that clock.
- An active strategy rerun cannot be expressed as a compiling mutation:
  `Compare` has no factory or strategy in scope. Non-reexecution is asserted
  instead, by unchanged monitored factory, start, finish and build counts and
  by unchanged `Cost.Factory_Calls`.
- Fold attribution is descriptive, not a statistical test. Bootstrap,
  confidence intervals, multiple-testing corrections, PBO/CSCV and regime
  attribution of benchmark comparisons are deferred to later tasks.
## R1 — corrective review

Reviewed `a939c02c8d6c491ef83790bc1b96625b2b50a35c` (tree
`4edb3ec30b2fe64597d530c302f361f1df3ee4ee`). R1 adds follow-up commits only.
All previously accepted goldens, identities and financial values are unchanged.
Every reviewer reproducer was first repeated on the reviewed revision.

### 1. Zero passive equity is reachable

- **Failure.** The record and the PR said it was not. The reviewer's case ran
  on the reviewed Ada binary with the predicted path, so the engine was right
  and only the claim and the coverage were wrong.
- **Evidence.** 100 ticks buy ten share quanta at $10 at opening 3 (decision at
  evaluation 1, cash 0, no sale). At $0.000001 they round to zero ticks.

| Scenario | Passive equity, ticks | Undefined release / session | Drawdown release / session | Terminal wealth, cumulative | Fold excess, ticks |
|---|---|---|---|---|---|
| Recovers | 100 100 100 0 0 100 100 100 100 100 | 2 / 1 | none / none | 1, 0 | +100, -100 |
| Terminal zero | 100 100 100 0 0 0 0 0 0 0 | 6 / 1 | none / none | none, none | +100, 0 |
| Interior zero | 100 100 100 0 100 100 100 100 100 100 | 1 / 0 | none / 0 | 1, 0 | 0, 0 |

  In the first two, fold 1 exits and fold 2 enters at zero, and fold 2 has no
  passive or excess return. Active returns stay defined. Terminal zero keeps
  exact endings (100 and 0 ticks) and an arithmetic excess of 100%.
- **Fixed shares.** The VALIDATION-011 one-quantum prices with `Fixed_Shares`
  give 1 0 0 0 0 1 1 1 1 1 ticks: opening 3 ties with release 2 and settles
  first. Four release returns and one session return are undefined.
- **Regression.** `Zero_Passive` and `Zero_Fixed_Shares` in the Ada driver,
  literal hand-derived checks of the oracle, and 18 cases in the v2 campaign.

### 2. Invalid executions are rejected

- **Assertions.** The classifier accepted signal -9 and a `STORAGE_ERROR` with a
  matching prefix. It now requires exit status 1, standard error holding one
  GNAT report, and the exact exception name and whole message. No expected
  message has a variable field.
- **Identity.** `identity-head-INVALID` was accepted. The whole output must now
  match 13 record patterns in order; anything else exits 4.
- **Counts.** 10**25 undefined releases earned exit 3 and credit for 1,111
  executions. Each record is now checked against the admitted geometry, the Ada
  type ranges and its own count identities before any comparison. Impossible
  records exit 4. Possible wrong values are still discrepancies.
- **Regression.** The detection suite grew from 10 to 23 tests. The identity and
  count reproducers run end to end, alone and beside a genuine discrepancy; the
  assertion reproducers run against the classifier. 39 impossible values and 8
  possible wrong ones are checked on one real record. The original controls
  remain.
- **VALIDATION-012.** Its classifier, oracle and identity files are unchanged, so
  its mutation campaign was not rerun; its classifier tests were. Its own
  assertion rule still has the weakness described above.

### 3. A real repeated execution

- **Failure.** The fault only incremented `Starts` more than once.
- **Correction.** The engine's `Portfolio_Starts` counts at the runner's `Start`
  call for each passive portfolio. It is a protected, process-wide public
  counter outside every identity. The fault now runs a complete extra passive
  portfolio per later fold while `Compare`'s own counter advances once.
- **Evidence.** Three clean comparisons start 3 portfolios, the mutant 6. The
  mutant's full oracle output is clean, so financial output cannot reveal it.
  Every admission rejection is asserted to start none.
- **Equal-time opening.** The new `Eligibility` check has an active side that
  never trades, so only the passive purchase can fail it. The fault also relaxes
  the ledger's causality guard, which otherwise stops the run first.
- **Names.** Twelve other fault names now say what the edit does.
- **Changed reasons.** The first R1 campaign stopped at allocated-capital sizing:
  the new zero-passive check failed before the oracle ran, and the harness
  refused to count it. Four faults are now caught earlier, by a new directed
  check or by the excess check, and expect that message: allocated-capital
  sizing, unavailable return as zero, reversed excess and the lost pending
  target. The complete campaign was then rerun from the start.
- **Limitation.** An active rerun still cannot be written as a compiling fault.

### 4. Reported excess is reconciled

The published `Excess_Profit` values were never summed. `Attribute` now reads
them back, requires each to equal its two sides' difference and requires the sum
to equal both the accumulated sides and the whole-run excess. The sum uses
`Exact_Change` (38 digits). The driver repeats this from equities. One fault
corrupts a single stored value and is caught as `minute_benchmark_fold_excess`;
a second also removes the engine checks and is caught by the driver.

### 5. Supplemental campaign

v1 is unchanged: seed 130013, 1,300 cases, and the SHA-256 of all encoded inputs
and predictions equals the reviewed revision's. v2 (seed 130113) has 1,296
generated cases, nine for each combination of plan kind, policy, strategy mode,
width, lag and passive warm-up, plus the 18 zero-equity cases. Both use the same
validation. A cell counts only when the program's own validated record shows it,
and an empty cell is an evidence error.

| Campaign | Cases | Successful | Invalid / selection / clock | Exact | Ratios | Mismatches, errors |
|---|---|---|---|---|---|---|
| v1 | 1,300 | 1,111 | 77 / 75 / 37 | 204,970 | 13,469 | 0, 0 |
| v2 | 1,314 | 1,314 | 0 / 0 / 0 | 248,971 | 15,693 | 0, 0 |

Successful v2 comparisons:

| Plan | Cash | Fixed shares | Allocated |
|---|---|---|---|
| Fixed | 144 | 144 | 150 |
| Rolling | 144 | 144 | 150 |
| Expanding | 144 | 144 | 150 |

| Strategy | Width 1 | Width 2 |
|---|---|---|
| Fixed rule | 342 | 324 |
| Account-aware | 324 | 324 |

| Behavior | Count |
|---|---|
| Immediate / lagged publication | 657 / 657 |
| Without / with passive warm-up | 666 / 648 |
| Account-aware with fills on both instruments | 134 |
| Acquisition in a later fold with any deferral (R2: 48 deferred before the boundary, 8 only after it) | 56 |
| Fractional purchase | 413 |
| Zero passive equity / recovery from it | 18 / 10 |
| Full cross: cells covered / fewest per cell | 144 of 144 / 9 |

### 6–8. Bytecode, documentation and Inspect

- The eight `.pyc` files are removed and `__pycache__/` and `*.py[cod]` are
  ignored. Qualification ran in fresh worktrees with `python3 -B`.
- The example, its page, the guide and the Case A3 comments are corrected. Both
  Case A3 purchases fill at opening 3, now asserted by the driver.
- `Inspect` has direct tests in `test_benchmarks_minute.adb`: omitted and null,
  one call with the completed ledger, exception and message unchanged, no
  result, `Profile` untouched, success afterward, and equal evidence,
  identities and pairs with and without it.

### 9. Qualification

Every command ran in a clean detached worktree and left it clean. All exit
statuses are 0 except the first mutation run explained above. `d57a137` is the
first R1 commit. `fba7a91` later changed only the driver, its Python controls
and the mutation list, so the focused targets were repeated there. The host was
shared with unrelated jobs, so durations are not performance evidence.

- **System** (`/usr/bin/gnat` 14.2.0, `/usr/bin/gprbuild` Pro 18.0w), `d57a137`:
  `test-validation-minute-benchmarks`, `test-benchmarks-minute-core`,
  `test-performance-minute-core`, `test-validation-minute-continuous`,
  `test-validation-minute-continuous-sensitivity`,
  `test-validation-minute-core`, `test-minute-walk`,
  `test-validation-benchmarks`, each with its external consumer;
  `test-portfolio-minute-core`; `test-examples`; `mutate-benchmarks-minute`;
  `benchmark-validation-minute-benchmarks`.
- **System**, `fba7a91`: `test-validation-minute-benchmarks`, its external
  consumer, `test-benchmarks-minute-core` and the complete
  `mutate-validation-minute-benchmarks`.
- **CI-pinned Alire** (after `alr -n toolchain --select --local` and `alr -n
  update`: `gnat_native_14.2.1_06bb3def/bin/gnat`, reporting GNAT 14.2.0, and
  `gprbuild_25.0.1_9a2e6cfb/bin/gprbuild`, reporting GPRBUILD 25.0.0),
  `d57a137`: `test-validation-minute-benchmarks`,
  `test-validation-minute-continuous` and
  `test-validation-minute-continuous-sensitivity`, each with its external and
  `-sqlite` targets; `test-benchmarks-minute`; `test-examples`.
- **CI-pinned Alire**, `fba7a91`: the three focused targets again.
- O0 and O2 run with assertions and overflow checks, and each minute validation
  golden is compared at both.
- **Documentation**, GNATdoc 26.0.0 (20260415), `d57a137`: `test-docs` (113
  tests), `docs-guard` (no regressions), `docs-check` (115 files, byte-identical
  regeneration), `docs-inventory` (158 specifications, 288 bodies),
  `docs-coverage` through Alire (0 gaps), `docs-browser` (75 guides, 141 source
  links). No later commit changes a published input.
- **Publication inputs.** R1 newly authorizes none. Changed:
  `docs/example-minute-continuous-benchmarks.md`, `docs/intraday-benchmarks.md`,
  `docs/intraday-continuous-benchmarks.md` and
  `examples/ada/example_minute_continuous_benchmarks.adb`. `authored.json` and
  `enhance.toml` were refreshed with `make docs-source-pin-adopt`.
- **Mutations.** All 32 faults were detected, and clean controls passed before
  the first and after every fault. See
  [VALIDATION-013-mutations.txt](VALIDATION-013-mutations.txt).
- **Benchmark.** Retained bytes and charges are unchanged. See
  [VALIDATION-013-benchmark.txt](VALIDATION-013-benchmark.txt).

## R2 — evidence validation and coverage accounting

Reviewed `7d48d72ca4a1ca7c2118f81e7f3166797ccf2f8f` (tree
`0c6fb104617877b4d1e86fe9f85e773ae01e8263`). R2 adds follow-up commits only and
changes qualification, tests and documentation. No production Ada source, API,
identity, golden or generated input changed. The SHA-256 digests of all encoded
v1 and v2 inputs and of all predictions equal the reviewed revision's.

### 1. Printed types

The oracle bounded some integers by the Ada component's type instead of the type
the driver prints. Each field now has the range of its printed type, or a
tighter one from the admitted geometry:

| Printed as | Fields | Range |
|---|---|---|
| `Money.Amount` | equities, cash, notional, commissions, slippage | 0 .. 10^37 - 1 |
| `Money.Amount`, signed | whole-run excess profit, net profit of each side | -(10^37 - 1) .. 10^37 - 1 |
| `Long_Long_Integer` | fold excess profit | -2^63 .. 2^63 - 1 |
| Share quantity | target, fill, holding | 0 (fill: 1) .. ceiling |
| Execution price | fill price | 1 .. 10^18 - 1 |
| `Natural` | ordinals, counts, flags | the admitted geometry |

The fold excess component is an `Exact_Change`, but the driver prints it through
`Long_Long_Integer`. R2 validates that printed range and leaves the driver's
output alone. No field is printed as an `Exact_Change`, so that range is gone
from the schema.

### 2. Session and fold geometry

`geometry` derives the session endpoints and each fold's first evaluation, last
evaluation and session count from the admitted days and plan, without a ledger.
Those fields must equal it. Endpoints therefore increase and end at the
evaluation count, folds hold whole sessions, and their session counts sum to the
whole run's. A partition that is consistent with itself but is not the admitted
one is invalid too. Session drawdown locations must be session endpoints.

These fields can no longer yield a discrepancy: a program that reports another
partition produces invalid evidence. The compiled fault "fold session count uses
the release clock" is unaffected, because its golden and identity detect it.

### Reproducers

Each was run end to end on both revisions. Fields and cases count from zero.

| Change | R1: exit, executions, errors | R2: exit, executions, errors |
|---|---|---|
| v1 case 1 field 6, 3764432500 to 10^37 | 3, 1,111, 0: detected | 4, 1,110, 1: rejected |
| v2 case 1302 field 127, 100 to 2^63 | 3, 1,314, 0: detected | 4, 1,313, 1: rejected |
| v2 case 1302 field 100, 1 to 2 | 3, 1,314, 0: detected | 4, 1,313, 1: rejected |
| v2 case 1302 field 96, 5 to 6 | 3, 1,314, 0: detected | 4, 1,313, 1: rejected |

"Rejected" means by both `oracle_detection` and `oracle_clean`.

### Controls

The suite grew from 23 to 31 tests; the original 23 remain.

- **End to end.** The four reproducers and the two negative counterparts
  (-10^37 and -2^63 - 1), each alone and beside a genuine discrepancy in the same
  campaign. Every run exits 4, credits one execution fewer, names the changed
  field and is rejected by both classifiers.
- **Boundaries.** For 21 fields, the first and last legal values stay possible
  values and the values just outside are invalid.
- **Geometry.** 16 altered partitions of a record with two folds of two sessions
  are invalid. A wrong equity in the same record is a mismatch while the
  partition is intact and is not reported once it is broken.
- **Rules.** Ten scratch edits each weakened one new rule. The first pass missed
  one, a fold's last evaluation, so two controls were added; all ten are now
  caught.

### 3. Cross-boundary deferral

R1 counted 56 records with a fill, any deferral and an acquisition fold after the
decision fold, and called them deferred acquisitions across a boundary. That
does not show a refusal before the boundary. v2 now has four counters, read from
the reported per-fold deferrals, pending flags and acquisition fold:

| Counter | Definition | Count |
|---|---|---|
| Carried | pending at a fold's exit and at the next fold's entry, filled later or not | 158 |
| Any deferral | filled in a fold after the decision, with a deferral anywhere | 56 |
| Deferred before | refused in a fold it left pending, then filled in a later fold | 48 |
| Deferred after | filled in a later fold, refused in that fold and in none before it | 8 |

An empty counter is an evidence error, like every v2 cell. The eight cases are
205, 634, 697, 788, 986, 998, 1157 and 1255. This confirms the reviewer's
56/48/8. A control recomputes all four sets from the order of ledger events, and
another checks case 205: decided at 1, boundary after 3, refused at 4, bought
at 5.

### 4. Zero first reached at the final observation

The guide said that a zero always removes that clock's moments. It does so only
if another observation follows on the clock, because a return divides by the
previous equity. The analyzer was right and is unchanged.

`Zero_Passive` has a fourth real execution, `Final_Only`. Active equity stays at
100 ticks; passive equity is 100 for nine observations and then 0.

| Value | Release | Session |
|---|---|---|
| Undefined returns | 0 | 0 |
| Ties / wins / losses | 9 / 1 / 0 | 1 / 1 / 0 |
| Mean | 1/10 | 1/2 |
| Sample tracking error | sqrt(1/10) | sqrt(1/2) |
| Information ratio | sqrt(1/10) | sqrt(1/2) |
| Relative drawdown | unavailable | unavailable |

Terminal relative wealth and cumulative relative return are unavailable. Excess
profit is exactly 100 ticks and arithmetic excess return is 1. The driver
asserts all of this, with the established 1e-12 tolerance for ratios. The Python
control derives the mean, variance and squared information ratio in exact
fractions. The driver now also asserts which moments are available in the three
earlier scenarios. Those executions are unchanged, and the new one is not in v2,
so the campaign inputs stay as reviewed.

### Qualification

Every command ran in a clean detached worktree, exited 0 and left it clean.
`a155425` holds the corrections. `35563d8` adds the two fold-end controls to the
Python suite. `2b12e80` adds this section and one guide wording change. The
commit that adds this subsection changes only `docs/tasks/`. The host was shared,
so durations are not performance evidence.

- **System** (GNAT 14.2.0, GPRBUILD Pro 18.0w), `35563d8`:
  `test-validation-minute-benchmarks`, `test-benchmarks-minute-core`,
  `test-performance-minute-core`, `test-validation-minute-continuous` and
  `test-validation-minute-continuous-sensitivity`, each with its external
  consumer; `test-examples`.
- **CI-pinned Alire** (`gnat_native_14.2.1_06bb3def`, reporting GNAT 14.2.0, and
  `gprbuild_25.0.1_9a2e6cfb`, reporting GPRBUILD 25.0.0), `35563d8`:
  `test-validation-minute-benchmarks` with its external and `-sqlite` targets;
  `test-benchmarks-minute`; `test-validation-minute-continuous-sqlite`;
  `test-validation-minute-continuous-sensitivity-sqlite`.
- **Oracle**, O0 and O2, both toolchains: v1 1,111 executions, 204,970 exact
  values and 13,469 ratios; v2 1,314, 248,971 and 15,693. No mismatches and no
  evidence errors. Goldens and identities match, and all 31 controls pass.
- **Mutations**, system GNAT, `a155425`: 32 of 32 detected for the expected
  reasons, with clean controls before the first and after every fault. See
  [VALIDATION-013-mutations.txt](VALIDATION-013-mutations.txt).
- **Documentation**, GNATdoc 26.0.0, `2b12e80`: `test-docs` (113 tests),
  `docs-guard`, `docs-check` (115 files, byte-identical regeneration),
  `docs-inventory` (158 specifications, 288 bodies), `docs-coverage` through
  Alire (0 gaps) and `docs-browser` (75 guides, 141 source links).
- **Publication inputs.** R2 newly authorizes none. Changed:
  `docs/intraday-continuous-benchmarks.md`. `authored.json` and `enhance.toml`
  were refreshed with `make docs-source-pin-adopt`.
- **Benchmark.** Not repeated: no production source, benchmark program or
  generated input changed, so the R1 evidence stands.
- **Hosted CI on R1.** The Alire pull-request job on `7d48d72` was cancelled
  after 30m14s; the equivalent push job passed in 21m10s. R2 leaves the workflow
  unchanged.
