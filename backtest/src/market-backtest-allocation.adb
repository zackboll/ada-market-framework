--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Planning;

package body Market.Backtest.Allocation is
   use type Bars.Price, Money.Amount, Replay.Release, Replay.Phase, Storage.Series, Strategies.Quantity;
   package Core renames Planning;

   function View (Target : Target_Intent) return Target_View is
     (if Target.Present then (True, Target.Target) else (Present => False));

   function Inputs (Account : Portfolios.Account_Snapshot) return Core.Holdings is
   begin
      return Data : Core.Holdings (1 .. Portfolios.Instrument_Count (Account)) do
         for Slot in Data'Range loop
            declare
               P : constant Portfolios.Position := Portfolios.Position_At (Account, Slot);
            begin
               Data (Slot) := (P.Shares, P.Market_Value, (if P.Mark.Present then P.Mark.Price else 0.0),
                               P.Mark.Present and then P.Mark.Stale, P.Mark.Present and then not P.Mark.Stale,
                               View (P.Desired), View (P.Unresolved));
            end;
         end loop;
      end return;
   end Inputs;

   function With_Provenance (Account : Portfolios.Account_Snapshot; Data : Core.Calculation) return Assessment is
   begin
      return Item : Assessment (Data.Count) do
         Item.Portfolio := Data.Portfolio;
         for Slot in Item.Positions'Range loop
            declare
               R : Core.Risk_Data renames Data.Positions (Slot);
            begin
               Item.Positions (Slot) :=
                 (R.Held, R.Market_Value, R.Weight, Portfolios.Position_At (Account, Slot).Mark, R.Quality,
                  R.Desired, R.Pending_Buy, R.Held_Exposure, R.Committed_Exposure, R.Pending_Cost,
                  R.Pending_Cost_Known, R.Individual_Breach, R.Committed_Breach, R.Share_Breach, R.Committed_Share_Breach);
            end;
         end loop;
      end return;
   end With_Provenance;

   function Assess (Account : Portfolios.Account_Snapshot; Settings : Configuration) return Assessment is
      Data : Core.Calculation (Portfolios.Instrument_Count (Account));
   begin
      Core.Assess (Data, Portfolios.Balances_Of (Account), Portfolios.Target_Ceiling (Account), Inputs (Account), Settings);
      return With_Provenance (Account, Data);
   end Assess;

   function Plan
     (Account : Portfolios.Account_Snapshot; Batch : Replay.Batch;
      Settings : Configuration; Requests : Request_List) return Allocation_Plan
   is
      Count : constant Slot_Number := Portfolios.Instrument_Count (Account);
      Info : constant Replay.Release := Portfolios.Information (Account);
      Data : Core.Calculation (Count);
      function Key_At (Slot : Positive) return Storage.Series is (Replay.Key_At (Batch, Slot));
   begin
      if Replay.Information (Batch) /= Info or else Replay.Series_Count (Batch) /= Count then
         raise Invalid_Request with "allocation_release_mismatch";
      end if;
      for Slot in 1 .. Count loop
         declare
            Pos : constant Portfolios.Position := Portfolios.Position_At (Account, Slot);
            Has_Bar : constant Boolean := Replay.Available (Batch, Slot);
         begin
            if Pos.Key /= Replay.Key_At (Batch, Slot) or else Has_Bar /= (Pos.Mark.Present and then not Pos.Mark.Stale)
              or else (Has_Bar and then (Pos.Mark.At_Time /= Info.Available_At or else
                Bars.Close_Price (Replay.Observation (Batch, Slot)) /= Pos.Mark.Price))
            then
               raise Invalid_Request with "allocation_batch_slot_mismatch";
            end if;
         end;
      end loop;
      Core.Allocate (Data, Portfolios.Balances_Of (Account), Portfolios.Target_Ceiling (Account),
                     Inputs (Account), Info.Stage, Settings, Requests, Key_At'Access);
      return (Count, Info, With_Provenance (Account, Data), Data.After_Planning, Allocation_Rows (Data.Rows));
   end Plan;

   function Summary (Item : Assessment) return Totals is (Item.Portfolio);
   function Risk_At (Item : Assessment; Slot : Positive) return Position_Risk is (Item.Positions (Slot));
   function Information (Item : Allocation_Plan) return Replay.Release is (Item.Release_Info);
   function Instrument_Count (Item : Allocation_Plan) return Positive is (Item.Count);
   function Before (Item : Allocation_Plan) return Assessment is (Item.Initial);
   function Projected (Item : Allocation_Plan) return Commitments is (Item.After_Planning);
   function Allocation_At (Item : Allocation_Plan; Slot : Positive) return Allocation_Row is (Item.Rows (Slot));
end Market.Backtest.Allocation;
