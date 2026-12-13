--  SPDX-License-Identifier: Apache-2.0

package body Market.Reference.RSI is
   procedure Configure (Self : in out Instance; Settings : Parameters) is
      use type Market.Indicators.Value;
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
      Self.Long_Regime := (others => False);
      for State of Self.History loop
         Indicator.Initialize (State, Self.Settings.Period);
      end loop;
   end Start;

   overriding procedure On_Release
     (Self : in out Instance; Batch : Market.Replay.Batch; Decisions : in out Market.Strategies.Decision_Set)
   is
      use type Market.Replay.Phase;
      use type Market.Indicators.Value;
   begin
      for Slot in 1 .. Market.Replay.Series_Count (Batch) loop
         if Market.Replay.Available (Batch, Slot) then
            Indicator.Update (Self.History (Slot), Market.Replay.Observation (Batch, Slot));
            if Market.Replay.Information (Batch).Stage = Market.Replay.Evaluation then
               declare
                  Reading : constant Market.Indicators.Sample := Indicator.Current (Self.History (Slot));
               begin
                  if Reading.Ready and then
                    (Reading.Amount <= Self.Settings.Entry_Level or else Reading.Amount >= Self.Settings.Exit_Level)
                  then
                     Self.Long_Regime (Slot) := Reading.Amount <= Self.Settings.Entry_Level;
                     Market.Strategies.Set_Target (Decisions, Slot, Market.Replay.Key_At (Batch, Slot),
                                   (if Self.Long_Regime (Slot) then Self.Settings.Long_Target else 0.0));
                  end if;
               end;
            end if;
         end if;
      end loop;
   end On_Release;

   overriding procedure Finish (Self : in out Instance; Outcome : Market.Strategies.Run_Outcome) is
      pragma Unreferenced (Self, Outcome);
   begin
      null;
   end Finish;
end Market.Reference.RSI;
