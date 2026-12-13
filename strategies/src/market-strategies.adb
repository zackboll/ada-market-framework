--  SPDX-License-Identifier: Apache-2.0

package body Market.Strategies is
   procedure Check (Decisions : Decision_Set) is
   begin
      if Decisions.Fault /= None then
         raise Invalid_Decision with Decision_Fault'Image (Decisions.Fault);
      end if;
   end Check;

   procedure Set_Target
     (Decisions : in out Decision_Set; Slot : Integer; Key : Storage.Series;
      Target : Quantity)
   is
      use type Replay.Phase;
      use type Storage.Series;
      Batch : Replay.Batch renames Decisions.Input.all;
      Info  : constant Replay.Release := Replay.Information (Batch);
   begin
      Check (Decisions);
      if not Info.Occurred then
         Decisions.Fault := No_Release;
      elsif Info.Stage = Replay.Warm_Up then
         Decisions.Fault := Warm_Up_Target;
      elsif Slot not in 1 .. Replay.Series_Count (Batch) then
         Decisions.Fault := Unknown_Slot;
      elsif Key /= Replay.Key_At (Batch, Slot) then
         Decisions.Fault := Key_Mismatch;
      elsif not Replay.Available (Batch, Slot) then
         Decisions.Fault := Missing_Observation;
      elsif Target < 0.0 then
         Decisions.Fault := Negative_Target;
      elsif Target > Decisions.Ceiling then
         Decisions.Fault := Above_Ceiling;
      elsif Decisions.Items (Slot).Present then
         Decisions.Fault := Duplicate_Target;
      elsif Decisions.Count = Max_Intentions then
         Decisions.Fault := Too_Many_Targets;
      else
         Decisions.Items (Slot) := (True, Target);
         Decisions.Count := Decisions.Count + 1;
      end if;
      Check (Decisions);
   end Set_Target;
end Market.Strategies;
