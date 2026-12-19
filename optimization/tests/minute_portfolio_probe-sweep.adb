--  SPDX-License-Identifier: Apache-2.0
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
      end return;
   end Fixed;
   function Account (Period : Positive; Finance : X.Configuration) return X.Account_Strategy'Class is
   begin
      return Self : Observer;
   end Account;
   Source : constant Grid.Provenance :=
     (To_Unbounded_String (Method'Image), To_Unbounded_String ("1"), To_Unbounded_String ("all"));
   N : constant Positive := (if Direct = null then Positive'Value (Argument (4)) else 1);
   Limits : constant O.Budget := (N, O.Max_Workload);
   Capture : constant Grid.Capture_Policy := (Direct /= null or else Mode = "curve", 1_000_000);
   E : constant Grid.Experiment :=
     (if Method = Plain then Grid.Run_Fixed (N, Source, Limits, Input'Access, Settings, 250, Fixed'Access, True, Capture)
      else Grid.Run_Account (N, Source, Limits, Input'Access, Settings, 250, Account'Access, True, Capture));
   Timing : constant Grid.Timings := Grid.Profile (E);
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
                Grid.Summary_Bytes (E)'Image & Grid.Capture_Bytes (E)'Image & Peak_KiB'Image & " " & Grid.Result_ID (E));
      return;
   end if;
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
