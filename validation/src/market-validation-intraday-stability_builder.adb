--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers;
with GNAT.SHA256;
with Market.Backtest.Intraday.Performance;
with Market.Optimization.Intraday_Analysis;
with Market.Validation.Training; use Market.Validation.Training;

package body Market.Validation.Intraday.Stability_Builder is
   package O renames Optimization;
   package A renames O.Intraday_Analysis;
   package H renames GNAT.SHA256;
   subtype Real is Backtest.Intraday.Performance.Ratio;
   use St;
   use type Real, A.Selection_Kind, A.Value_Kind;

   --  Dividing the remaining allowance keeps every product and sum in range.
   procedure Charge (Total : in out Work_Count; Limit, Units, Copies : Work_Count; Name : String) is
   begin
      if Copies > 0 and then Units > (Limit - Total) / Copies then
         raise Limit_Exceeded with "minute_stability_" & Name;
      end if;
      Total := Total + Units * Copies;
   end Charge;

   procedure Check (Rules : Policy) is
   begin
      if Rules.Threshold.Kind /= A.Kind_Of (Rules.Target.Name) then
         raise A.Invalid_Configuration with "threshold_kind";
      elsif Rules.Second /= 0 and then (Rules.Axis = 0 or else Rules.Axis = Rules.Second) then
         raise A.Invalid_Configuration with "slice_axes";
      elsif Rules.Threshold.Kind = A.Approximate
        and then (not Rules.Threshold.Value'Valid or else abs Rules.Threshold.Value > Real'Last)
      then
         raise A.Invalid_Metric with "nonfinite_threshold";
      end if;
   end Check;

   procedure Charge_History (Used : in out Limits; Bounds : Limits; Folds : Work_Count) is
   begin
      Charge (Used.Folds, Bounds.Folds, 1, Folds, "folds");
      Charge (Used.Transitions, Bounds.Transitions, 1, (if Folds = 0 then 0 else Folds - 1), "transitions");
   end Charge_History;

   procedure Charge_Fold
     (Used : in out Limits; Bounds : Limits; Grid : O.Grid; Instruments : Natural; Rules : Policy; Copies : Work_Count)
   is
      Shape : constant O.Extents := O.Shape_Of (Grid);
      Raw : constant Natural := O.Count (Grid);
      --  Grid limits and Natural bound every term, so this sum fits.
      Cells : Work_Count := Work_Count (Natural'Min (Rules.K, Raw)) + 2 * Shape'Length + 2 * Work_Count (Instruments);
   begin
      if Rules.Axis > Shape'Length or else Rules.Second > Shape'Length then
         raise A.Invalid_Configuration with "slice_axes";
      end if;
      if Rules.Axis /= 0 then
         Cells := Cells + Work_Count (Shape (Rules.Axis));
      end if;
      if Rules.Second /= 0 then
         Cells := Cells + Work_Count (Shape (Rules.Axis)) * Work_Count (Shape (Rules.Second));
      end if;
      Charge (Used.Candidates, Bounds.Candidates, Work_Count (Raw), Copies, "candidates");
      Charge (Used.Queries, Bounds.Queries, 1 + Boolean'Pos (Rules.Axis /= 0) + Boolean'Pos (Rules.Second /= 0),
              Copies, "queries");
      Charge (Used.Cells, Bounds.Cells, Cells, Copies, "cells");
   end Charge_Fold;

   function Reserve
     (Folds : Work_Count; Grid : O.Grid; Instruments : Natural; Rules : Policy; Bounds : Limits) return Limits is
   begin
      Check (Rules);
      return Used : Limits := (others => 0) do
         Charge_History (Used, Bounds, Folds);
         Charge_Fold (Used, Bounds, Grid, Instruments, Rules, Folds);
      end return;
   end Reserve;

   function Reserve_Financial (Folds : Work_Count; Instruments : Natural; Bounds : Limits) return Limits is
   begin
      return Used : Limits := (others => 0) do
         Charge (Used.Folds, Bounds.Folds, 1, Folds, "folds");
         Charge (Used.Cells, Bounds.Cells, 2 * Work_Count (Instruments), Folds, "cells");
      end return;
   end Reserve_Financial;

   function Geometry (List : A.Selection) return O.Digest is
      Hash : H.Context := H.Initial_Context;
      Grid : constant O.Grid := A.Grid_Of (List);
      Shape : constant O.Extents := O.Shape_Of (Grid);
   begin
      Frame (Hash, "market-intraday-stability-grid-v1");
      Frame (Hash, "last-axis-fastest");
      Number (Hash, Long_Long_Integer (Shape'Length));
      for Axis in Shape'Range loop
         Number (Hash, Long_Long_Integer (Shape (Axis)));
         for Index in 0 .. Shape (Axis) loop
            Frame (Hash, A.Axis_Field (List, Axis, Index));
         end loop;
      end loop;
      Number (Hash, Long_Long_Integer (O.Count (Grid)));
      for Ordinal in 1 .. O.Count (Grid) loop
         Frame (Hash, A.Parameter_At (List, Ordinal));
      end loop;
      return H.Digest (Hash);
   end Geometry;

   --  One flag per raw ordinal makes the intersection linear in the grid
   --  instead of quadratic in the top sets.
   function Edge (Left, Right : A.Selection; Same : Boolean; K : Positive) return Transition is
      L : constant Natural := Natural'Min (K, A.Count (Left));
      R : constant Natural := Natural'Min (K, A.Count (Right));
   begin
      if A.Method (Left) /= A.Lexicographic or else A.Method (Right) /= A.Lexicographic then
         raise A.Invalid_Configuration with "frontier";
      end if;
      return T : Transition do
         --  The default transition is a gap.
         if L = 0 or else R = 0 then
            return;
         end if;
         declare
            Old : constant Positive := A.Ordinal_At (Left, 1);
            Current : constant Positive := A.Ordinal_At (Right, 1);
            Before : constant String := A.Parameter_At (Left, Old);
            After : constant String := A.Parameter_At (Right, Current);
         begin
            T.Status := Incompatible;
            T.Known := Before /= "" and then After /= "";
            T.Changed := T.Known and then Before /= After;
            if Same and then T.Known then
               T.Status := Comparable;
               T.Decision := A.Status_At (Right, Old);
               T.Left_Top := L;
               T.Right_Top := R;
               declare
                  Grid : constant O.Grid := A.Grid_Of (Left);
                  From : constant O.Coordinates := O.At_Ordinal (Grid, Old);
                  Onto : constant O.Coordinates := O.At_Ordinal (Grid, Current);
                  In_Top : array (1 .. O.Count (Grid)) of Boolean := [others => False];
               begin
                  for Axis in From'Range loop
                     declare
                        Steps : constant Natural := abs (From (Axis) - Onto (Axis));
                     begin
                        T.Axes := T.Axes + Boolean'Pos (Steps > 0);
                        T.Manhattan := T.Manhattan + Steps;
                        T.Maximum := Natural'Max (T.Maximum, Steps);
                     end;
                  end loop;
                  for Position in 1 .. L loop
                     In_Top (A.Ordinal_At (Left, Position)) := True;
                  end loop;
                  for Position in 1 .. A.Count (Right) loop
                     declare
                        Ordinal : constant Positive := A.Ordinal_At (Right, Position);
                     begin
                        if Ordinal = Old then
                           T.Rank := Position;
                        end if;
                        T.Shared := T.Shared + Boolean'Pos (A.Eligible (A.Status_At (Left, Ordinal)));
                        T.Overlap := T.Overlap + Boolean'Pos (Position <= R and then In_Top (Ordinal));
                     end;
                  end loop;
                  T.Fraction := (True, Real (T.Overlap) / Real (Natural'Min (L, R)));
                  T.Jaccard := (True, Real (T.Overlap) / Real (L + R - T.Overlap));
               end;
            end if;
         end;
      end return;
   end Edge;

   --  Exact kinds subtract in widened integers; only ratios are approximate.
   function Subtract (X, Y : A.Metric_Value) return Difference is
   begin
      if X.Kind = A.Absent or else Y.Kind = A.Absent then
         return (Kind => A.Absent);
      end if;
      case X.Kind is
         when A.Monetary => return (A.Monetary, Money_Change (X.Amount) - Money_Change (Y.Amount));
         when A.Counter => return (A.Counter, X.Number - Y.Number);
         when A.Approximate =>
            declare
               Change : constant Real := X.Value - Y.Value;
            begin
               if not Change'Valid or else abs Change > Real'Last then
                  raise A.Invalid_Metric with "runner_up_difference_range";
               end if;
               return (A.Approximate, Change);
            end;
         when A.Absent => return (Kind => A.Absent);
      end case;
   end Subtract;

   procedure Diagnose (F : in out Fold; Rules : Policy) is
      Grid : constant O.Grid := A.Grid_Of (F.Ranking);
      Center : constant O.Coordinates := O.At_Ordinal (Grid, F.Winner);
      Base : constant A.Assessment := A.Assessed (F.Ranking);
   begin
      if F.Winner /= A.Ordinal_At (F.Ranking, 1) or else F.Parameter_ID /= A.Parameter_At (F.Ranking, F.Winner)
        or else F.Configuration_ID /= A.Configuration_At (F.Ranking, F.Winner)
      then
         raise Program_Error with "training winner mismatch";
      end if;
      for Position in 1 .. Natural'Min (Rules.K, F.Eligible) loop
         F.Top.Append (A.Ordinal_At (F.Ranking, Position));
      end loop;
      --  Equal objective tuples are contiguous at the head of the ranking.
      for Position in 1 .. F.Eligible loop
         exit when not A.Objectives_Equal (F.Ranking, F.Winner, A.Ordinal_At (F.Ranking, Position));
         F.Tied := F.Tied + 1;
      end loop;
      for Name in A.Metric_Name loop
         F.Training (Name) := A.Value_At (F.Ranking, F.Winner, Name);
      end loop;
      F.Local := A.Neighborhood (Base, F.Winner, Rules.Target, Rules.Threshold);
      if F.Eligible > 1 then
         F.Runner_Up := A.Value_At (F.Ranking, A.Ordinal_At (F.Ranking, 2), Rules.Target.Name);
         F.Lead := Subtract (F.Training (Rules.Target.Name), F.Runner_Up);
      end if;
      if Rules.Axis /= 0 then
         F.Line.Replace_Element (A.Along (Base, F.Winner, Rules.Axis, Rules.Target.Name));
      end if;
      if Rules.Second /= 0 then
         declare
            Fixed : O.Coordinates (1 .. Center'Length - 2);
            Used : Natural := 0;
         begin
            for Axis in Center'Range loop
               if Axis /= Rules.Axis and then Axis /= Rules.Second then
                  Used := Used + 1;
                  Fixed (Used) := Center (Axis);
               end if;
            end loop;
            F.Plane.Replace_Element (A.Slice (Base, Rules.Axis, Rules.Second, Fixed, Rules.Target.Name));
         end;
      end if;
   end Diagnose;

   function Report_ID (Funding : Funding_Mode; Parent, Evidence : O.Digest) return O.Digest is
      Hash : H.Context := H.Initial_Context;
   begin
      Frame (Hash, "market-intraday-parameter-stability-v1");
      Frame (Hash, Funding'Image);
      Frame (Hash, Parent);
      Frame (Hash, Evidence);
      return H.Digest (Hash);
   end Report_ID;

   procedure Frame_Policy (Hash : in out H.Context; Rules : Policy) is
   begin
      Number (Hash, Long_Long_Integer (Rules.K));
      Frame (Hash, Rules.Target.Name'Image);
      Frame (Hash, Rules.Target.Prefer'Image);
      Frame (Hash, Rules.Threshold.Kind'Image);
      case Rules.Threshold.Kind is
         when A.Monetary => Frame (Hash, Trim (Rules.Threshold.Amount'Image));
         when A.Counter => Number (Hash, Rules.Threshold.Number);
         when A.Approximate => Ratio_Field (Hash, Rules.Threshold.Value);
         when A.Absent => null;
      end case;
      Number (Hash, Long_Long_Integer (Rules.Axis));
      Number (Hash, Long_Long_Integer (Rules.Second));
   end Frame_Policy;

   function Build
     (Parent : O.Digest; Funding : Funding_Mode; Count, Instruments : Natural; Rules : Policy; Bounds : Limits;
      Grid_At : not null access function (Index : Positive) return O.Grid;
      Read : not null access function (Index : Positive) return Fold) return Report
   is
      Hash : H.Context := H.Initial_Context;
      Used : Limits := (others => 0);
      Run : Natural := 0;
   begin
      Check (Rules);
      Charge_History (Used, Bounds, Work_Count (Count));
      for Index in 1 .. Count loop
         Charge_Fold (Used, Bounds, Grid_At (Index), Instruments, Rules, 1);
      end loop;
      Frame (Hash, "market-intraday-stability-training-v1");
      Frame_Policy (Hash, Rules);
      Number (Hash, Long_Long_Integer (Count));
      return R : Report do
         R.Parent := Parent;
         R.Funding := Funding;
         R.Rules := Rules;
         R.Used := Used;
         R.Scheduled := Count;
         R.Rows.Reserve_Capacity (Ada.Containers.Count_Type (Count));
         for Index in 1 .. Count loop
            R.Rows.Append (Read (Index));
            declare
               F : Fold renames R.Rows (Index);
               T : Transition;
            begin
               F.Grid_ID := Geometry (F.Ranking);
               F.Raw := O.Count (A.Grid_Of (F.Ranking));
               F.Eligible := A.Count (F.Ranking);
               for Ordinal in 1 .. F.Raw loop
                  F.Executed := F.Executed + Boolean'Pos (A.Status_At (F.Ranking, Ordinal).Executed);
               end loop;
               F.Excluded := F.Raw - F.Executed;
               if F.Selected /= (F.Eligible > 0) then
                  raise Program_Error with "training winner mismatch";
               end if;
               Frame (Hash, F.Grid_ID);
               Frame (Hash, F.Selection_ID);
               if Index > 1 then
                  declare
                     Prior : Fold renames R.Rows (Index - 1);
                  begin
                     T := Edge (Prior.Ranking, F.Ranking, Prior.Grid_ID = F.Grid_ID, Rules.K);
                  end;
                  R.Edges.Append (T);
               end if;
               if F.Selected then
                  Diagnose (F, Rules);
                  Frame (Hash, "selected");
                  Number (Hash, Long_Long_Integer (F.Winner));
                  Frame (Hash, F.Parameter_ID);
                  Frame (Hash, F.Configuration_ID);
                  R.Selected := R.Selected + 1;
                  declare
                     Total : constant Positive :=
                       (if R.Frequency.Contains (F.Parameter_ID) then R.Frequency (F.Parameter_ID) + 1 else 1);
                  begin
                     R.Frequency.Include (F.Parameter_ID, Total);
                     R.Mode_Count := Natural'Max (R.Mode_Count, Total);
                  end;
                  if T.Status /= Gap then
                     R.Adjacent := R.Adjacent + 1;
                     R.Changes := R.Changes + Boolean'Pos (T.Changed);
                  end if;
                  --  A gap transition is never Changed, and Run is zero after it.
                  Run := (if T.Changed then 1 else Run + 1);
                  R.Longest := Natural'Max (R.Longest, Run);
               else
                  Frame (Hash, "no-selection");
                  R.Missing := R.Missing + 1;
                  Run := 0;
               end if;
            end;
         end loop;
         R.Distinct := Natural (R.Frequency.Length);
         if R.Adjacent > 0 then
            R.Change_Rate := (True, Real (R.Changes) / Real (R.Adjacent));
         end if;
         R.Evidence_ID := H.Digest (Hash);
         R.ID := Report_ID (Funding, Parent, R.Evidence_ID);
      end return;
   end Build;
end Market.Validation.Intraday.Stability_Builder;
