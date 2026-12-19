--  SPDX-License-Identifier: Apache-2.0
with Market.Optimization.Intraday_Analysis.From_Sweeps;
with Market.Optimization.Intraday_Sweeps;
separate (Minute_Portfolio_Probe)
procedure Sweep (Input : aliased M.Snapshot; Direct : access constant X.Result := null) is
   package O renames Market.Optimization;
   package Perf renames Market.Backtest.Intraday.Performance;
   use type X.Statistics, Perf.Summary;
   function Shape (N : Positive) return O.Extents is ([N]);
   function Field (N, Axis : Positive; Index : Natural) return String is
     (if Index = 0 then "period" else Index'Image);
   function Build (N : Positive; Indices : O.Coordinates) return Positive is (Indices (1));
   function Canonical (Period : Positive) return String is (Period'Image);
   function Admit (Period : Positive; Finance : X.Configuration) return Boolean is (True);
   package Grid is new O.Intraday_Sweeps (Positive, Positive, Shape, Field, Build, Canonical, Admit);
   function Fixed (Period : Positive; Finance : X.Configuration) return I.Strategy'Class is
   begin
      return Self : Rule do
         Self.Period := Period;
         Self.Reversed := Direct /= null and Period = 2;
      end return;
   end Fixed;
   function Account (Period : Positive; Finance : X.Configuration) return X.Account_Strategy'Class is
   begin
      return Self : Observer do
         Self.State.Reversed := Period = 2;
      end return;
   end Account;
   Source : constant Grid.Provenance :=
     (To_Unbounded_String (Method'Image), To_Unbounded_String ("1"), To_Unbounded_String ("all"));
   N : constant Positive := (if Direct = null then Positive'Value (Argument (4)) else 2);
   Limits : constant O.Budget := (N, O.Max_Workload);
   Capture : constant Grid.Capture_Policy := (Direct /= null or else Mode = "curve", 1_000_000);
   Requested : constant Natural :=
     (if Direct /= null then 2 elsif Argument_Count >= 5 then Natural'Value (Argument (5)) else 0);
   function Run (Policy : O.Execution_Policy) return Grid.Experiment is
     (if Method = Plain then Grid.Run_Fixed (N, Source, Limits, Input'Access, Settings, 250, Fixed'Access, Policy, True, Capture)
      else Grid.Run_Account (N, Source, Limits, Input'Access, Settings, 250, Account'Access, Policy, True, Capture));
   E : constant Grid.Experiment := Run (if Requested = 0 then O.Sequential else O.Parallel (Requested));
   Timing : constant Grid.Timings := Grid.Profile (E);
   Pool : constant Grid.Worker_Timings := Grid.Worker_Statistics (E);
   Wall : constant Grid.Wall_Timings := Grid.Execution_Statistics (E);
   Hash : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
   procedure Write (Chunk : String) is
   begin
      GNAT.SHA256.Update (Hash, Chunk);
   end Write;
begin
   pragma Assert (Grid.Completed (E) = N);
   if Direct = null then
      Put_Line (Wall.Preflight'Image & Timing.Simulation'Image & Timing.Trace_Hashing'Image &
                Timing.Summary'Image & Wall.Total'Image & Wall.Candidates_Per_Second'Image &
                Grid.Summary_Bytes (E)'Image & Grid.Capture_Bytes (E)'Image & Peak_KiB'Image &
                (if Argument_Count < 5 then "" else Pool.Effective_Workers'Image & Pool.Worker_Startup'Image &
                   Pool.Worker_Shutdown'Image) & " " & Grid.Result_ID (E));
      return;
   end if;
   declare
      Reference : constant Grid.Experiment := Run (O.Sequential);
      use type Grid.Candidate, Perf.Observation;
   begin
      pragma Assert (Pool.Effective_Workers = 2 and Grid.Result_ID (E) = Grid.Result_ID (Reference));
      for K in 1 .. N loop
         pragma Assert (Grid.Candidate_At (E, K) = Grid.Candidate_At (Reference, K));
         pragma Assert (Grid.Mark_Count (E, K) = Grid.Mark_Count (Reference, K));
         for J in 1 .. Grid.Mark_Count (E, K) loop
            pragma Assert (Grid.Mark_At (E, K, J) = Grid.Mark_At (Reference, K, J));
         end loop;
      end loop;
      --  OPTIMIZATION-006: analysis of the memory or SQLite-admitted sweep
      --  projects the direct run's own summaries, identically for both
      --  policies, without another simulation or storage read.
      declare
         package IA renames O.Intraday_Analysis;
         package Capture is new IA.From_Sweeps (Grid);
         use type IA.Metric_Value, IA.Decision;
         No_Filters : constant IA.Filters := [others => <>];
         Serial : constant IA.Assessment := IA.Evaluate (Capture.Capture (Reference), No_Filters);
         Pooled : constant IA.Assessment := IA.Evaluate (Capture.Capture (E), No_Filters);
         Report : constant X.Statistics := X.Summary (Direct.all);
         Views : constant Perf.Summary := Perf.Summarize (Direct.all, 250);
         By : constant IA.Objectives :=
           [(IA.Final_Equity, IA.Maximize), (IA.Release_Maximum_Drawdown, IA.Minimize)];
      begin
         for Name in IA.Metric_Name loop
            pragma Assert (IA.Value_At (Pooled, 1, Name) = IA.Read (Report, Views, Name), Name'Image);
            for K in 1 .. N loop
               pragma Assert (IA.Value_At (Pooled, K, Name) = IA.Value_At (Serial, K, Name), Name'Image);
            end loop;
         end loop;
         pragma Assert (IA.Origin (Pooled) = Grid.Result_ID (Reference)
                        and IA.Provenance_Of (Pooled).Replay_ID = M.Digest (Input));
         for K in 1 .. N loop
            pragma Assert (IA.Status_At (Pooled, K) = IA.Status_At (Serial, K)
                           and IA.Configuration_At (Pooled, K) = Grid.Configuration_At (Reference, K));
         end loop;
         pragma Assert (IA.Ordinal_At (IA.Rank (Pooled, By), 1) = IA.Ordinal_At (IA.Rank (Serial, By), 1)
                        and IA.Count (IA.Pareto (Pooled, By)) = IA.Count (IA.Pareto (Serial, By)));
      end;
   end;
   X.Write_Trace (Direct.all, Write'Access);
   declare
      Row : constant Grid.Outcome := Grid.Outcome_At (E, 1);
   begin
      pragma Assert (Row.Trace = GNAT.SHA256.Digest (Hash));
      pragma Assert (Row.Report = X.Summary (Direct.all));
      pragma Assert (Row.Performance = Perf.Summarize (Direct.all, 250));
      pragma Assert (Grid.Mark_Count (E, 1) = X.Valuation_Count (Direct.all));
      for J in 1 .. Grid.Mark_Count (E, 1) loop
         declare
            Point : constant X.Valuation := X.Valuation_At (Direct.all, J);
            use type Perf.Observation;
         begin
            pragma Assert (Grid.Mark_At (E, 1, J) =
              (Point.Timing, Point.Account.Equity, Point.Stale_Held, Point.Stale_Flat));
         end;
      end loop;
   end;
end Sweep;
