--  SPDX-License-Identifier: Apache-2.0

package body Market.Reference.Intraday.Dual_SMA is
   package R renames Market.Replay.Intraday;
   use type Market.Replay.Phase, Market.Indicators.Value;

   procedure Configure (Self : in out Instance; Settings : Parameters) is
   begin
      if Settings.Fast >= Settings.Slow then
         raise Market.Indicators.Invalid_Parameter;
      end if;
      Self.Settings := Settings;
      Self.Configured := True;
   end Configure;

   overriding procedure Start (Self : in out Instance) is
   begin
      if not Self.Configured then
         raise Market.Strategies.Invalid_Decision with "reference_not_configured";
      end if;
      for Slot in Self.Fast'Range loop
         Indicator.Initialize (Self.Fast (Slot), Self.Settings.Fast);
         Indicator.Initialize (Self.Slow (Slot), Self.Settings.Slow);
      end loop;
   end Start;

   overriding procedure On_Release
     (Self : in out Instance; Batch : Market.Replay.Intraday.Batch;
      Decisions : in out Market.Strategies.Intraday.Decision_Set)
   is
   begin
      for Slot in 1 .. R.Series_Count (Batch) loop
         if R.Available (Batch, Slot) then
            Indicator.Update (Self.Fast (Slot), R.Observation (Batch, Slot));
            Indicator.Update (Self.Slow (Slot), R.Observation (Batch, Slot));
         end if;
      end loop;
      if R.Information (Batch).Stage = Market.Replay.Evaluation then
         for Slot in 1 .. R.Series_Count (Batch) loop
            if R.Available (Batch, Slot) then
               declare
                  Fast : constant Market.Indicators.Sample := Indicator.Current (Self.Fast (Slot));
                  Slow : constant Market.Indicators.Sample := Indicator.Current (Self.Slow (Slot));
               begin
                  if Fast.Ready and then Slow.Ready then
                     Market.Strategies.Intraday.Set_Target
                       (Decisions, Slot, R.Key_At (Batch, Slot),
                        (if Fast.Amount > Slow.Amount then Self.Settings.Long_Target else 0.0));
                  end if;
               end;
            end if;
         end loop;
      end if;
   end On_Release;

   overriding procedure Finish (Self : in out Instance; Outcome : Market.Strategies.Run_Outcome) is
      pragma Unreferenced (Self, Outcome);
   begin
      null;
   end Finish;
end Market.Reference.Intraday.Dual_SMA;
