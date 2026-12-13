--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest.Performance;
with Market.Backtest.Portfolios;
with Market.Optimization.Analysis;

procedure Benchmark_Optimization_Analysis is
   package O renames Market.Optimization;
   package A renames O.Analysis;
   use A;
   use type Market.Backtest.Performance.Ratio;
   N : constant Positive := Positive'Value (Ada.Command_Line.Argument (1));
   Side : constant Positive := (case N is when 192 => 12, when 1_024 => 32, when 4_096 => 64,
                               when others => raise Constraint_Error);
   Rules : constant Filters := (Buy_Fills => (Maximize, (Counter, 1)), others => <>);
   --  Every objective except the last two is tied. The final two conflict
   --  for every pair, so all pairs examine all objectives and none dominates.
   By : constant Objectives :=
     [(Final_Equity, Maximize), (Net_Profit, Maximize), (Commissions, Minimize), (Slippage, Minimize),
      (Executed_Notional, Maximize), (Buy_Fills, Maximize), (Sell_Fills, Maximize), (Total_Fills, Maximize),
      (Cash_Deferrals, Minimize), (Unresolved_Targets, Minimize), (Stale_Valuations, Minimize),
      (Undefined_Returns, Minimize), (CAGR, Maximize), (Annualized_Volatility, Minimize), (Sharpe, Maximize),
      (Total_Return, Maximize), (Maximum_Drawdown, Minimize)];

   function Field_At (Axis : Positive; Index : Natural) return String is (Axis'Image & ":" & Index'Image);

   function Row_At (Ordinal : Positive) return Summary is
      Ratio : constant Market.Backtest.Performance.Ratio := Market.Backtest.Performance.Ratio (Ordinal) / 8_192.0;
      R : constant Market.Backtest.Portfolios.Report :=
        (Final => (Equity => 123, others => <>), Buys => 1, Sells => 2,
         Metrics => (Net_Profit => 7, Total_Return => Ratio, Maximum_Drawdown => (False, Ratio),
                     Annualized_Volatility => (True, 0.2), Sharpe => (True, 0.0), CAGR => (True, 0.1),
                     Undefined_Returns => 0, Stale_Valuations => 0), others => <>);
   begin
      return (True, R);
   end Row_At;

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

   Input : constant Summary_Set := Import (O.Create_Grid ([Side, N / Side]), (others => 'a'),
                                            Row_At'Access, Field_At'Access);
   Start : constant Time := Clock;
   Item : constant Assessment := Evaluate (Input, Rules);
   Filtered : constant Time := Clock;
   Sorted : constant Selection := Rank (Item, By);
   Ranked : constant Time := Clock;
   Front : constant Selection := Pareto (Item, By);
   Compared : constant Time := Clock;
   Neighbors_Seen : Natural := 0;
begin
   for Ordinal in 1 .. N loop
      Neighbors_Seen := Neighbors_Seen + Neighborhood
        (Item, Ordinal, (Total_Return, Maximize), (Approximate, 0.0)).Usable;
   end loop;
   declare
      Described : constant Time := Clock;
      Heatmap : constant Rectangle := Slice (Item, 1, 2, [], Total_Return);
      Sliced : constant Time := Clock;
      Cell_Bytes : constant Natural := N * Cell'Object_Size / 8;
   begin
      pragma Assert (A.Count (Sorted) = N and then A.Count (Front) = N and then Ordinal_At (Sorted, 1) = N);
      pragma Assert (Neighbors_Seen = 4 * N - 2 * (Side + N / Side) and then Heatmap.Data (Side, N / Side).Ordinal = N);
      Put_Line ("filter_s=" & To_Duration (Filtered - Start)'Image & " rank_s=" & To_Duration (Ranked - Filtered)'Image
        & " pareto_s=" & To_Duration (Compared - Ranked)'Image & " neighborhoods_s=" &
        To_Duration (Described - Compared)'Image & " slice_s=" & To_Duration (Sliced - Described)'Image);
      Put_Line ("assessment_bytes=" & Retained_Bytes (Item)'Image
                & " ranking_bytes=" & Retained_Bytes (Sorted)'Image & " frontier_bytes=" & Retained_Bytes (Front)'Image
                & " slice_cell_bytes=" & Cell_Bytes'Image & " peak_rss_kib=" & Peak_RSS);
   end;
end Benchmark_Optimization_Analysis;
