--  SPDX-License-Identifier: Apache-2.0

package body Market.Reference.Intraday.Buy_Hold is
   package R renames Market.Replay.Intraday;
   use type Market.Replay.Phase;

   procedure Configure (Self : in out Instance; Settings : Parameters) is
   begin
      Self.Settings := Settings;
      Self.Configured := True;
   end Configure;

   overriding procedure Start (Self : in out Instance) is
   begin
      if not Self.Configured then
         raise Market.Strategies.Invalid_Decision with "reference_not_configured";
      end if;
      Self.Proposed := (others => False);
   end Start;

   overriding procedure On_Release
     (Self : in out Instance; Batch : Market.Replay.Intraday.Batch;
      Decisions : in out Market.Strategies.Intraday.Decision_Set)
   is
   begin
      if R.Information (Batch).Stage = Market.Replay.Evaluation then
         for Slot in 1 .. R.Series_Count (Batch) loop
            if R.Available (Batch, Slot) and then not Self.Proposed (Slot) then
               Market.Strategies.Intraday.Set_Target
                 (Decisions, Slot, R.Key_At (Batch, Slot), Self.Settings.Long_Target);
               Self.Proposed (Slot) := True;
            end if;
         end loop;
      end if;
   end On_Release;

   overriding procedure Finish (Self : in out Instance; Outcome : Market.Strategies.Run_Outcome) is
      pragma Unreferenced (Self, Outcome);
   begin
      null;
   end Finish;
end Market.Reference.Intraday.Buy_Hold;
