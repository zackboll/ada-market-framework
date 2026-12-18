--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Planning;

package body Market.Backtest.Intraday.Allocation is
   package P renames Portfolios;
   package M renames Replay.Intraday;
   use type Bars.Price, Storage.Series, M.Release, Strategies.Quantity;

   function Policy (Account : P.Account_Snapshot; Limits : Configuration)
                    return Backtest.Allocation.Configuration is
      Run : constant P.Configuration := P.Settings_Of (Account);
   begin
      return (Limits.Individual, Limits.Aggregate, Limits.Cash_Reserve, Limits.Ceiling,
              Run.Commission, Run.Slippage);
   end Policy;

   function View (Target : Target_Intent) return Target_View is
     (if Target.Present then (True, Target.Target) else (Present => False));

   --  Only scalar financial inputs cross the common calculation boundary.
   function Inputs (Account : P.Account_Snapshot) return Planning.Holdings is
   begin
      return Data : Planning.Holdings (1 .. P.Instrument_Count (Account)) do
         for Slot in Data'Range loop
            declare
               Pos : constant P.Position := P.Position_At (Account, Slot);
               Mark : constant P.Closing_Mark := P.Mark_At (Account, Slot);
            begin
               Data (Slot) := (Pos.Shares, Pos.Market_Value, (if Mark.Present then Mark.Price else 0.0),
                               Mark.Present and then Mark.Stale, Mark.Present and then not Mark.Stale,
                               View (Pos.Desired), View (Pos.Unresolved));
            end;
         end loop;
      end return;
   end Inputs;

   function With_Provenance (Account : P.Account_Snapshot; Data : Planning.Calculation) return Assessment is
   begin
      return Item : Assessment (Data.Count) do
         Item.Release_Info := P.Information (Account);
         Item.Portfolio := Data.Portfolio;
         for Slot in Item.Positions'Range loop
            declare
               R : Planning.Risk_Data renames Data.Positions (Slot);
               Pos : constant P.Position := P.Position_At (Account, Slot);
            begin
               Item.Positions (Slot) :=
                 (Slot => Slot, Basis => Pos.Basis, Unresolved => Pos.Unresolved,
                  Cash_Deferred => P.Cash_Deferred (Account, Slot),
                  Pending_Sell => (if Pos.Unresolved.Present and then Pos.Unresolved.Target < R.Held
                                   then R.Held - Pos.Unresolved.Target else 0.0),
                  Held => R.Held, Market_Value => R.Market_Value, Weight => R.Weight,
                  Mark => P.Mark_At (Account, Slot), Quality => R.Quality, Desired => Pos.Desired,
                  Pending_Buy => R.Pending_Buy, Held_Exposure => R.Held_Exposure,
                  Committed_Exposure => R.Committed_Exposure, Pending_Cost => R.Pending_Cost,
                  Pending_Cost_Known => R.Pending_Cost_Known, Individual_Breach => R.Individual_Breach,
                  Committed_Breach => R.Committed_Breach, Share_Breach => R.Share_Breach,
                  Committed_Share_Breach => R.Committed_Share_Breach);
            end;
         end loop;
      end return;
   end With_Provenance;

   function Assess (Account : Portfolios.Account_Snapshot; Settings : Configuration) return Assessment is
      Data : Planning.Calculation (P.Instrument_Count (Account));
   begin
      Planning.Assess (Data, P.Balances_Of (Account), P.Target_Ceiling (Account), Inputs (Account),
                       Policy (Account, Settings));
      return With_Provenance (Account, Data);
   end Assess;

   function Plan
     (Account : Portfolios.Account_Snapshot; Batch : Replay.Intraday.Batch;
      Settings : Configuration; Requests : Request_List) return Allocation_Plan
   is
      Count : constant Slot_Number := P.Instrument_Count (Account);
      Info : constant Minute_Timing := P.Information (Account);
      Data : Planning.Calculation (Count);
      function Key_At (Slot : Positive) return Storage.Series is (M.Key_At (Batch, Slot));
   begin
      if M.Information (Batch) /= Info or else M.Series_Count (Batch) /= Count then
         raise Invalid_Request with "minute_allocation_release_mismatch";
      end if;
      --  An absent bar supplies no new information about the retained close.
      for Slot in 1 .. Count loop
         declare
            Mark : constant P.Closing_Mark := P.Mark_At (Account, Slot);
            Present : constant Boolean := M.Available (Batch, Slot);
         begin
            if Mark.Key /= Key_At (Slot) or else Present /= (Mark.Present and then not Mark.Stale)
              or else (Present and then (Mark.Origin /= Info or else
                Bars.Close_Price (M.Observation (Batch, Slot)) /= Mark.Price))
            then
               raise Invalid_Request with "minute_allocation_slot_mismatch";
            end if;
         end;
      end loop;
      Planning.Allocate (Data, P.Balances_Of (Account), P.Target_Ceiling (Account), Inputs (Account),
                         Info.Stage, Policy (Account, Settings), Requests, Key_At'Access);
      return Item : Allocation_Plan (Count) do
         Item.Priorities := (others => 0);
         for R of Requests loop
            Item.Priorities (R.Slot) := R.Rank;
         end loop;
         Item.Initial := With_Provenance (Account, Data);
         Item.After_Planning := Data.After_Planning;
         Item.Rows := Allocation_Rows (Data.Rows);
      end return;
   end Plan;

   --  GNAT 14 cannot expand client-side predefined equality of this nested
   --  discriminated record through the indefinite private view.
   function "=" (Left, Right : Allocation_Plan) return Boolean is
      use type Commitments;
   begin
      return Left.Count = Right.Count and then Left.Initial = Right.Initial
        and then Left.Priorities = Right.Priorities and then Left.Rows = Right.Rows
        and then Left.After_Planning = Right.After_Planning;
   end "=";

   function Summary (Item : Assessment) return Totals is (Item.Portfolio);
   function Risk_At (Item : Assessment; Slot : Positive) return Position_Risk is (Item.Positions (Slot));
   function Information (Item : Assessment) return Minute_Timing is (Item.Release_Info);
   function Instrument_Count (Item : Assessment) return Positive is (Item.Count);
   function Information (Item : Allocation_Plan) return Minute_Timing is (Item.Initial.Release_Info);
   function Instrument_Count (Item : Allocation_Plan) return Positive is (Item.Count);
   function Before (Item : Allocation_Plan) return Assessment is (Item.Initial);
   function Projected (Item : Allocation_Plan) return Commitments is (Item.After_Planning);
   function Allocation_At (Item : Allocation_Plan; Slot : Positive) return Allocation_Row is
      R : Backtest.Allocation.Allocation_Row renames Item.Rows (Slot);
   begin
      return (Item.Initial.Positions (Slot), Item.Priorities (Slot), R.Requested, R.Outcome,
              R.Publish, R.Final_Target, R.Estimated_Cost, R.Reasons);
   end Allocation_At;
end Market.Backtest.Intraday.Allocation;
