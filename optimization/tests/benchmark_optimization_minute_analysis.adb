--  SPDX-License-Identifier: Apache-2.0

--  Run benchmark_optimization_minute_analysis N PATTERN, where N is 64,
--  256, 1024 or 4096 and PATTERN is conflict, identical or mixed
--  (docs/intraday-optimization-analysis.md). FABRICATED summaries only.
--  Prints one line of monotonic phase seconds, retained bytes and peak RSS
--  (Linux VmHWM) for benchmark_optimization_minute_analysis.py. Exit 0 on
--  success; invalid arguments or failed checks propagate.
with Ada.Command_Line;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest.Intraday.Performance;
with Market.Backtest.Money;
with Market.Optimization.Intraday_Analysis;

procedure Benchmark_Optimization_Minute_Analysis is
   package O renames Market.Optimization;
   package IA renames O.Intraday_Analysis;
   package Perf renames Market.Backtest.Intraday.Performance;
   use IA;
   use type Perf.Ratio;

   N : constant Positive := Positive'Value (Ada.Command_Line.Argument (1));
   Pattern : constant String := Ada.Command_Line.Argument (2);
   Side : constant Positive := (case N is when 64 => 8, when 256 => 16, when 1_024 => 32, when 4_096 => 64,
                                         when others => raise Constraint_Error with "size");

   --  conflict: equity rises and drawdown rises with the ordinal, so every
   --  row is on the two-objective frontier (largest frontier); identical:
   --  every tuple ties; mixed: 97 equity levels and 89 drawdown levels
   --  with repeated tuples and a small dominated-row frontier.
   function Row_At (Ordinal : Positive) return Summary is
      Item : Summary (True);
      I : constant Natural := (if Pattern = "identical" then 0
                               elsif Pattern = "mixed" then (Ordinal * 7919) mod 97 else Ordinal);
   begin
      Item.Report.Final.Equity := Market.Backtest.Money.Amount (100_000_000 + I);
      Item.Report.Net_Profit := Market.Backtest.Money.Amount (I);
      Item.Report.Final.Buy_Notional := 10;
      Item.Report.Buys := 1 + I mod 3;
      Item.Report.Cash_Deferrals := (if Pattern = "mixed" then I mod 5 else 0);
      Item.Performance.Releases.Total_Return := Perf.Ratio (I) / 8_192.0;
      --  Mixed decorrelates drawdown from equity, so most rows are dominated.
      Item.Performance.Releases.Maximum_Drawdown.Magnitude :=
        Perf.Ratio (if Pattern = "mixed" then (Ordinal * 13) mod 89 else I) / 16_384.0;
      Item.Performance.Sessions.Maximum_Drawdown.Magnitude := 0.0;
      Item.Performance.Releases.Sharpe := (True, Perf.Ratio (I mod 11));
      Item.Performance.Sessions.Deviation := (True, 0.0);
      Item.Performance.Annualized_Volatility := (True, 0.0);
      return Item;
   end Row_At;

   function Field_At (Axis : Positive; Index : Natural) return String is (Axis'Image & ":" & Index'Image);

   function Peak_RSS return String is
      Status : File_Type;
   begin
      Open (Status, In_File, "/proc/self/status");
      while not End_Of_File (Status) loop
         declare
            Line : constant String := Get_Line (Status);
         begin
            if Line'Length >= 6 and then Line (1 .. 6) = "VmHWM:" then
               Close (Status);
               return Line (7 .. Line'Last);
            end if;
         end;
      end loop;
      Close (Status);
      raise Program_Error with "Linux peak RSS unavailable";
   end Peak_RSS;

   function Seconds (From, To : Time) return String is (Duration'Image (To_Duration (To - From)));

   Rules : constant Filters :=
     [Buy_Fills => (Maximize, (Counter, 1)), Release_Maximum_Drawdown => (Minimize, (Approximate, 1.0)),
      Session_Deviation => (Minimize, (Approximate, 0.0)), others => <>];
   One : constant Objectives := [1 => (Final_Equity, Maximize)];
   Many : constant Objectives :=
     [(Final_Equity, Maximize), (Cash_Deferrals, Minimize), (Release_Sharpe, Maximize), (Total_Return, Maximize)];
   Front_By : constant Objectives := [(Final_Equity, Maximize), (Release_Maximum_Drawdown, Minimize)];

   T0 : constant Time := Clock;
   Input : constant Summary_Set := Import (O.Create_Grid ([Side, N / Side]), ([others => '0'], [others => '0'],
                                            [others => '0'], 250), Row_At'Access, Field_At'Access);
   T1 : constant Time := Clock;
   Item : constant Assessment := Evaluate (Input, Rules);
   T2 : constant Time := Clock;
   Single : constant Selection := Rank (Item, One);
   T3 : constant Time := Clock;
   Multi : constant Selection := Rank (Item, Many);
   T4 : constant Time := Clock;
   Front : constant Selection := Pareto (Item, Front_By);
   T5 : constant Time := Clock;
   Seen : Natural := 0;
begin
   for Center in 1 .. N loop
      Seen := Seen + Neighborhood (Item, Center, (Final_Equity, Maximize), (Monetary, 100_000_000)).Usable;
   end loop;
   declare
      T6 : constant Time := Clock;
      Lines : Natural := 0;
   begin
      for Center in 1 .. Side loop
         Lines := Lines + Along (Item, Center, 2, Final_Equity).Length + Along (Item, Center, 1, Final_Equity).Length;
      end loop;
      declare
         T7 : constant Time := Clock;
         Plane : constant Rectangle := Slice (Item, 2, 1, [], Final_Equity);
         T8 : constant Time := Clock;
         Expected_Front : constant Natural := (if Pattern = "conflict" or Pattern = "identical" then N else 0);
      begin
         pragma Assert (IA.Count (Single) = N and IA.Count (Multi) = N and Plane.Data'Length (1) = N / Side);
         --  All rows qualify. Even a small frontier reserves the full eligible order.
         pragma Assert (Retained_Bytes (Multi) = Retained_Bytes (Front));
         pragma Assert (Expected_Front = 0 or else IA.Count (Front) = Expected_Front, "frontier size");
         pragma Assert (Seen = 4 * N - 2 * (Side + N / Side) and Lines = Side * (Side + N / Side));
         Put_Line ("n=" & N'Image & " pattern=" & Pattern & " frontier=" & IA.Count (Front)'Image
                   & " projection_s=" & Seconds (T0, T1) & " filter_s=" & Seconds (T1, T2)
                   & " rank1_s=" & Seconds (T2, T3) & " rankk_s=" & Seconds (T3, T4)
                   & " pareto_s=" & Seconds (T4, T5) & " neighborhoods_s=" & Seconds (T5, T6)
                   & " axis_slices_s=" & Seconds (T6, T7) & " rectangle_s=" & Seconds (T7, T8)
                   & " assessment_bytes=" & Retained_Bytes (Item)'Image
                   & " selection_bytes=" & Retained_Bytes (Front)'Image
                   & " cell_bytes=" & Natural'Image (N * Cell'Object_Size / 8)
                   & " peak_rss_kib=" & Peak_RSS);
      end;
   end;
end Benchmark_Optimization_Minute_Analysis;
