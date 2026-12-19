--  SPDX-License-Identifier: Apache-2.0

package body Market.Optimization.Intraday_Analysis.From_Sweeps is
   --  Outcome_At copies one row's summaries without copying its typed
   --  parameters, so no caller-defined Adjust or Finalize runs here.
   function Capture (Item : Sweep.Experiment) return Summary_Set is
      function Row_At (Ordinal : Positive) return Summary is
         Row : constant Sweep.Outcome := Sweep.Outcome_At (Item, Ordinal);
      begin
         return (if Row.Executed then (True, Row.Report, Row.Performance) else (Executed => False));
      end Row_At;

      function Field_At (Axis : Positive; Index : Natural) return String is
        (Sweep.Axis_Field_At (Item, Axis, Index));

      Origin : constant Provenance :=
        (Result_ID => Sweep.Result_ID (Item), Definition_ID => Sweep.Definition_ID (Item),
         Replay_ID => Sweep.Replay_ID (Item), Sessions_Per_Year => Natural (Sweep.Frequency_Of (Item)));
   begin
      return Data : Summary_Set := Import (Sweep.Grid_Of (Item), Origin, Row_At'Access, Field_At'Access) do
         Data.Parameters.Reserve_Capacity (Data.Rows.Length);
         Data.Configurations.Reserve_Capacity (Data.Rows.Length);
         for Ordinal in 1 .. Sweep.Count (Item) loop
            Data.Parameters.Append (Sweep.Parameter_At (Item, Ordinal));
            Data.Configurations.Append (Sweep.Configuration_At (Item, Ordinal));
         end loop;
      end return;
   end Capture;
end Market.Optimization.Intraday_Analysis.From_Sweeps;
