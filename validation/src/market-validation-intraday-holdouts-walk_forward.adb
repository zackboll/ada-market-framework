--  SPDX-License-Identifier: Apache-2.0
with Ada.Containers.Generic_Array_Sort;
with Ada.Containers.Ordered_Maps;
with Market.Backtest.Money;

with GNAT.SHA256;
with Market.Validation.Training; use Market.Validation.Training;

package body Market.Validation.Intraday.Holdouts.Walk_Forward is
   package M renames Replay.Intraday;
   package O renames Optimization;
   package A renames O.Intraday_Analysis;
   package P renames Backtest.Intraday.Portfolios;
   package Perf renames Backtest.Intraday.Performance;
   package H renames GNAT.SHA256;

   function Count (Item : Result) return Natural is (Item.Data.Last_Index);
   function Workload (Item : Result) return Natural is (Item.Charge);
   function Identity (Item : Result) return O.Digest is (Item.ID);
   function Geometry (Item : Result; Ordinal : Positive) return Windows.Fold is
     (Item.Data (Ordinal).First, Item.Data (Ordinal).Evidence.Bounds);

   procedure Visit (Item : Result; Ordinal : Positive;
                    Process : not null access procedure (Evidence : Report)) is
   begin
      Process (Item.Data (Ordinal).Evidence);
   end Visit;

   function Run
     (Input : M.Snapshot; Split : Windows.Configuration; Values : Sweep.Axes; Settings : P.Configuration;
      Rate : Perf.Frequency; Rules : A.Filters; By : A.Objectives; Limits : Ceilings; Policy : O.Execution_Policy;
      Train : not null access function
        (Data : not null access constant M.Snapshot; Cap : O.Budget) return Sweep.Experiment;
      Test : not null access function
        (Data : not null access constant M.Snapshot; Item : Sweep.Parameters) return P.Result) return Result
   is
      Criteria : constant A.Filters := Rules;
      Goals : constant A.Objectives := By;
      Cap : constant Ceilings := Limits;
      Schedule : constant Windows.Plan := Windows.Generate (Input, Split, Cap.Folds);
      Hash : H.Context := H.Initial_Context;
      Plan_ID : constant O.Digest := Windows.Identity (Split, Schedule);
      N : constant Natural := Sweep.Candidate_Count (Values);
      Width : constant Positive := M.Series_Count (Input);
      Used : Natural := 0;
   begin
      --  Reserve every raw row and one test before knowing exclusions.
      --  Divide before multiplying: the unchecked product of a legal grid
      --  and a legal snapshot can exceed Natural'Last.
      if N >= Cap.Per_Fold.Evaluations or else N >= Cap.Per_Fold.Retained_Rows or else
        Schedule'Length > Natural'Min (Cap.Evaluations, Cap.Retained_Rows) / (N + 1)
      then
         raise Limit_Exceeded;
      end if;
      for F of Schedule loop
         declare
            W : Window renames F.Bounds;
            Cost : constant Positive := Width * (W.Training_Last - F.First + 1);
            Reserve : constant Positive := Width * (W.Holdout_Last - W.Replay_First + 1);
            Remaining : constant Natural := Natural'Min (Cap.Per_Fold.Slot_Releases, Cap.Slot_Releases - Used);
         begin
            if Reserve > Remaining or else Positive'Max (1, N) > (Remaining - Reserve) / Cost then
               raise Limit_Exceeded;
            end if;
            Used := Used + Reserve + Positive'Max (1, N) * Cost;
            if N > 0 then
               O.Check_Capacity (Policy, Cost);
            end if;
         end;
      end loop;
      Frame (Hash, "market-validation-minute-walk-v1");
      Frame (Hash, M.Digest (Input));
      Frame (Hash, Plan_ID);
      return Completed : Result do
         Completed.Data.Reserve_Capacity (Ada.Containers.Count_Type (Schedule'Length));
         Completed.Charge := Used;
         for I in Schedule'Range loop
            declare
               F : Windows.Fold renames Schedule (I);
               Evidence : constant Report := Execute
                 (Input, F.First, F.Bounds, I, Values, Settings, Rate, Criteria, Goals,
                  Cap.Per_Fold, Train, Test);
            begin
               Frame (Hash, Evidence.Validation_ID);
               Completed.Data.Append (Entry_Data'(F.First, Evidence));
            end;
         end loop;
         Completed.ID := H.Digest (Hash);
      end return;
   end Run;

   function Run_Fixed
     (Input : Replay.Intraday.Snapshot; Split : Windows.Configuration;
      Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : Backtest.Intraday.Portfolios.Configuration;
      Rate : Backtest.Intraday.Performance.Frequency;
      Rules : Optimization.Intraday_Analysis.Filters;
      By : Optimization.Intraday_Analysis.Objectives;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Intraday.Portfolios.Configuration)
         return Strategies.Intraday.Strategy'Class;
      Limits : Ceilings := (others => <>);
      Execution : Optimization.Execution_Policy := Optimization.Sequential) return Result
   is
      Finance : constant P.Configuration := Settings;
      Version : constant Sweep.Provenance := Source;
      Policy : constant O.Execution_Policy := Execution;
      function Train (Data : not null access constant M.Snapshot; Cap : O.Budget) return Sweep.Experiment is
        (Sweep.Run_Fixed (Values, Version, Cap, Data, Finance, Rate, Create, Policy));
      function Test (Data : not null access constant M.Snapshot; Item : Sweep.Parameters) return P.Result is
         Self : Strategies.Intraday.Strategy'Class := Create (Item, Finance);
      begin
         return P.Run (Data, Self, Finance);
      end Test;
   begin
      return Run (Input, Split, Values, Finance, Rate, Rules, By, Limits, Policy, Train'Access, Test'Access);
   end Run_Fixed;

   function Run_Account
     (Input : Replay.Intraday.Snapshot; Split : Windows.Configuration;
      Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : Backtest.Intraday.Portfolios.Configuration;
      Rate : Backtest.Intraday.Performance.Frequency;
      Rules : Optimization.Intraday_Analysis.Filters;
      By : Optimization.Intraday_Analysis.Objectives;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Intraday.Portfolios.Configuration)
         return Backtest.Intraday.Portfolios.Account_Strategy'Class;
      Limits : Ceilings := (others => <>);
      Execution : Optimization.Execution_Policy := Optimization.Sequential) return Result
   is
      Finance : constant P.Configuration := Settings;
      Version : constant Sweep.Provenance := Source;
      Policy : constant O.Execution_Policy := Execution;
      function Train (Data : not null access constant M.Snapshot; Cap : O.Budget) return Sweep.Experiment is
        (Sweep.Run_Account (Values, Version, Cap, Data, Finance, Rate, Create, Policy));
      function Test (Data : not null access constant M.Snapshot; Item : Sweep.Parameters) return P.Result is
         Self : P.Account_Strategy'Class := Create (Item, Finance);
      begin
         return P.Run_With_Account (Data, Self, Finance);
      end Test;
   begin
      return Run (Input, Split, Values, Finance, Rate, Rules, By, Limits, Policy, Train'Access, Test'Access);
   end Run_Account;

   package Metrics renames Backtest.Performance;
   use type Metrics.Ratio;
   use type Backtest.Money.Amount;

   type Returns is array (Positive range <>) of Metrics.Ratio;
   procedure Sort is new Ada.Containers.Generic_Array_Sort (Positive, Metrics.Ratio, Returns);
   package Counts is new Ada.Containers.Ordered_Maps (Optimization.Digest, Positive);

   function Describe (Item : Result) return Summary is
      Scheduled : constant Natural := Count (Item);
      Values : Returns (1 .. Scheduled);
      Evaluated, Profitable, Comparable, Changes : Natural := 0;
      Total, Degradation, Sessions, Drawdown : Metrics.Ratio := 0.0;
      Previous : Optimization.Digest := (others => '0');
      Have_Previous : Boolean := False;
      Have_Current : Boolean := False;
      Selected : Counts.Map;

      procedure Include (Evidence : Report) is
         Runs : Evaluation renames Evidence.Result;
         Test : Perf.Statistics renames Runs.Testing.Performance.Releases;
         Train : Perf.Statistics renames Runs.Winner.Result.Performance.Releases;
         ID : constant Optimization.Digest := Runs.Winner.Parameter_ID;
         Position : Counts.Cursor;
         Inserted : Boolean;
      begin
         Have_Current := True;
         Evaluated := Evaluated + 1;
         Values (Evaluated) := Test.Total_Return;
         Total := Total + Test.Total_Return;
         Degradation := Degradation + (Train.Total_Return - Test.Total_Return);
         Drawdown := Metrics.Ratio'Max (Drawdown, Test.Maximum_Drawdown.Magnitude);
         Sessions := Metrics.Ratio'Max (Sessions, Runs.Testing.Performance.Sessions.Maximum_Drawdown.Magnitude);
         if Test.Net_Profit > 0 then
            Profitable := Profitable + 1;
         end if;
         if Have_Previous then
            Comparable := Comparable + 1;
            if Previous /= ID then
               Changes := Changes + 1;
            end if;
         end if;
         Previous := ID;
         Selected.Insert (ID, 1, Position, Inserted);
         if not Inserted then
            Selected.Replace_Element (Position, Counts.Element (Position) + 1);
         end if;
      end Include;
   begin
      for Ordinal in 1 .. Scheduled loop
         Have_Current := False;
         if Item.Data (Ordinal).Evidence.Result.Eligible then
            Include (Item.Data (Ordinal).Evidence);
         end if;
         Have_Previous := Have_Current;
      end loop;

      Sort (Values (1 .. Evaluated));
      return Stats : Summary (Natural (Selected.Length)) do
         Stats.Scheduled := Scheduled;
         Stats.Evaluated := Evaluated;
         Stats.Unevaluable := Scheduled - Evaluated;
         Stats.Profitable := Profitable;
         Stats.Profit_Coverage := Evaluated;
         Stats.Return_Coverage := Evaluated;
         Stats.Degradation_Coverage := Evaluated;
         Stats.Drawdown_Coverage := Evaluated;
         Stats.Comparable_Pairs := Comparable;
         Stats.Parameter_Changes := Changes;
         if Evaluated /= 0 then
            Stats.Profitable_Fraction := (True, Metrics.Ratio (Profitable) / Metrics.Ratio (Evaluated));
            Stats.Mean_Return := (True, Total / Metrics.Ratio (Evaluated));
            Stats.Median_Return := (True, (Values ((Evaluated + 1) / 2) + Values (Evaluated / 2 + 1)) / 2.0);
            Stats.Best_Return := (True, Values (Evaluated));
            Stats.Worst_Return := (True, Values (1));
            Stats.Mean_Degradation := (True, Degradation / Metrics.Ratio (Evaluated));
            Stats.Worst_Session_Drawdown := (True, Sessions);
            Stats.Worst_Release_Drawdown := (True, Drawdown);
         end if;
         declare
            Index : Natural := 0;
         begin
            for Position in Selected.Iterate loop
               Index := Index + 1;
               Stats.Selections (Index) := (Counts.Key (Position), Counts.Element (Position));
            end loop;
         end;
      end return;
   end Describe;
end Market.Validation.Intraday.Holdouts.Walk_Forward;
