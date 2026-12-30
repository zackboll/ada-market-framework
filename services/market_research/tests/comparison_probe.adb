--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Text_IO; use Ada.Text_IO;
with Research_Config.Minute; use Research_Config.Minute;
with Research_Jobs;
with Research_Results.Minute; use Research_Results.Minute;

--  Test-only. Runs the production worker function once for each browser
--  selection and prints, per run, the passive portfolios that it started,
--  the phases that it entered and the retained bytes of its comparison
--  (0 without one). Usage: comparison_probe CONFIG JSON...
procedure Comparison_Probe is
   Approved : constant Configuration := Read_Private (Argument (1));
   Calendar : constant MC.Schedule := Read_Calendar (Research_Config.U.To_String (Approved.Calendar_Path));

   procedure Phase (Current : Research_Jobs.Phase) is
   begin
      Put (Current'Image & " ");
   end Phase;
begin
   for I in 2 .. Argument_Count loop
      declare
         Before : constant Long_Long_Integer := MB.Portfolio_Starts;
         Item : Result_Access := Execute (Select_Scope (Approved, Calendar, Argument (I)), Calendar, Phase'Access);
         Bytes : constant Long_Long_Integer :=
           (if Item.Comparison = null then 0 else MB.Retained_Bytes (Item.Comparison.all));
      begin
         Free (Item);
         Put_Line (Long_Long_Integer'Image (MB.Portfolio_Starts - Before) & Bytes'Image);
      end;
   end loop;
end Comparison_Probe;
