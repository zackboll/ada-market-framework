--  SPDX-License-Identifier: Apache-2.0

private package Market.Optimization.Grid_Walk is
   --  Mixed-radix navigation shared by the daily and intraday analysis
   --  packages. Every result is a raw ordinal of the original grid: no
   --  position is skipped, wrapped or renumbered, whatever its execution or
   --  filter status. Pure functions of their inputs.

   --  Distance in raw ordinals between consecutive values of each axis.
   type Steps is array (Positive range <>) of Positive;

   --  Compute the step of every axis; the last axis varies fastest.
   --  @param Shape Axis lengths of a nonempty grid (no zero extent).
   --  @return Suffix products with the bounds of Shape.
   function Strides (Shape : Extents) return Steps;

   --  Raw ordinals immediately before and after a center on one axis.
   type Pair is record
      --  Preceding position, or zero at the first value of the axis.
      Before : Natural := 0;
      --  Following position, or zero at the last value of the axis.
      After : Natural := 0;
   end record;

   --  Immediate neighbors of a center on every axis.
   type Pairs is array (Positive range <>) of Pair;

   --  Locate every immediate neighbor of a center in O(axis count).
   --  @param Geometry Admitted grid.
   --  @param Center Raw center ordinal.
   --  @return One pair per axis with the grid's axis numbers.
   --  @exception Constraint_Error Center is outside the grid.
   function Around (Geometry : Grid; Center : Positive) return Pairs;

   --  The positions of one axis through a center.
   type Line is record
      --  Raw ordinal of the first value, other coordinates fixed at the center.
      Start : Positive;
      --  Ordinal distance between consecutive values.
      Step : Positive;
   end record;

   --  Locate the line through a center along one axis in O(axis count).
   --  Position I of the line is Start + (I - 1) * Step.
   --  @param Geometry Admitted grid.
   --  @param Center Raw ordinal on the line.
   --  @param Axis One-based axis number.
   --  @return First ordinal and stride of the line.
   --  @exception Constraint_Error Center or Axis is outside the grid.
   function Through (Geometry : Grid; Center, Axis : Positive) return Line;

   --  Validate a two-axis slice request and place its first corner.
   --  @param Geometry Admitted grid.
   --  @param First First selected axis number, distinct from Second.
   --  @param Second Second selected axis number.
   --  @param Fixed Positions on every unselected axis in original order; lower bound ignored.
   --  @return Coordinates with Fixed on unselected axes and 1 on selected axes.
   --  @exception Constraint_Error Invalid axis number, coordinate count or fixed coordinate.
   function Corner (Geometry : Grid; First, Second : Positive; Fixed : Coordinates) return Coordinates;
end Market.Optimization.Grid_Walk;
