--  SPDX-License-Identifier: Apache-2.0

package body Market.Reference.Intraday.RSI is
   package R renames Market.Replay.Intraday;
   use type Market.Replay.Phase, Market.Indicators.Value;

   procedure Configure (Self : in out Instance; Settings : Parameters) is
   begin
      if not (Settings.Entry_Level >= 0.0 and then Settings.Exit_Level <= 100.0
              and then Settings.Entry_Level < Settings.Exit_Level)
      then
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
      for State of Self.History loop
         Indicator.Initialize (State, Self.Settings.Period);
      end loop;
   end Start;

   overriding procedure On_Release
     (Self : in out Instance; Batch : Market.Replay.Intraday.Batch;
      Decisions : in out Market.Strategies.Intraday.Decision_Set)
   is
   begin
      for Slot in 1 .. R.Series_Count (Batch) loop
         if R.Available (Batch, Slot) then
            Indicator.Update (Self.History (Slot), R.Observation (Batch, Slot));
         end if;
      end loop;
      if R.Information (Batch).Stage = Market.Replay.Evaluation then
         for Slot in 1 .. R.Series_Count (Batch) loop
            if R.Available (Batch, Slot) then
               declare
                  Reading : constant Market.Indicators.Sample := Indicator.Current (Self.History (Slot));
               begin
                  if Reading.Ready and then
                    (Reading.Amount <= Self.Settings.Entry_Level or else Reading.Amount >= Self.Settings.Exit_Level)
                  then
                     Market.Strategies.Intraday.Set_Target
                       (Decisions, Slot, R.Key_At (Batch, Slot),
                        (if Reading.Amount <= Self.Settings.Entry_Level then Self.Settings.Long_Target else 0.0));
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
end Market.Reference.Intraday.RSI;
