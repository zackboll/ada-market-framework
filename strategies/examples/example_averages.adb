--  SPDX-License-Identifier: Apache-2.0

package body Example_Averages is
   procedure Configure (Self : in out Instance; Settings : Parameters) is
   begin
      if Settings.Fast >= Settings.Slow then
         raise Market.Indicators.Invalid_Parameter with "expected_fast_before_slow";
      end if;
      Self.Settings := Settings;
      Self.Configured := True;
   end Configure;

   overriding procedure Start (Self : in out Instance) is
   begin
      if not Self.Configured then
         raise Market.Indicators.Not_Initialized;
      end if;
      for Slot in Self.Fast'Range loop
         SMA.Initialize (Self.Fast (Slot), Self.Settings.Fast);
         SMA.Initialize (Self.Slow (Slot), Self.Settings.Slow);
      end loop;
   end Start;

   overriding procedure On_Release
     (Self : in out Instance; Batch : R.Batch; Decisions : in out S.Decision_Set)
   is
      use type Market.Indicators.Value;
      use type R.Phase;
      Count : constant Natural := R.Series_Count (Batch);
   begin
      --  Update all available streams before looking at any readings. A
      --  cross-series rule can now inspect the same complete release.
      for Slot in 1 .. Count loop
         if R.Available (Batch, Slot) then
            SMA.Update (Self.Fast (Slot), R.Observation (Batch, Slot));
            SMA.Update (Self.Slow (Slot), R.Observation (Batch, Slot));
         end if;
      end loop;
      if R.Information (Batch).Stage = R.Warm_Up then
         return;
      end if;
      for Index in 1 .. Count loop
         declare
            Slot : constant Positive :=
              (if Self.Settings.Reverse_Proposals then Count + 1 - Index else Index);
            Fast : constant Market.Indicators.Sample := SMA.Current (Self.Fast (Slot));
            Slow : constant Market.Indicators.Sample := SMA.Current (Self.Slow (Slot));
         begin
            if R.Available (Batch, Slot) and then Fast.Ready and then Slow.Ready then
               S.Set_Target (Decisions, Slot, R.Key_At (Batch, Slot),
                             (if Fast.Amount > Slow.Amount then Self.Settings.Long_Target
                              else 0.0));
            end if;
         end;
      end loop;
   end On_Release;

   overriding procedure Finish (Self : in out Instance; Outcome : S.Run_Outcome) is
      pragma Unreferenced (Self, Outcome);
   begin
      null; --  Owned indicator state is managed by Ada and reset in Start.
   end Finish;
end Example_Averages;
