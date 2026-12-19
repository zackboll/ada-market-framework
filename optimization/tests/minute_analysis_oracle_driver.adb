--  SPDX-License-Identifier: Apache-2.0

--  Run minute_analysis_oracle_driver SCENARIO_FILE (used by
--  optimization/tests/minute_analysis_oracle.py; see
--  docs/intraday-optimization-analysis.md). Reads FABRICATED summary
--  scenarios, runs Market.Optimization.Intraday_Analysis and prints every
--  projected value, decision, ranking, frontier and grid query so an
--  independent Python oracle can compare them. Exit 0 after the last
--  scenario; malformed input or failures propagate.
--
--  Input lines (tokens separated by one space):
--    S id | G d e1..ed | R x | R f1..f30 | F metric dir bound
--    O metric dir ... | N center metric dir threshold | A center axis metric
--    P center axis metric | C first second metric fixed... | E
--  Metrics and directions are 'Pos values. Money and counts are decimal
--  integers, ratios "M:E" (M * 2**E), absence "-".
with Ada.Command_Line;
with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest.Intraday.Performance;
with Market.Backtest.Money;
with Market.Optimization.Intraday_Analysis;
with Minute_Analysis_Text; use Minute_Analysis_Text;

procedure Minute_Analysis_Oracle_Driver is
   package O renames Market.Optimization;
   package IA renames O.Intraday_Analysis;
   package Perf renames Market.Backtest.Intraday.Performance;
   use IA;

   package Words is new Ada.Containers.Vectors (Positive, Unbounded_String);
   package Rows is new Ada.Containers.Vectors (Positive, Summary);

   function Split (Line : String) return Words.Vector is
      Result : Words.Vector;
      First : Positive := Line'First;
   begin
      while First <= Line'Last loop
         declare
            Space : constant Natural := Ada.Strings.Fixed.Index (Line (First .. Line'Last), " ");
            Last : constant Natural := (if Space = 0 then Line'Last else Space - 1);
         begin
            if Last >= First then
               Result.Append (To_Unbounded_String (Line (First .. Last)));
            end if;
            First := Last + 2;
         end;
      end loop;
      return Result;
   end Split;

   function Int (Item : Unbounded_String) return Integer is (Integer'Value (To_String (Item)));

   function Optional (Item : Unbounded_String) return Perf.Metric is
     (if To_String (Item) = "-" then (Available => False) else (True, Value (To_String (Item))));

   function Amount (Item : Unbounded_String) return Market.Backtest.Money.Amount is
     (Market.Backtest.Money.Amount'Value (To_String (Item)));

   --  Source fields in oracle order; see minute_analysis_oracle.py FIELDS.
   function Row_Of (F : Words.Vector) return Summary is
      Item : Summary (True);
      function W (I : Positive) return Unbounded_String is (F (I + 1));
   begin
      Item.Report.Final.Equity := Amount (W (1));
      Item.Report.Net_Profit := Amount (W (2));
      Item.Report.Final.Commissions := Amount (W (3));
      Item.Report.Final.Slippage := Amount (W (4));
      Item.Report.Final.Buy_Notional := Amount (W (5));
      Item.Report.Final.Sell_Notional := Amount (W (6));
      Item.Report.Buys := Int (W (7));
      Item.Report.Sells := Int (W (8));
      Item.Report.Cash_Deferrals := Int (W (9));
      Item.Report.Missing_Openings := Int (W (10));
      Item.Report.Unresolved := Int (W (11));
      Item.Performance.Releases.Total_Return := Value (To_String (W (12)));
      Item.Performance.CAGR := Optional (W (13));
      Item.Performance.Releases.Maximum_Drawdown.Magnitude := Value (To_String (W (14)));
      Item.Performance.Releases.Mean := Optional (W (15));
      Item.Performance.Releases.Deviation := Optional (W (16));
      Item.Performance.Releases.Sharpe := Optional (W (17));
      Item.Performance.Releases.Undefined := Int (W (18));
      Item.Performance.Releases.Stale_Valuations := Int (W (19));
      Item.Performance.Sessions.Maximum_Drawdown.Magnitude := Value (To_String (W (20)));
      Item.Performance.Sessions.Mean := Optional (W (21));
      Item.Performance.Sessions.Deviation := Optional (W (22));
      Item.Performance.Sessions.Sharpe := Optional (W (23));
      Item.Performance.Sessions.Undefined := Int (W (24));
      Item.Performance.Sessions.Stale_Valuations := Int (W (25));
      Item.Performance.Sessions_With_Stale := Int (W (26));
      Item.Performance.Annualized_Volatility := Optional (W (27));
      Item.Performance.Annualized_Sharpe := Optional (W (28));
      Item.Performance.Stale_Held := Int (W (29));
      Item.Performance.Stale_Flat := Int (W (30));
      return Item;
   end Row_Of;

   function Bound_Of (Name : Metric_Name; Token : Unbounded_String) return Metric_Value is
     (case Kind_Of (Name) is
         when Monetary => (Monetary, Exact_Money'Value (To_String (Token))),
         when Counter => (Counter, Exact_Count'Value (To_String (Token))),
         when others => (Approximate, Value (To_String (Token))));

   function Flags_Image (Flags : Metric_Flags) return String is
      Text : Unbounded_String;
   begin
      for Name in Metric_Name loop
         if Flags (Name) then
            Append (Text, (if Length (Text) = 0 then "" else ",") & Trim (Metric_Name'Pos (Name)'Image));
         end if;
      end loop;
      return (if Length (Text) = 0 then "-" else To_String (Text));
   end Flags_Image;

   function Cell_Image (Item : Cell) return String is
     (" " & Trim (Item.Ordinal'Image) & " " & Trim (Boolean'Pos (Item.Executed)'Image)
      & " " & Trim (Boolean'Pos (Item.Filter_Eligible)'Image) & " " & Image (Item.Value));

   function Adverse_Image (Item : Adverse_Change) return String is
     (case Item.Kind is
         when Absent => "-",
         when Monetary => Trim (Item.Amount'Image),
         when Counter => Trim (Item.Number'Image),
         when Approximate => Image (Item.Value));

   --  Grid queries: N neighborhood, A along, P neighbor pair, C two-axis slice.
   procedure Answer (Item : Assessment; Q : Words.Vector) is
      Kind : constant String := To_String (Q (1));
   begin
      if Kind = "N" then
         declare
            Name : constant Metric_Name := Metric_Name'Val (Int (Q (3)));
            S : constant Local_Statistics := Neighborhood
              (Item, Int (Q (2)), (Name, Direction'Val (Int (Q (4)))), Bound_Of (Name, Q (5)));
         begin
            Put_Line ("N" & S.Potential'Image & S.Executed'Image & S.Eligible'Image & S.Available'Image &
                      S.Usable'Image & S.Meeting'Image & " " & Image (S.Minimum) & " " & Image (S.Maximum) &
                      " " & Image (S.Mean) & " " & Adverse_Image (S.Maximum_Adverse) & " " &
                      Image (S.Fraction_Meeting) & Cell_Image (S.Center_Cell));
         end;
      elsif Kind = "A" then
         declare
            L : constant Axis_Slice := Along (Item, Int (Q (2)), Int (Q (3)), Metric_Name'Val (Int (Q (4))));
         begin
            Put ("A" & L.Length'Image & " " & To_String (L.Axis_Name));
            for I in L.Data'Range loop
               Put (" " & To_String (L.Values (I)) & Cell_Image (L.Data (I)));
            end loop;
            New_Line;
         end;
      elsif Kind = "P" then
         declare
            Pair : constant Neighbor_Pair := Neighbors (Item, Int (Q (2)), Int (Q (3)), Metric_Name'Val (Int (Q (4))));
         begin
            Put_Line ("P" & Cell_Image (Pair.Before) & Cell_Image (Pair.After));
         end;
      elsif Kind = "C" then
         declare
            Fixed : O.Coordinates (7 .. 6 + Natural (Q.Length) - 4);
         begin
            for I in Fixed'Range loop
               Fixed (I) := Int (Q (I - Fixed'First + 5));
            end loop;
            declare
               R : constant Rectangle := Slice (Item, Int (Q (2)), Int (Q (3)), Fixed, Metric_Name'Val (Int (Q (4))));
            begin
               Put ("C" & R.First_Length'Image & R.Second_Length'Image & " " & To_String (R.First_Name) & " " &
                    To_String (R.Second_Name));
               for I in R.Data'Range (1) loop
                  for J in R.Data'Range (2) loop
                     Put (Cell_Image (R.Data (I, J)));
                  end loop;
               end loop;
               New_Line;
            end;
         end;
      else
         raise Program_Error with "query " & Kind;
      end if;
   end Answer;

   Input : File_Type;
   Shape_Words : Words.Vector;
   Data : Rows.Vector;
   Rules : Filters := [others => <>];
   By_Words : Words.Vector;
   Queries : Words.Vector;
   Scenarios : Natural := 0;

   function Row_At (Ordinal : Positive) return Summary is (Data (Ordinal));
   function Field_At (Axis : Positive; Index : Natural) return String is
     ("a" & Trim (Axis'Image) & "v" & Trim (Index'Image));

   procedure Run is
      Shape : O.Extents (1 .. Int (Shape_Words (2)));
      By : Objectives (1 .. (Natural (By_Words.Length) - 1) / 2);
   begin
      for I in Shape'Range loop
         Shape (I) := Int (Shape_Words (I + 2));
      end loop;
      for I in By'Range loop
         By (I) := (Metric_Name'Val (Int (By_Words (2 * I))), Direction'Val (Int (By_Words (2 * I + 1))));
      end loop;
      declare
         Set : constant Summary_Set := Import
           (O.Create_Grid (Shape), ([others => '1'], [others => '2'], [others => '3'], 0),
            Row_At'Access, Field_At'Access);
         Item : constant Assessment := Evaluate (Set, Rules);
         Ranked : constant Selection := Rank (Item, By);
         Front : constant Selection := Pareto (Item, By);
         N : constant Natural := O.Count (Grid_Of (Item));
      begin
         for Ordinal in 1 .. N loop
            declare
               Status : constant Decision := Status_At (Item, Ordinal);
               Chosen : constant Decision := Status_At (Ranked, Ordinal);
            begin
               Put ("M" & Ordinal'Image);
               if not Status.Executed then
                  Put (" x");
               else
                  for Name in Metric_Name loop
                     Put (" " & Image (Value_At (Item, Ordinal, Name)));
                  end loop;
               end if;
               New_Line;
               Put_Line ("D" & Ordinal'Image & Boolean'Pos (Status.Executed)'Image & " " &
                         Flags_Image (Status.Rejected) & " " & Flags_Image (Status.Missing_Filter) & " " &
                         Flags_Image (Chosen.Missing_Objective) & Boolean'Pos (Eligible (Chosen))'Image);
               pragma Assert (Status_At (Front, Ordinal) = Chosen, "frontier and ranking decisions");
            end;
         end loop;
         Put ("K" & IA.Count (Ranked)'Image);
         for I in 1 .. IA.Count (Ranked) loop
            Put (Ordinal_At (Ranked, I)'Image);
         end loop;
         New_Line;
         Put ("Z" & IA.Count (Front)'Image);
         for I in 1 .. IA.Count (Front) loop
            Put (Ordinal_At (Front, I)'Image);
         end loop;
         New_Line;
         for I in 2 .. IA.Count (Ranked) loop
            Put_Line ("T" & Ordinal_At (Ranked, I - 1)'Image & Ordinal_At (Ranked, I)'Image &
                      Boolean'Pos (Objectives_Equal (Ranked, Ordinal_At (Ranked, I - 1), Ordinal_At (Ranked, I)))'Image);
         end loop;
         for Q of Queries loop
            Answer (Item, Split (To_String (Q)));
         end loop;
      end;
   end Run;
begin
   Open (Input, In_File, Ada.Command_Line.Argument (1));
   while not End_Of_File (Input) loop
      declare
         Line : constant String := Get_Line (Input);
         F : constant Words.Vector := Split (Line);
         Tag : constant String := To_String (F (1));
      begin
         if Tag = "S" then
            Data.Clear;
            Queries.Clear;
            Rules := [others => <>];
            Put_Line (Line);
         elsif Tag = "G" then
            Shape_Words := F;
         elsif Tag = "R" then
            Data.Append (if Natural (F.Length) = 2 then (Executed => False) else Row_Of (F));
         elsif Tag = "F" then
            declare
               Name : constant Metric_Name := Metric_Name'Val (Int (F (2)));
            begin
               Rules (Name) := (Direction'Val (Int (F (3))), Bound_Of (Name, F (4)));
            end;
         elsif Tag = "O" then
            By_Words := F;
         elsif Tag in "N" | "A" | "P" | "C" then
            Queries.Append (To_Unbounded_String (Line));
         elsif Tag = "E" then
            Run;
            Scenarios := Scenarios + 1;
            Put_Line ("E");
         end if;
      end;
   end loop;
   Close (Input);
   Put_Line ("scenarios" & Scenarios'Image);
end Minute_Analysis_Oracle_Driver;
