--  SPDX-License-Identifier: Apache-2.0

package body Market.Optimization.Analysis.From_Sweeps is
   function Capture (Item : Sweep.Experiment) return Summary_Set is
      function Row_At (Ordinal : Positive) return Summary is
         Row : constant Sweep.Outcome := Sweep.Outcome_At (Item, Ordinal);
      begin
         return (if Row.Executed then (True, Row.Report) else (Executed => False));
      end Row_At;

      function Field_At (Axis : Positive; Index : Natural) return String is
        (Sweep.Axis_Field_At (Item, Axis, Index));
   begin
      return Data : Summary_Set := Import
        (Sweep.Grid_Of (Item), Sweep.Result_ID (Item), Row_At'Access, Field_At'Access)
      do
         for I in 1 .. Sweep.Count (Item) loop
            Data.Parameters.Append (Sweep.Parameter_At (Item, I));
         end loop;
      end return;
   end Capture;
end Market.Optimization.Analysis.From_Sweeps;
