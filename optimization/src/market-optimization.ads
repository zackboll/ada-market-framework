--  SPDX-License-Identifier: Apache-2.0

package Market.Optimization is
   --  Bounded Cartesian indexing for typed offline experiments. A grid owns
   --  only its ordered extents; it does not store values or candidates.

   --  Maximum number of ordered dimensions in one grid.
   Max_Axes : constant := 16;

   --  Maximum positions on any axis or in the entire product.
   Max_Candidates : constant := 4_096;

   --  Maximum charged slot-releases per experiment, including exclusions.
   Max_Workload : constant := 16_777_216;

   --  Maximum bytes per caller-provided canonical text field.
   Max_Text : constant := 512;

   --  Lowercase hexadecimal SHA-256 (64 ASCII characters).
   subtype Digest is String (1 .. 64);

   --  Explicit resource budgets; zero is allowed and is not a default.
   type Budget is record
      --  Maximum raw Cartesian candidate count, before exclusions.
      Candidates : Natural range 0 .. Max_Candidates;
      --  Maximum count times max(1, series count times scheduled releases).
      Slot_Releases : Natural range 0 .. Max_Workload;
   end record;

   --  Axis lengths in order of array traversal; lower bound is not semantic.
   type Extents is array (Positive range <>) of Natural;

   --  One-based value indexes, normalized to axes starting at index 1.
   type Coordinates is array (Positive range <>) of Positive;

   --  Owned, copyable Cartesian shape; the default is zero-dimensional.
   type Grid is private;

   --  An axis, product, or cumulative workload exceeds its ceiling.
   Limit_Exceeded : exception;

   --  Build a shape without enumerating any candidates. The last axis varies
   --  fastest. Any empty axis yields zero candidates; no axes yields one.
   --  @param Shape Axis lengths in caller-selected order.
   --  @return Copy of the normalized shape with checked cardinality.
   --  @exception Limit_Exceeded Too many axes, values per axis or combinations.
   function Create_Grid (Shape : Extents) return Grid;

   --  Read the ordered shape.
   --  @param Item Cartesian grid.
   --  @return Axis lengths with lower bound 1, including empty axes.
   function Shape_Of (Item : Grid) return Extents;

   --  Count raw Cartesian positions before validation.
   --  @param Item Cartesian grid.
   --  @return Checked cardinality in 0 .. Max_Candidates.
   function Count (Item : Grid) return Natural;

   --  Decode a stable ordinal in mixed-radix order, in O(number of axes).
   --  @param Item Cartesian grid.
   --  @param Ordinal One-based raw Cartesian position.
   --  @return One-based index into each ordered axis, or a null array with no axes.
   --  @exception Constraint_Error Ordinal is greater than Count (Item).
   function At_Ordinal (Item : Grid; Ordinal : Positive) return Coordinates;

private
   type Grid is record
      Axes : Extents (1 .. Max_Axes) := (others => 0);
      Dimensions : Natural range 0 .. Max_Axes := 0;
      Candidates : Natural range 0 .. Max_Candidates := 1;
   end record;
end Market.Optimization;