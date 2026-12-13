--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Money;
with Market.Bars;

package body Optimization_Allocation is
   package O renames Market.Optimization;
   package BT renames Market.Backtest;
   package P renames BT.Portfolios;
   package Z renames BT.Sizing;
   package A renames BT.Allocation;
   package R renames Market.Replay;
   package S renames Market.Strategies;
   package I renames Market.Indicators;
   package SMA renames I.SMA;
   use type I.Value, R.Phase;

   function Shape (Values : Axes) return O.Extents is
     ([Values.Fast_Count, Values.Slow_Count, Values.Allocation_Count, Values.Reserve_Count]);

   function Field (Values : Axes; Axis : Positive; Index : Natural) return String is
     (case Axis is
        when 1 => (if Index = 0 then "fast" else Values.Fast (Index)'Image),
        when 2 => (if Index = 0 then "slow" else Values.Slow (Index)'Image),
        when 3 => (if Index = 0 then "allocation-bps" else Values.Allocation (Index)'Image),
        when 4 => (if Index = 0 then "cash-reserve-bps" else Values.Reserve (Index)'Image),
        when others => raise Program_Error);

   function Build (Values : Axes; At_Index : O.Coordinates) return Parameters is
     (Values.Fast (At_Index (1)), Values.Slow (At_Index (2)), Values.Allocation (At_Index (3)),
      Values.Reserve (At_Index (4)), Values.Individual, Values.Aggregate);

   function Canonical (Item : Parameters) return String is
     ("fast" & Item.Fast'Image & "; slow" & Item.Slow'Image & "; allocation-bps" & Item.Allocation'Image &
      "; reserve-bps" & Item.Reserve'Image & "; individual-bps" & Item.Individual'Image &
      "; aggregate-bps" & Item.Aggregate'Image);

   function Valid (Item : Parameters; Settings : P.Configuration) return Boolean is
      pragma Unreferenced (Settings);
   begin
      return Item.Fast < Item.Slow;
   end Valid;

   procedure Configure (Self : in out Instance; Item : Parameters; Settings : P.Configuration) is
   begin
      Self.Params := Item;
      Self.Limits := (Item.Individual, Item.Aggregate, Item.Reserve, Settings.Ceiling,
                      Settings.Commission, Settings.Slippage);
   end Configure;

   overriding procedure Start (Self : in out Instance) is
   begin
      for Slot in Self.Fast'Range loop
         SMA.Initialize (Self.Fast (Slot), Self.Params.Fast);
         SMA.Initialize (Self.Slow (Slot), Self.Params.Slow);
      end loop;
   end Start;

   overriding procedure On_Account_Release
     (Self : in out Instance; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set)
   is
      Requests : A.Request_List (1 .. R.Series_Count (Batch));
      Last : Natural := 0;
      Equity : constant BT.Money.Amount := P.Balances_Of (Account).Equity;
   begin
      for Slot in Requests'Range loop
         if R.Available (Batch, Slot) then
            declare
               Bar : constant Market.Bars.Bar := R.Observation (Batch, Slot);
               Fast, Slow : I.Sample;
            begin
               SMA.Update (Self.Fast (Slot), Bar);
               SMA.Update (Self.Slow (Slot), Bar);
               Fast := SMA.Current (Self.Fast (Slot));
               Slow := SMA.Current (Self.Slow (Slot));
               if R.Information (Batch).Stage = R.Evaluation and then Fast.Ready and then Slow.Ready then
                  Last := Last + 1;
                  Requests (Last) := (Slot, R.Key_At (Batch, Slot),
                    (if Fast.Amount > Slow.Amount then
                        Z.Percent_Of_Equity (Equity, Self.Params.Allocation, Market.Bars.Close_Price (Bar))
                     else 0.0), Slot);
               end if;
            end;
         end if;
      end loop;
      if Last > 0 then
         declare
            Plan : constant A.Allocation_Plan := A.Plan (Account, Batch, Self.Limits, Requests (1 .. Last));
         begin
            for Slot in 1 .. R.Series_Count (Batch) loop
               declare
                  Row : constant A.Allocation_Row := A.Allocation_At (Plan, Slot);
               begin
                  if Row.Publish.Present then
                     S.Set_Target (Decisions, Slot, R.Key_At (Batch, Slot), Row.Publish.Shares);
                  end if;
               end;
            end loop;
         end;
      end if;
   end On_Account_Release;

   overriding procedure Finish (Self : in out Instance; Outcome : S.Run_Outcome) is null;

   function Run
     (Values : Axes; Source : Sweep.Provenance; Limits : O.Budget;
      Input : not null access constant R.Snapshot; Schedule : BT.Execution_Schedule;
       Settings : P.Configuration; Measure : Boolean := False;
       Execution : O.Execution_Policy := O.Sequential) return Sweep.Experiment
   is
      function Create (Item : Parameters; Finance : P.Configuration) return P.Account_Strategy'Class is
      begin
         return Self : Instance do
            Configure (Self, Item, Finance);
         end return;
      end Create;
   begin
       return Sweep.Run_Account (Values, Source, Limits, Input, Schedule, Settings, Create'Access, Execution, Measure);
   end Run;
end Optimization_Allocation;