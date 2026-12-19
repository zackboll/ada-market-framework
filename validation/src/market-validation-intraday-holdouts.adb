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

   function Selected_ID (Ranking : A.Selection) return O.Digest is
      Hash : H.Context := H.Initial_Context;
      use type A.Value_Kind;
      Rules : constant A.Filters := A.Rules_Of (Ranking);
   begin
      Frame (Hash, "market-validation-minute-selection-v1");
      Frame (Hash, A.Origin (Ranking));
      for Rule of Rules loop
         Frame (Hash, Rule.Bound.Kind'Image);
         case Rule.Bound.Kind is
            when A.Absent => null;
            when A.Monetary => Frame (Hash, Rule.Bound.Amount'Image);
            when A.Counter => Frame (Hash, Rule.Bound.Number'Image);
            when A.Approximate => Ratio_Field (Hash, Rule.Bound.Value);
         end case;
         if Rule.Bound.Kind /= A.Absent then
            Frame (Hash, Rule.Prefer'Image);
         end if;
      end loop;
      for Objective of A.Objectives_Of (Ranking) loop
         Frame (Hash, Objective.Name'Image);
         Frame (Hash, Objective.Prefer'Image);
      end loop;
      Frame (Hash, "order");
      for I in 1 .. A.Count (Ranking) loop
         Frame (Hash, A.Ordinal_At (Ranking, I)'Image);
      end loop;
      return H.Digest (Hash);
   end Selected_ID;

   package Projection is new A.From_Sweeps (Sweep);

   function Execute
     (Input : M.Snapshot; Split : Request; Values : Sweep.Axes; Settings : P.Configuration;
      Rate : Perf.Frequency; Rules : A.Filters; By : A.Objectives; Limits : Budget;
      Train : not null access function
        (Data : not null access constant M.Snapshot; Cap : O.Budget) return Sweep.Experiment;
      Test : not null access function
        (Data : not null access constant M.Snapshot; Item : Sweep.Parameters) return P.Result) return Report
   is
      W : constant Window := Plan (Input, Split);
      Empty : A.Summary_Set;
      Checked : constant A.Selection := A.Rank (A.Evaluate (Empty, Rules), By);
      pragma Unreferenced (Checked);
      N : constant Natural := Sweep.Candidate_Count (Values);
      Width : constant Positive := M.Series_Count (Input);
      --  Both subranges fit the admitted slot ceiling. Divide before charging N rows.
      Reserve : constant Positive := Width * (W.Holdout_Last - W.Replay_First + 1);
      Cost : constant Positive := Width * W.Training_Last;
      Hash : H.Context := H.Initial_Context;
   begin
      if N >= Limits.Evaluations or else N >= Limits.Retained_Rows or else
        Reserve > Limits.Slot_Releases or else Positive'Max (N, 1) > (Limits.Slot_Releases - Reserve) / Cost
      then
         raise Limit_Exceeded;
      end if;
      declare
         History : aliased constant M.Snapshot := M.Slice (Input, 1, W.Training_First, W.Training_Last);
         --  Exact charge now fits. Never pass spare capacity or future length
         --  into the identity-bearing training budget.
         E : constant Sweep.Experiment := Train (History'Access, (N, N * Cost));
         Ranked : constant A.Selection := A.Rank (A.Evaluate (Projection.Capture (E), Rules), By);
         Selection : constant O.Digest := Selected_ID (Ranked);
         Pool : constant Natural := Sweep.Worker_Statistics (E).Effective_Workers;
      begin
         if Sweep.Count (E) /= N then
            raise Sweep.Invalid_Definition;
         end if;
         Frame (Hash, "market-validation-minute-v1");
         Frame (Hash, Selection);
         Frame (Hash, M.Digest (Input));
         Frame (Hash, W.Training_First'Image);
         Frame (Hash, W.Training_Last'Image);
         Frame (Hash, W.Replay_First'Image);
         Frame (Hash, W.Holdout_First'Image);
         Frame (Hash, W.Holdout_Last'Image);
         if A.Count (Ranked) = 0 then
            Frame (Hash, "no-eligible-candidate");
            return (W, Ranked, Pool, Selection, H.Digest (Hash), (Eligible => False));
         end if;
         declare
            Pick : constant Sweep.Candidate := Sweep.Candidate_At (E, A.Ordinal_At (Ranked, 1));
            Future : aliased constant M.Snapshot := M.Slice (Input, W.Replay_First, W.Holdout_First, W.Holdout_Last);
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
            return (W, Ranked, Pool, Selection, H.Digest (Hash),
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
      function Train (Data : not null access constant M.Snapshot; Cap : O.Budget) return Sweep.Experiment is
        (Sweep.Run_Fixed (Values, Source, Cap, Data, Settings, Rate, Create, Execution));
      function Test (Data : not null access constant M.Snapshot; Item : Sweep.Parameters) return P.Result is
         Self : Strategies.Intraday.Strategy'Class := Create (Item, Settings);
      begin
         return P.Run (Data, Self, Settings);
      end Test;
   begin
      return Execute (Input, Split, Values, Settings, Rate, Rules, By, Limits, Train'Access, Test'Access);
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
      function Train (Data : not null access constant M.Snapshot; Cap : O.Budget) return Sweep.Experiment is
        (Sweep.Run_Account (Values, Source, Cap, Data, Settings, Rate, Create, Execution));
      function Test (Data : not null access constant M.Snapshot; Item : Sweep.Parameters) return P.Result is
         Self : P.Account_Strategy'Class := Create (Item, Settings);
      begin
         return P.Run_With_Account (Data, Self, Settings);
      end Test;
   begin
      return Execute (Input, Split, Values, Settings, Rate, Rules, By, Limits, Train'Access, Test'Access);
   end Run_Account;
end Market.Validation.Intraday.Holdouts;
