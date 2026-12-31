--  SPDX-License-Identifier: Apache-2.0

private with Ada.Containers.Vectors;
with Market.Validation.Sensitivity;
with Market.Validation.Sensitivity.Scenarios;

generic
package Market.Validation.Intraday.Holdouts.Continuous.Sensitivity is
   --  Select winners once per chronological fold at the designated baseline
   --  costs, then replay each other scenario sequentially on its own funded
   --  minute ledger with the same frozen typed winners. Every scenario
   --  recomputes strategy decisions, affordability, fills, cash deferrals,
   --  positions, basis, retirements and valuations; nothing is subtracted
   --  from baseline equity. The baseline is the ordinary continuous result
   --  and is not rerun. Only baseline training may use workers. Serialize
   --  access to an experiment; do not retain references given to visitors.

   --  Existing explicit scenario definitions, grids and identities.
   package Scenarios renames Validation.Sensitivity.Scenarios;
   --  Exact signed USD quanta for differences.
   subtype Exact_Change is Validation.Sensitivity.Exact_Change;
   --  Nonnegative cumulative admission units.
   subtype Work_Count is Validation.Sensitivity.Work_Count;

   --  Inclusive cumulative ceilings. F folds, N raw candidates, S scenarios,
   --  W instruments; T, H and L are per-fold training (with history),
   --  isolated warm-up and live releases.
   type Limits is record
      --  Maximum scenarios, including the baseline.
      Scenario_Count : Natural := Scenarios.Max_Scenarios;
      --  Maximum scheduled folds.
      Folds : Natural := 1_024;
      --  F times N baseline training candidates.
      Candidates : Work_Count := 262_144;
      --  F times S live strategy lifecycles.
      Lifecycles : Work_Count := 1_048_576;
      --  F times (N + S) potential simulations.
      Simulations : Work_Count := 1_310_720;
      --  W times the sum of max(1, N) times T.
      Training : Work_Count := 268_435_456;
      --  S times W times the sum of H.
      Warm_Up : Work_Count := 268_435_456;
      --  S times W times the sum of L.
      Live : Work_Count := 268_435_456;
      --  S times the sum of L.
      Valuations : Work_Count := 67_108_864;
      --  S times (2 W sum(L) + W (3 F - 1)) owned financial records.
      Records : Work_Count := 536_870_912;
      --  F N shared ranking rows, F winners, S scenario rows and S F lifecycle rows.
      Retained_Rows : Work_Count := 4_194_304;
      --  Per-fold baseline training and lifecycle ceilings.
      Per_Fold : Budget := (others => <>);
   end record;

   --  Geometry for an admission estimate, independent of any replay.
   type Shape is record
      --  Scheduled folds, F.
      Folds : Work_Count;
      --  Raw candidates per fold, N.
      Candidates : Work_Count;
      --  Scenarios including the baseline, S.
      Scenarios : Work_Count;
      --  Instruments, W.
      Instruments : Work_Count;
      --  Sum of training releases including training history.
      Training_Releases : Work_Count;
      --  Sum of isolated live warm-up releases.
      Warm_Up_Releases : Work_Count;
      --  Sum of live evaluation releases.
      Live_Releases : Work_Count;
   end record;

   --  Actual reservations, measured retained bytes and optional wall seconds.
   --  No field is hashed.
   type Statistics is record
      --  Scheduled folds and ordered scenarios.
      Folds, Scenarios : Natural := 0;
      --  Reserved units, in the units of Limits.
      Candidates, Lifecycles, Simulations, Training, Warm_Up, Live, Valuations, Records,
        Retained_Rows : Work_Count := 0;
      --  Largest per-fold baseline charge, in the units of Budget.
      Per_Fold : Budget := (others => 0);
      --  Measured inline bytes of shared rankings and typed winners, stored once.
      Training_Bytes : Long_Long_Integer := 0;
      --  Measured bytes of all scenario ledgers and lifecycle evidence.
      Financial_Bytes : Long_Long_Integer := 0;
      --  Admission, baseline training and ranking, baseline live execution,
      --  additional scenario execution, and evidence plus identity seconds.
      Admission_Seconds, Training_Seconds, Baseline_Seconds, Stress_Seconds,
        Evidence_Seconds : Duration := 0.0;
   end record;

   --  Check every cumulative ceiling with checked arithmetic; no allocation.
   --  @param Item Geometry, possibly far beyond any replay.
   --  @param Bounds Ceilings to enforce.
   --  @return Reservation with zero byte and timing fields.
   --  @exception Limit_Exceeded Folds, Scenarios or Instruments is zero (message
   --  minute_cost_sensitivity_shape), a product or sum overflows (message
   --  minute_cost_sensitivity_overflow), or a ceiling is exceeded (message
   --  minute_cost_sensitivity_ followed by the lowercase Limits field name, or by
   --  scenarios for Scenario_Count).
   function Reserve (Item : Shape; Bounds : Limits) return Statistics;

   --  Sanitized failure after admission. The message names the scenario
   --  ordinal and, where applicable, fold and execution phase; never the text
   --  of an exception raised by a strategy, factory or sink.
   Scenario_Failure : exception;

   --  Owned immutable experiment. Finalization frees every scenario ledger
   --  and the single shared frozen schedule; never relies on caller inputs.
   type Experiment (<>) is limited private;

   --  Train fixed-share candidates once at baseline costs, then replay the
   --  frozen winners under every other scenario after complete admission.
   --  @param Input Immutable admitted source borrowed until return.
   --  @param Split Adjacent geometry, as for Continuous.Run_Fixed.
   --  @param Values Typed axes used only by baseline training.
   --  @param Source Strategy version and admission provenance.
   --  @param Settings Common minute finance; each scenario replaces only its costs.
   --  @param Rate Trading sessions per year for every performance view.
   --  @param Rules Baseline training filters only.
   --  @param By Baseline training objectives only.
   --  @param Costs Ordered definitions with an explicit baseline ordinal.
   --  @param Create Fresh strategy factory receiving the frozen winner and
   --  the effective settings of the scenario being executed.
   --  @param Bounds Cumulative ceilings checked before any factory.
   --  @param Execution Baseline training policy; scenarios always run sequentially.
   --  @param Measure Record wall seconds outside every identity.
   --  @return Owned experiment in scenario order.
   --  @exception Invalid_Plan Unsupported geometry.
   --  @exception Limit_Exceeded Admission would exceed a ceiling.
   --  @exception Selection_Failure (Continuous) A baseline fold has no eligible winner.
   --  @exception Scenario_Failure Training, execution or evidence failed,
   --  including per-result workload that does not reconcile with the
   --  reservation (unreconciled_workload); no partial result.
   --  @exception Invalid_Configuration (Optimization.Intraday_Analysis) Invalid ranking or filter.
   --  @exception Invalid_Metric (Optimization.Intraday_Analysis) Nonfinite ratio bound in a filter.
   --  @exception Invalid_Configuration (Market.Backtest) Invalid finance for some scenario.
   --  @exception Invalid_Execution_Policy (Market.Optimization) Parallel capacity cannot admit
   --  one training simulation of a nonempty raw grid.
   function Run_Fixed
     (Input : Replay.Intraday.Snapshot; Split : Windows.Configuration;
      Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : Backtest.Intraday.Portfolios.Configuration;
      Rate : Backtest.Intraday.Performance.Frequency;
      Rules : Optimization.Intraday_Analysis.Filters;
      By : Optimization.Intraday_Analysis.Objectives;
      Costs : Scenarios.Scenario_Set;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Intraday.Portfolios.Configuration)
         return Strategies.Intraday.Strategy'Class;
      Bounds : Limits := (others => <>);
      Execution : Optimization.Execution_Policy := Optimization.Sequential;
      Measure : Boolean := False) return Experiment;

   --  As Run_Fixed, for strategies that observe their own scenario's settled
   --  account. Decisions may therefore differ between scenarios.
   --  @param Input Immutable admitted source borrowed until return.
   --  @param Split Adjacent geometry.
   --  @param Values Typed axes used only by baseline training.
   --  @param Source Strategy version and admission provenance.
   --  @param Settings Common minute finance; each scenario replaces only its costs.
   --  @param Rate Trading sessions per year.
   --  @param Rules Baseline training filters only.
   --  @param By Baseline training objectives only.
   --  @param Costs Ordered definitions with an explicit baseline ordinal.
   --  @param Create Fresh account-aware factory receiving effective scenario settings.
   --  @param Bounds Cumulative ceilings checked before any factory.
   --  @param Execution Baseline training policy only.
   --  @param Measure Record wall seconds outside every identity.
   --  @return Owned experiment in scenario order.
   --  @exception Scenario_Failure Training, execution or evidence failed,
   --  including per-result workload that does not reconcile with the
   --  reservation (unreconciled_workload); no partial result.
   function Run_Account
     (Input : Replay.Intraday.Snapshot; Split : Windows.Configuration;
      Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : Backtest.Intraday.Portfolios.Configuration;
      Rate : Backtest.Intraday.Performance.Frequency;
      Rules : Optimization.Intraday_Analysis.Filters;
      By : Optimization.Intraday_Analysis.Objectives;
      Costs : Scenarios.Scenario_Set;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Intraday.Portfolios.Configuration)
         return Backtest.Intraday.Portfolios.Account_Strategy'Class;
      Bounds : Limits := (others => <>);
      Execution : Optimization.Execution_Policy := Optimization.Sequential;
      Measure : Boolean := False) return Experiment;

   --  Exact and performance evidence of one completed scenario ledger.
   type Evidence is record
      --  Final balances in USD ticks: equity, net profit, actual fees, slippage
      --  embedded in fills, gross buy and sell notional, realized and
      --  unrealized profit, remaining acquisition basis and cash.
      Final_Equity, Net_Profit, Commissions, Slippage, Buy_Notional, Sell_Notional,
        Realized, Unrealized, Basis, Cash : Backtest.Money.Amount := 0;
      --  Successful purchases and sales, refused attempts, missing openings,
      --  boundary cancellations, final unresolved targets, carried held and
      --  flat marks, and accepted intentions.
      Buys, Sells, Cash_Deferrals, Missing_Openings, Cancellations, Unresolved,
        Stale_Held, Stale_Flat, Intentions : Natural := 0;
      --  Release and session views over the uninterrupted ledger.
      Performance : Backtest.Intraday.Performance.Summary;
   end record;

   --  Observed minus baseline, converted to wide types before subtraction.
   --  A metric difference is available only when both operands are.
   --  Positive drawdown differences denote deeper drawdowns.
   type Difference is record
      --  Exact monetary differences in USD ticks, in Evidence order.
      Final_Equity, Net_Profit, Commissions, Slippage, Buy_Notional, Sell_Notional,
        Realized, Unrealized, Basis, Cash : Exact_Change := 0;
      --  Signed count differences, in Evidence order.
      Buys, Sells, Cash_Deferrals, Missing_Openings, Cancellations, Unresolved,
        Stale_Held, Stale_Flat, Intentions : Long_Long_Integer := 0;
      --  Total return, CAGR, release and session maximum drawdown, release and
      --  session Sharpe, annualized session volatility and annualized session Sharpe.
      Total_Return, CAGR, Release_Drawdown, Session_Drawdown, Release_Sharpe, Session_Sharpe,
        Annualized_Volatility, Annualized_Sharpe : Backtest.Performance.Metric := (Available => False);
      --  Signed changes in undefined release and session returns and in
      --  stale release valuations.
      Release_Undefined, Session_Undefined, Stale_Valuations : Long_Long_Integer := 0;
   end record;

   --  Owned scenario summary; full evidence stays in the experiment.
   type Outcome is record
      --  Admitted definition including its display-only label.
      Definition : Scenarios.Scenario;
      --  Effective minute settings actually executed for this scenario.
      Settings : Backtest.Intraday.Portfolios.Configuration;
      --  True only at the designated baseline ordinal.
      Is_Baseline : Boolean := False;
      --  Completed financial and performance evidence.
      Observed : Evidence;
      --  Observed minus baseline; exactly zero (or unavailable) for the baseline.
      Change : Difference;
      --  Continuous trace digest and continuous validation identity.
      Trace, Validation_ID : Optimization.Digest;
      --  market-validation-minute-cost-scenario-v1 identity, without labels.
      ID : Optimization.Digest;
   end record;

   --  Actual fold accounting for one side of a comparison.
   type Fold_Finance is record
      --  Balances before the first opening and after the last publication.
      Opening, Closing : Backtest.Intraday.Portfolios.Balances;
      --  Incremental profit, fees, slippage, notional and execution counts.
      Changes : Activity;
      --  Unresolved targets retired at this exit (zero for the final fold).
      Cancelled : Natural := 0;
      --  Unresolved targets at exit before retirement.
      Unresolved : Natural := 0;
      --  Change divided by opening equity; absent for zero opening equity.
      Period_Return : Backtest.Performance.Metric;
   end record;

   --  Same-fold scenario versus baseline, with the shared frozen selection.
   type Fold_Comparison is record
      --  Scenario and chronological fold ordinals.
      Scenario, Fold : Positive;
      --  Frozen winner's raw training ordinal.
      Candidate : Positive;
      --  Winner parameter and baseline configuration identities (training provenance),
      --  training slice digest and selection-v2 digest.
      Parameter_ID, Configuration_ID, Training_ID, Selection_ID : Optimization.Digest;
      --  Scenario and baseline fold evidence.
      Observed, Reference : Fold_Finance;
      --  Exact observed minus baseline incremental differences in USD ticks.
      Profit, Commissions, Slippage, Buy_Notional, Sell_Notional : Exact_Change;
      --  Observed minus baseline fold activity counts.
      Buys, Sells, Cash_Deferrals, Missing_Openings, Cancelled : Long_Long_Integer;
      --  Observed minus baseline period return when both are available.
      Return_Change : Backtest.Performance.Metric;
   end record;

   --  Count ordered scenarios.
   --  @param Item Completed experiment.
   --  @return Number of scenarios, including the baseline.
   function Count (Item : Experiment) return Positive;

   --  Locate the designated baseline.
   --  @param Item Completed experiment.
   --  @return One-based baseline ordinal in caller order.
   function Baseline (Item : Experiment) return Positive;

   --  Count chronological folds shared by every scenario.
   --  @param Item Completed experiment.
   --  @return Number of folds.
   function Folds (Item : Experiment) return Positive;

   --  Read one owned scenario summary.
   --  @param Item Completed experiment.
   --  @param Ordinal One-based scenario ordinal.
   --  @return Copy independent of Item.
   --  @exception Constraint_Error Ordinal exceeds Count.
   function At_Ordinal (Item : Experiment; Ordinal : Positive) return Outcome;

   --  Borrow the completed continuous result of one scenario, including its
   --  folds, uninterrupted ledger, trace and Describe. Nothing executes.
   --  Its Workload reports that result's own work: baseline training is
   --  charged only to the baseline. Summed over every ordinal, Workload
   --  equals Profile, except that Retained_Rows adds the F shared winners
   --  and the S scenario rows, which belong to the experiment.
   --  @param Item Completed experiment.
   --  @param Ordinal One-based scenario ordinal.
   --  @param Process Synchronous read-only visitor; must not retain Run.
   --  @exception Constraint_Error Ordinal exceeds Count. Visitor exceptions propagate.
   procedure Visit (Item : Experiment; Ordinal : Positive; Process : not null access procedure (Run : Result));

   --  Compare one fold of a scenario with the same fold of the baseline.
   --  Constant work per instrument; nothing executes.
   --  @param Item Completed experiment.
   --  @param Scenario One-based scenario ordinal.
   --  @param Fold One-based fold ordinal.
   --  @return Owned comparison including the frozen selection provenance.
   --  @exception Constraint_Error Scenario or Fold exceeds its count.
   function Compare_Fold (Item : Experiment; Scenario, Fold : Positive) return Fold_Comparison;

   --  Identify the frozen chronological selections.
   --  @param Item Completed experiment.
   --  @return market-validation-minute-frozen-schedule-v1 digest.
   function Schedule_ID (Item : Experiment) return Optimization.Digest;

   --  Identify the complete ordered experiment.
   --  @param Item Completed experiment.
   --  @return market-validation-minute-cost-sensitivity-v1 digest.
   function Identity (Item : Experiment) return Optimization.Digest;

   --  Read reservations and optional measurements.
   --  @param Item Completed experiment.
   --  @return Owned copy; never hashed.
   function Profile (Item : Experiment) return Statistics;

   --  Count factory invocations made by this experiment, including training.
   --  @param Item Completed experiment.
   --  @return F (N + S) for complete grids without exclusions; fewer with exclusions.
   function Factory_Calls (Item : Experiment) return Work_Count;

private
   --  Sole owner of one scenario's limited continuous result.
   type Run_Access is access Result;
   --  One scenario: its owned run and fixed-size summary.
   type Row is record
      --  Null until that scenario completes.
      Run : Run_Access;
      --  Valid only after the whole experiment completes.
      Summary : Outcome;
   end record;
   --  Rows in caller scenario order.
   package Rows is new Ada.Containers.Vectors (Positive, Row);
   --  Data owns every run; each shares the baseline's frozen schedule.
   --  Base is the baseline ordinal, Frozen_ID and ID cache digests, Charge
   --  holds reservations and timings, and Calls counts factory invocations.
   type Experiment is new Ada.Finalization.Limited_Controlled with record
      Data : Rows.Vector;
      Base : Positive := 1;
      Frozen_ID, ID : Optimization.Digest;
      Charge : Statistics;
      Calls : Work_Count := 0;
   end record;
   --  Free every completed run, including after a later failure.
   --  @param Item Experiment being finalized.
   overriding procedure Finalize (Item : in out Experiment);
end Market.Validation.Intraday.Holdouts.Continuous.Sensitivity;
