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

   --  Maximum number of native worker tasks in one experiment.
   Max_Workers : constant := 32;

   --  Maximum simultaneous slot-release capacity: four full-size daily replays. A minute
   --  replay may have more slots than this and then runs only sequentially.
   --  This is a workspace proxy, not a byte or operating-system memory limit.
   Max_Concurrent_Workload : constant := 524_288;

   --  Opaque execution choice, independent of experiment definitions and hashes.
   --  Default initialization selects caller-task sequential execution.
   type Execution_Policy is private;

   --  Execute on the caller task and do not create workers.
   Sequential : constant Execution_Policy;

   --  Requested workers or concurrent capacity is outside its supported range,
   --  or capacity cannot admit one simulation of a nonempty admitted work list.
   Invalid_Execution_Policy : exception;

   --  Select bounded native workers. The actual count cannot exceed the number
   --  of admitted candidates or the capacity divided by the per-run workload.
   --  @param Workers Requested maximum native tasks, 1 through Max_Workers.
   --  @param Concurrent_Slot_Releases Simultaneous workspace capacity in
   --  max(1, series count times scheduled releases) units; 1 through
   --  Max_Concurrent_Workload. Independent of the cumulative Budget.
   --  @return Policy suitable for either fixed or account-aware experiments.
   --  @exception Invalid_Execution_Policy Either limit is outside its range.
   function Parallel
     (Workers : Integer; Concurrent_Slot_Releases : Integer := Max_Concurrent_Workload)
      return Execution_Policy;

   --  Check capacity for one potentially admitted simulation without starting workers.
   --  @param Policy Execution policy to check; sequential always fits.
   --  @param Slot_Releases Per-run workspace charge, at least one.
   --  @exception Invalid_Execution_Policy A parallel policy cannot fit one run.
   procedure Check_Capacity (Policy : Execution_Policy; Slot_Releases : Positive);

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

   --  Encode ordered coordinates in mixed-radix order, in O(number of axes).
   --  @param Item Cartesian grid.
   --  @param Indices One-based positions in axis order; array lower bound is ignored.
   --  @return Raw one-based ordinal, including positions excluded by a sweep.
   --  @exception Constraint_Error Wrong number of indices or index outside its axis.
   function To_Ordinal (Item : Grid; Indices : Coordinates) return Positive;

private
   --  Only `Parallel` sets nonzero workers, after checking both ranges.
   --  @field Workers Requested native workers; 0 selects sequential execution.
   --  @field Capacity Simultaneous slot releases allowed across workers.
   type Execution_Policy is record
      Workers : Natural range 0 .. Max_Workers := 0;
      Capacity : Positive range 1 .. Max_Concurrent_Workload := Max_Concurrent_Workload;
   end record;
   --  The default policy: no workers.
   Sequential : constant Execution_Policy := (others => <>);

   --  A fixed-size array keeps the type definite and copyable. Only
   --  `Create_Grid` builds nondefault values, and it checks every limit.
   --  @field Axes Axis lengths in the first Dimensions elements; the rest
   --    are unused.
   --  @field Dimensions Number of axes.
   --  @field Candidates Product of the axis lengths; 1 with no axes, 0 if
   --    any axis is empty.
   type Grid is record
      Axes : Extents (1 .. Max_Axes) := (others => 0);
      Dimensions : Natural range 0 .. Max_Axes := 0;
      Candidates : Natural range 0 .. Max_Candidates := 1;
   end record;
end Market.Optimization;