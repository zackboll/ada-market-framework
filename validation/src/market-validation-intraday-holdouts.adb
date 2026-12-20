--  SPDX-License-Identifier: Apache-2.0

with GNAT.SHA256;
with Market.Optimization.Intraday_Analysis.From_Sweeps;
with Market.Validation.Training; use Market.Validation.Training;

package body Market.Validation.Intraday.Holdouts is
   package M renames Replay.Intraday;
   package O renames Optimization;
   package A renames O.Intraday_Analysis;
   package P renames Backtest.Intraday.Portfolios;
   package Perf renames Backtest.Intraday.Performance;
   package H renames GNAT.SHA256;

   function Compare (Item : Report) return Comparison is
      use type A.Exact_Money, Perf.Ratio;
      function Pair (Left, Right : Perf.Ratio) return Ratio_Pair is
        (Left, Right, Left - Right);
      Raw : constant Natural := O.Count (A.Grid_Of (Item.Ranking));
      Done : Natural := 0;
   begin
      for I in 1 .. Raw loop
         if A.Status_At (Item.Ranking, I).Executed then
            Done := Done + 1;
         end if;
      end loop;
      if not Item.Result.Eligible then
         return (False, Raw, Done, Raw - Done, 0, Item.Training_ID, Item.Testing_ID);
      end if;
      declare
         Left : Perf.Summary renames Item.Result.Winner.Result.Performance;
         Right : Perf.Summary renames Item.Result.Testing.Performance;
         Train : constant A.Exact_Money := A.Exact_Money (Left.Releases.Net_Profit);
         Test : constant A.Exact_Money := A.Exact_Money (Right.Releases.Net_Profit);
      begin
         return (True, Raw, Done, Raw - Done, A.Count (Item.Ranking), Item.Training_ID, Item.Testing_ID,
                 Train, Test, Train - Test, Pair (Left.Releases.Total_Return, Right.Releases.Total_Return),
                 Pair (Left.Releases.Maximum_Drawdown.Magnitude, Right.Releases.Maximum_Drawdown.Magnitude),
                 Pair (Left.Sessions.Maximum_Drawdown.Magnitude, Right.Sessions.Maximum_Drawdown.Magnitude));
      end;
   end Compare;

   function Selected_ID (Ranking : A.Selection) return O.Digest is
      Hash : H.Context := H.Initial_Context;
      use type A.Value_Kind;
      Rules : constant A.Filters := A.Rules_Of (Ranking);
      Origin : constant A.Provenance := A.Provenance_Of (Ranking);
      Raw : constant Natural := O.Count (A.Grid_Of (Ranking));
      Goals : constant A.Objectives := A.Objectives_Of (Ranking);
      procedure Metric (Value : A.Metric_Value) is
      begin
         Frame (Hash, Value.Kind'Image);
         case Value.Kind is
            when A.Absent => null;
            when A.Monetary => Frame (Hash, Value.Amount'Image);
            when A.Counter => Frame (Hash, Value.Number'Image);
            when A.Approximate => Ratio_Field (Hash, Value.Value);
         end case;
      end Metric;
   begin
      Frame (Hash, "market-validation-minute-selection-v2");
      Frame (Hash, Origin.Replay_ID);
      Frame (Hash, Origin.Definition_ID);
      Frame (Hash, Origin.Result_ID);
      Frame (Hash, Origin.Sessions_Per_Year'Image);
      for Rule of Rules loop
         Metric (Rule.Bound);
         if Rule.Bound.Kind /= A.Absent then
            Frame (Hash, Rule.Prefer'Image);
         end if;
      end loop;
      Frame (Hash, Natural'Image (Goals'Length));
      for Objective of Goals loop
         Frame (Hash, Objective.Name'Image);
         Frame (Hash, Objective.Prefer'Image);
      end loop;
      Frame (Hash, Raw'Image);
      for I in 1 .. Raw loop
         declare
            Status : constant A.Decision := A.Status_At (Ranking, I);
         begin
            Frame (Hash, I'Image);
            Frame (Hash, Status.Executed'Image);
            for Name in A.Metric_Name loop
               Frame (Hash, Status.Rejected (Name)'Image);
               Frame (Hash, Status.Missing_Filter (Name)'Image);
               Frame (Hash, Status.Missing_Objective (Name)'Image);
               Metric (A.Value_At (Ranking, I, Name));
            end loop;
         end;
      end loop;
      Frame (Hash, A.Count (Ranking)'Image);
      for I in 1 .. A.Count (Ranking) loop
         Frame (Hash, A.Ordinal_At (Ranking, I)'Image);
      end loop;
      return H.Digest (Hash);
   end Selected_ID;

   package Projection is new A.From_Sweeps (Sweep);

   function Training_Rank
     (E : Sweep.Experiment; Rules : A.Filters; By : A.Objectives) return A.Selection is
     (A.Rank (A.Evaluate (Projection.Capture (E), Rules), By));

   function Execute
     (Input : M.Snapshot; First : Positive; W : Window; Ordinal : Natural; Values : Sweep.Axes; Settings : P.Configuration;
      Rate : Perf.Frequency; Rules : A.Filters; By : A.Objectives; Limits : Budget;
      Train : not null access function
        (Data : not null access constant M.Snapshot; Cap : O.Budget) return Sweep.Experiment;
      Test : not null access function
        (Data : not null access constant M.Snapshot; Item : Sweep.Parameters) return P.Result) return Report
   is
      Criteria : constant A.Filters := Rules;
      Goals : constant A.Objectives := By;
      Cap_Limits : constant Budget := Limits;
      Empty : A.Summary_Set;
      Checked : constant A.Selection := A.Rank (A.Evaluate (Empty, Criteria), Goals);
      pragma Unreferenced (Checked);
      N : constant Natural := Sweep.Candidate_Count (Values);
      Width : constant Positive := M.Series_Count (Input);
      --  Both subranges fit the admitted slot ceiling. Divide before charging N rows.
      Reserve : constant Positive := Width * (W.Holdout_Last - W.Replay_First + 1);
      Cost : constant Positive := Width * (W.Training_Last - First + 1);
      Hash : H.Context := H.Initial_Context;
   begin
      if N >= Cap_Limits.Evaluations or else N >= Cap_Limits.Retained_Rows or else
        Reserve > Cap_Limits.Slot_Releases or else Positive'Max (N, 1) > (Cap_Limits.Slot_Releases - Reserve) / Cost
      then
         raise Limit_Exceeded;
      end if;
      declare
         History : aliased constant M.Snapshot := M.Slice (Input, First, W.Training_First, W.Training_Last);
         Future : aliased constant M.Snapshot := M.Slice (Input, W.Replay_First, W.Holdout_First, W.Holdout_Last);
         --  Exact charge now fits. Never pass spare capacity or future length
         --  into the identity-bearing training budget.
         E : constant Sweep.Experiment := Train (History'Access, (N, N * Cost));
         Ranked : constant A.Selection := Training_Rank (E, Criteria, Goals);
         Selection : constant O.Digest := Selected_ID (Ranked);
         Pool : constant Natural := Sweep.Worker_Statistics (E).Effective_Workers;
      begin
         if Sweep.Count (E) /= N then
            raise Sweep.Invalid_Definition;
         end if;
         if Ordinal = 0 then
            Frame (Hash, "market-validation-minute-v1");
            Frame (Hash, Selection);
            Frame (Hash, M.Digest (Input));
         else
            Frame (Hash, "market-validation-minute-fold-v1");
            Frame (Hash, Ordinal'Image);
            Frame (Hash, First'Image);
            Frame (Hash, Selection);
            Frame (Hash, M.Digest (History));
            Frame (Hash, M.Digest (Future));
         end if;
         Frame (Hash, W.Training_First'Image);
         Frame (Hash, W.Training_Last'Image);
         Frame (Hash, W.Replay_First'Image);
         Frame (Hash, W.Holdout_First'Image);
         Frame (Hash, W.Holdout_Last'Image);
         if A.Count (Ranked) = 0 then
            Frame (Hash, "no-eligible-candidate");
            return (W, Ranked, M.Digest (History), M.Digest (Future), Pool, Selection, H.Digest (Hash), (Eligible => False));
         end if;
         declare
            Pick : constant Sweep.Candidate := Sweep.Candidate_At (E, A.Ordinal_At (Ranked, 1));
            Run : constant P.Result := Test (Future'Access, Pick.Settings);
            Trace, Identity : H.Context := H.Initial_Context;
            procedure Feed (Bytes : String) is
            begin
               H.Update (Trace, Bytes);
            end Feed;
         begin
            P.Write_Trace (Run, Feed'Access);
            Frame (Identity, "market-validation-minute-test-v1");
            Frame (Identity, Pick.Configuration_ID);
            Frame (Identity, M.Digest (Future));
            Frame (Identity, H.Digest (Trace));
            Frame (Hash, H.Digest (Identity));
            return (W, Ranked, M.Digest (History), M.Digest (Future), Pool, Selection, H.Digest (Hash),
                    (True, Pick, (True, P.Summary (Run), Perf.Summarize (Run, Rate),
                                  Settings.Starting_Capital, H.Digest (Trace), H.Digest (Identity))));
         end;
      end;
   end Execute;

   function Run_Fixed
     (Input : Replay.Intraday.Snapshot; Split : Request;
      Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : Backtest.Intraday.Portfolios.Configuration;
      Rate : Backtest.Intraday.Performance.Frequency;
      Rules : Optimization.Intraday_Analysis.Filters;
      By : Optimization.Intraday_Analysis.Objectives;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Intraday.Portfolios.Configuration)
         return Strategies.Intraday.Strategy'Class;
      Limits : Budget := (others => <>);
      Execution : Optimization.Execution_Policy := Optimization.Sequential) return Report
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
      return Execute (Input, 1, Plan (Input, Split), 0, Values, Finance, Rate, Rules, By, Limits, Train'Access, Test'Access);
   end Run_Fixed;

   function Run_Account
     (Input : Replay.Intraday.Snapshot; Split : Request;
      Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : Backtest.Intraday.Portfolios.Configuration;
      Rate : Backtest.Intraday.Performance.Frequency;
      Rules : Optimization.Intraday_Analysis.Filters;
      By : Optimization.Intraday_Analysis.Objectives;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Intraday.Portfolios.Configuration)
         return Backtest.Intraday.Portfolios.Account_Strategy'Class;
      Limits : Budget := (others => <>);
      Execution : Optimization.Execution_Policy := Optimization.Sequential) return Report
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
      return Execute (Input, 1, Plan (Input, Split), 0, Values, Finance, Rate, Rules, By, Limits, Train'Access, Test'Access);
   end Run_Account;
end Market.Validation.Intraday.Holdouts;
