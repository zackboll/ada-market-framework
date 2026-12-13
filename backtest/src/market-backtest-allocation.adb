--  SPDX-License-Identifier: Apache-2.0

package body Market.Backtest.Allocation is
   use type Bars.Price, Money.Amount, Replay.Release, Replay.Phase, Storage.Series, Strategies.Quantity;

   BPS : constant := 10_000;
   subtype Shares is Strategies.Target_Quantity;

   --  Equity times a basis-point rate. Dividing Equity by 10,000 before the
   --  multiplication keeps the product in range; the remainder term restores
   --  exactness. Up rounds a fractional quantum up (the reserve); otherwise it is
   --  truncated (the caps), so both err on the cautious side.
   function Scale (Equity : Money.Amount; Rate : Sizing.Allocation_Rate; Up : Boolean) return Money.Amount is
      Part : constant Money.Amount := (Equity rem BPS) * Money.Amount (Rate);
   begin
      return (Equity / BPS) * Money.Amount (Rate) + Part / BPS + (if Up and then Part rem BPS /= 0 then 1 else 0);
   end Scale;

   --  Value of Quantity at Price rounded up to a quantum, unlike settlement,
   --  which rounds to nearest. Limits are tested against this upper bound, so a
   --  position within a cap cannot exceed it after rounding.
   function Exposure (Price : Bars.Price; Quantity : Shares) return Money.Amount is
      Product : constant Money.Amount := Money.Amount'Integer_Value (Price) * Money.Amount'Integer_Value (Quantity);
   begin
      --  The product has at most 36 digits, within Amount's 37 digits.
      return Product / Money.Scale + (if Product rem Money.Scale /= 0 then 1 else 0);
   end Exposure;

   --  Largest target from Held to Desired whose exposure fits Cap, or Held when
   --  the holdings alone reach Cap: this allocator only limits increases.
   function Exposure_Target (Price : Bars.Price; Held, Desired : Shares; Cap : Money.Amount) return Shares is
   begin
      if Exposure (Price, Held) >= Cap then
         return Held;
      elsif Exposure (Price, Desired) <= Cap then
         return Desired;
      else
         --  ceil(price * shares) <= integer cap iff the unrounded product
         --  fits. The failed Desired test bounds Cap * Scale by the full
         --  price/share product, so the numerator and the result both fit.
         return Shares'Fixed_Value (Cap * Money.Scale / Money.Amount'Integer_Value (Price));
      end if;
   end Exposure_Target;

   function Quality_Of (Mark : Portfolios.Closing_Mark) return Mark_Quality is
     (if not Mark.Present or else Mark.Price <= 0.0 then Unmarked elsif Mark.Stale then Stale else Current);

   function View (Target : Target_Intent) return Target_View is
     (if Target.Present then (True, Target.Target) else (Present => False));

   --  Estimated execution price of a buy at the mark with slippage; 0.0 means
   --  none is usable (no usable mark, or Costs.Execution_Price rejects it).
   function Buy_Price (Mark : Portfolios.Closing_Mark; Settings : Configuration) return Bars.Price is
   begin
      if Quality_Of (Mark) = Unmarked then
         return 0.0;
      end if;
      return Costs.Execution_Price (Mark.Price, Buy, Settings.Slippage);
   exception
      when Costs.Invalid_Execution_Price =>
         return 0.0;
   end Buy_Price;

   function Buy_Cost (Price : Bars.Price; Increase : Shares; Settings : Configuration) return Money.Amount is
      Notional : constant Money.Amount := Money.Notional (Price, Increase);
   begin
      return Notional + Costs.Fee (Settings.Commission, Notional);
   end Buy_Cost;

   function Empty_Commitments return Commitments is
     (Exposure => 0, Purchase_Cost => 0, Exposure_Known => True, Cost_Known => True,
      Uses_Stale_Marks => False, Aggregate_Breach => False, Cash_Breach => False);

   --  Adds one slot to Item. The value, cost and cost knowledge always count; an
   --  unmarked or stale slot affects Exposure_Known and Uses_Stale_Marks only
   --  when it holds shares or adds an increase.
   procedure Include
     (Item : in out Commitments; Risk : Position_Risk; Increase : Shares;
      Value, Cost : Money.Amount; Cost_Known : Boolean)
   is
      Relevant : constant Boolean := Risk.Held > 0.0 or else Increase > 0.0;
   begin
      Item.Exposure := Item.Exposure + Value;
      Item.Purchase_Cost := Item.Purchase_Cost + Cost;
      Item.Exposure_Known := Item.Exposure_Known and then (not Relevant or else Risk.Quality /= Unmarked);
      Item.Cost_Known := Item.Cost_Known and then Cost_Known;
      Item.Uses_Stale_Marks := Item.Uses_Stale_Marks or else (Relevant and then Risk.Quality = Stale);
   end Include;

   --  Cash above the required reserve.
   function Cash_Budget (T : Totals) return Money.Amount is (Money.Amount'Max (0, T.Cash - T.Required_Reserve));

   --  Sets the breach flags of Item against the account limits.
   procedure Check (Item : in out Commitments; T : Totals) is
   begin
      Item.Aggregate_Breach := Item.Exposure > T.Aggregate_Cap;
      Item.Cash_Breach := T.Reserve_Breach or else Item.Purchase_Cost > Cash_Budget (T);
   end Check;

   function Assess (Account : Portfolios.Account_Snapshot; Settings : Configuration) return Assessment is
      Ledger : constant Portfolios.Balances := Portfolios.Balances_Of (Account);
   begin
      Costs.Validate (Settings.Commission);
      return Item : Assessment (Portfolios.Instrument_Count (Account)) do
         Item.Portfolio :=
           (Equity => Ledger.Equity, Cash => Ledger.Cash, Market_Value => Ledger.Market_Value,
            Required_Reserve => Scale (Ledger.Equity, Settings.Cash_Reserve, Up => True),
            Individual_Cap => Scale (Ledger.Equity, Settings.Individual, Up => False),
            Aggregate_Cap => Scale (Ledger.Equity, Settings.Aggregate, Up => False),
            Effective_Ceiling => Shares'Min (Settings.Ceiling, Portfolios.Target_Ceiling (Account)),
            Held_Exposure => 0, Held_Exposure_Known => True, Exposure_Headroom => 0, Committed_Headroom => 0,
            Aggregate_Breach => False, Reserve_Breach => False, Outstanding => Empty_Commitments);
         for Slot in Item.Positions'Range loop
            declare
               T : Totals renames Item.Portfolio;
               Risk : Position_Risk renames Item.Positions (Slot);
               Pos : constant Portfolios.Position := Portfolios.Position_At (Account, Slot);
               Committed : constant Shares :=
                 (if Pos.Unresolved.Present then Shares'Max (Pos.Shares, Pos.Unresolved.Target) else Pos.Shares);
               Quality : constant Mark_Quality := Quality_Of (Pos.Mark);
               Held_Value : constant Money.Amount :=
                 (if Quality = Unmarked then 0 else Exposure (Pos.Mark.Price, Pos.Shares));
               Committed_Value : constant Money.Amount :=
                 (if Quality = Unmarked then 0 else Exposure (Pos.Mark.Price, Committed));
               Price : constant Bars.Price := (if Committed > Pos.Shares then Buy_Price (Pos.Mark, Settings) else 0.0);
            begin
               Risk :=
                 (Held => Pos.Shares, Market_Value => Pos.Market_Value,
                  --  Market_Value is bounded by the 18-digit price/share
                  --  grids (28 monetary digits), including before division.
                  Weight => (if Ledger.Equity > 0 and then (Quality /= Unmarked or else Pos.Shares = 0.0)
                             then (True, Sizing.Allocation_Rate (Pos.Market_Value * BPS / Ledger.Equity))
                             else (Defined => False)),
                  Mark => Pos.Mark, Quality => Quality, Desired => View (Pos.Desired), Pending_Buy => Committed - Pos.Shares,
                  Held_Exposure => Held_Value, Committed_Exposure => Committed_Value,
                  Pending_Cost => (if Price = 0.0 then 0 else Buy_Cost (Price, Committed - Pos.Shares, Settings)),
                  Pending_Cost_Known => Committed = Pos.Shares or else Price > 0.0,
                  Individual_Breach => Held_Value > T.Individual_Cap,
                  Committed_Breach => Committed_Value > T.Individual_Cap,
                  Share_Breach => Pos.Shares > T.Effective_Ceiling,
                  Committed_Share_Breach => Committed > T.Effective_Ceiling);
               T.Held_Exposure_Known := T.Held_Exposure_Known and then (Pos.Shares = 0.0 or else Quality /= Unmarked);
               T.Held_Exposure := T.Held_Exposure + Held_Value;
               Include (T.Outstanding, Risk, Risk.Pending_Buy, Committed_Value, Risk.Pending_Cost, Risk.Pending_Cost_Known);
            end;
         end loop;
         declare
            T : Totals renames Item.Portfolio;
         begin
            T.Aggregate_Breach := T.Held_Exposure > T.Aggregate_Cap;
            T.Reserve_Breach := T.Cash < T.Required_Reserve;
            if T.Held_Exposure_Known then
               T.Exposure_Headroom := Money.Amount'Max (0, T.Aggregate_Cap - T.Held_Exposure);
            end if;
            if T.Outstanding.Exposure_Known then
               T.Committed_Headroom := Money.Amount'Max (0, T.Aggregate_Cap - T.Outstanding.Exposure);
            end if;
            Check (T.Outstanding, T);
         end;
      end return;
   end Assess;

   --  Runs in five phases:
   --  1. The batch must be the snapshot's release: same keys, and a bar in a slot
   --     exactly when that slot's mark is current, with the same close.
   --  2. Requests are validated and indexed by slot (Work).
   --  3. One pass over the slots in order: a request blocked by warm-up or a missing
   --     bar keeps the old target; a reduction or unchanged target is published at
   --     once, but its unexecuted sale frees nothing; an increase is queued. A
   --     pending buy that is kept (no request, or a blocked one) reserves its
   --     committed exposure and cost; every other slot reserves only its held
   --     exposure. The result is Retained.
   --  4. Queued increases are allocated in (rank, slot) order against the
   --     projection, each reducing the headroom and budget left for the next.
   --  5. The final projection is checked for breaches.
   function Plan
     (Account : Portfolios.Account_Snapshot; Batch : Replay.Batch;
      Settings : Configuration; Requests : Request_List) return Allocation_Plan
   is
      Count : constant Slot_Number := Portfolios.Instrument_Count (Account);
      Info : constant Replay.Release := Portfolios.Information (Account);
      type Work_Row is record
         Seen : Boolean := False;
         Buy_Request : Boolean := False;
         Rank : Priority;
         Target : Shares;
      end record;
      Work : array (1 .. Count) of Work_Row;
   begin
      if Replay.Information (Batch) /= Info or else Replay.Series_Count (Batch) /= Count then
         raise Invalid_Request with "allocation_release_mismatch";
      end if;
      for Slot in Work'Range loop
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
      if Requests'Length > Count then
         raise Invalid_Request with "allocation_request_count";
      end if;
      for Item of Requests loop
         if Item.Slot not in Work'Range or else Work (Item.Slot).Seen or else Item.Target < 0.0 or else
           Item.Key /= Replay.Key_At (Batch, Item.Slot)
         then
            raise Invalid_Request with "allocation_request_slot_key_or_target";
         end if;
         Work (Item.Slot) := (Seen => True, Buy_Request => False, Rank => Item.Rank, Target => Item.Target);
      end loop;

      return Result : Allocation_Plan (Count) do
         Result.Release_Info := Info;
         Result.Initial := Assess (Account, Settings);
         Result.After_Planning := Empty_Commitments;
         declare
            T : Totals renames Result.Initial.Portfolio;
            Projection : Commitments renames Result.After_Planning;
            Retained : Commitments;
            Has_Pending, Pending_Missing_Mark, Pending_Missing_Price : Boolean := False;

            procedure Publish (Row : in out Allocation_Row; Target : Shares) is
            begin
               Row.Publish := (True, Target);
               Row.Final_Target := Row.Publish;
               Row.Reasons (Fully_Accepted) := Target = Row.Requested.Shares;
               Row.Outcome := (if Row.Reasons (Fully_Accepted) then Accepted else Reduced);
            end Publish;

            --  Approves the largest increase that fits the individual cap, the aggregate
            --  headroom left by the other slots, the effective ceiling and the cash budget
            --  net of projected costs and the reserve, on the share grid. Nothing is
            --  approved while any valuation or cost is unknown.
            procedure Allocate (Slot : Slot_Number) is
               Row : Allocation_Row renames Result.Rows (Slot);
               Risk : Position_Risk renames Result.Initial.Positions (Slot);
               Desired : constant Shares := Work (Slot).Target;
               H : constant Shares := Risk.Held;
               Increase : constant Shares := Desired - H;
               Approved : Shares := H;
               Price : constant Bars.Price := Buy_Price (Risk.Mark, Settings);
            begin
               Row.Reasons (Missing_Valuation) := not Projection.Exposure_Known or else Risk.Quality = Unmarked;
               Row.Reasons (Unusable_Execution_Price) := Pending_Missing_Price or else
                 (Risk.Quality /= Unmarked and then Price = 0.0);
               Row.Reasons (Pending_Commitments) := Pending_Missing_Mark or else Pending_Missing_Price;
               Row.Reasons (Share_Ceiling) := Desired > T.Effective_Ceiling;
               if not Row.Reasons (Missing_Valuation) and then Projection.Cost_Known and then Price > 0.0 then
                  declare
                     Others_Value : constant Money.Amount := Projection.Exposure - Risk.Held_Exposure;
                     Aggregate_Cap : constant Money.Amount := Money.Amount'Max (0, T.Aggregate_Cap - Others_Value);
                     Individual_Target : constant Shares := Exposure_Target (Risk.Mark.Price, H, Desired, T.Individual_Cap);
                     Aggregate_Target : constant Shares := Exposure_Target (Risk.Mark.Price, H, Desired, Aggregate_Cap);
                     Raw_Budget : constant Money.Amount := Money.Amount'Max (0, T.Cash - Projection.Purchase_Cost);
                     Budget : constant Money.Amount := Money.Amount'Max (0, Raw_Budget - T.Required_Reserve);
                     Wanted_Cost : constant Money.Amount := Buy_Cost (Price, Increase, Settings);
                     Limit : constant Shares := Shares'Max
                       (H, Shares'Min (Individual_Target, Shares'Min (Aggregate_Target, T.Effective_Ceiling))) - H;
                     Affordable : constant Shares :=
                       (if Limit = 0.0 then 0.0
                        else Sizing.Cash_Budget (Budget, Price, Settings.Commission, Limit));
                  begin
                     Row.Reasons (Individual_Limit) := Individual_Target < Desired;
                     Row.Reasons (Aggregate_Limit) := Aggregate_Target < Desired;
                     Row.Reasons (Purchase_Budget) := Raw_Budget = 0 or else Wanted_Cost > Raw_Budget;
                     --  Report reserve pressure even when the gross budget also
                     --  rejects the full request, if reserving cash reduces its
                     --  cash-only allowance on the share grid.
                     if Budget < Raw_Budget and then (Budget = 0 or else Wanted_Cost > Budget) then
                        Row.Reasons (Cash_Reserve_Limit) := not Row.Reasons (Purchase_Budget) or else
                          Sizing.Cash_Budget (Budget, Price, Settings.Commission, Increase) <
                          Sizing.Cash_Budget (Raw_Budget, Price, Settings.Commission, Increase);
                     end if;
                     Row.Reasons (Pending_Commitments) := Has_Pending and then
                       ((Retained.Exposure > T.Held_Exposure and then Row.Reasons (Aggregate_Limit)) or else
                        (Retained.Purchase_Cost > 0 and then
                         (Row.Reasons (Purchase_Budget) or else Row.Reasons (Cash_Reserve_Limit))));
                     Approved := H + Affordable;
                     if Affordable > 0.0 then
                        Row.Estimated_Cost := Buy_Cost (Price, Affordable, Settings);
                        Projection.Purchase_Cost := Projection.Purchase_Cost + Row.Estimated_Cost;
                        Projection.Exposure := Others_Value + Exposure (Risk.Mark.Price, Approved);
                     end if;
                  end;
               end if;
               if Approved > H or else (Risk.Desired.Present and then Risk.Desired.Shares /= H) then
                  --  A zero increase may still replace a live target. Never
                  --  let a rejected increase accidentally retain that target.
                  Publish (Row, Approved);
               end if;
            end Allocate;
         begin
            for Slot in Work'Range loop
               declare
                  Risk : Position_Risk renames Result.Initial.Positions (Slot);
                  Row : Allocation_Row renames Result.Rows (Slot);
                  Keep : Boolean := True;
               begin
                  Row := (Requested => (Present => False), Outcome => Allocation.Retained,
                          Publish => (Present => False), Final_Target => Risk.Desired,
                          Estimated_Cost => 0, Reasons => (others => False));
                  Row.Reasons (Existing_Breach) := Risk.Individual_Breach or else Risk.Share_Breach or else
                    T.Aggregate_Breach or else T.Reserve_Breach;
                  Row.Reasons (Missing_Valuation) := Risk.Quality = Unmarked and then Risk.Held > 0.0;
                  if Work (Slot).Seen then
                     Row.Requested := (True, Work (Slot).Target);
                     Row.Outcome := Blocked;
                     Row.Reasons (Warm_Up) := Info.Stage = Replay.Warm_Up;
                     Row.Reasons (Missing_Observation) := not Replay.Available (Batch, Slot);
                     Row.Reasons (Missing_Valuation) := Row.Reasons (Missing_Valuation) or else
                       (Risk.Quality = Unmarked and then Work (Slot).Target > Risk.Held);
                     Keep := Row.Reasons (Warm_Up) or else Row.Reasons (Missing_Observation);
                     if not Keep then
                        if Work (Slot).Target <= Risk.Held then
                           Publish (Row, Work (Slot).Target);
                        else
                           Work (Slot).Buy_Request := True;
                        end if;
                     end if;
                  end if;
                  if Keep and then Risk.Pending_Buy > 0.0 then
                     Has_Pending := True;
                     Pending_Missing_Mark := Pending_Missing_Mark or else Risk.Quality = Unmarked;
                     Pending_Missing_Price := Pending_Missing_Price or else
                       (Risk.Quality /= Unmarked and then not Risk.Pending_Cost_Known);
                     Row.Estimated_Cost := Risk.Pending_Cost;
                     Row.Reasons (Pending_Commitments) := True;
                     Row.Reasons (Missing_Valuation) := Row.Reasons (Missing_Valuation) or else Risk.Quality = Unmarked;
                     Row.Reasons (Unusable_Execution_Price) := Risk.Quality /= Unmarked and then not Risk.Pending_Cost_Known;
                     Include (Projection, Risk, Risk.Pending_Buy, Risk.Committed_Exposure,
                              Risk.Pending_Cost, Risk.Pending_Cost_Known);
                  else
                     Include (Projection, Risk, 0.0, Risk.Held_Exposure, 0, True);
                  end if;
               end;
            end loop;
            Retained := Projection;
            for Row of Result.Rows loop
               Row.Reasons (Stale_Valuation) := Retained.Uses_Stale_Marks;
            end loop;
            --  Scan the bounded slot table rather than sorting caller input.
            --  The strict rank comparison preserves the first (lowest) slot.
            for Pass in Work'Range loop
               declare
                  Best : Natural := 0;
               begin
                  for Slot in Work'Range loop
                     if Work (Slot).Buy_Request and then (Best = 0 or else Work (Slot).Rank < Work (Best).Rank) then
                        Best := Slot;
                     end if;
                  end loop;
                  exit when Best = 0;
                  Work (Best).Buy_Request := False;
                  Allocate (Best);
               end;
            end loop;
            Check (Projection, T);
         end;
      end return;
   end Plan;

   function Summary (Item : Assessment) return Totals is (Item.Portfolio);
   function Risk_At (Item : Assessment; Slot : Positive) return Position_Risk is (Item.Positions (Slot));
   function Information (Item : Allocation_Plan) return Replay.Release is (Item.Release_Info);
   function Instrument_Count (Item : Allocation_Plan) return Positive is (Item.Count);
   function Before (Item : Allocation_Plan) return Assessment is (Item.Initial);
   function Projected (Item : Allocation_Plan) return Commitments is (Item.After_Planning);
   function Allocation_At (Item : Allocation_Plan; Slot : Positive) return Allocation_Row is (Item.Rows (Slot));
end Market.Backtest.Allocation;