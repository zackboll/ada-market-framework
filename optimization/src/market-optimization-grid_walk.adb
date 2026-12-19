--  SPDX-License-Identifier: Apache-2.0

package body Market.Optimization.Grid_Walk is

   --  All suffix products fit the admitted cardinality, so no step overflows.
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

   --  At_Ordinal rejects an ordinal outside a (possibly empty) grid before
   --  any stride is formed. A boundary yields zero, never a wrapped or
   --  skipped position; excluded cells are ordinary positions here.
   function Around (Geometry : Grid; Center : Positive) return Pairs is
      Shape : constant Extents := Shape_Of (Geometry);
      Indices : constant Coordinates := At_Ordinal (Geometry, Center);
      Step : constant Steps := Strides (Shape);
   begin
      return Result : Pairs (Shape'Range) do
         for Axis in Shape'Range loop
            if Indices (Axis) > 1 then
               Result (Axis).Before := Center - Step (Axis);
            end if;
            if Indices (Axis) < Shape (Axis) then
               Result (Axis).After := Center + Step (Axis);
            end if;
         end loop;
      end return;
   end Around;

   --  Indexing Strides rejects an invalid axis with Constraint_Error.
   function Through (Geometry : Grid; Center, Axis : Positive) return Line is
      Shape : constant Extents := Shape_Of (Geometry);
      Indices : constant Coordinates := At_Ordinal (Geometry, Center);
      Step : constant Positive := Strides (Shape) (Axis);
   begin
      return (Start => Center - (Indices (Axis) - 1) * Step, Step => Step);
   end Through;

   function Corner (Geometry : Grid; First, Second : Positive; Fixed : Coordinates) return Coordinates is
      Shape : constant Extents := Shape_Of (Geometry);
      Next : Natural := 0;
   begin
      if First not in Shape'Range or else Second not in Shape'Range or else Fixed'Length /= Shape'Length - 2 then
         raise Constraint_Error with "slice_dimensions";
      end if;
      return At_Start : Coordinates (Shape'Range) := (others => 1) do
         for Axis in Shape'Range loop
            if Axis /= First and Axis /= Second then
               At_Start (Axis) := Fixed (Fixed'First + Next);
               Next := Next + 1;
               if At_Start (Axis) > Shape (Axis) then
                  raise Constraint_Error with "slice_fixed_coordinate";
               end if;
            end if;
         end loop;
      end return;
   end Corner;
end Market.Optimization.Grid_Walk;
