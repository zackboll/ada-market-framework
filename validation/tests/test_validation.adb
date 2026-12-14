--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar; use Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Finalization;
with Ada.Exceptions;
with Ada.Numerics.Generic_Elementary_Functions;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest.Money;
with Market.Backtest.Performance;
with Market.Backtest.Portfolios;
with Market.Bars;
with Market.Collection;
with Market.Optimization.Analysis;
with Market.Optimization.Sweeps;
with Market.Replay;
with Market.Storage;
with Market.Strategies;
with Market.Validation.Analysis;
with Market.Validation.Walk_Forward;
with Market.Validation.Windows;

procedure Test_Validation is
   package B renames Market.Bars;
   package C renames Market.Collection;
   package K renames Market.Storage;
   package R renames Market.Replay;
   package BT renames Market.Backtest;
   package P renames BT.Portfolios;
   package Perf renames BT.Performance;
   package M renames BT.Money;
   package Math is new Ada.Numerics.Generic_Elementary_Functions (Perf.Ratio);
   package O renames Market.Optimization;
   package A renames O.Analysis;
   package V renames Market.Validation;
   package W renames V.Windows;
   package S renames Market.Strategies;
   use type B.Price;
   use type K.Series;
   use type M.Amount;
   use type Perf.Ratio;
   use type A.Metric_Value;
   use type A.Decision;
   use type W.Interval;
   use type R.Phase;
   use type S.Run_Outcome;

   Key : constant K.Series := (B.Synthetic, To_Unbounded_String ("TEST"), B.Synthetic_Feed, B.Raw,
                                To_Unbounded_String ("1Day"), To_Unbounded_String ("USD"),
                                To_Unbounded_String ("2023-11-01"));
   type Path is array (Positive range <>) of B.Price;
   Prices : constant Path := [10.0, 10.0, 20.0, 20.0, 20.0, 10.0, 5.0, 5.0, 15.0, 10.0, 10.0, 30.0];
   Starts : constant Time := Ada.Calendar.Formatting.Time_Of (2024, 3, 1);
   Settings : constant P.Configuration := (M.Parse ("100"), 5.0, (0, 0), 0, P.Cash_Constrained_Next_Open, 252);
   Openings : BT.Execution_Schedule (3 .. 14);

   procedure Check (Good : Boolean; Reason : String) is
   begin
      if not Good then
         raise Program_Error with Reason;
      end if;
   end Check;

   procedure Near (Observed : Perf.Metric; Expected : Perf.Ratio; Reason : String) is
   begin
      Check (Observed.Available and then abs (Observed.Value - Expected) < 1.0E-15, Reason);
   end Near;

   procedure Populate (Input : in out R.Snapshot; Later : Boolean := False; Missing : Boolean := False) is
      Sessions : C.Session_Lists.Vector;
      procedure Read
        (Series : K.Series; First, Last : C.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : K.Series; Item : B.Bar))
      is
         pragma Unreferenced (First, Last, Limit);
      begin
         Check (Series = Key, "source key");
         for I in Prices'Range loop
            if not (I = 5 and Missing) then
               declare
                  Price : constant B.Price := (if I = 6 and Later then 40.0 else Prices (I));
               begin
                  Visit (Series, B.Create ("TEST", Sessions (I).Label_UTC, Price, Price, Price, Price,
                                          100.0, Series.Provider, Series.Feed, Series.Adjustment));
               end;
            end if;
         end loop;
      end Read;
   begin
      for I in Prices'Range loop
         declare
            Stamp : constant String := Ada.Calendar.Formatting.Image (Starts + Duration ((I - 1 + I / 2) * 86_400));
            Day : constant C.Date := Stamp (1 .. 10);
            Season : constant String := (if I < 8 then "T05:00:00Z" else "T04:00:00Z");
         begin
            Sessions.Append (C.Session'(Day, Day & Season, Day & "T21:00:00Z"));
            Openings (Openings'First + I - 1) := (Day, Day & "T14:30:00Z");
         end;
      end loop;
      declare
         First : constant C.Date := Sessions.First_Element.Day;
         Last : constant C.Date := Sessions.Last_Element.Day;
      begin
         R.Admit (Input, (First, First, Last, Last & "T21:00:00Z", R.Allow_Missing),
                  C.Create_Calendar ("irregular-test", "America/New_York", First, Last, Sessions, 12),
                  [Key], Read'Access);
      end;
   end Populate;

   function Shape (Size : Natural) return O.Extents is ([Size]);
   function Axis (Size : Natural; Dimension : Positive; Index : Natural) return String is
      pragma Unreferenced (Size, Dimension);
   begin
      return (if Index = 0 then "rule" else Index'Image);
   end Axis;
   function Build (Size : Natural; Index : O.Coordinates) return Positive is
      pragma Unreferenced (Size);
   begin
      return Index (1);
   end Build;
   function Canonical (Item : Positive) return String is (Item'Image);
   function Admit (Item : Positive; Finance : P.Configuration) return Boolean is
      pragma Unreferenced (Finance);
   begin
      return Item /= 3;
   end Admit;

   package Sweep is new O.Sweeps (Positive, Natural, Shape, Axis, Build, Canonical, Admit);
   package Runs is new V.Walk_Forward (Sweep);
   package Stats is new V.Analysis (Runs);
   use type Runs.Fold_Status;
   Source : constant Sweep.Provenance :=
     (To_Unbounded_String ("oracle"), To_Unbounded_String ("1"), To_Unbounded_String ("exclude-3"));
   Training_Return : constant A.Objectives := [(A.Net_Profit, A.Maximize), (A.Total_Return, A.Maximize)];
   No_Filters : constant A.Filters := (others => <>);
   Limits : constant Runs.Budget := (8, 100, 1_000, 100);
   Fixed : constant W.Configuration := (W.Fixed_Holdout, 1, 12, 3, 3, 1, 0, 2, W.Reject);
   Rolling : constant W.Configuration := (W.Rolling, 1, 12, 3, 3, 3, 0, 2, W.Reject);

   Factory_Error, Callback_Error, Cleanup_Error : exception;
   type Fault_Mode is (None, Reject_Before_Factory, Fail_Factory, Fail_Training, Fail_Testing, Warm_Target);
   Fault : Fault_Mode := None;
   Freed, Failed : Natural := 0;
   type Resource is new Ada.Finalization.Limited_Controlled with record
      Track : Boolean := False;
   end record;
   overriding procedure Finalize (Self : in out Resource) is
   begin
      if Self.Track then
         Freed := Freed + 1;
      end if;
   end Finalize;

   type Rule is limited new P.Account_Strategy with record
      Candidate : Positive;
      Seen, Evaluations, Warm : Natural := 0;
      Prior_Close : B.Price := 0.0;
      State : Resource;
   end record;
   overriding procedure Start (Self : in out Rule);
   overriding procedure On_Account_Release
     (Self : in out Rule; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set);
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome);

   overriding procedure Start (Self : in out Rule) is
   begin
      Check (Self.Seen = 0 and Self.Evaluations = 0 and Self.Warm = 0, "fresh strategy state");
   end Start;

   overriding procedure On_Account_Release
     (Self : in out Rule; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set)
   is
      Info : constant R.Release := R.Information (Batch);
      Position : constant P.Position := P.Position_At (Account, 1);
      use type S.Target_Quantity;
   begin
      Self.Seen := Self.Seen + 1;
      Check (Self.Seen = Info.Sequence and Position.Key = Key and R.Key_At (Batch, 1) = Key,
             "release sequence and exact key");
      if Self.Seen = 1 and then Fault = Fail_Training then
         raise Callback_Error;
      elsif Info.Stage = R.Warm_Up and then Fault = Fail_Testing then
         raise Callback_Error;
      end if;
      if Self.Evaluations = 0 then
         Check (P.Balances_Of (Account).Equity = M.Parse ("100") and Position.Shares = 0.0 and
                not Position.Unresolved.Present and not Position.Desired.Present, "fresh portfolio and pending targets");
      end if;
      if Info.Stage = R.Warm_Up then
         Self.Warm := Self.Warm + 1;
         if R.Available (Batch, 1) then
            Self.Prior_Close := B.Close_Price (R.Observation (Batch, 1));
         end if;
         if Fault = Warm_Target then
            S.Set_Target (Decisions, 1, Key, 1.0);
         end if;
         return;
      end if;
      Self.Evaluations := Self.Evaluations + 1;
      if R.Available (Batch, 1) and then Self.Candidate /= 2 then
         --  The third evaluation release leaves an unresolved additional share.
         --  Warm-up state may contribute to the first evaluation decision.
         if Self.Warm = 0 or else Self.Prior_Close > 0.0 or else Self.Evaluations > 1 then
            S.Set_Target (Decisions, 1, Key, (if Self.Evaluations = 3 then 2.0 else 1.0));
         end if;
      end if;
   end On_Account_Release;

   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is
      pragma Unreferenced (Self);
   begin
      if Fault /= None and then Outcome = S.Failed then
         Failed := Failed + 1;
         if Fault = Fail_Training or else Fault = Fail_Testing then
            raise Cleanup_Error;
         end if;
      end if;
   end Finish;

   function Create (Item : Positive; Finance : P.Configuration) return P.Account_Strategy'Class is
      pragma Unreferenced (Finance);
   begin
      Check (Fault /= Reject_Before_Factory, "factory invoked before preflight finished");
      return Self : Rule do
         Self.Candidate := Item;
         Self.State.Track := Fault /= None;
         if Fault = Fail_Factory then
            raise Factory_Error;
         end if;
      end return;
   end Create;

   function Execute
     (Input : R.Snapshot; Plan : W.Configuration := Fixed; Policy : O.Execution_Policy := O.Sequential;
      Bounds : Runs.Budget := Limits; Objectives : A.Objectives := Training_Return;
      Filters : A.Filters := No_Filters; Measure : Boolean := False; Grid_Size : Natural := 4) return Runs.Result is
     (Runs.Run_Account (Input, Openings, Plan, Grid_Size, Source, Settings, Filters, Objectives, Bounds,
                        Create'Access, Policy, Measure));

   function Independent_Result return Runs.Result is
      Input : R.Snapshot;
   begin
      Populate (Input);
      return Execute (Input, Rolling);
   end Independent_Result;

   Input : R.Snapshot;
begin
   Populate (Input);
   declare
      Fixed_Plan : constant W.Plan := W.Generate (Input, Fixed, 1);
      Rolling_Plan : constant W.Plan := W.Generate (Input, Rolling, 3);
      Expanding : W.Configuration := Rolling;
      Invalid : W.Configuration := Rolling;
   begin
      Check (Fixed_Plan'Length = 1 and then Fixed_Plan (1).Training.First.Session.Day = "2024-03-01" and then
             Fixed_Plan (1).Training.Last.Session.Day = "2024-03-04" and then
             Fixed_Plan (1).Testing.First.Session.Day = "2024-03-06" and then
             Fixed_Plan (1).Testing.Last.Sequence = 6 and then Fixed_Plan (1).Warm_Up.Present and then
             Fixed_Plan (1).Warm_Up.Releases.First.Sequence = 2 and then
             Fixed_Plan (1).Warm_Up.Releases.Last.Sequence = 3,
             "fixed irregular boundaries");
      Check (Rolling_Plan (2).Training.First.Sequence = 4 and then Rolling_Plan (2).Training.Last.Sequence = 6 and then
             Rolling_Plan (3).Testing.First.Sequence = 10 and then Rolling_Plan (3).Testing.Last.Sequence = 12 and then
             Rolling_Plan (3).Training.Last.Session.Label_UTC = "2024-03-13T04:00:00Z", "rolling calendar");
      Expanding.Kind := W.Expanding;
      declare
         Plan : constant W.Plan := W.Generate (Input, Expanding, 3);
      begin
         Check (Plan'Length = 3 and then Plan (3).Training.First.Sequence = 1 and then
                Plan (3).Training.Last.Sequence = 9 and then Plan (3).Testing = Rolling_Plan (3).Testing,
                "expanding boundaries");
      end;
      Invalid.Last := 11;
      Invalid.Incomplete := W.Include;
      Check (W.Generate (Input, Invalid, 3) (3).Testing.Last.Sequence = 11, "include partial test");
      Invalid.Incomplete := W.Drop;
      Check (W.Generate (Input, Invalid, 3)'Length = 2, "drop partial test");
      Invalid.Incomplete := W.Reject;
      for Case_No in 1 .. 7 loop
         case Case_No is
            when 1 => null;
            when 2 => Invalid := Rolling; Invalid.Step := 2;
            when 3 => Invalid := Rolling; Invalid.First := 13;
            when 4 => Invalid := Rolling; Invalid.Training := W.Session_Length'Last;
            when 5 => Invalid := Rolling; Invalid.Gap := W.Session_Count'Last;
            when 6 => Invalid := Rolling; Invalid.Warm_Up := W.Session_Count'Last;
            when 7 => Invalid := Rolling; Invalid.Last := 13;
         end case;
         begin
            Check (W.Generate (Input, Invalid, 10)'Length = 0, "invalid plan accepted");
         exception
            when V.Invalid_Plan => null;
         end;
      end loop;
      Expanding := Fixed;
      Expanding.Gap := 2;
      Check (W.Generate (Input, Expanding, 1) (1).Testing.First.Sequence = 6, "separation gap");
   end;

   declare
      Item : constant Runs.Result := Independent_Result;
      Again : constant Runs.Result := Execute (Input, Rolling);
      Parallel : constant Runs.Result := Execute (Input, Rolling, O.Parallel (3), Measure => True);
      Summary : constant Stats.Summary := Stats.Describe (Item);
      F1 : constant Runs.Fold_Report := Runs.Fold_At (Item, 1);
      F2 : constant Runs.Fold_Report := Runs.Fold_At (Item, 2);
      F3 : constant Runs.Fold_Report := Runs.Fold_At (Item, 3);
   begin
      Check (Runs.Identity (Item) = Runs.Identity (Again) and then Runs.Identity (Item) = Runs.Identity (Parallel),
             "lifetime and sequential/parallel/repeated identities");
      Check (Runs.Fold_At (Parallel, 1).Training_Profile.Effective_Workers = 3, "workers not exercised");
      Check (F1.Candidates = 4 and then F1.Excluded = 1 and then F1.Completed = 3 and then F1.Eligible = 3 and then
             F1.Runs.Selected.Ordinal = 1 and then A.Ordinal_At (F1.Ranking, 2) = 4 and then
             A.Objectives_Equal (F1.Ranking, 1, 4) and then F2.Runs.Selected.Ordinal = 2 and then
             F3.Runs.Selected.Ordinal = 1, "training rankings and ordinal ties");
      Check (F1.Runs.Selected.Result.Report.Final.Equity = M.Parse ("110") and then
             F1.Runs.Testing.Starting_Capital = M.Parse ("100") and then
             F1.Runs.Testing.Report.Final.Equity = M.Parse ("90") and then
             F1.Runs.Testing.Report.Metrics.Net_Profit = M.Parse ("-10") and then
             F1.Runs.Selected.Result.Report.Unresolved_Targets = 1 and then
             F1.Runs.Testing.Report.Buys = 1 and then F1.Runs.Testing.Report.Unresolved_Targets = 1 and then
             F2.Runs.Testing.Report.Buys = 0 and then not F2.Runs.Testing.Report.Metrics.Sharpe.Available,
             "independent cash oracle and zero trade risk");
      Check (Summary.Scheduled = 3 and Summary.Evaluated = 3 and Summary.Unevaluable = 0 and
             Summary.Profitable = 1 and Summary.Return_Coverage = 3 and Summary.Distinct = 2 and
             Summary.Comparable_Pairs = 2 and Summary.Parameter_Changes = 2 and
             Summary.Selections (1).Folds + Summary.Selections (2).Folds = 3, "cross-fold counts");
      Near (Summary.Profitable_Fraction, 1.0 / 3.0, "profit coverage");
      Near (Summary.Mean_Return, 1.0 / 30.0, "mean of -0.1, 0, +0.2");
      Near (Summary.Median_Return, 0.0, "median");
      Near (Summary.Best_Return, 0.2, "best");
      Near (Summary.Worst_Return, -0.1, "worst");
      Near (Summary.Worst_Drawdown, 0.1, "worst individual drawdown");
      Near (Summary.Mean_Degradation, 1.0 / 30.0, "mean of +0.2, 0, -0.1");
      --  Testing equities are [100, 100, 90] after the separate 100 baseline.
      --  The schedule spans three calendar days from first to last evaluation.
      Near (F1.Runs.Testing.Report.Metrics.CAGR, Math.Exp (Math.Log (0.9) * 365.0 / 3.0) - 1.0, "ACT/365 CAGR");
      Near (F1.Runs.Testing.Report.Metrics.Annualized_Volatility, 0.1 * Math.Sqrt (84.0), "sample volatility");
      Near (F1.Runs.Testing.Report.Metrics.Sharpe, -Math.Sqrt (84.0), "zero-rate Sharpe");
      declare
         Filters : A.Filters := [others => <>];
      begin
         Filters (A.Net_Profit) := (A.Maximize, (A.Monetary, 1));
         declare
            Gapped : constant Stats.Summary := Stats.Describe (Execute (Input, Rolling, Filters => Filters));
         begin
            Check (Gapped.Evaluated = 2 and Gapped.Unevaluable = 1 and Gapped.Comparable_Pairs = 0,
                   "do not bridge unevaluable folds");
            Near (Gapped.Median_Return, 0.05, "even median");
         end;
      end;
   end;

   declare
      Changed : R.Snapshot;
      Missing : R.Snapshot;
      Plain : constant Runs.Result := Execute (Input);
      Original : constant Runs.Fold_Report := Runs.Fold_At (Plain, 1);
   begin
      Populate (Changed, Later => True);
      Populate (Missing, Missing => True);
      declare
         Later : constant Runs.Result := Execute (Changed);
         Modified : constant Runs.Fold_Report := Runs.Fold_At (Later, 1);
         Sparse_Runs : constant Runs.Result := Execute (Missing);
         Sparse : constant Runs.Fold_Report := Runs.Fold_At (Sparse_Runs, 1);
         Leaked : W.Configuration := Fixed;
         Test_Selected : W.Configuration := Fixed;
         Filter : A.Filters := (others => <>);
      begin
         Check (Original.Selection_ID = Modified.Selection_ID and then Original.Training_Replay = Modified.Training_Replay and then
                Original.Testing_Replay /= Modified.Testing_Replay and then Original.Identity /= Modified.Identity and then
                Original.Runs.Selected.Parameter_ID = Modified.Runs.Selected.Parameter_ID and then
                Modified.Runs.Testing.Report.Final.Equity = M.Parse ("120"), "future mutation isolation");
         for Candidate in 1 .. Original.Candidates loop
            Check (A.Status_At (Original.Ranking, Candidate) = A.Status_At (Modified.Ranking, Candidate), "eligibility");
            for Metric in A.Metric_Name loop
               Check (A.Value_At (Original.Ranking, Candidate, Metric) =
                      A.Value_At (Modified.Ranking, Candidate, Metric), "isolated training metric");
            end loop;
         end loop;
         Check (Sparse.Runs.Testing.Report.Missing_Openings = 1 and then
                Sparse.Runs.Testing.Report.Final.Equity = M.Parse ("100"), "no fabricated fill on missing opening");
         --  Negative control: deliberately extend training over the changed observation.
         Leaked.Training := 6;
         Check (Runs.Fold_At (Execute (Input, Leaked), 1).Selection_ID /=
                Runs.Fold_At (Execute (Changed, Leaked), 1).Selection_ID, "boundary mutation not detected");
         --  Negative control: train on what should have been the test interval.
         Test_Selected.First := 4;
         Test_Selected.Warm_Up := 0;
         Check (Runs.Fold_At (Execute (Input, Test_Selected), 1).Runs.Selected.Ordinal = 2 and then
                Runs.Fold_At (Execute (Changed, Test_Selected), 1).Runs.Selected.Ordinal = 1,
                "selection on test data would flip the winner");
         Filter (A.Total_Fills) := (A.Maximize, (A.Counter, 0));
         Filter (A.Net_Profit) := (A.Maximize, (A.Monetary, M.Parse ("50")));
         declare
            Empty : constant Runs.Result := Execute (Input, Filters => Filter);
            Summary : constant Stats.Summary := Stats.Describe (Empty);
         begin
            Check (Runs.Fold_At (Empty, 1).Status = Runs.No_Eligible_Candidate and then Summary.Unevaluable = 1 and then
                   not Summary.Mean_Return.Available and then Summary.Profit_Coverage = 0 and then
                   not Summary.Worst_Drawdown.Available and then not Summary.Mean_Degradation.Available,
                   "empty aggregates and strict filters");
         end;
         declare
            One_Day : W.Configuration := Fixed;
         begin
            One_Day.Training := 1;
            One_Day.Warm_Up := 0;
            declare
               Unavailable : constant Runs.Fold_Report := Runs.Fold_At
                 (Execute (Input, One_Day, Objectives => [(A.CAGR, A.Maximize), (A.Sharpe, A.Maximize)]), 1);
            begin
               Check (Unavailable.Status = Runs.No_Eligible_Candidate and then
                      A.Status_At (Unavailable.Ranking, 1).Missing_Objective (A.CAGR) and then
                      A.Status_At (Unavailable.Ranking, 1).Missing_Objective (A.Sharpe), "unavailable is not zero");
            end;
         end;
      end;
   end;

   Fault := Reject_Before_Factory;
   declare
      Empty : constant Runs.Fold_Report := Runs.Fold_At
        (Execute (Input, Grid_Size => 0, Bounds => (1, 1, 8, 1)), 1);
   begin
      Check (Empty.Status = Runs.No_Eligible_Candidate and Empty.Candidates = 0, "empty grid budget and outcome");
   end;
   for Index in 1 .. 6 loop
      declare
         Budget : Runs.Budget := (3, 15, 51, 15);
         Policy : O.Execution_Policy := O.Sequential;
      begin
         case Index is
            when 1 => Budget.Folds := 2;
            when 2 => Budget.Evaluations := 14;
            when 3 => Budget.Slot_Releases := 50;
            when 4 => Budget.Retained_Rows := 14;
            when 5 => Policy := O.Parallel (2, 2);
            when 6 => Budget := (3, Long_Long_Integer'Last, Long_Long_Integer'Last, Long_Long_Integer'Last);
         end case;
         begin
            Check (Runs.Count (Execute (Input, Rolling, Policy, Budget,
                                         (if Index = 6 then [] else Training_Return))) = 0, "invalid preflight accepted");
         exception
            when V.Limit_Exceeded => Check (Index in 1 .. 4, "unexpected limit");
            when O.Invalid_Execution_Policy => Check (Index = 5, "unexpected capacity");
            when A.Invalid_Configuration => Check (Index = 6, "unexpected policy");
         end;
      end;
   end loop;
   for Mode in Fail_Factory .. Warm_Target loop
      Fault := Mode;
      Freed := 0;
      Failed := 0;
      begin
         Check (Runs.Count (Execute (Input)) = 0, "failed run published");
      exception
         when E : Sweep.Candidate_Failure =>
            declare
               use Ada.Exceptions;
               use Ada.Strings.Unbounded;
               Message : constant Unbounded_String := To_Unbounded_String (Exception_Message (E));
            begin
               Check (Freed = (if Mode in Fail_Factory .. Fail_Training then 1 else 4) and
                      Failed = (if Mode = Fail_Factory then 0 else 1), "strategy finalization and finish");
               Check (Index (Message, (case Mode is when Fail_Factory => "FACTORY_ERROR",
                       when Fail_Training | Fail_Testing => "CALLBACK_ERROR", when Warm_Target => "INVALID_DECISION",
                       when others => raise Program_Error)) /= 0, "unexpected primary failure");
            end;
      end;
   end loop;
   Put_Line ("validation windows, causality, portfolios and deterministic analysis: OK");
end Test_Validation;
