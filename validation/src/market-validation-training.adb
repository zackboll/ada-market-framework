--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Fixed;
with Market.Backtest.Performance;
with Market.Optimization.Analysis.From_Sweeps;

package body Market.Validation.Training is
   package O renames Optimization;
   package A renames O.Analysis;
   package H renames GNAT.SHA256;
   use type Backtest.Performance.Ratio;

   function Trim (Value : String) return String is
     (Ada.Strings.Fixed.Trim (Value, Ada.Strings.Left));

   procedure Frame (Hash : in out H.Context; Value : String) is
   begin
      H.Update (Hash, Trim (Value'Length'Image) & ":" & Value);
   end Frame;

   procedure Number (Hash : in out H.Context; Value : Long_Long_Integer) is
   begin
      Frame (Hash, Trim (Value'Image));
   end Number;

   --  Preserve every machine digit, unlike an ordinary floating-point Image.
   --  Inputs have already been checked finite by optimization analysis.
   procedure Ratio_Field (Hash : in out H.Context; Value : Backtest.Performance.Ratio) is
      subtype Ratio is Backtest.Performance.Ratio;
      Radix : constant := Ratio'Machine_Radix;
      Fraction : Ratio := abs Ratio'Fraction (Value);
      Digits_Text : String (1 .. Ratio'Machine_Mantissa);
   begin
      if Value = 0.0 then
         Frame (Hash, "zero");
         return;
      end if;
      Frame (Hash, (if Value < 0.0 then "negative" else "positive"));
      Number (Hash, Radix);
      Number (Hash, Long_Long_Integer (Ratio'Exponent (Value)));
      for Ch of Digits_Text loop
         Fraction := Fraction * Ratio (Radix);
         declare
            Digit : constant Integer := Integer (Ratio'Floor (Fraction));
         begin
            Ch := Character'Val (Digit);
            Fraction := Fraction - Ratio (Digit);
         end;
      end loop;
      Frame (Hash, Digits_Text);
   end Ratio_Field;

   procedure Metric_Field (Hash : in out H.Context; Metric : A.Metric_Value) is
   begin
      Frame (Hash, Metric.Kind'Image);
      case Metric.Kind is
         when A.Absent => null;
         when A.Monetary => Frame (Hash, Trim (Metric.Amount'Image));
         when A.Counter => Number (Hash, Metric.Number);
         when A.Approximate => Ratio_Field (Hash, Metric.Ratio);
      end case;
   end Metric_Field;

   procedure Boundary_Field (Hash : in out H.Context; Item : Windows.Boundary) is
   begin
      Number (Hash, Long_Long_Integer (Item.Sequence));
      Frame (Hash, Item.Session.Day);
      Frame (Hash, Item.Session.Label_UTC);
      Frame (Hash, Item.Session.Eligible_UTC);
   end Boundary_Field;

   function Policy_Hash (Filters : A.Filters; Objectives : A.Objectives) return H.Context is
      Hash : H.Context := H.Initial_Context;
      --  Ranking an empty set applies a real ranking's checks, so an invalid
      --  filter or objective is rejected here, before any training runs.
      Empty : A.Summary_Set;
      Checked : constant A.Selection := A.Rank (A.Evaluate (Empty, Filters), Objectives);
      pragma Unreferenced (Checked);
   begin
      for Name in A.Metric_Name loop
         Frame (Hash, Name'Image);
         Frame (Hash, (case Filters (Name).Bound.Kind is
                         when A.Absent => "DISABLED", when others => Filters (Name).Prefer'Image));
         Metric_Field (Hash, Filters (Name).Bound);
      end loop;
      Number (Hash, Long_Long_Integer (Objectives'Length));
      for Objective of Objectives loop
         Frame (Hash, Objective.Name'Image);
         Frame (Hash, Objective.Prefer'Image);
      end loop;
      return Hash;
   end Policy_Hash;

   package body Selection is
      package Capture is new A.From_Sweeps (Sweep);

      function Rank
        (Experiment : Sweep.Experiment; Filters : A.Filters; Objectives : A.Objectives; Raw : Natural)
         return A.Selection is
      begin
         --  Preflight charged Raw candidates and the evidence records one
         --  decision per ordinal 1 .. Raw. A different count means the sweep's
         --  Shape callback is not stable, and the charges no longer hold.
         if Sweep.Count (Experiment) /= Raw then
            raise Sweep.Invalid_Definition with "validation_shape_changed";
         end if;
         return A.Rank (A.Evaluate (Capture.Capture (Experiment), Filters), Objectives);
      end Rank;

      function Evidence
        (Experiment : Sweep.Experiment; Ranking : A.Selection; Window : Windows.Fold; Policy : O.Digest) return O.Digest
      is
         Selection : H.Context := H.Initial_Context;
      begin
         --  The evidence commits to the training window (never the testing
         --  boundaries), the sweep result, the policy, every candidate's status
         --  and metric values, and the ranked order: any change in what could
         --  have been chosen changes the fold identity, even with the same
         --  winner. The fields, their order and spelling are
         --  market-validation-selection-v1; a change needs a new label.
         Frame (Selection, "market-validation-selection-v1");
         Boundary_Field (Selection, Window.Training.First);
         Boundary_Field (Selection, Window.Training.Last);
         Frame (Selection, Sweep.Result_ID (Experiment));
         Frame (Selection, Policy);
         for Ordinal in 1 .. Sweep.Count (Experiment) loop
            declare
               Status : constant A.Decision := A.Status_At (Ranking, Ordinal);
            begin
               Frame (Selection, Status.Executed'Image);
               for Name in A.Metric_Name loop
                  Frame (Selection, Status.Rejected (Name)'Image);
                  Frame (Selection, Status.Missing_Filter (Name)'Image);
                  Frame (Selection, Status.Missing_Objective (Name)'Image);
                  Metric_Field (Selection, A.Value_At (Ranking, Ordinal, Name));
               end loop;
            end;
         end loop;
         Number (Selection, Long_Long_Integer (A.Count (Ranking)));
         for Index in 1 .. A.Count (Ranking) loop
            Number (Selection, Long_Long_Integer (A.Ordinal_At (Ranking, Index)));
         end loop;
         return H.Digest (Selection);
      end Evidence;
   end Selection;

end Market.Validation.Training;
