--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers;
with Ada.Finalization;
with Ada.Unchecked_Deallocation;
with System;

package body Market.Optimization.Analysis is
   package P renames Backtest.Performance;
   use type Backtest.Money.Amount;
   use type P.Ratio;

   function Kind_Of (Name : Metric_Name) return Value_Kind is
     (case Name is
         when Final_Equity .. Executed_Notional => Monetary,
         when Buy_Fills .. Undefined_Returns => Counter,
         when Total_Return .. Sharpe => Approximate);

   function Finite (Value : P.Ratio) return P.Ratio is
   begin
      if not (Value >= P.Ratio'First and then Value <= P.Ratio'Last) then
         raise Invalid_Metric with "nonfinite_ratio";
      end if;
      return Value;
   end Finite;

   function Value_Of (Item : P.Metric) return Metric_Value is
     (if Item.Available then (Approximate, Finite (Item.Value)) else (Kind => Absent));

   function Read (Report : Backtest.Portfolios.Report; Name : Metric_Name) return Metric_Value is
     (case Name is
         when Final_Equity => (Monetary, Report.Final.Equity),
         when Net_Profit => (Monetary, Report.Metrics.Net_Profit),
         when Commissions => (Monetary, Report.Final.Commissions),
         when Slippage => (Monetary, Report.Final.Slippage),
         when Executed_Notional => (Monetary, Report.Total_Notional),
         when Buy_Fills => (Counter, Exact_Count (Report.Buys)),
         when Sell_Fills => (Counter, Exact_Count (Report.Sells)),
         when Total_Fills => (Counter, Exact_Count (Report.Buys) + Exact_Count (Report.Sells)),
         when Cash_Deferrals => (Counter, Exact_Count (Report.Cash_Deferrals)),
         when Unresolved_Targets => (Counter, Exact_Count (Report.Unresolved_Targets)),
         when Stale_Valuations => (Counter, Exact_Count (Report.Metrics.Stale_Valuations)),
         when Undefined_Returns => (Counter, Exact_Count (Report.Metrics.Undefined_Returns)),
         when Total_Return => (Approximate, Finite (Report.Metrics.Total_Return)),
         when CAGR => Value_Of (Report.Metrics.CAGR),
         when Maximum_Drawdown => (Approximate, Finite (Report.Metrics.Maximum_Drawdown.Magnitude)),
         when Annualized_Volatility => Value_Of (Report.Metrics.Annualized_Volatility),
         when Sharpe => Value_Of (Report.Metrics.Sharpe));

   function Import
     (Geometry : Grid; Identity : Digest;
      Row_At : not null access function (Ordinal : Positive) return Summary;
      Field_At : not null access function (Axis : Positive; Index : Natural) return String) return Summary_Set
   is
      Shape : constant Extents := Shape_Of (Geometry);
   begin
      return Result : Summary_Set do
         Result.Geometry := Geometry;
         Result.Identity := Identity;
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
                     Row.Values (Name) := Read (Source.Report, Name);
                  end loop;
               end if;
               Result.Rows.Append (Row);
            end;
         end loop;
      end return;
   end Import;

   procedure Validate (Name : Metric_Name; Bound : Metric_Value) is
   begin
      if Bound.Kind /= Kind_Of (Name) then
         raise Invalid_Configuration with "threshold_kind";
      elsif Bound.Kind = Approximate then
         declare
            Checked : constant P.Ratio := Finite (Bound.Ratio);
            pragma Unreferenced (Checked);
         begin
            null;
         end;
      end if;
   end Validate;

   type Ordering is (Less, Equal, Greater);

   --  Both operands have the same, available kind and have been validated.
   function Compare (Left, Right : Metric_Value) return Ordering is
     (case Left.Kind is
         when Monetary => (if Left.Amount < Right.Amount then Less
                           elsif Left.Amount > Right.Amount then Greater else Equal),
         when Counter => (if Left.Number < Right.Number then Less
                          elsif Left.Number > Right.Number then Greater else Equal),
         when Approximate => (if Left.Ratio < Right.Ratio then Less
                              elsif Left.Ratio > Right.Ratio then Greater else Equal),
         when Absent => raise Program_Error);

   function Worse (Order : Ordering; Prefer : Direction) return Boolean is
     (if Prefer = Maximize then Order = Less else Order = Greater);

   function Eligible (Status : Decision) return Boolean is
     (Status.Executed and then (for all Name in Metric_Name =>
         not (Status.Rejected (Name) or Status.Missing_Filter (Name) or Status.Missing_Objective (Name))));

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

   function Origin (Item : Assessment) return Digest is (Item.Input.Identity);
   function Rules_Of (Item : Assessment) return Filters is (Item.Rules);
   function Grid_Of (Item : Assessment) return Grid is (Item.Input.Geometry);
   function Status_At (Item : Assessment; Ordinal : Positive) return Decision is (Item.Decisions.Element (Ordinal));

   function Value_At (Item : Assessment; Ordinal : Positive; Name : Metric_Name) return Metric_Value is
      Row : constant Report_Rows.Constant_Reference_Type := Item.Input.Rows.Constant_Reference (Ordinal);
   begin
      return Row.Values (Name);
   end Value_At;

   type Position_List is array (Positive range <>) of Positive;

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
   --  merge-sorts it, and the frontier keeps the undominated rows in it.
   function Select_Rows (Item : Assessment; By : Objectives; Frontier : Boolean) return Selection is
      Seen : Metric_Flags := (others => False);
      Capacity : constant Natural := Count (Grid_Of (Item));
      List : Position_List (1 .. Capacity);
      Length : Natural := 0;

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

         function Ahead (Left, Right : Positive) return Boolean is
         begin
            for Index in Normal'Range loop
               declare
                  Order : constant Ordering := Compare (Values (Left, Index), Values (Right, Index));
               begin
                  if Order /= Equal then
                     return not Worse (Order, Normal (Index).Prefer);
                  end if;
               end;
            end loop;
            return Left < Right;
         end Ahead;

         procedure Sort is
            Buffer : Position_List (1 .. Length);

            procedure Merge_Sort (First, Last : Positive) is
               Mid : constant Positive := First + (Last - First) / 2;
               Left : Positive := First;
               Right : Positive := Mid + 1;
            begin
               if First = Last then
                  return;
               end if;
               Merge_Sort (First, Mid);
               Merge_Sort (Mid + 1, Last);
               for Position in First .. Last loop
                  if Right > Last or else (Left <= Mid and then Ahead (List (Left), List (Right))) then
                     Buffer (Position) := List (Left);
                     Left := Left + 1;
                  else
                     Buffer (Position) := List (Right);
                     Right := Right + 1;
                  end if;
               end loop;
               List (First .. Last) := Buffer (First .. Last);
            end Merge_Sort;
         begin
            if Length > 1 then
               Merge_Sort (1, Length);
            end if;
         end Sort;

         procedure Find_Front (Order : in out Ordinals.Vector) is
            Dominated : array (1 .. Length) of Boolean := (others => False);
         begin
            for Left in 1 .. Length loop
               if not Dominated (Left) then
                  for Right in Left + 1 .. Length loop
                     if not Dominated (Right) then
                        declare
                           Left_Better, Right_Better : Boolean := False;
                        begin
                           for Index in Normal'Range loop
                              case Compare (Values (List (Left), Index), Values (List (Right), Index)) is
                                 when Equal => null;
                                 when Less =>
                                    if Normal (Index).Prefer = Maximize then
                                       Right_Better := True;
                                    else
                                       Left_Better := True;
                                    end if;
                                 when Greater =>
                                    if Normal (Index).Prefer = Maximize then
                                       Left_Better := True;
                                    else
                                       Right_Better := True;
                                    end if;
                              end case;
                              exit when Left_Better and Right_Better;
                           end loop;
                           if Left_Better and not Right_Better then
                              Dominated (Right) := True;
                           elsif Right_Better and not Left_Better then
                              Dominated (Left) := True;
                              --  Strict dominance is transitive: any later row
                              --  dominated by Left is also dominated by Right.
                              exit;
                           end if;
                        end;
                     end if;
                  end loop;
               end if;
            end loop;
            for Index in 1 .. Length loop
               if not Dominated (Index) then
                  Order.Append (List (Index));
               end if;
            end loop;
         end Find_Front;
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
               Find_Front (Result.Order);
            else
               Sort;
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
   function Rules_Of (Item : Selection) return Filters is (Rules_Of (Item.Base));
   function Assessed (Item : Selection) return Assessment is (Item.Base);
   function Grid_Of (Item : Selection) return Grid is (Grid_Of (Item.Base));
   function Parameter_At (Item : Selection; Ordinal : Positive) return String is
     (if Ordinal > Count (Grid_Of (Item)) then raise Constraint_Error
      elsif Item.Base.Input.Parameters.Is_Empty then ""
      else Item.Base.Input.Parameters.Element (Ordinal));
   function Axis_Field (Item : Selection; Axis : Positive; Index : Natural) return String is
     (To_String (Item.Base.Input.Axes (Axis).Element (Index)));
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
      + Bytes (Item.Input.Parameters.Capacity, Digest'Size));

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

   type Steps is array (Positive range <>) of Positive;

   --  Only used on nonempty grids. All suffix products fit the admitted cardinality.
   function Strides (Shape : Extents) return Steps is
      Product : Positive := 1;
   begin
      return Result : Steps (Shape'Range) do
         for Axis in reverse Shape'Range loop
            Result (Axis) := Product;
            Product := Product * Shape (Axis);
         end loop;
      end return;
   end Strides;

   function Adjacent
     (Item : Assessment; Center, Index, Length, Step : Positive; Name : Metric_Name; Following : Boolean)
      return Cell is
   begin
      if Following and then Index < Length then
         return Cell_At (Item, Center + Step, Name);
      elsif not Following and then Index > 1 then
         return Cell_At (Item, Center - Step, Name);
      else
         return (others => <>);
      end if;
   end Adjacent;

   function Neighbors
     (Item : Assessment; Center, Axis : Positive; Name : Metric_Name) return Neighbor_Pair is
      Geometry : constant Grid := Grid_Of (Item);
      Shape : constant Extents := Shape_Of (Geometry);
      Indices : constant Coordinates := At_Ordinal (Geometry, Center);
      Step : constant Positive := Strides (Shape) (Axis);
   begin
      return (Source => Describe (Item, Name), Center => Center, Axis => Axis,
              Before => Adjacent (Item, Center, Indices (Axis), Shape (Axis), Step, Name, False),
              After => Adjacent (Item, Center, Indices (Axis), Shape (Axis), Step, Name, True));
   end Neighbors;

   function Field_At (Item : Assessment; Axis : Positive; Index : Natural) return Unbounded_String is
     (Item.Input.Axes (Axis).Element (Index));

   function Along (Item : Assessment; Center, Axis : Positive; Name : Metric_Name) return Axis_Slice is
      Geometry : constant Grid := Grid_Of (Item);
      Shape : constant Extents := Shape_Of (Geometry);
      Indices : constant Coordinates := At_Ordinal (Geometry, Center);
      Step : constant Positive := Strides (Shape) (Axis);
      Start : constant Positive := Center - (Indices (Axis) - 1) * Step;
   begin
      return Result : Axis_Slice (Shape (Axis)) do
         Result.Source := Describe (Item, Name);
         Result.Center := Center;
         Result.Axis := Axis;
         Result.Axis_Name := Field_At (Item, Axis, 0);
         for Index in Result.Values'Range loop
            Result.Values (Index) := Field_At (Item, Axis, Index);
            Result.Data (Index) := Cell_At (Item, Start + (Index - 1) * Step, Name);
         end loop;
      end return;
   end Along;

   function Slice (Item : Assessment; First, Second : Positive; Fixed : Coordinates; Name : Metric_Name)
                   return Rectangle is
      Geometry : constant Grid := Grid_Of (Item);
      Shape : constant Extents := Shape_Of (Geometry);
      At_Start : Coordinates (Shape'Range) := (others => 1);
      Next : Natural := 0;
   begin
      if First = Second then
         raise Invalid_Configuration with "same_slice_axis";
      elsif First not in Shape'Range or else Second not in Shape'Range or else Fixed'Length /= Shape'Length - 2 then
         raise Constraint_Error with "slice_dimensions";
      end if;
      for Axis in Shape'Range loop
         if Axis /= First and Axis /= Second then
            At_Start (Axis) := Fixed (Fixed'First + Next);
            Next := Next + 1;
            if At_Start (Axis) > Shape (Axis) then
               raise Constraint_Error with "slice_fixed_coordinate";
            end if;
         end if;
      end loop;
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
         if Result.Data'Length (1) /= 0 and then Result.Data'Length (2) /= 0 then
            declare
               Start : constant Positive := To_Ordinal (Geometry, At_Start);
               Step : constant Steps := Strides (Shape);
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
   end Slice;

   function As_Ratio (Value : Metric_Value) return P.Ratio is
     (case Value.Kind is
         when Monetary => P.Ratio (Value.Amount),
         when Counter => P.Ratio (Value.Number),
         when Approximate => Value.Ratio,
         when Absent => raise Program_Error);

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
            return (Approximate, (if Drop then Finite (Left.Ratio - Right.Ratio) else 0.0));
         when Absent =>
            raise Program_Error;
      end case;
   exception
      when Constraint_Error =>
         raise Invalid_Metric with "adverse_difference_range";
   end Adverse;

   function Neighborhood
     (Item : Assessment; Center : Positive; Target : Objective; Threshold : Metric_Value) return Local_Statistics is
      Geometry : constant Grid := Grid_Of (Item);
      Shape : constant Extents := Shape_Of (Geometry);
      Indices : constant Coordinates := At_Ordinal (Geometry, Center);
      Step : constant Steps := Strides (Shape);
      Values : array (1 .. 2 * Max_Axes) of P.Ratio;
      Scale : P.Ratio := 0.0;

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
         Scale := P.Ratio'Max (Scale, abs Values (Result.Usable));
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
         for Axis in Shape'Range loop
            Include (Result, Adjacent (Item, Center, Indices (Axis), Shape (Axis), Step (Axis), Target.Name, False));
            Include (Result, Adjacent (Item, Center, Indices (Axis), Shape (Axis), Step (Axis), Target.Name, True));
         end loop;
         if Result.Usable /= 0 then
            declare
               Sum : P.Ratio := 0.0;
            begin
               if Scale /= 0.0 then
                  for Value of Values (1 .. Result.Usable) loop
                     Sum := Sum + Value / Scale;
                  end loop;
               end if;
               --  Normalization avoids overflow when averaging huge finite ratios.
               Result.Mean := (True, Scale * (Sum / P.Ratio (Result.Usable)));
            end;
            Result.Fraction_Meeting := (True, P.Ratio (Result.Meeting) / P.Ratio (Result.Usable));
            if Result.Center_Cell.Value.Kind /= Absent then
               Result.Maximum_Adverse := Adverse
                 (Result.Center_Cell.Value, (if Target.Prefer = Maximize then Result.Minimum else Result.Maximum),
                  Target.Prefer);
            end if;
         end if;
      end return;
   end Neighborhood;
end Market.Optimization.Analysis;
