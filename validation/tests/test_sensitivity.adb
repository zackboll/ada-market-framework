--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Ada.Exceptions;
with Ada.Finalization;
with GNAT.SHA256;
with Market.Backtest.Costs;
with Market.Backtest.Money;
with Market.Backtest.Performance;
with Market.Backtest.Portfolios;
with Market.Optimization.Analysis;
with Market.Replay;
with Market.Strategies;
with Market.Validation.Sensitivity.Analysis;
with Market.Validation.Sensitivity.Runs;
with Market.Validation.Sensitivity.Scenarios;
with Market.Validation.Windows;
with Sensitivity_Data;

procedure Test_Sensitivity is
   package BT renames Market.Backtest;
   package M renames BT.Money;
   package P renames BT.Portfolios;
   package O renames Market.Optimization;
   package V renames Market.Validation;
   package W renames V.Windows;
   package S renames V.Sensitivity;
   package C renames S.Scenarios;
   package D renames Sensitivity_Data;
   package R renames Market.Replay;
   package Runs is new S.Runs (D.Sweep);
   package A is new S.Analysis (Runs);
   use type M.Amount, BT.Performance.Ratio, S.Exact_Change, S.Profitability, Runs.Status, P.Report, C.Policy;
   use type Ada.Exceptions.Exception_Id;

   Zero : constant C.Policy := ((0, 0), 0);
   Costs : constant C.Scenario_Set := C.Create_Set
     ([C.Create (((M.Parse ("0.25"), 5), 5), Label => "combined"), C.Create (Zero),
       C.Create (((M.Parse ("0.20"), 0), 0)), C.Create (((M.Parse ("1"), 0), 0))], 2, 4);
   Settings : constant P.Configuration := (M.Parse ("20"), 1.0, (0, 3), 7, P.Cash_Constrained_Next_Open, 252);
   Limits : constant S.Budget := (4, 3, 18, 84, 21);
   By : constant O.Analysis.Objectives := [(O.Analysis.Net_Profit, O.Analysis.Maximize)];
   Plan : constant W.Configuration := (W.Rolling, 1, 16, 4, 4, 4, 0, 1, W.Reject);
   Calls, Baseline_Calls : Natural := 0;
   Fail : Boolean := False;
   Injected : exception;
   use type Market.Strategies.Run_Outcome;

   package Strategy renames Market.Strategies;
   Released, Finished_Failed : Natural := 0;
   type Resource is new Ada.Finalization.Limited_Controlled with null record;
   overriding procedure Finalize (Self : in out Resource);
   overriding procedure Finalize (Self : in out Resource) is
      pragma Unreferenced (Self);
   begin
      Released := Released + 1;
   end Finalize;

   type Failing_Rule is limited new Strategy.Strategy with record
      Owned : Resource;
   end record;
   overriding procedure Start (Self : in out Failing_Rule) is null;
   overriding procedure On_Release
     (Self : in out Failing_Rule; Batch : R.Batch; Decisions : in out Strategy.Decision_Set);
   overriding procedure Finish (Self : in out Failing_Rule; Outcome : Strategy.Run_Outcome);

   overriding procedure On_Release
     (Self : in out Failing_Rule; Batch : R.Batch; Decisions : in out Strategy.Decision_Set) is
      pragma Unreferenced (Self, Batch, Decisions);
   begin
      raise Injected;
   end On_Release;

   overriding procedure Finish (Self : in out Failing_Rule; Outcome : Strategy.Run_Outcome) is
      pragma Unreferenced (Self);
   begin
      if Outcome = Strategy.Failed then
         Finished_Failed := Finished_Failed + 1;
      end if;
   end Finish;

   procedure Check (Condition : Boolean; Reason : String) is
   begin
      if not Condition then
         raise Program_Error with Reason;
      end if;
   end Check;

   function Fixed (Item : Positive; Finance : P.Configuration) return Market.Strategies.Strategy'Class is
   begin
      Calls := Calls + 1;
      if Finance.Commission.Fixed = 0 and Finance.Commission.Rate = 0 and Finance.Slippage = 0 then
         Baseline_Calls := Baseline_Calls + 1;
      elsif Fail then
         return Self : Failing_Rule;
      end if;
      return D.Fixed (Item, Finance);
   end Fixed;

   function Standalone return Runs.Result is
      Input : aliased R.Snapshot;
      Openings : BT.Execution_Schedule (3 .. 6);
      Hash : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
      procedure Feed (Bytes : String) is
      begin
         GNAT.SHA256.Update (Hash, Bytes);
      end Feed;
   begin
      D.Generate (Input, Openings);
      declare
         Finance : constant P.Configuration := C.Apply (Costs, 2, Settings);
         Self : Market.Strategies.Strategy'Class := D.Fixed (1, Finance);
         Direct : constant P.Result := P.Run (Input'Access, Self, Openings, Finance);
      begin
         P.Write_Trace (Direct, Feed'Access);
         return Item : Runs.Result := Runs.Run_Fixed (Input'Access, Openings, 1, D.Source, Settings,
           Costs, Limits, Fixed'Access) do
            Check (Runs.Rows_Of (Item) (2).Trace = GNAT.SHA256.Digest (Hash) and then
                   Runs.Rows_Of (Item) (2).Report = P.Summary (Direct), "zero-cost equivalence");
         end return;
      end;
   end Standalone;

   procedure Exact_Oracle is
      Item : constant Runs.Result := Standalone;
      Rows : constant Runs.Outcomes := Runs.Rows_Of (Item);
      Totals : constant A.Summary := A.Describe (Rows);
      Line : constant Runs.Outcomes := A.Line (Rows, A.Fixed_Commission, Zero);
      Pairs : constant A.Neighbors := A.Adjacent (Line);
      Table : constant A.Cells := A.Table (Rows, A.Fixed_Commission, A.Adverse_Slippage, Zero);
      X : P.Report := Rows (1).Report;
      Y : P.Report := Rows (2).Report;
   begin
      Check (Rows (1).Report.Final.Buy_Notional = M.Parse ("10.00500002") and
             Rows (1).Report.Final.Sell_Notional = M.Parse ("10.39480000") and
             Rows (1).Report.Final.Commissions = M.Parse ("0.51019990") and
             Rows (1).Report.Final.Slippage = M.Parse ("0.01020002") and
             Rows (1).Report.Final.Realized = M.Parse ("-0.12039992") and
             Rows (1).Report.Final.Unrealized = 0 and Rows (1).Report.Final.Equity = M.Parse ("19.87960008"),
             "independent rounded combined oracle");
      Check (Calls = 4 and Baseline_Calls = 1 and Runs.Baseline_Ordinal (Item) = 2, "baseline factory reuse");
      Check (Rows (1).Starting_Equity = M.Parse ("20") and Rows (1).Report.Buys = 1 and Rows (1).Report.Sells = 1
             and Rows (1).Versus_Baseline.Final_Equity = S.Exact_Change (M.Parse ("-0.52039992")) and
             Rows (1).Versus_Baseline.Net_Profit = Rows (1).Versus_Baseline.Final_Equity and
             Rows (1).Versus_Baseline.Becomes_Unprofitable, "exact signed comparison");
      Check (Rows (2).Report.Metrics.Net_Profit = M.Parse ("0.4") and
             Rows (3).Report.Final.Commissions = M.Parse ("0.4") and
             Rows (3).Report.Metrics.Net_Profit = 0 and Rows (3).Versus_Baseline.Loses_Profitability and
             not Rows (3).Versus_Baseline.Becomes_Unprofitable, "strictly exact profitability classifications");
      Check (Totals.Evaluated = 4 and Totals.Profitable = 1 and Totals.Break_Even = 1 and Totals.Unprofitable = 2
             and Totals.Profitable_Fraction.Value = 0.25 and abs (Totals.Median_Return.Value + 0.003009998) < 1.0E-15
             and Totals.Coverage (A.Total_Return) = 4 and Table'Length = 3 and Pairs'Length = 2
             and Pairs (1).Before_Profit = S.Profitable and Pairs (1).After_Profit = S.Break_Even
             and Pairs (2).After_Profit = S.Unprofitable, "axis, table, coverage and descriptive oracle");
      X.Metrics.Net_Profit := M.Amount'Last;
      Y.Metrics.Net_Profit := M.Amount'First;
      Check (S.Compare (X, Y).Net_Profit = 2 * S.Exact_Change (M.Amount'Last), "widen before subtracting");
      Check (Runs.Identity (Item) = "29ca639acab7e3d7e0db4391e17d233ce0ac94d769b5c4da09a6ec326abe0dd1",
             "versioned standalone identity regression");
      Ada.Text_IO.Put_Line ("standalone identity " & Runs.Identity (Item));
   end Exact_Oracle;

   procedure Execution_Changes is
      Grid : constant C.Scenario_Set := C.Grid ([0, M.Parse ("0.20"), M.Parse ("1")], [0], [0], 1, 3);
      Input : aliased R.Snapshot;
      Openings : BT.Execution_Schedule (1 .. 4);
      Cash : constant P.Configuration := (Settings with delta Starting_Capital => M.Parse ("10.40000001"));
   begin
      D.Generate (Input, Openings, Losing_Cycle => 1);
      declare
         Fixed_Runs : constant Runs.Result := Runs.Run_Fixed
           (Input'Access, Openings, 1, D.Source, Cash, Grid, Limits, D.Fixed'Access);
         Account_Runs : constant Runs.Result := Runs.Run_Account
           (Input'Access, Openings, 1, D.Source, Cash, Grid, Limits, D.Account'Access);
         F : constant Runs.Outcomes := Runs.Rows_Of (Fixed_Runs);
         Aware : constant Runs.Outcomes := Runs.Rows_Of (Account_Runs);
      begin
         Check (F (1).Report.Metrics.Net_Profit = M.Parse ("-0.6") and
                F (2).Report.Metrics.Net_Profit = M.Parse ("-1") and F (3).Report.Metrics.Net_Profit = 0
                and F (3).Report.Buys = 0 and F (3).Report.Cash_Deferrals = 1
                and F (3).Report.Final.Commissions = 0 and not F (3).Report.Metrics.Sharpe.Available,
                "non-monotonic: higher costs avoid a losing fill");
         Check (Aware (3).Report.Buys = 1 and Aware (3).Report.Sells = 1 and
                Aware (3).Report.Final.Buy_Notional = M.Parse ("9.40000001") and
                Aware (3).Report.Final.Commissions = M.Parse ("2"), "effective fee changes account sizing");
      end;
      declare
         Missing_Input : aliased R.Snapshot;
         Missing_Opens : BT.Execution_Schedule (1 .. 4);
      begin
         D.Generate (Missing_Input, Missing_Opens, Missing_Release => 2);
         declare
            Item : constant Runs.Result := Runs.Run_Fixed
              (Missing_Input'Access, Missing_Opens, 1, D.Source, Cash, Grid, Limits, D.Fixed'Access);
            F : constant Runs.Outcomes := Runs.Rows_Of (Item);
         begin
            Check (F (1).Report.Missing_Openings = 1 and F (1).Report.Buys = 1 and
                   F (3).Report.Cash_Deferrals = 2 and F (3).Report.Unresolved_Targets = 1,
                   "missing open defers attempt; stressed target unresolved at EOF");
         end;
      end;
   end Execution_Changes;

   procedure Nonzero_Baseline is
      Input : aliased R.Snapshot;
      Openings : BT.Execution_Schedule (1 .. 4);
      Grid : constant C.Scenario_Set := C.Grid ([0], [0, 5], [0], 2, 2);
   begin
      D.Generate (Input, Openings);
      declare
         Item : constant Runs.Result := Runs.Run_Fixed
           (Input'Access, Openings, 1, D.Source, Settings, Grid, Limits, D.Fixed'Access);
         Rows : constant Runs.Outcomes := Runs.Rows_Of (Item);
         Short_Input : aliased constant R.Snapshot := R.Slice (Input, 1, 1, 1);
         Cash : constant Runs.Result := Runs.Run_Fixed
           (Short_Input'Access, Openings (1 .. 1), 2, D.Source, Settings, Grid, Limits, D.Fixed'Access);
         Short_Rows : constant Runs.Outcomes := Runs.Rows_Of (Cash);
      begin
         Check (Runs.Baseline_Ordinal (Item) = 2 and Rows (2).Report.Final.Commissions = M.Parse ("0.0102")
                and Rows (2).Report.Final.Slippage = 0 and Rows (2).Report.Metrics.Net_Profit = M.Parse ("0.3898")
                and Rows (1).Versus_Baseline.Final_Equity = S.Exact_Change (M.Parse ("0.0102")),
                "nonzero baseline and proportional-only commission");
         Check (Short_Rows (1).State = Runs.Evaluated and Short_Rows (1).Report.Buys = 0 and
                not Short_Rows (1).Report.Metrics.Sharpe.Available and not Short_Rows (1).Report.Metrics.CAGR.Available
                and not Short_Rows (1).Report.Metrics.Annualized_Volatility.Available,
                "valid zero-trade evaluation with unavailable optional metrics");
      end;
   end Nonzero_Baseline;

   procedure Walk_Oracle is
      Input : R.Snapshot;
      Openings : BT.Execution_Schedule (2 .. 17);
   begin
      D.Generate (Input, Openings, Losing_Cycle => 2);
      Calls := 0;
      Baseline_Calls := 0;
      declare
         Serial : constant Runs.Walk_Result := Runs.Walk_Fixed (Input, Openings, Plan, 2, D.Source,
           Settings, Costs, (others => <>), By, Limits, Fixed'Access);
         Work : constant Runs.Statistics := Runs.Profile (Serial);
         Account_Serial : constant Runs.Walk_Result := Runs.Walk_Account (Input, Openings, Plan, 2, D.Source,
           Settings, Costs, (others => <>), By, Limits, D.Account'Access);
         Account_Parallel : constant Runs.Walk_Result := Runs.Walk_Account (Input, Openings, Plan, 2, D.Source,
           Settings, Costs, (others => <>), By, Limits, D.Account'Access, O.Parallel (2));
         Parallel_Run : constant Runs.Walk_Result := Runs.Walk_Fixed (Input, Openings, Plan, 2, D.Source,
           Settings, Costs, (others => <>), By, Limits, D.Fixed'Access, O.Parallel (2), True);
         Plain : constant Runs.Baseline.Result := Runs.Baseline.Run_Fixed (Input, Openings, Plan, 2, D.Source,
           C.Apply (Costs, 2, Settings), (others => <>), By, (3, 18, 84, 21), D.Fixed'Access);
         Across : constant A.Summary := A.Describe (Runs.Scenario_Rows (Serial, 1));
      begin
         Check (Runs.Identity (Serial) = Runs.Identity (Parallel_Run) and
                Runs.Identity (Account_Serial) = Runs.Identity (Account_Parallel) and
                Runs.Baseline_ID (Serial) = Runs.Baseline.Identity (Plain), "policy determinism and original baseline");
         for F in 1 .. 3 loop
            declare
               Base : constant Runs.Baseline.Fold_Report := Runs.Baseline_Fold (Serial, F);
               Rows : constant Runs.Outcomes := Runs.Rows_Of (Serial, F);
            begin
               Check (Base.Runs.Selected.Settings = (if F = 2 then 2 else 1) and
                      Base.Runs.Testing.Trace = Rows (2).Trace, "chronological selection and original trace reuse");
               for Row of Rows loop
                  Check (Row.Parameter_ID = Base.Runs.Selected.Parameter_ID and
                         Row.Replay_ID = Base.Testing_Replay and Row.Opening_ID = Rows (2).Opening_ID,
                         "frozen held-out parameter, replay and schedule");
               end loop;
               Check (Rows (1).Report.Metrics.Net_Profit = M.Parse
                 ((case F is when 1 => "-1.11940017", when 2 => "0", when others => "-0.12039992")),
                 "frozen winner financial oracle even when held-out reselection would prefer cash");
            end;
         end loop;
         Check (Calls = 18 and Baseline_Calls = 9 and Work.Training_Evaluations = 6 and
                Work.Baseline_Tests = 3 and Work.Stress_Tests = 9 and Work.Slot_Releases = 84 and
                Work.Retained_Rows = 21, "training and baseline once per fold; cumulative charges");
         Check (Across.Evaluated = 3 and Across.Profitable = 0 and Across.Break_Even = 1 and
                Across.Unprofitable = 2 and Across.Lost_Profitability = 1 and Across.Improved = 0 and
                Across.Paired = 3 and Across.Coverage (A.Sharpe) = 2 and
                Across.Commissions = S.Exact_Change (M.Parse ("1.01990005")) and
                abs (Across.Mean_Degradation.Value - 0.0173300015) < 1.0E-15,
                "cross-fold paired coverage and exact cost sum");
         declare
            Altered : R.Snapshot;
            Altered_Opens : BT.Execution_Schedule (Openings'Range);
         begin
            D.Generate (Altered, Altered_Opens);
            declare
               Changed : constant Runs.Walk_Result := Runs.Walk_Fixed (Altered, Altered_Opens, Plan, 2, D.Source,
                 Settings, Costs, (others => <>), By, Limits, D.Fixed'Access);
            begin
               Check (Runs.Baseline_Fold (Changed, 1).Selection_ID = Runs.Baseline_Fold (Serial, 1).Selection_ID
                      and Runs.Rows_Of (Changed, 1) (2).Trace /= Runs.Rows_Of (Serial, 1) (2).Trace,
                      "future observations alter the test, not earlier training evidence");
            end;
         end;
         Check (Runs.Identity (Serial) = "d0539d584f6aecec19cdebdb761f88658e64a0c7a3671955c146270dc5be9b8f",
                "versioned chronological identity regression");
         Ada.Text_IO.Put_Line ("chronological identity " & Runs.Identity (Serial));
      end;
      for Limit in 1 .. 4 loop
         declare
            Small : constant S.Budget := (case Limit is
              when 1 => (Limits with delta Evaluations => 17),
              when 2 => (Limits with delta Slot_Releases => 83),
              when 3 => (Limits with delta Retained_Rows => 20),
              when others => (Limits with delta Folds => 2));
            Before : constant Natural := Calls;
         begin
            declare
               Invalid : constant Runs.Walk_Result := Runs.Walk_Fixed (Input, Openings, Plan, 2, D.Source,
                 Settings, Costs, (others => <>), By, Small, Fixed'Access);
            begin
               raise Program_Error with "unadmitted execution";
            end;
         exception
            when V.Limit_Exceeded => Check (Calls = Before, "rejected before factory");
         end;
      end loop;
      declare
         Before : constant Natural := Calls;
         Empty : constant Runs.Walk_Result := Runs.Walk_Fixed (Input, Openings, Plan, 0, D.Source,
           Settings, Costs, (others => <>), By, Limits, Fixed'Access);
         Rows : constant Runs.Outcomes := Runs.Scenario_Rows (Empty, 1);
         Across : constant A.Summary := A.Describe (Rows);
      begin
         Check (Calls = Before and Across.Unevaluated = 3 and Across.Paired = 0 and
                not Across.Mean_Return.Available and Runs.Profile (Empty).Slot_Releases = 72,
                "no winner: explicit unevaluated rows and potential workload");
      end;
   end Walk_Oracle;

   procedure Scenarios_Oracle is
      Grid : constant C.Scenario_Set := C.Grid ([0, M.Parse ("0.25"), M.Parse ("1")], [0, 1, 5],
        [0, 5, 10, 25], 2, 36);
      Relabeled : constant C.Scenario_Set := C.Create_Set
        ([C.Create (((M.Parse ("0.25"), 5), 5), Label => "new"), C.Create (Zero),
          C.Create (((M.Parse ("0.20"), 0), 0)), C.Create (((M.Parse ("1"), 0), 0))], 2, 10);
   begin
      Check (C.Count (Grid) = 36 and C.Baseline_Of (Grid) = 2 and
             C.Costs_Of (C.At_Ordinal (Grid, 5)) = ((0, 1), 0) and
             C.Costs_Of (C.At_Ordinal (Grid, 13)) = ((M.Parse ("0.25"), 0), 0) and
             C.Identity (Costs) = C.Identity (Relabeled), "grid ordering and label exclusion");
      for Mode in 1 .. 4 loop
         begin
            declare
               Bad : constant C.Scenario_Set := (case Mode is
                 when 1 => C.Create_Set ([C.Create (Zero, "a"), C.Create (Zero, "b")], 1, 2),
                 when 2 => C.Create_Set ([C.Create (Zero, "a"), C.Create (((0, 0), 1), "a")], 1, 2),
                 when 3 => C.Grid ([0, 1], [0, 1], [0, 1], 1, 7),
                 when others => C.Create_Set ([C.Create (((-1, 0), 0))], 1, 1));
            begin
               raise Program_Error with "invalid scenario admitted";
            end;
         exception
            when E : C.Invalid_Scenario | V.Limit_Exceeded | BT.Costs.Invalid_Commission =>
               Check (Ada.Exceptions.Exception_Identity (E) = (case Mode is
                 when 1 | 2 => C.Invalid_Scenario'Identity, when 3 => V.Limit_Exceeded'Identity,
                 when others => BT.Costs.Invalid_Commission'Identity), "scenario rejection reason");
         end;
      end loop;
   end Scenarios_Oracle;

begin
   Scenarios_Oracle;
   Exact_Oracle;
   Execution_Changes;
   Nonzero_Baseline;
   Walk_Oracle;
   Fail := True;
   begin
      declare
         Invalid : constant Runs.Result := Standalone;
      begin
         raise Program_Error with "partial successful report";
      end;
   exception
      when D.Sweep.Candidate_Failure =>
         Check (Released = 1 and Finished_Failed = 1, "failed stress cleanup and no partial result");
   end;
   Ada.Text_IO.Put_Line ("sensitivity exact and chronological checks passed");
end Test_Sensitivity;