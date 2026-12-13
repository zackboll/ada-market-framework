--  SPDX-License-Identifier: Apache-2.0

with Ada.Real_Time;
with Research_Config;
with Research_Results;

package Research_Jobs is
   --  One protected handoff, one worker, no queue. Result access and retirement
   --  are serialized by the HTTP reactor; close only after the reactor joins.
   type Settings_Access is access Research_Config.Configuration;
   type State is (Idle, Accepted, Capturing, Simulating, Finalizing, Completed, Failed);
   type Failure is (None, Capture_Failed, Incomplete_Replay, Simulation_Failed, Finalization_Failed);
   type Revision is range 0 .. 2 ** 63 - 1;
   type Timings is array (Research_Results.Phase) of Ada.Real_Time.Time_Span;
   type Status is record
      Current : State := Idle;
      Number : Revision := 0;
      Diagnostic : Failure := None;
      Data : Research_Results.Result_Access;
      Elapsed : Timings := (others => Ada.Real_Time.Time_Span_Zero);
   end record;

   protected type Slot is
      function Inspect return Status;
      procedure Admit (Expected : Revision; Settings : in out Settings_Access; Ok : out Boolean);
      entry Take (Settings : out Settings_Access);
      procedure Advance (Current : Research_Results.Phase);
      procedure Publish (Data : Research_Results.Result_Access; Diagnostic : Failure; Elapsed : Timings);
      procedure Acknowledge (Expected : Revision; Data : out Research_Results.Result_Access; Ok : out Boolean);
      procedure Close;
   private
      Snapshot : Status;
      Pending : Settings_Access;
      Closing : Boolean := False;
   end Slot;

   procedure Free_Settings (Settings : in out Settings_Access);
end Research_Jobs;