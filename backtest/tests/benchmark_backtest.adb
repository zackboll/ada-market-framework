--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Real_Time;
with Ada.Text_IO;
with Market.Backtest;
with Market.Strategies.Runner;
with Replay_Test_Data;

procedure Benchmark_Backtest is
   package D renames Replay_Test_Data;
   package R renames D.R;
   package S renames Market.Strategies;
   package BT renames Market.Backtest;
   package Runner renames S.Runner;
   use Ada.Real_Time;
   use type S.Run_Outcome;

   Keys : constant Positive := Positive'Value (Ada.Command_Line.Argument (1));
   Days : constant Positive := Positive'Value (Ada.Command_Line.Argument (2));
   Mode : constant String := Ada.Command_Line.Argument (3);
   Calendar : constant D.C.Session_Calendar := D.Schedule (Days);
   Schedule : BT.Execution_Schedule (1 .. Days);
   Input : aliased R.Snapshot;

   type Probe is limited new S.Strategy with record
      Batches : Natural := 0;
      Started, Finished : Time;
   end record;
   overriding procedure Start (Self : in out Probe);
   overriding procedure On_Release (Self : in out Probe; Batch : R.Batch; Decisions : in out S.Decision_Set);
   overriding procedure Finish (Self : in out Probe; Outcome : S.Run_Outcome);

   overriding procedure Start (Self : in out Probe) is
   begin
      Self.Started := Clock;
      Self.Batches := 0;
   end Start;

   overriding procedure On_Release (Self : in out Probe; Batch : R.Batch; Decisions : in out S.Decision_Set) is
   begin
      Self.Batches := Self.Batches + 1;
      for Slot in 1 .. R.Series_Count (Batch) loop
         S.Set_Target (Decisions, Slot, R.Key_At (Batch, Slot),
                       (if Mode /= "flat" and then Self.Batches mod 2 = 1 then 100.12345678 else 0.0));
      end loop;
   end On_Release;

   overriding procedure Finish (Self : in out Probe; Outcome : S.Run_Outcome) is
   begin
      pragma Assert (Outcome = S.Completed and Self.Batches = Days);
      Self.Finished := Clock;
   end Finish;

   procedure Consume (Batch : Runner.Decision_Batch) is
   begin
      pragma Assert (Runner.Intention_Count (Batch) = Keys);
   end Consume;

   Self : Probe;
   Bytes : Natural := 0;
   procedure Count (Chunk : String) is
   begin
      Bytes := Bytes + Chunk'Length;
   end Count;

   procedure Report (Label : String; From : Time) is
   begin
      Ada.Text_IO.Put_Line (Label & " seconds=" & To_Duration (Clock - From)'Image);
   end Report;

   Started : Time := Clock;
begin
   for I in Schedule'Range loop
      declare
         Day : constant D.C.Date := D.C.Session_At (Calendar, I).Day;
      begin
         Schedule (I) := (Day, Day & "T14:30:00Z");
      end;
   end loop;
   Report ("opening schedule construction", Started);
   Started := Clock;
   D.Generate (Input, D.Settings (Calendar), Calendar, D.Keys (Keys));
   Report ("snapshot admission", Started);
   if Mode = "runner" then
      declare
         Cursor : R.Session := R.Initialize (Input'Access);
      begin
         Started := Clock;
         declare
            Digest : constant String := R.Digest (Input);
         begin
            pragma Assert (Digest'Length = 64);
            Report ("replay digest", Started);
         end;
         Started := Clock;
         Runner.Run (Self, Cursor, 100.12345678, Consume'Access);
         Report ("runner with validated decisions", Started);
      end;
   else
      Started := Clock;
      declare
         Run : constant BT.Result := BT.Run (Input'Access, Self, Schedule, 100.12345678, BT.Next_Session_Open);
         Fills : constant Natural := BT.Event_Count (Run);
      begin
         Ada.Text_IO.Put_Line ("backtest validation, allocation and replay digest seconds=" &
                               To_Duration (Self.Started - Started)'Image);
         Ada.Text_IO.Put_Line ("runner and reconciliation (including any fill recording) seconds=" &
                               To_Duration (Self.Finished - Self.Started)'Image);
         pragma Assert (Fills = (if Mode = "flat" then 0 else Keys * (Days - 1)));
         Started := Clock;
         BT.Write_Trace (Run, Count'Access);
         Report ("trace encoding (counting sink)", Started);
         Ada.Text_IO.Put_Line ("fills=" & Fills'Image & " trace bytes=" & Bytes'Image);
      end;
   end if;
end Benchmark_Backtest;