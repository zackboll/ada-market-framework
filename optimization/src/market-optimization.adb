--  SPDX-License-Identifier: Apache-2.0

package body Market.Optimization is
   procedure Check_Capacity (Policy : Execution_Policy; Slot_Releases : Positive) is
   begin
      if Policy.Workers /= 0 and then Policy.Capacity < Slot_Releases then
         raise Invalid_Execution_Policy with "parallel_capacity_per_candidate";
      end if;
   end Check_Capacity;

   function Parallel
     (Workers : Integer; Concurrent_Slot_Releases : Integer := Max_Concurrent_Workload)
      return Execution_Policy is
   begin
      if Workers not in 1 .. Max_Workers or else Concurrent_Slot_Releases not in 1 .. Max_Concurrent_Workload then
         raise Invalid_Execution_Policy with "parallel_policy_range";
      end if;
      return (Workers, Concurrent_Slot_Releases);
   end Parallel;

   function Create_Grid (Shape : Extents) return Grid is
      Item : Grid;
   begin
      if Shape'Length > Max_Axes then
         raise Limit_Exceeded with "axis_count";
      end if;
      Item.Dimensions := Shape'Length;
      Item.Axes (1 .. Item.Dimensions) := Shape;
      for Length of Shape loop
         if Length > Max_Candidates then
            raise Limit_Exceeded with "axis_length";
         elsif Length = 0 then
            Item.Candidates := 0;
         end if;
      end loop;
      --  Test each step by division, before multiplying, so the product
      --  cannot overflow.
      if Item.Candidates /= 0 then
         for Length of Shape loop
            if Item.Candidates > Max_Candidates / Length then
               raise Limit_Exceeded with "grid_cardinality";
            end if;
            Item.Candidates := Item.Candidates * Length;
         end loop;
      end if;
      return Item;
   end Create_Grid;

   function Shape_Of (Item : Grid) return Extents is (Item.Axes (1 .. Item.Dimensions));
   function Count (Item : Grid) return Natural is (Item.Candidates);

   --  Reads Ordinal - 1 as a mixed-radix number whose last digit is the last
   --  axis, so the last axis varies fastest, as `Create_Grid` documents.
   function At_Ordinal (Item : Grid; Ordinal : Positive) return Coordinates is
      Remaining : Natural := Ordinal - 1;
   begin
      if Ordinal > Count (Item) then
         raise Constraint_Error with "candidate_ordinal";
      end if;
      return Indices : Coordinates (1 .. Item.Dimensions) do
         for Axis in reverse Indices'Range loop
            Indices (Axis) := Remaining mod Item.Axes (Axis) + 1;
            Remaining := Remaining / Item.Axes (Axis);
         end loop;
      end return;
   end At_Ordinal;

   function To_Ordinal (Item : Grid; Indices : Coordinates) return Positive is
      Offset : Natural := 0;
      Axis : Natural := 0;
   begin
      if Indices'Length /= Item.Dimensions or else Item.Candidates = 0 then
         raise Constraint_Error with "coordinate_dimensions";
      end if;
      for Index of Indices loop
         Axis := Axis + 1;
         if Index > Item.Axes (Axis) then
            raise Constraint_Error with "coordinate_index";
         end if;
         --  Each valid prefix is strictly below its checked prefix product,
         --  which cannot exceed the full nonempty grid cardinality.
         Offset := Offset * Item.Axes (Axis) + (Index - 1);
      end loop;
      return Offset + 1;
   end To_Ordinal;
end Market.Optimization;