--  SPDX-License-Identifier: Apache-2.0

with Market.Validation.Intraday.Stability_Builder;
with System;

package body Market.Validation.Intraday.Stability is
   package O renames Optimization;

   function Reserve
     (Folds : Work_Count; Grid : O.Grid; Instruments : Natural; Rules : Policy; Bounds : Limits) return Limits is
     (Stability_Builder.Reserve (Folds, Grid, Instruments, Rules, Bounds));

   function Compare (Left, Right : A.Selection; K : Positive; Max_Rows : Natural) return Transition is
   begin
      --  Each grid holds at most Max_Candidates rows, so the sum cannot overflow.
      if O.Count (A.Grid_Of (Left)) + O.Count (A.Grid_Of (Right)) > Max_Rows then
         raise Limit_Exceeded with "minute_stability_candidates";
      end if;
      return Stability_Builder.Edge
        (Left, Right, Stability_Builder.Geometry (Left) = Stability_Builder.Geometry (Right), K);
   end Compare;

   function Is_Mode (Item : Report; Parameter_ID : O.Digest) return Boolean is
     (Item.Frequency.Contains (Parameter_ID) and then Item.Frequency (Parameter_ID) = Item.Mode_Count);

   function Frequency_At (Item : Report; Index, Axis, Value : Positive) return Value_Count is
      Base : Fold renames Item.Rows.Constant_Reference (Index).Element.all;
      Last : constant Natural := O.Shape_Of (A.Grid_Of (Base.Ranking)) (Axis);
   begin
      if Value > Last then
         raise Constraint_Error with "axis value";
      end if;
      return Total : Value_Count do
         for F of Item.Rows loop
            if F.Selected and then F.Grid_ID = Base.Grid_ID then
               declare
                  Chosen : constant Positive := O.At_Ordinal (A.Grid_Of (F.Ranking), F.Winner) (Axis);
               begin
                  Total.Selections := Total.Selections + 1;
                  Total.Matches := Total.Matches + Boolean'Pos (Chosen = Value);
                  Total.Endpoints := Total.Endpoints + Boolean'Pos (Chosen = 1 or else Chosen = Last);
               end;
            end if;
         end loop;
      end return;
   end Frequency_At;

   function Retained_Bytes (Item : Report) return Long_Long_Integer is
      function Bytes (Bits : Long_Long_Integer) return Long_Long_Integer is
        ((Bits + System.Storage_Unit - 1) / System.Storage_Unit);
      Cell : constant Long_Long_Integer := Bytes (A.Cell'Object_Size);
      Total : Long_Long_Integer :=
        Long_Long_Integer (Item.Rows.Capacity) * Long_Long_Integer (Fold'Max_Size_In_Storage_Elements) +
        Long_Long_Integer (Item.Edges.Capacity) * Bytes (Transition'Object_Size);
   begin
      for F of Item.Rows loop
         Total := Total + A.Retained_Bytes (F.Ranking) +
           Long_Long_Integer (F.Top.Capacity) * Bytes (Positive'Object_Size);
         if F.Selected then
            if not F.Line.Is_Empty then
               Total := Total + Cell * Long_Long_Integer (F.Line.Constant_Reference.Length);
            end if;
            if not F.Plane.Is_Empty then
               Total := Total + Cell * Long_Long_Integer (F.Plane.Constant_Reference.First_Length) *
                 Long_Long_Integer (F.Plane.Constant_Reference.Second_Length);
            end if;
            if F.Held_Out.Funding = Continuous then
               Total := Total + Bytes (Holding_State'Object_Size) *
                 Long_Long_Integer (F.Held_Out.Incoming.Capacity) + Bytes (Holding_State'Object_Size) *
                 Long_Long_Integer (F.Held_Out.Outgoing.Capacity);
            end if;
         end if;
      end loop;
      return Total;
   end Retained_Bytes;
end Market.Validation.Intraday.Stability;
