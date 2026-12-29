--  SPDX-License-Identifier: Apache-2.0

with Ada.Unchecked_Deallocation;

package body Research_Jobs.Slots is
   procedure Dispose is new Ada.Unchecked_Deallocation (Slots.Settings, Settings_Access);
   procedure Free_Settings (Settings : in out Settings_Access) is
   begin
      Dispose (Settings);
   end Free_Settings;

   protected body Slot is
      function Inspect return Status is (Snapshot);

      procedure Admit (Expected : Revision; Settings : in out Settings_Access; Ok : out Boolean) is
      begin
         Ok := not Closing and then Snapshot.Current = Idle and then Snapshot.Number = Expected
           and then Snapshot.Number < Revision'Last;
         if Ok then
            Snapshot := (Accepted, Snapshot.Number + 1, None, null, others => <>);
            Pending := Settings;
            Settings := null;
         end if;
      end Admit;

      entry Take (Settings : out Settings_Access) when Closing or else Pending /= null is
      begin
         --  Even on shutdown, finish the one already accepted request.
         Settings := Pending;
         Pending := null;
      end Take;

      procedure Advance (Current : Phase) is
      begin
         Snapshot.Current := (case Current is when Research_Jobs.Capturing => Capturing,
                               when Research_Jobs.Simulating => Simulating,
                               when Research_Jobs.Comparing => Comparing,
                               when Research_Jobs.Hashing | Research_Jobs.Projecting => Finalizing);
      end Advance;

      procedure Publish (Data : Result_Access; Diagnostic : Failure; Elapsed : Timings) is
      begin
         Snapshot.Data := Data;
         Snapshot.Diagnostic := Diagnostic;
         Snapshot.Elapsed := Elapsed;
         Snapshot.Current := (if Diagnostic = None then Completed else Failed);
      end Publish;

      procedure Acknowledge (Expected : Revision; Data : out Result_Access; Ok : out Boolean) is
      begin
         Ok := Expected = Snapshot.Number and then Snapshot.Current in Completed | Failed;
         Data := null;
         if Ok then
            Data := Snapshot.Data;
            Snapshot := (Idle, Snapshot.Number, None, null, others => <>);
         end if;
      end Acknowledge;

      procedure Close is
      begin
         Closing := True;
      end Close;
   end Slot;
end Research_Jobs.Slots;