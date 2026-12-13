# Portfolio allocation example

This public Ada consumer uses fictional bars and scripted requests to show
what can happen between portfolio planning and the next modeled opening. It
is not an investment rule or recommendation.

This is the complete program [`examples/ada/example_portfolio_allocation.adb`](https://github.com/zackboll/ada-market-framework/blob/main/examples/ada/example_portfolio_allocation.adb).

```ada
--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest.Allocation;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Backtest.Sizing;
with Market.Bars;
with Market.Collection;
with Market.Replay;
with Market.Storage;
with Market.Strategies;

procedure Example_Portfolio_Allocation is
   package BT renames Market.Backtest;
   package A renames BT.Allocation;
   package M renames BT.Money;
   package P renames BT.Portfolios;
   package Z renames BT.Sizing;
   package B renames Market.Bars;
   package C renames Market.Collection;
   package R renames Market.Replay;
   package K renames Market.Storage;
   package S renames Market.Strategies;
   use type P.Disposition;

   function Key (Symbol : String) return K.Series is
     (B.Synthetic, To_Unbounded_String (Symbol), B.Synthetic_Feed, B.Raw,
      To_Unbounded_String ("1Day"), To_Unbounded_String ("USD"), To_Unbounded_String ("2024-01-01"));

   Limits : constant A.Configuration := (Individual => 4_000, Aggregate => 6_500,
      Cash_Reserve => 4_500, Ceiling => 100.0, Commission => (0, 0), Slippage => 0);
   Dates : constant array (1 .. 7) of C.Date :=
     ["2024-01-02", "2024-01-03", "2024-01-04", "2024-01-05", "2024-01-08", "2024-01-09", "2024-01-10"];

   type Demo is limited new P.Account_Strategy with null record;
   overriding procedure Start (Self : in out Demo) is null;
   overriding procedure Finish (Self : in out Demo; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Account_Release
     (Self : in out Demo; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set);

   overriding procedure On_Account_Release
     (Self : in out Demo; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set)
   is
      pragma Unreferenced (Self);
      Seq : constant Positive := P.Information (Account).Sequence;
      Cash : constant P.Balances := P.Balances_Of (Account);
      Requests : A.Request_List (1 .. P.Instrument_Count (Account));
      Last : Natural := 0;
   begin
      --  Scripted requests, not a trading signal. GAP, NEXT, RISE are the
      --  canonical slots; reverse traversal also puts RISE first in the list.
      for Slot in reverse Requests'Range loop
         if R.Available (Batch, Slot) and then
           (Seq = 2 or else (Seq = 3 and then Slot /= 1) or else (Seq >= 4 and then Seq <= 6 and then
            (Slot = 2 or else Seq = 5)))
         then
            declare
               Pos : constant P.Position := P.Position_At (Account, Slot);
               Target : constant S.Target_Quantity :=
                 (if Seq = 5 and then Slot /= 2 then 0.0
                  elsif Seq = 3 and then Slot = 3 then 20.0
                  else Z.Percent_Of_Equity (Cash.Equity, 8_000, Pos.Mark.Price));
               Rank : constant A.Priority := (if Slot = 3 then 0 elsif Slot = 1 then 1 else 2);
            begin
               Last := Last + 1;
               Requests (Last) := (Slot, Pos.Key, Target, Rank);
            end;
         end if;
      end loop;
      declare
         Plan : constant A.Allocation_Plan := A.Plan (Account, Batch, Limits, Requests (1 .. Last));
         Risk : constant A.Assessment := A.Before (Plan);
         Totals : constant A.Totals := A.Summary (Risk);
      begin
         Put_Line ("release" & Seq'Image & " cash=" & M.Image (Totals.Cash) & " equity=" & M.Image (Totals.Equity) &
                   " reserve=" & M.Image (Totals.Required_Reserve) & " invested=" & M.Image (Totals.Market_Value) &
                   " pending-cost=" & M.Image (Totals.Outstanding.Purchase_Cost));
         for Slot in 1 .. A.Instrument_Count (Plan) loop
            declare
               Row : constant A.Allocation_Row := A.Allocation_At (Plan, Slot);
               Key : constant K.Series := R.Key_At (Batch, Slot);
            begin
               Put ("  " & To_String (Key.Symbol) & " held" & A.Risk_At (Risk, Slot).Held'Image &
                    " request" & (if Row.Requested.Present then Row.Requested.Shares'Image else " none") &
                    " publish" & (if Row.Publish.Present then Row.Publish.Shares'Image else " none") &
                    " " & Row.Outcome'Image);
               for Why in A.Reason loop
                  if Row.Reasons (Why) then
                     Put (" " & Why'Image);
                  end if;
               end loop;
               New_Line;
               if Row.Publish.Present then
                  S.Set_Target (Decisions, Slot, Key, Row.Publish.Shares);
               end if;
            end;
         end loop;
      end;
   end On_Account_Release;

   procedure Read
     (Series : K.Series; First, Last : C.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : K.Series; Item : B.Bar))
   is
      Remaining : Natural := Limit;
   begin
      for I in Dates'Range loop
         declare
            Label : constant C.Timestamp := Dates (I) & "T05:00:00Z";
            Close : constant B.Price := (if Series.Symbol = "RISE" and then I >= 3 then 20.0 else 10.0);
            Open : constant B.Price := (if Series.Symbol = "GAP" and then I in 3 .. 4 then 100.0
                                       elsif Series.Symbol = "RISE" and then I = 3 then 10.0 else Close);
         begin
            if Label >= First and then Label <= Last then
               Visit (Series, B.Create (To_String (Series.Symbol), Label, Open, B.Price'Max (Open, Close),
                                        B.Price'Min (Open, Close), Close, 100.0,
                                        Series.Provider, Series.Feed, Series.Adjustment));
               Remaining := Remaining - 1;
               exit when Remaining = 0;
            end if;
         end;
      end loop;
   end Read;

   Sessions : C.Session_Lists.Vector;
   Schedule : BT.Execution_Schedule (Dates'Range);
   Input : aliased R.Snapshot;
   Strategy : Demo;
begin
   for I in Dates'Range loop
      Sessions.Append (C.Session'(Dates (I), Dates (I) & "T05:00:00Z", Dates (I) & "T21:15:00Z"));
      Schedule (I) := (Dates (I), Dates (I) & "T14:30:00Z");
   end loop;
   R.Admit (Input, (Dates (1), Dates (2), Dates (7), Dates (7) & "T23:59:59Z", R.Require_Complete),
            C.Create_Calendar ("allocation-demo", "UTC", Dates (1), Dates (7), Sessions, Session_Limit => 7),
            [Key ("NEXT"), Key ("RISE"), Key ("GAP")], Read'Access);
   declare
      Run : constant P.Result := P.Run_With_Account
        (Input'Access, Strategy, Schedule, (M.Parse ("1000"), 100.0, (0, 0), 0, P.Cash_Constrained_Next_Open, 252));
   begin
      Put_Line ("Opening outcomes:");
      for I in 1 .. P.Event_Count (Run) loop
         declare
            Event : constant P.Opening_Event := P.Event_At (Run, I);
         begin
            if Event.Outcome /= P.Missing_Opening then
               Put_Line ("  release" & Event.Sequence'Image & " " &
                         To_String (P.Position_At (Run, Event.Slot).Key.Symbol) & " " & Event.Direction'Image &
                         Event.Quantity'Image & " @" & Event.Execution_Price'Image & " " & Event.Outcome'Image);
            end if;
         end;
      end loop;
   end;
end Example_Portfolio_Allocation;
```

## Run it

```sh
make demo-portfolio-allocation
```

## Output

```text
release 1 cash=1000.00000000 equity=1000.00000000 reserve=450.00000000 invested=0.00000000 pending-cost=0.00000000
  GAP held 0.00000000 request none publish none RETAINED
  NEXT held 0.00000000 request none publish none RETAINED
  RISE held 0.00000000 request none publish none RETAINED
release 2 cash=1000.00000000 equity=1000.00000000 reserve=450.00000000 invested=0.00000000 pending-cost=0.00000000
  GAP held 0.00000000 request 80.00000000 publish 15.00000000 REDUCED INDIVIDUAL_LIMIT AGGREGATE_LIMIT CASH_RESERVE_LIMIT PURCHASE_BUDGET
  NEXT held 0.00000000 request 80.00000000 publish none BLOCKED INDIVIDUAL_LIMIT AGGREGATE_LIMIT CASH_RESERVE_LIMIT PURCHASE_BUDGET
  RISE held 0.00000000 request 80.00000000 publish 40.00000000 REDUCED INDIVIDUAL_LIMIT AGGREGATE_LIMIT CASH_RESERVE_LIMIT
release 3 cash=600.00000000 equity=1400.00000000 reserve=630.00000000 invested=800.00000000 pending-cost=150.00000000
  GAP held 0.00000000 request none publish none RETAINED PENDING_COMMITMENTS EXISTING_BREACH
  NEXT held 0.00000000 request 112.00000000 publish none BLOCKED INDIVIDUAL_LIMIT AGGREGATE_LIMIT CASH_RESERVE_LIMIT PURCHASE_BUDGET SHARE_CEILING PENDING_COMMITMENTS EXISTING_BREACH
  RISE held 40.00000000 request 20.00000000 publish 20.00000000 ACCEPTED FULLY_ACCEPTED EXISTING_BREACH
release 4 cash=1000.00000000 equity=1400.00000000 reserve=630.00000000 invested=400.00000000 pending-cost=150.00000000
  GAP held 0.00000000 request none publish none RETAINED PENDING_COMMITMENTS
  NEXT held 0.00000000 request 112.00000000 publish 22.00000000 REDUCED INDIVIDUAL_LIMIT AGGREGATE_LIMIT CASH_RESERVE_LIMIT PURCHASE_BUDGET SHARE_CEILING PENDING_COMMITMENTS
  RISE held 20.00000000 request none publish none RETAINED
release 5 cash=630.00000000 equity=1400.00000000 reserve=630.00000000 invested=770.00000000 pending-cost=0.00000000
  GAP held 15.00000000 request 0.00000000 publish 0.00000000 ACCEPTED FULLY_ACCEPTED
  NEXT held 22.00000000 request 112.00000000 publish none BLOCKED INDIVIDUAL_LIMIT AGGREGATE_LIMIT CASH_RESERVE_LIMIT PURCHASE_BUDGET SHARE_CEILING
  RISE held 20.00000000 request 0.00000000 publish 0.00000000 ACCEPTED FULLY_ACCEPTED
release 6 cash=1180.00000000 equity=1400.00000000 reserve=630.00000000 invested=220.00000000 pending-cost=0.00000000
  GAP held 0.00000000 request none publish none RETAINED
  NEXT held 22.00000000 request 112.00000000 publish 56.00000000 REDUCED INDIVIDUAL_LIMIT AGGREGATE_LIMIT CASH_RESERVE_LIMIT SHARE_CEILING
  RISE held 0.00000000 request none publish none RETAINED
release 7 cash=840.00000000 equity=1400.00000000 reserve=630.00000000 invested=560.00000000 pending-cost=0.00000000
  GAP held 0.00000000 request none publish none RETAINED
  NEXT held 56.00000000 request none publish none RETAINED
  RISE held 0.00000000 request none publish none RETAINED
Opening outcomes:
  release 3 GAP BUY 15.00000000 @ 100.00000000 INSUFFICIENT_CASH
  release 3 RISE BUY 40.00000000 @ 10.00000000 FILLED
  release 4 RISE SELL 20.00000000 @ 20.00000000 FILLED
  release 4 GAP BUY 15.00000000 @ 100.00000000 INSUFFICIENT_CASH
  release 5 GAP BUY 15.00000000 @ 10.00000000 FILLED
  release 5 NEXT BUY 22.00000000 @ 10.00000000 FILLED
  release 6 GAP SELL 15.00000000 @ 10.00000000 FILLED
  release 6 RISE SELL 20.00000000 @ 20.00000000 FILLED
  release 7 NEXT BUY 34.00000000 @ 10.00000000 FILLED
```

## What to look for

- On release 2, three $800 desired positions compete for a $550 estimated buy
  budget. RISE ranks first and reaches the 40% individual cap ($400); GAP gets
  $150 and NEXT receives nothing. The 65% aggregate cap and 45% cash reserve
  constrain the desired increases independently.
- At the next opening, GAP costs $1,500 rather than the estimated $150 and stays
  pending. RISE fills at $10 and closes at $20; $800 invested is above the $560
  individual cap. The planner reports the breach and only reduces RISE because
  the strategy explicitly requests a smaller position.
- Once that first sale settles, the plan still sets aside $150 for GAP. It can
  then allocate $220 to NEXT and leave the $630 reserve estimated at release 4.
  At release 5 another increase remains blocked even though both other positions
  are slated for liquidation. After the sales actually settle, the next plan
  allocates more shares to NEXT.
- `Publish` distinguishes an approved liquidation from an omitted target. The
  example publishes only those rows marked present. Allocation priority does
  not change the actual canonical fill order; execution never enforces the
  estimated caps or reserve.
