--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers;
with Ada.Finalization;
with Ada.Unchecked_Deallocation;
with Market.Backtest.Money;
with Market.Optimization.Grid_Walk;
with Market.Optimization.Selection_Order;
with System;

package body Market.Optimization.Intraday_Analysis is
   package Perf renames Backtest.Intraday.Performance;
   use type Ratio;

   function Kind_Of (Name : Metric_Name) return Value_Kind is
     (case Name is
         when Final_Equity .. Executed_Notional => Monetary,
         when Buy_Fills .. Unresolved_Targets
            | Release_Undefined_Returns | Release_Stale_Valuations
            | Session_Undefined_Returns .. Sessions_With_Stale
            | Stale_Held_Observations | Stale_Flat_Observations => Counter,
         when Total_Return | CAGR
            | Release_Maximum_Drawdown .. Release_Sharpe
            | Session_Maximum_Drawdown .. Session_Sharpe
            | Annualized_Volatility | Annualized_Sharpe => Approximate);

   function Clock_Of (Name : Metric_Name) return Metric_Clock is
     (case Name is
         when Final_Equity .. CAGR => Whole_Run,
         when Release_Maximum_Drawdown .. Release_Stale_Valuations => Release_Clock,
         when Session_Maximum_Drawdown .. Annualized_Sharpe => Session_Clock,
         when Stale_Held_Observations | Stale_Flat_Observations => Data_Quality);

   --  'Valid rejects NaN, infinities and out-of-range representations; the
   --  explicit range test also rejects them where 'Valid is not decisive.
   function Finite (Value : Ratio) return Ratio is
   begin
      if not Value'Valid or else not (Value >= Ratio'First and then Value <= Ratio'Last) then
         raise Invalid_Metric with "nonfinite_ratio";
      end if;
      return Value;
   end Finite;

   --  Magnitudes (drawdown, deviation, volatility) are never negative.
   function Magnitude (Value : Ratio) return Ratio is
   begin
      if Finite (Value) < 0.0 then
         raise Invalid_Metric with "negative_magnitude";
      end if;
      return Value;
   end Magnitude;

   --  Fabricated summaries can carry invalid scalars (for example through
   --  unchecked conversion); never project them.
   function Money_Of (Value : Backtest.Money.Amount) return Metric_Value is
   begin
      if not Value'Valid then
         raise Invalid_Metric with "invalid_amount";
      end if;
      return (Monetary, Exact_Money (Value));
   end Money_Of;

   function Count_Of (Value : Natural) return Metric_Value is
   begin
      if not Value'Valid then
         raise Invalid_Metric with "invalid_count";
      end if;
      return (Counter, Exact_Count (Value));
   end Count_Of;

   function Optional (Item : Perf.Metric; Nonnegative : Boolean := False) return Metric_Value is
   begin
      if not Item.Available'Valid then
         raise Invalid_Metric with "invalid_availability";
      elsif not Item.Available then
         return (Kind => Absent);
      elsif Nonnegative then
         return (Approximate, Magnitude (Item.Value));
      else
         return (Approximate, Finite (Item.Value));
      end if;
   end Optional;

   --  Executed notional and total fills are widened sums of two exact values.
   function Sum (Left, Right : Backtest.Money.Amount) return Metric_Value is
     (Monetary, Money_Of (Left).Amount + Money_Of (Right).Amount);

   function Read
     (Report : Backtest.Intraday.Portfolios.Statistics; Performance : Backtest.Intraday.Performance.Summary;
      Name : Metric_Name) return Metric_Value
   is
      R : Perf.Statistics renames Performance.Releases;
      S : Perf.Statistics renames Performance.Sessions;
   begin
      return
        (case Name is
            when Final_Equity => Money_Of (Report.Final.Equity),
            when Net_Profit => Money_Of (Report.Net_Profit),
            when Commissions => Money_Of (Report.Final.Commissions),
            when Slippage => Money_Of (Report.Final.Slippage),
            when Executed_Notional => Sum (Report.Final.Buy_Notional, Report.Final.Sell_Notional),
            when Buy_Fills => Count_Of (Report.Buys),
            when Sell_Fills => Count_Of (Report.Sells),
            when Total_Fills => (Counter, Count_Of (Report.Buys).Number + Count_Of (Report.Sells).Number),
            when Cash_Deferrals => Count_Of (Report.Cash_Deferrals),
            when Missing_Openings => Count_Of (Report.Missing_Openings),
            when Unresolved_Targets => Count_Of (Report.Unresolved),
            when Total_Return => (Approximate, Finite (R.Total_Return)),
            when CAGR => Optional (Performance.CAGR),
            when Release_Maximum_Drawdown => (Approximate, Magnitude (R.Maximum_Drawdown.Magnitude)),
            when Release_Mean_Return => Optional (R.Mean),
            when Release_Deviation => Optional (R.Deviation, Nonnegative => True),
            when Release_Sharpe => Optional (R.Sharpe),
            when Release_Undefined_Returns => Count_Of (R.Undefined),
            when Release_Stale_Valuations => Count_Of (R.Stale_Valuations),
            when Session_Maximum_Drawdown => (Approximate, Magnitude (S.Maximum_Drawdown.Magnitude)),
            when Session_Mean_Return => Optional (S.Mean),
            when Session_Deviation => Optional (S.Deviation, Nonnegative => True),
            when Session_Sharpe => Optional (S.Sharpe),
            when Session_Undefined_Returns => Count_Of (S.Undefined),
            when Session_Stale_Endpoints => Count_Of (S.Stale_Valuations),
            when Sessions_With_Stale => Count_Of (Performance.Sessions_With_Stale),
            when Annualized_Volatility => Optional (Performance.Annualized_Volatility, Nonnegative => True),
            when Annualized_Sharpe => Optional (Performance.Annualized_Sharpe),
            when Stale_Held_Observations => Count_Of (Performance.Stale_Held),
            when Stale_Flat_Observations => Count_Of (Performance.Stale_Flat));
   end Read;

   function Hexadecimal (Value : Digest) return Boolean is
     (for all C of Value => C in '0' .. '9' | 'a' .. 'f');

   function Import
     (Geometry : Grid; Origin : Provenance;
      Row_At : not null access function (Ordinal : Positive) return Summary;
      Field_At : not null access function (Axis : Positive; Index : Natural) return String) return Summary_Set
   is
      Shape : constant Extents := Shape_Of (Geometry);
   begin
      if not (Hexadecimal (Origin.Result_ID) and Hexadecimal (Origin.Definition_ID)
              and Hexadecimal (Origin.Replay_ID))
      then
         raise Invalid_Configuration with "provenance_digest";
      end if;
      return Result : Summary_Set do
         Result.Geometry := Geometry;
         Result.Origin := Origin;
         for Axis in Shape'Range loop
            Result.Axes (Axis).Reserve_Capacity (Ada.Containers.Count_Type (Shape (Axis) + 1));
            for Index in 0 .. Shape (Axis) loop
               declare
                  Field : constant String := Field_At (Axis, Index);
               begin
                  if Field'Length not in 1 .. Max_Text
                    or else (for some C of Field => C not in ' ' .. '~')
                  then
                     raise Invalid_Configuration with "axis_field";
                  end if;
                  Result.Axes (Axis).Append (To_Unbounded_String (Field));
               end;
            end loop;
         end loop;
         Result.Rows.Reserve_Capacity (Ada.Containers.Count_Type (Count (Geometry)));
         for Ordinal in 1 .. Count (Geometry) loop
            declare
               Source : constant Summary := Row_At (Ordinal);
               Row : Projected;
            begin
               Row.Executed := Source.Executed;
               if Source.Executed then
                  for Name in Metric_Name loop
                     Row.Values (Name) := Read (Source.Report, Source.Performance, Name);
                  end loop;
               end if;
               Result.Rows.Append (Row);
            end;
         end loop;
      end return;
   end Import;

   function Provenance_Of (Item : Summary_Set) return Provenance is (Item.Origin);
   function Grid_Of (Item : Summary_Set) return Grid is (Item.Geometry);

   procedure Validate (Name : Metric_Name; Bound : Metric_Value) is
   begin
      if Bound.Kind /= Kind_Of (Name) then
         raise Invalid_Configuration with "threshold_kind";
      elsif Bound.Kind = Approximate then
         declare
            Checked : constant Ratio := Finite (Bound.Value);
            pragma Unreferenced (Checked);
         begin
            null;
         end;
      end if;
   end Validate;

   type Ordering is (Less, Equal, Greater);

   --  Both operands have the same, available kind and have been validated.
   --  Money and counts compare as exact integers, ratios directly.
   function Compare (Left, Right : Metric_Value) return Ordering is
     (case Left.Kind is
         when Monetary => (if Left.Amount < Right.Amount then Less
                           elsif Left.Amount > Right.Amount then Greater else Equal),
         when Counter => (if Left.Number < Right.Number then Less
                          elsif Left.Number > Right.Number then Greater else Equal),
         when Approximate => (if Left.Value < Right.Value then Less
                              elsif Left.Value > Right.Value then Greater else Equal),
         when Absent => raise Program_Error);

   function Worse (Order : Ordering; Prefer : Direction) return Boolean is
     (if Prefer = Maximize then Order = Less else Order = Greater);

   function Eligible (Status : Decision) return Boolean is
     (Status.Executed and then (for all Name in Metric_Name =>
         not (Status.Rejected (Name) or Status.Missing_Filter (Name) or Status.Missing_Objective (Name))));

   --  Every enabled filter is applied to every executed row; no evaluation
   --  stops at the first failure, so all reasons are retained.
   function Evaluate (Input : Summary_Set; Rules : Filters) return Assessment is
      Active : array (1 .. Max_Objectives) of Metric_Name;
      Used : Natural := 0;
   begin
      for Name in Metric_Name loop
         if Rules (Name).Bound.Kind /= Absent then
            Validate (Name, Rules (Name).Bound);
            Used := Used + 1;
            Active (Used) := Name;
         end if;
      end loop;
      return Result : Assessment do
         Result.Input := Input;
         Result.Rules := Rules;
         Result.Decisions.Reserve_Capacity (Input.Rows.Length);
         for Ordinal in 1 .. Count (Input.Geometry) loop
            declare
               Row : constant Report_Rows.Constant_Reference_Type := Input.Rows.Constant_Reference (Ordinal);
               Status : Decision := (Executed => Row.Executed, others => <>);
            begin
               if Row.Executed then
                  for Name of Active (1 .. Used) loop
                     if Row.Values (Name).Kind = Absent then
                        Status.Missing_Filter (Name) := True;
                     elsif Worse (Compare (Row.Values (Name), Rules (Name).Bound), Rules (Name).Prefer) then
                        Status.Rejected (Name) := True;
                     end if;
                  end loop;
               end if;
               Result.Decisions.Append (Status);
            end;
         end loop;
      end return;
   end Evaluate;

   function Origin (Item : Assessment) return Digest is (Item.Input.Origin.Result_ID);
   function Provenance_Of (Item : Assessment) return Provenance is (Item.Input.Origin);
   function Rules_Of (Item : Assessment) return Filters is (Item.Rules);
   function Grid_Of (Item : Assessment) return Grid is (Item.Input.Geometry);
   function Status_At (Item : Assessment; Ordinal : Positive) return Decision is (Item.Decisions.Element (Ordinal));

   function Value_At (Item : Assessment; Ordinal : Positive; Name : Metric_Name) return Metric_Value is
      Row : constant Report_Rows.Constant_Reference_Type := Item.Input.Rows.Constant_Reference (Ordinal);
   begin
      return Row.Values (Name);
   end Value_At;

   function Axis_Field (Item : Assessment; Axis : Positive; Index : Natural) return String is
     (To_String (Item.Input.Axes (Axis).Element (Index)));

   --  The mappings are empty for manual imports, otherwise one per ordinal.
   function Mapped (Item : Assessment; Map : Mapping.Vector; Ordinal : Positive) return String is
     (if Ordinal > Count (Grid_Of (Item)) then raise Constraint_Error with "ordinal"
      elsif Map.Is_Empty then "" else Map.Element (Ordinal));

   function Parameter_At (Item : Assessment; Ordinal : Positive) return String is
     (Mapped (Item, Item.Input.Parameters, Ordinal));

   function Configuration_At (Item : Assessment; Ordinal : Positive) return String is
     (Mapped (Item, Item.Input.Configurations, Ordinal));

   --  Own the bounded, potentially multi-megabyte workspace away from task stacks.
   type Tuples is array (Positive range <>, Positive range <>) of Metric_Value;
   type Tuple_Access is access Tuples;
   procedure Free is new Ada.Unchecked_Deallocation (Tuples, Tuple_Access);
   type Workspace is new Ada.Finalization.Limited_Controlled with record
      Values : Tuple_Access;
   end record;
   overriding procedure Finalize (Item : in out Workspace) is
   begin
      Free (Item.Values);
   end Finalize;

   --  One pass in raw ordinal order records each decision and lists the
   --  eligible rows, so List is in ascending ordinal order: ranking
   --  merge-sorts it, and the frontier keeps its undominated rows in order.
   --  Ranking and dominance are the shared Selection_Order algorithms.
   function Select_Rows (Item : Assessment; By : Objectives; Frontier : Boolean) return Selection is
      Seen : Metric_Flags := [others => False];
      Capacity : constant Natural := Count (Grid_Of (Item));
   begin
      if By'Length not in 1 .. Max_Objectives then
         raise Invalid_Configuration with "objective_count";
      end if;
      for Obj of By loop
         if Seen (Obj.Name) then
            raise Invalid_Configuration with "duplicate_objective";
         end if;
         Seen (Obj.Name) := True;
      end loop;
      declare
         Normal : constant Objectives (1 .. By'Length) := By;
         --  Cache objective tuples so comparison loops need no container borrows.
         Cache : Workspace;
         Values : Tuple_Access renames Cache.Values;

         function Prefer (Left, Right, Index : Positive) return Integer is
            Order : constant Ordering := Compare (Values (Left, Index), Values (Right, Index));
         begin
            return (if Order = Equal then 0 elsif Worse (Order, Normal (Index).Prefer) then 1 else -1);
         end Prefer;

         package Order_Of is new Selection_Order (Normal'Length, Prefer);
         List : Order_Of.Position_List (1 .. Capacity);
         Length : Natural := 0;
      begin
         Values := new Tuples (1 .. Capacity, Normal'Range);
         return Result : Selection do
            Result.Base := Item;
            Result.Mode := (if Frontier then First_Frontier else Lexicographic);
            Result.Used := Normal'Length;
            Result.By (Normal'Range) := Normal;
            Result.Decisions.Reserve_Capacity (Ada.Containers.Count_Type (Capacity));
            for Row in 1 .. Capacity loop
               declare
                  Status : Decision := Status_At (Item, Row);
               begin
                  if Status.Executed then
                     for Index in Normal'Range loop
                        declare
                           Name : constant Metric_Name := Normal (Index).Name;
                        begin
                           Values (Row, Index) := Value_At (Item, Row, Name);
                           Status.Missing_Objective (Name) := Values (Row, Index).Kind = Absent;
                        end;
                     end loop;
                     if Eligible (Status) then
                        Length := Length + 1;
                        List (Length) := Row;
                     end if;
                  end if;
                  Result.Decisions.Append (Status);
               end;
            end loop;
            Result.Order.Reserve_Capacity (Ada.Containers.Count_Type (Length));
            if Frontier then
               declare
                  Kept : Order_Of.Flags (1 .. Length);
               begin
                  Order_Of.Front (List (1 .. Length), Kept);
                  for Index in 1 .. Length loop
                     if Kept (Index) then
                        Result.Order.Append (List (Index));
                     end if;
                  end loop;
               end;
            else
               Order_Of.Sort (List (1 .. Length));
               for Row of List (1 .. Length) loop
                  Result.Order.Append (Row);
               end loop;
            end if;
         end return;
      end;
   end Select_Rows;

   function Rank (Item : Assessment; By : Objectives) return Selection is (Select_Rows (Item, By, False));
   function Pareto (Item : Assessment; By : Objectives) return Selection is (Select_Rows (Item, By, True));
   function Method (Item : Selection) return Selection_Kind is (Item.Mode);
   function Origin (Item : Selection) return Digest is (Origin (Item.Base));
   function Provenance_Of (Item : Selection) return Provenance is (Provenance_Of (Item.Base));
   function Rules_Of (Item : Selection) return Filters is (Rules_Of (Item.Base));
   function Assessed (Item : Selection) return Assessment is (Item.Base);
   function Grid_Of (Item : Selection) return Grid is (Grid_Of (Item.Base));
   function Axis_Field (Item : Selection; Axis : Positive; Index : Natural) return String is
     (Axis_Field (Item.Base, Axis, Index));
   function Parameter_At (Item : Selection; Ordinal : Positive) return String is
     (Parameter_At (Item.Base, Ordinal));
   function Configuration_At (Item : Selection; Ordinal : Positive) return String is
     (Configuration_At (Item.Base, Ordinal));
   function Objectives_Of (Item : Selection) return Objectives is (Item.By (1 .. Item.Used));
   function Status_At (Item : Selection; Ordinal : Positive) return Decision is (Item.Decisions.Element (Ordinal));
   function Count (Item : Selection) return Natural is (Natural (Item.Order.Length));
   function Ordinal_At (Item : Selection; Position : Positive) return Positive is (Item.Order.Element (Position));

   function Value_At (Item : Selection; Ordinal : Positive; Name : Metric_Name) return Metric_Value is
     (Value_At (Item.Base, Ordinal, Name));

   function Objectives_Equal (Item : Selection; Left, Right : Positive) return Boolean is
      A : constant Decision := Status_At (Item, Left);
      B : constant Decision := Status_At (Item, Right);
   begin
      return Eligible (A) and then Eligible (B) and then
        (for all Obj of Item.By (1 .. Item.Used) =>
           Compare (Value_At (Item, Left, Obj.Name), Value_At (Item, Right, Obj.Name)) = Equal);
   end Objectives_Equal;

   function Bytes (Capacity : Ada.Containers.Count_Type; Bits : Positive) return Long_Long_Integer is
     (Long_Long_Integer (Capacity) * Long_Long_Integer ((Bits + System.Storage_Unit - 1) / System.Storage_Unit));

   function Retained_Bytes (Item : Assessment) return Long_Long_Integer is
     (Bytes (Item.Input.Rows.Capacity, Projected'Object_Size) + Bytes (Item.Decisions.Capacity, Decision'Object_Size)
      + Bytes (Item.Input.Parameters.Capacity, Digest'Size) + Bytes (Item.Input.Configurations.Capacity, Digest'Size));

   function Retained_Bytes (Item : Selection) return Long_Long_Integer is
     (Retained_Bytes (Item.Base) + Bytes (Item.Decisions.Capacity, Decision'Object_Size) +
      Bytes (Item.Order.Capacity, Positive'Object_Size));

   function Describe (Item : Assessment; Name : Metric_Name) return Context is
     (Origin (Item), Item.Rules, Name);

   function Cell_At (Item : Assessment; Ordinal : Positive; Name : Metric_Name) return Cell is
      Status : constant Decision := Status_At (Item, Ordinal);
   begin
      return (Ordinal, Status.Executed, Eligible (Status), Value_At (Item, Ordinal, Name));
   end Cell_At;

   --  A zero ordinal is a boundary marker, never an excluded candidate.
   function Adjacent (Item : Assessment; Ordinal : Natural; Name : Metric_Name) return Cell is
     (if Ordinal = 0 then (others => <>) else Cell_At (Item, Ordinal, Name));

   function Neighbors
     (Item : Assessment; Center, Axis : Positive; Name : Metric_Name) return Neighbor_Pair is
      Near : constant Grid_Walk.Pair := Grid_Walk.Around (Grid_Of (Item), Center) (Axis);
   begin
      return (Source => Describe (Item, Name), Center => Center, Axis => Axis,
              Before => Adjacent (Item, Near.Before, Name),
              After => Adjacent (Item, Near.After, Name));
   end Neighbors;

   function Field_At (Item : Assessment; Axis : Positive; Index : Natural) return Unbounded_String is
     (Item.Input.Axes (Axis).Element (Index));

   function Along (Item : Assessment; Center, Axis : Positive; Name : Metric_Name) return Axis_Slice is
      Path : constant Grid_Walk.Line := Grid_Walk.Through (Grid_Of (Item), Center, Axis);
   begin
      return Result : Axis_Slice (Shape_Of (Grid_Of (Item)) (Axis)) do
         Result.Source := Describe (Item, Name);
         Result.Center := Center;
         Result.Axis := Axis;
         Result.Axis_Name := Field_At (Item, Axis, 0);
         for Index in Result.Values'Range loop
            Result.Values (Index) := Field_At (Item, Axis, Index);
            Result.Data (Index) := Cell_At (Item, Path.Start + (Index - 1) * Path.Step, Name);
         end loop;
      end return;
   end Along;

   function Slice (Item : Assessment; First, Second : Positive; Fixed : Coordinates; Name : Metric_Name)
                   return Rectangle is
      Geometry : constant Grid := Grid_Of (Item);
      Shape : constant Extents := Shape_Of (Geometry);
   begin
      if First = Second then
         raise Invalid_Configuration with "same_slice_axis";
      end if;
      declare
         At_Start : constant Coordinates := Grid_Walk.Corner (Geometry, First, Second, Fixed);
      begin
         return Result : Rectangle (Shape (First), Shape (Second), Fixed'Length) do
            Result.Source := Describe (Item, Name);
            Result.First_Axis := First;
            Result.Second_Axis := Second;
            Result.Fixed := Fixed;
            Result.First_Name := Field_At (Item, First, 0);
            Result.Second_Name := Field_At (Item, Second, 0);
            for Index in Result.First_Values'Range loop
               Result.First_Values (Index) := Field_At (Item, First, Index);
            end loop;
            for Index in Result.Second_Values'Range loop
               Result.Second_Values (Index) := Field_At (Item, Second, Index);
            end loop;
            --  A selected empty axis gives an empty rectangle; To_Ordinal
            --  would reject its (nonexistent) first corner.
            if Result.Data'Length (1) /= 0 and then Result.Data'Length (2) /= 0 then
               declare
                  Start : constant Positive := To_Ordinal (Geometry, At_Start);
                  Step : constant Grid_Walk.Steps := Grid_Walk.Strides (Shape);
               begin
                  for I in Result.Data'Range (1) loop
                     for J in Result.Data'Range (2) loop
                        Result.Data (I, J) := Cell_At
                          (Item, Start + (I - 1) * Step (First) + (J - 1) * Step (Second), Name);
                     end loop;
                  end loop;
               end;
            end if;
         end return;
      end;
   end Slice;

   --  Only the mean is approximate: money and counts are converted to
   --  ratios in native units, never for comparison.
   function As_Ratio (Value : Metric_Value) return Ratio is
     (case Value.Kind is
         when Monetary => Ratio (Value.Amount),
         when Counter => Ratio (Value.Number),
         when Approximate => Value.Value,
         when Absent => raise Program_Error);

   --  Widened integer subtraction keeps the monetary difference exact for
   --  any pair of exact amounts; only ratios subtract approximately.
   function Adverse (Center, Worst : Metric_Value; Prefer : Direction) return Adverse_Change is
      Left : constant Metric_Value := (if Prefer = Maximize then Center else Worst);
      Right : constant Metric_Value := (if Prefer = Maximize then Worst else Center);
      Drop : constant Boolean := Compare (Left, Right) = Greater;
   begin
      case Center.Kind is
         when Monetary =>
            return (Monetary, (if Drop then
                        Money_Difference'Base (Left.Amount) - Money_Difference'Base (Right.Amount) else 0));
         when Counter =>
            return (Counter, (if Drop then Left.Number - Right.Number else 0));
         when Approximate =>
            return (Approximate, (if Drop then Finite (Left.Value - Right.Value) else 0.0));
         when Absent =>
            raise Program_Error;
      end case;
   exception
      when Constraint_Error =>
         raise Invalid_Metric with "adverse_difference_range";
   end Adverse;

   --  Usable means filter-eligible with an available value. Mean and
   --  threshold fraction both divide by Usable, never by Potential or the
   --  axis count. Excluded neighbors count as Potential only.
   function Neighborhood
     (Item : Assessment; Center : Positive; Target : Objective; Threshold : Metric_Value) return Local_Statistics is
      Near : constant Grid_Walk.Pairs := Grid_Walk.Around (Grid_Of (Item), Center);
      Values : array (1 .. 2 * Max_Axes) of Ratio;
      Scale : Ratio := 0.0;

      procedure Include (Result : in out Local_Statistics; Neighbor : Cell) is
      begin
         if Neighbor.Ordinal = 0 then
            return;
         end if;
         Result.Potential := Result.Potential + 1;
         if Neighbor.Executed then
            Result.Executed := Result.Executed + 1;
         end if;
         if Neighbor.Filter_Eligible then
            Result.Eligible := Result.Eligible + 1;
         end if;
         if Neighbor.Value.Kind /= Absent then
            Result.Available := Result.Available + 1;
         end if;
         if not Neighbor.Filter_Eligible or else Neighbor.Value.Kind = Absent then
            return;
         end if;
         Result.Usable := Result.Usable + 1;
         Values (Result.Usable) := As_Ratio (Neighbor.Value);
         Scale := Ratio'Max (Scale, abs Values (Result.Usable));
         if Result.Minimum.Kind = Absent or else Compare (Neighbor.Value, Result.Minimum) = Less then
            Result.Minimum := Neighbor.Value;
         end if;
         if Result.Maximum.Kind = Absent or else Compare (Neighbor.Value, Result.Maximum) = Greater then
            Result.Maximum := Neighbor.Value;
         end if;
         if not Worse (Compare (Neighbor.Value, Threshold), Target.Prefer) then
            Result.Meeting := Result.Meeting + 1;
         end if;
      end Include;
   begin
      Validate (Target.Name, Threshold);
      return Result : Local_Statistics do
         Result.Source := Describe (Item, Target.Name);
         Result.Center := Center;
         Result.Prefer := Target.Prefer;
         Result.Threshold := Threshold;
         Result.Center_Cell := Cell_At (Item, Center, Target.Name);
         for Axis of Near loop
            Include (Result, Adjacent (Item, Axis.Before, Target.Name));
            Include (Result, Adjacent (Item, Axis.After, Target.Name));
         end loop;
         if Result.Usable /= 0 then
            declare
               Sum : Ratio := 0.0;
            begin
               if Scale /= 0.0 then
                  for Value of Values (1 .. Result.Usable) loop
                     Sum := Sum + Value / Scale;
                  end loop;
               end if;
               --  Normalization avoids overflow when averaging huge finite values.
               Result.Mean := (True, Scale * (Sum / Ratio (Result.Usable)));
            end;
            Result.Fraction_Meeting := (True, Ratio (Result.Meeting) / Ratio (Result.Usable));
            if Result.Center_Cell.Value.Kind /= Absent then
               Result.Maximum_Adverse := Adverse
                 (Result.Center_Cell.Value, (if Target.Prefer = Maximize then Result.Minimum else Result.Maximum),
                  Target.Prefer);
            end if;
         end if;
      end return;
   end Neighborhood;
end Market.Optimization.Intraday_Analysis;
