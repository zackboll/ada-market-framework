--  SPDX-License-Identifier: Apache-2.0

--  Run test_minute_analysis_fabricated without arguments
--  (docs/intraday-optimization-analysis.md). FABRICATED summaries only: no
--  value here came from a simulation. Numerical and boundary cases for
--  Market.Optimization.Intraday_Analysis. Exit 0 on success; failures propagate.
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Backtest.Intraday.Performance;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Optimization.Intraday_Analysis;
with Minute_Analysis_Text;

procedure Test_Minute_Analysis_Fabricated is
   package O renames Market.Optimization;
   package IA renames O.Intraday_Analysis;
   package Perf renames Market.Backtest.Intraday.Performance;
   package Money renames Market.Backtest.Money;
   use IA;
   use type Perf.Ratio, O.Coordinates, Money.Amount;

   Largest : constant Money.Amount := Money.Amount'Last;
   Key : constant Provenance := ([others => 'a'], [others => 'b'], [others => 'c'], 252);
   No_Filters : constant Filters := [others => <>];

   function Field (Axis : Positive; Index : Natural) return String is (Axis'Image & ":" & Index'Image);

   --  A complete fabricated summary with distinct values in every field.
   function Base (Ordinal : Positive := 1) return Summary is
      pragma Unreferenced (Ordinal);
      R : Market.Backtest.Intraday.Portfolios.Statistics;
      F : Perf.Summary;
   begin
      R.Buys := 2;
      R.Sells := 3;
      R.Cash_Deferrals := 7;
      R.Missing_Openings := 11;
      R.Unresolved := 9;
      R.Final.Equity := 123;
      R.Final.Commissions := 17;
      R.Final.Slippage := 5;
      R.Final.Buy_Notional := 1_000;
      R.Final.Sell_Notional := 21;
      R.Net_Profit := 23;
      F.Releases.Total_Return := 0.25;
      F.Releases.Maximum_Drawdown.Magnitude := 0.125;
      F.Releases.Mean := (True, 0.01);
      F.Releases.Deviation := (True, 0.02);
      F.Releases.Sharpe := (True, 0.5);
      F.Releases.Undefined := 1;
      F.Releases.Stale_Valuations := 4;
      F.Sessions.Total_Return := 0.25;
      F.Sessions.Maximum_Drawdown.Magnitude := 0.0625;
      F.Sessions.Mean := (True, 0.03);
      F.Sessions.Deviation := (True, 0.0);
      F.Sessions.Sharpe := (Available => False);
      F.Sessions.Undefined := 6;
      F.Sessions.Stale_Valuations := 8;
      F.Sessions_With_Stale := 10;
      F.Annualized_Volatility := (True, 0.0);
      F.Annualized_Sharpe := (Available => False);
      F.CAGR := (True, -0.5);
      F.Stale_Held := 12;
      F.Stale_Flat := 13;
      return (True, R, F);
   end Base;

   --  Base with every optional metric available.
   function Complete (Ordinal : Positive) return Summary is
      Item : Summary := Base (Ordinal);
   begin
      Item.Performance.Sessions.Sharpe := (True, 0.25);
      Item.Performance.Annualized_Sharpe := (True, 4.0);
      return Item;
   end Complete;

   function Import (Shape : O.Extents; Row_At : not null access function (Ordinal : Positive) return Summary)
                    return Summary_Set is (IA.Import (O.Create_Grid (Shape), Key, Row_At, Field'Access));

   procedure Projection is
      B : constant Summary := Base;
      function V (Name : Metric_Name) return Metric_Value is (Read (B.Report, B.Performance, Name));
   begin
      --  Every metric reads its own source field and clock, with no recomputation.
      pragma Assert (V (Final_Equity) = (Monetary, 123) and V (Net_Profit) = (Monetary, 23)
                     and V (Commissions) = (Monetary, 17) and V (Slippage) = (Monetary, 5)
                     and V (Executed_Notional) = (Monetary, 1_021));
      pragma Assert (V (Buy_Fills) = (Counter, 2) and V (Sell_Fills) = (Counter, 3) and V (Total_Fills) = (Counter, 5)
                     and V (Cash_Deferrals) = (Counter, 7) and V (Missing_Openings) = (Counter, 11)
                     and V (Unresolved_Targets) = (Counter, 9));
      pragma Assert (V (Total_Return) = (Approximate, 0.25) and V (CAGR) = (Approximate, -0.5));
      pragma Assert (V (Release_Maximum_Drawdown) = (Approximate, 0.125)
                     and V (Release_Mean_Return) = (Approximate, 0.01)
                     and V (Release_Deviation) = (Approximate, 0.02) and V (Release_Sharpe) = (Approximate, 0.5)
                     and V (Release_Undefined_Returns) = (Counter, 1) and V (Release_Stale_Valuations) = (Counter, 4));
      pragma Assert (V (Session_Maximum_Drawdown) = (Approximate, 0.0625)
                     and V (Session_Mean_Return) = (Approximate, 0.03)
                     and V (Session_Deviation) = (Approximate, 0.0) and V (Session_Sharpe).Kind = Absent
                     and V (Session_Undefined_Returns) = (Counter, 6) and V (Session_Stale_Endpoints) = (Counter, 8)
                     and V (Sessions_With_Stale) = (Counter, 10));
      pragma Assert (V (Annualized_Volatility) = (Approximate, 0.0) and V (Annualized_Sharpe).Kind = Absent,
                     "available zero volatility is not absent");
      pragma Assert (V (Stale_Held_Observations) = (Counter, 12) and V (Stale_Flat_Observations) = (Counter, 13));
      declare
         --  Annualized values come from the engine's own fields, never the
         --  per-session ones: 4 is not the session Sharpe 0.25 of Complete.
         C : constant Summary := Complete (1);
      begin
         pragma Assert (Read (C.Report, C.Performance, Annualized_Sharpe) = (Approximate, 4.0)
                        and Read (C.Report, C.Performance, Session_Sharpe) = (Approximate, 0.25),
                        "annualized projection");
      end;
      for Name in Metric_Name loop
         pragma Assert (V (Name).Kind in Absent | Kind_Of (Name), "native kind");
      end loop;
      pragma Assert (Clock_Of (CAGR) = Whole_Run and Clock_Of (Release_Sharpe) = Release_Clock
                     and Clock_Of (Annualized_Sharpe) = Session_Clock
                     and Clock_Of (Stale_Flat_Observations) = Data_Quality);
      declare
         Wide : Summary := B;
      begin
         Wide.Report.Buys := Natural'Last;
         Wide.Report.Sells := Natural'Last;
         Wide.Report.Final.Buy_Notional := Largest;
         Wide.Report.Final.Sell_Notional := Largest;
         Wide.Report.Final.Equity := 0;
         pragma Assert (Read (Wide.Report, Wide.Performance, Total_Fills) = (Counter, Exact_Count'Last));
         pragma Assert (Read (Wide.Report, Wide.Performance, Executed_Notional) =
                        (Monetary, 2 * Exact_Money (Largest)), "widened notional");
         pragma Assert (Read (Wide.Report, Wide.Performance, Final_Equity) = (Monetary, 0), "zero equity");
      end;
   end Projection;

   --  NaN, infinities, negative magnitudes and invalid representations are rejected.
   procedure Rejection is
      use Minute_Analysis_Text;
      procedure Bad (Item : Summary; Reason : String) is
      begin
         declare
            Copy : constant Summary := Item;
            pragma Warnings (Off, "formal parameter ""Ordinal"" is not referenced");
            function Row (Ordinal : Positive) return Summary is (Copy);
            pragma Warnings (On, "formal parameter ""Ordinal"" is not referenced");
            Set : constant Summary_Set := Import ([1], Row'Access);
         begin
            raise Program_Error with Reason & O.Count (Grid_Of (Set))'Image;
         end;
      exception
         when Invalid_Metric => null;
      end Bad;
      Item : Summary;
      type Token_List is array (1 .. 3) of String (1 .. 4);
      Tokens : constant Token_List := ["nan ", "inf ", "-inf"];
   begin
      for Padded of Tokens loop
         declare
            Token : constant String := Ada.Strings.Fixed.Trim (Padded, Ada.Strings.Right);
         begin
         Item := Base;
         Item.Performance.Releases.Total_Return := Value (Token);
         Bad (Item, "total return " & Token);
         Item := Base;
         Item.Performance.Sessions.Sharpe := (True, Value (Token));
         Bad (Item, "session sharpe " & Token);
         Item := Base;
         Item.Performance.CAGR := (True, Value (Token));
         Bad (Item, "cagr " & Token);
         begin
            raise Program_Error with Status_At
              (Evaluate (Import ([1], Base'Access),
                         [Release_Sharpe => (Maximize, (Approximate, Value (Token))),
                          others => <>]), 1).Executed'Image;
         exception
            when Invalid_Metric => null;
         end;
         end;
      end loop;
      Item := Base;
      Item.Performance.Releases.Maximum_Drawdown.Magnitude := -0.25;
      Bad (Item, "negative drawdown");
      Item := Base;
      Item.Performance.Annualized_Volatility := (True, -0.0625);
      Bad (Item, "negative volatility");
      declare
         Raw : Integer := -1 with Volatile;
         Count_Image : Natural with Address => Raw'Address, Import;
      begin
         Item := Base;
         Item.Report.Cash_Deferrals := Count_Image;
         Bad (Item, "invalid count representation");
      end;
   end Rejection;


   procedure Configuration_Errors is
      Set : constant Summary_Set := Import ([2, 2], Base'Access);
      Item : constant Assessment := Evaluate (Set, No_Filters);
      procedure Reject (By : Objectives; Reason : String) is
      begin
         raise Program_Error with Reason & IA.Count (Rank (Item, By))'Image;
      exception
         when Invalid_Configuration => null;
      end Reject;
      Full : Objectives (11 .. 10 + Max_Objectives);
   begin
      Reject ([], "empty objectives");
      Reject ([(CAGR, Minimize), (CAGR, Maximize)], "duplicate objectives");
      for I in Full'Range loop
         Full (I) := (Metric_Name'Val (I - Full'First), Maximize);
      end loop;
      declare
         Whole : constant Assessment := Evaluate (Import ([2, 2], Complete'Access), No_Filters);
         Missing : constant Selection := Rank (Item, Full);
      begin
         pragma Assert (Max_Objectives = 30 and IA.Count (Rank (Whole, Full)) = 4
                        and IA.Count (Pareto (Whole, Full)) = 4, "maximum objective count with arbitrary lower bound");
         pragma Assert (IA.Count (Missing) = 0 and Status_At (Missing, 1).Missing_Objective (Session_Sharpe)
                        and Status_At (Missing, 1).Missing_Objective (Annualized_Sharpe)
                        and not Status_At (Missing, 1).Missing_Objective (CAGR), "every missing objective");
      end;
      declare
         Over : constant Objectives (1 .. Max_Objectives + 1) := [others => (CAGR, Maximize)];
      begin
         Reject (Over, "oversized objectives");
      end;
      begin
         raise Program_Error with Status_At
           (Evaluate (Set, [Cash_Deferrals => (Minimize, (Monetary, 0)), others => <>]), 1).Executed'Image;
      exception
         when Invalid_Configuration => null;
      end;
      begin
         raise Program_Error with Neighborhood (Item, 1, (CAGR, Maximize), (Kind => Absent)).Usable'Image;
      exception
         when Invalid_Configuration => null;
      end;
      begin
         raise Program_Error with Slice (Item, 2, 2, [], CAGR).Fixed_Length'Image;
      exception
         when Invalid_Configuration => null;
      end;
      for Case_Index in 1 .. 3 loop
         begin
            raise Program_Error with Slice
              (Item, (if Case_Index = 3 then 3 else 1), 2,
               (case Case_Index is when 1 => O.Coordinates'[1], when 2 => [1, 1], when others => []),
               CAGR).Fixed_Length'Image;
         exception
            when Constraint_Error => null;
         end;
      end loop;
      for Bad_Center in 5 .. 6 loop
         begin
            raise Program_Error with Neighbors (Item, Bad_Center, 1, CAGR).Center'Image;
         exception
            when Constraint_Error => null;
         end;
      end loop;
      begin
         raise Program_Error with Neighbors (Item, 1, 3, CAGR).Center'Image;
      exception
         when Constraint_Error => null;
      end;
      begin
         raise Program_Error with Parameter_At (Item, 5);
      exception
         when Constraint_Error => null;
      end;
      begin
         declare
            Wrong : constant Summary_Set := IA.Import
              (O.Create_Grid ([1]), (Key with delta Result_ID => [others => 'A']), Base'Access, Field'Access);
         begin
            raise Program_Error with O.Count (Grid_Of (Wrong))'Image;
         end;
      exception
         when Invalid_Configuration => null;
      end;
      pragma Assert (Parameter_At (Item, 4) = "" and Configuration_At (Item, 4) = "", "manual import mappings");
   end Configuration_Errors;

   --  Exact money: one-quantum differences, maximum magnitudes, widened sums
   --  and adverse differences never pass through floating point.
   procedure Exact_Money_Cases is
      function Row (Ordinal : Positive) return Summary is
         Item : Summary := Base;
      begin
         Item.Report.Final.Equity := (case Ordinal is when 1 => Largest, when 2 => Largest - 1,
                                       when 3 => -Largest, when others => 0);
         Item.Report.Final.Buy_Notional := (if Ordinal = 1 then Largest else 0);
         Item.Report.Final.Sell_Notional := (if Ordinal = 1 then Largest else 1);
         return Item;
      end Row;
      Item : constant Assessment := Evaluate (Import ([4], Row'Access), No_Filters);
      Top : constant Selection := Rank (Item, [(Final_Equity, Maximize)]);
      Near_Top : Money.Amount := 0 with Volatile;
   begin
      Near_Top := Largest - 1;
      --  Largest and Largest - 1 convert to the same Long_Long_Float at run
      --  time, so a float comparison would tie them; exact comparison does not.
      pragma Assert (Long_Long_Float (Near_Top) = Long_Long_Float (Near_Top + 1), "fixture premise");
      pragma Assert (Ordinal_At (Top, 1) = 1 and Ordinal_At (Top, 2) = 2 and Ordinal_At (Top, 4) = 3);
      pragma Assert (Ordinal_At (Rank (Item, [(Final_Equity, Minimize)]), 3) = 2
                     and Ordinal_At (Rank (Item, [(Final_Equity, Minimize)]), 4) = 1, "one quantum");
      pragma Assert (not Objectives_Equal (Top, 1, 2));
      pragma Assert (Value_At (Item, 1, Executed_Notional) = (Monetary, 2 * Exact_Money (Largest)));
      declare
         Strict : constant Assessment := Evaluate
           (Import ([4], Row'Access), [Final_Equity => (Maximize, (Monetary, Exact_Money (Largest))), others => <>]);
         Hood : constant Local_Statistics := Neighborhood
           (Item, 2, (Final_Equity, Maximize), (Monetary, Exact_Money (Largest)));
         Quantum : constant Local_Statistics := Neighborhood
           (Item, 1, (Final_Equity, Maximize), (Monetary, Exact_Money (Largest)));
      begin
         pragma Assert (Eligible (Status_At (Strict, 1)) and Status_At (Strict, 2).Rejected (Final_Equity),
                        "inclusive bound one quantum below");
         --  Center Largest - 1 against neighbor -Largest: beyond one Amount.
         pragma Assert (Hood.Maximum_Adverse = (Monetary, 2 * Money_Difference (Largest) - 1), "widened adverse");
         pragma Assert (Hood.Meeting = 1 and Hood.Usable = 2 and Hood.Minimum = (Monetary, -Exact_Money (Largest)));
         pragma Assert (Quantum.Maximum_Adverse = (Monetary, 1) and Quantum.Meeting = 0, "one-quantum adverse");
      end;
   end Exact_Money_Cases;

   --  Ratios: adjacent representable values, signed returns and no epsilon.
   procedure Ratio_Cases is
      Up : constant Perf.Ratio := Perf.Ratio'Adjacent (0.0, 1.0);
      Gains : constant array (1 .. 6) of Perf.Ratio := [-0.5, 0.0, Up, Perf.Ratio'Pred (0.1), 0.1, -Up];
      function Row (Ordinal : Positive) return Summary is
         Item : Summary := Base;
      begin
         Item.Performance.Releases.Total_Return := Gains (Ordinal);
         Item.Performance.Releases.Sharpe :=
           (if Ordinal = 3 then (Available => False) else (True, Gains (Ordinal)));
         return Item;
      end Row;
      Item : constant Assessment := Evaluate (Import ([6], Row'Access), No_Filters);
      Sorted : constant Selection := Rank (Item, [(Total_Return, Maximize)]);
      Want : constant array (1 .. 6) of Positive := [5, 4, 3, 2, 6, 1];
   begin
      pragma Assert ((for all I in Want'Range => Ordinal_At (Sorted, I) = Want (I)), "adjacent ratios");
      pragma Assert (not Objectives_Equal (Sorted, 4, 5) and not Objectives_Equal (Sorted, 3, 2));
      declare
         Front : constant Selection := Rank (Item, [(Release_Sharpe, Maximize)]);
         Inclusive : constant Assessment := Evaluate
           (Import ([6], Row'Access), [Total_Return => (Maximize, (Approximate, 0.1)), others => <>]);
      begin
         pragma Assert (IA.Count (Front) = 5 and Status_At (Front, 3).Missing_Objective (Release_Sharpe));
         pragma Assert (Eligible (Status_At (Inclusive, 5)) and Status_At (Inclusive, 4).Rejected (Total_Return));
      end;
   end Ratio_Cases;

   --  Every exclusion and every filtered grid yields empty, diagnosed results.
   procedure Empty_Results is
      function None (Ordinal : Positive) return Summary is
         pragma Unreferenced (Ordinal);
      begin
         return (Executed => False);
      end None;
      All_Excluded : constant Assessment := Evaluate (Import ([2, 3], None'Access), No_Filters);
      All_Rejected : constant Assessment := Evaluate
        (Import ([2, 3], Base'Access), [Buy_Fills => (Maximize, (Counter, 99)),
                                       Release_Sharpe => (Minimize, (Approximate, 0.0)), others => <>]);
      Scalar : constant Assessment := Evaluate (Import ([], Base'Access), No_Filters);
      Empty_Axis : constant Assessment := Evaluate (Import ([2, 0, 3], Base'Access), No_Filters);
   begin
      pragma Assert (IA.Count (Rank (All_Excluded, [(CAGR, Maximize)])) = 0
                     and IA.Count (Pareto (All_Excluded, [(CAGR, Maximize)])) = 0);
      pragma Assert (Status_At (Rank (All_Excluded, [(CAGR, Maximize)]), 6) = (Executed => False, others => <>));
      pragma Assert (IA.Count (Pareto (All_Rejected, [(Final_Equity, Maximize)])) = 0);
      for N in 1 .. 6 loop
         pragma Assert (Status_At (All_Rejected, N).Rejected (Buy_Fills)
                        and Status_At (All_Rejected, N).Rejected (Release_Sharpe), "all reasons retained");
      end loop;
      pragma Assert (O.Count (Grid_Of (Scalar)) = 1 and IA.Count (Rank (Scalar, [(CAGR, Maximize)])) = 1);
      declare
         Alone : constant Local_Statistics := Neighborhood (Scalar, 1, (CAGR, Maximize), (Approximate, 0.0));
      begin
         pragma Assert (Alone.Potential = 0 and Alone.Usable = 0 and not Alone.Mean.Available
                        and Alone.Maximum_Adverse.Kind = Absent and not Alone.Fraction_Meeting.Available);
      end;
      pragma Assert (O.Count (Grid_Of (Empty_Axis)) = 0 and IA.Count (Rank (Empty_Axis, [(CAGR, Maximize)])) = 0);
      declare
         R : constant Rectangle := Slice (Empty_Axis, 3, 2, [1], CAGR);
      begin
         pragma Assert (R.First_Length = 3 and R.Second_Length = 0 and R.Fixed = [1]);
      end;
   end Empty_Results;

   --  Geometry: boundaries, exclusions, reversed axes and 16-axis grids.
   procedure Geometry_Cases is
      function Row (Ordinal : Positive) return Summary is
         Item : Summary := Base;
      begin
         if Ordinal in 2 | 9 then
            return (Executed => False);
         end if;
         Item.Report.Final.Equity := Money.Amount (Ordinal);
         Item.Performance.Sessions.Sharpe := (if Ordinal = 4 then (Available => False) else (True, 0.0));
         return Item;
      end Row;
      Item : constant Assessment := Evaluate
        (Import ([2, 3, 2], Row'Access), [Final_Equity => (Minimize, (Monetary, 10)), others => <>]);
      S : constant Rectangle := Slice (Item, 3, 1, [2 => 2], Final_Equity);
   begin
      --  Excluded neighbors are reported, not skipped; boundaries never wrap.
      pragma Assert (Neighbors (Item, 1, 3, Final_Equity).After = (2, False, False, (Kind => Absent)),
                     "excluded neighbor reported");
      pragma Assert (Neighbors (Item, 6, 2, Final_Equity).After.Ordinal = 0, "boundary without wrapping");
      pragma Assert (Neighbors (Item, 7, 1, Final_Equity).Before.Ordinal = 1
                     and Neighbors (Item, 7, 1, Final_Equity).After.Ordinal = 0);
      pragma Assert (Neighbors (Item, 3, 2, Final_Equity).Before.Ordinal = 1);
      pragma Assert (S.Data (1, 1).Ordinal = 3 and S.Data (1, 2).Ordinal = 9 and not S.Data (1, 2).Executed
                     and S.Data (2, 1).Ordinal = 4 and S.Data (2, 2).Ordinal = 10);
      pragma Assert (S.Data (2, 2).Value = (Monetary, 10) and S.Data (2, 2).Filter_Eligible);
      --  Axis-2 line through 11 is (7, 9, 11): 9 is excluded, 11 fails the filter.
      declare
         Line : constant Axis_Slice := Along (Item, 11, 2, Final_Equity);
      begin
         pragma Assert (Line.Data (1).Ordinal = 7 and Line.Data (2).Ordinal = 9 and not Line.Data (2).Executed
                        and Line.Data (3).Ordinal = 11 and To_String (Line.Axis_Name) = " 2: 0");
         pragma Assert (not Line.Data (3).Filter_Eligible and Line.Data (3).Value = (Monetary, 11),
                        "filtered values stay visible");
      end;
      declare
         --  Center 3 = (1, 2, 1): neighbors 9 (axis 1, excluded), 1 and 5
         --  (axis 2) and 4 (axis 3, which lacks session Sharpe).
         Hood : constant Local_Statistics := Neighborhood (Item, 3, (Session_Sharpe, Maximize), (Approximate, 0.0));
      begin
         pragma Assert (Hood.Potential = 4 and Hood.Executed = 3 and Hood.Eligible = 3 and Hood.Available = 2
                        and Hood.Usable = 2 and Hood.Meeting = 2, "neighborhood denominators");
         pragma Assert (Hood.Fraction_Meeting.Value = 1.0 and Hood.Maximum_Adverse = (Approximate, 0.0),
                        "usable denominator");
      end;
      declare
         Sixteen : constant Assessment := Evaluate
           (Import ([1 .. 12 => 2, 13 .. 16 => 1], Base'Access), No_Filters);
         Last : constant Local_Statistics := Neighborhood (Sixteen, 4_096, (CAGR, Maximize), (Approximate, -0.5));
         Plane : constant Rectangle := Slice (Sixteen, 16, 1, [2 .. 15 => 1], CAGR);
      begin
         pragma Assert (O.Count (Grid_Of (Sixteen)) = 4_096 and Last.Potential = 12 and Last.Usable = 12);
         pragma Assert (Plane.First_Length = 1 and Plane.Second_Length = 2 and Plane.Data (1, 2).Ordinal = 2_049);
      end;
   end Geometry_Cases;

   --  Maximum grid: identical tuples and a final-ordinal dominator.
   procedure Large_Grids is
      Mode : Natural := 0;
      function Row (Ordinal : Positive) return Summary is
         Item : Summary := Base;
      begin
         Item.Report.Final.Equity := (if Mode = 1 and Ordinal = 4_096 then 1_000 else 0);
         return Item;
      end Row;
      By : constant Objectives := [(Final_Equity, Maximize), (Cash_Deferrals, Minimize)];
   begin
      declare
         Same : constant Assessment := Evaluate (Import ([64, 64], Row'Access), No_Filters);
         Front : constant Selection := Pareto (Same, By);
         Order : constant Selection := Rank (Same, By);
      begin
         pragma Assert (IA.Count (Front) = 4_096 and Ordinal_At (Front, 4_096) = 4_096, "identical tuples kept");
         pragma Assert ((for all I in 1 .. 4_096 => Ordinal_At (Order, I) = I) and then Objectives_Equal (Order, 1, 4_096));
      end;
      Mode := 1;
      declare
         Front : constant Selection := Pareto (Evaluate (Import ([4_096], Row'Access), No_Filters), By);
      begin
         pragma Assert (IA.Count (Front) = 1 and Ordinal_At (Front, 1) = 4_096, "final-ordinal dominator");
      end;
   end Large_Grids;

   --  Results stay valid after their inputs and intermediate objects finalize.
   function Detached return Selection is
      Set : constant Summary_Set := Import ([3], Base'Access);
   begin
      return Rank (Evaluate (Set, [Buy_Fills => (Maximize, (Counter, 2)), others => <>]), [(CAGR, Maximize)]);
   end Detached;
begin
   Projection;
   Rejection;
   Configuration_Errors;
   Exact_Money_Cases;
   Ratio_Cases;
   Empty_Results;
   Geometry_Cases;
   Large_Grids;
   declare
      Kept : constant Selection := Detached;
   begin
      pragma Assert (IA.Count (Kept) = 3 and Provenance_Of (Kept) = Key and Axis_Field (Kept, 1, 2) = " 1: 2"
                     and Rules_Of (Kept) (Buy_Fills).Bound = (Counter, 2) and Value_At (Kept, 3, CAGR) = (Approximate, -0.5));
   end;
   Ada.Text_IO.Put_Line ("minute analysis: fabricated numerical and boundary cases passed");
end Test_Minute_Analysis_Fabricated;
