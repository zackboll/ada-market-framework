# Minute account feedback example

Run `make demo-account-minute` or `make test-external-account-minute`.
This synthetic [intraday strategy](intraday-account-feedback.md) replaces a
pending purchase using settled cash only after `Cash_Deferred` confirms a
refusal for its current origin. An unattempted request stays pending. The
close estimates the size; only the next eligible opening determines what
actually fills.

```ada
--  SPDX-License-Identifier: Apache-2.0

--  Run example_minute_account_feedback without arguments (docs/intraday-account-feedback.md).
--  Invented prices only. Exit 0 on success; errors propagate.
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Bars;
with Market.Collection.Intraday;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Backtest.Costs;
with Market.Backtest.Sizing;
with Market.Replay.Intraday;
with Market.Storage;
with Market.Strategies.Intraday;

procedure Example_Minute_Account_Feedback is
   Day : constant String := "2024-01-02";
   function Stamp (Minute : Positive) return Market.Collection.Timestamp is
     (Day & "T14:" & Minute'Image (2 .. 3) & ":00Z");
   function Key (Name : String) return Market.Storage.Series is
     (Market.Bars.Synthetic, To_Unbounded_String (Name), Market.Bars.Synthetic_Feed,
      Market.Bars.Raw, To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"),
      To_Unbounded_String (Day));

   procedure Read
     (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar))
   is
      --  Zero marks a gap in this fixture only; never send it as a bar.
      type Prices is array (30 .. 39) of Market.Bars.Price;
      Opens : constant Prices :=
        (if Series.Symbol = "A" then [10.0, 10.0, 0.0, 10.0, 10.0, 12.0, 12.0, 13.0, 13.0, 13.0]
         else [20.0, 20.0, 20.0, 20.0, 20.0, 20.0, 20.0, 0.0, 22.0, 22.0]);
      Closes : constant Prices :=
        (if Series.Symbol = "A" then [10.0, 11.0, 0.0, 12.0, 13.0, 12.0, 12.0, 13.0, 13.0, 13.0]
         else [20.0, 20.0, 21.0, 21.0, 22.0, 19.0, 18.0, 0.0, 22.0, 22.0]);
      use Market.Bars;
      Sent : Natural := 0;
   begin
      for I in Opens'Range loop
         if Opens (I) /= 0.0 and then Stamp (I) >= First and then Stamp (I) <= Last then
            declare
               P : constant Market.Bars.Price := Opens (I);
            begin
               Visit (Series, Market.Bars.Create (To_String (Series.Symbol), Stamp (I),
                      P, Price'Max (P, Closes (I)), Price'Min (P, Closes (I)), Closes (I),
                      1.0, Series.Provider, Series.Feed, Series.Adjustment));
               Sent := Sent + 1;
               exit when Sent = Limit;
            end;
         end if;
      end loop;
   end Read;

   type Rule is limited new Market.Backtest.Intraday.Portfolios.Account_Strategy with record
      Starts, Calls, Warm, Finishes : Natural := 0;
   end record;
   overriding procedure Start (Self : in out Rule);
   overriding procedure On_Account_Release
     (Self : in out Rule; Batch : Market.Replay.Intraday.Batch;
      Account : Market.Backtest.Intraday.Portfolios.Account_Snapshot;
      Decisions : in out Market.Strategies.Intraday.Decision_Set);
   overriding procedure Finish (Self : in out Rule; Outcome : Market.Strategies.Run_Outcome);

   overriding procedure Start (Self : in out Rule) is
   begin
      Self.Starts := Self.Starts + 1;
      Self.Calls := 0;
      Self.Warm := 0;
   end Start;

   overriding procedure On_Account_Release
     (Self : in out Rule; Batch : Market.Replay.Intraday.Batch;
      Account : Market.Backtest.Intraday.Portfolios.Account_Snapshot;
      Decisions : in out Market.Strategies.Intraday.Decision_Set) is
      use Market.Replay, Market.Strategies, Market.Backtest.Money;
      Config : constant Market.Backtest.Intraday.Portfolios.Configuration :=
        Market.Backtest.Intraday.Portfolios.Settings_Of (Account);
      Funds : constant Market.Backtest.Intraday.Portfolios.Balances :=
        Market.Backtest.Intraday.Portfolios.Balances_Of (Account);
      A : constant Market.Backtest.Intraday.Portfolios.Position :=
        Market.Backtest.Intraday.Portfolios.Position_At (Account, 1);
      B : constant Market.Backtest.Intraday.Portfolios.Position :=
        Market.Backtest.Intraday.Portfolios.Position_At (Account, 2);
      function Close (Slot : Positive) return Market.Bars.Price is
        (Market.Backtest.Intraday.Portfolios.Mark_At (Account, Slot).Price);

      procedure Request (Slot : Positive; Shares : Market.Strategies.Quantity) is
      begin
         Market.Strategies.Intraday.Set_Target
           (Decisions, Slot, Market.Replay.Intraday.Key_At (Batch, Slot), Shares);
      end Request;
   begin
      Self.Calls := Self.Calls + 1;
      if Market.Replay.Intraday.Information (Batch).Stage = Market.Replay.Warm_Up then
         Self.Warm := Self.Warm + 1;
         return;
      end if;
      --  Sequences count from the 14:30 warm-up. Omission keeps prior intent.
      case Market.Replay.Intraday.Information (Batch).Sequence is
         when 2 =>
            Request (2, Market.Backtest.Sizing.Percent_Of_Equity (Funds.Equity, 6_000, Close (2)));
            Request (1, Market.Backtest.Sizing.Fixed_Notional (Market.Backtest.Money.Parse ("66"), Close (1)));
         when 3 =>
            --  A missing opening alone is not a cash refusal.
            if Market.Backtest.Intraday.Portfolios.Cash_Deferred (Account, 2)
              and then B.Unresolved.Target > B.Shares and then B.Shares = 0.0
            then
               declare
                  Reference : constant Market.Bars.Price := Market.Backtest.Costs.Execution_Price
                    (Close (2), Market.Backtest.Buy, Config.Slippage);
                  Extra : constant Market.Strategies.Target_Quantity := Market.Backtest.Sizing.Cash_Budget
                    (Funds.Cash, Reference, Config.Commission, Config.Ceiling - B.Shares);
               begin
                  Request (2, B.Shares + Extra);
                  Ada.Text_IO.Put_Line ("Replacement B" & Extra'Image);
               end;
            end if;
         when 4 =>
            if B.Shares > 0.0 then
               Request (1, Market.Backtest.Sizing.Fixed_Notional (Market.Backtest.Money.Parse ("24"), Close (1)));
            end if;
         when 5 =>
            if B.Shares > 0.0 and A.Realized > 0 then
               Request (2, 0.0);
            end if;
         when 10 => Request (1, 0.0);
         when others => null;
      end case;
   end On_Account_Release;

   overriding procedure Finish (Self : in out Rule; Outcome : Market.Strategies.Run_Outcome) is
      use Market.Strategies;
   begin
      pragma Assert (Outcome = Market.Strategies.Completed);
      Self.Finishes := Self.Finishes + 1;
   end Finish;

   Spans : Market.Collection.Intraday.Interval_Lists.Vector;
   Input : aliased Market.Replay.Intraday.Snapshot;
   Instance : Rule;
begin
   Spans.Append (Market.Collection.Intraday.Interval'(Day, Stamp (30), Stamp (40)));
   Market.Replay.Intraday.Admit
     (Input, (Stamp (30), Stamp (31), Stamp (39), 60, Stamp (41), Market.Replay.Allow_Missing),
      Market.Collection.Intraday.Create ("demo", "UTC", Day, Day, Spans), [Key ("B"), Key ("A")], Read'Access);
   declare
      Settings : constant Market.Backtest.Intraday.Portfolios.Configuration :=
        (Starting_Capital => Market.Backtest.Money.Parse ("100"), Ceiling => 10.0,
         Commission => (Market.Backtest.Money.Parse ("1"), 0), Slippage => 0,
         Model => Market.Backtest.Intraday.Portfolios.Cash_Constrained_Next_Eligible_Minute_Open);
      Result : constant Market.Backtest.Intraday.Portfolios.Result :=
        Market.Backtest.Intraday.Portfolios.Run_With_Account (Input'Access, Instance, Settings);
      Stats : constant Market.Backtest.Intraday.Portfolios.Statistics :=
        Market.Backtest.Intraday.Portfolios.Summary (Result);
   begin
      pragma Assert (Instance.Starts = 1 and Instance.Finishes = 1 and Instance.Calls = 10 and Instance.Warm = 1);
      pragma Assert (Stats.Intentions = 6 and Stats.Cash_Deferrals = 1 and Stats.Stale_Held = 1);
      for I in 1 .. Market.Backtest.Intraday.Portfolios.Valuation_Count (Result) loop
         declare
            Point : constant Market.Backtest.Intraday.Portfolios.Valuation :=
              Market.Backtest.Intraday.Portfolios.Valuation_At (Result, I);
         begin
            Ada.Text_IO.Put_Line (Point.Timing.Available_At & " cash " &
                                  Market.Backtest.Money.Image (Point.Account.Cash) & " equity " &
                                  Market.Backtest.Money.Image (Point.Account.Equity));
         end;
      end loop;
      Ada.Text_IO.Put_Line ("Cash " & Market.Backtest.Money.Image (Stats.Final.Cash) &
                            " basis " & Market.Backtest.Money.Image (Stats.Final.Basis));
      Ada.Text_IO.Put_Line ("Realized " & Market.Backtest.Money.Image (Stats.Final.Realized) &
                            " unrealized " & Market.Backtest.Money.Image (Stats.Final.Unrealized));
      Ada.Text_IO.Put_Line ("Unresolved targets" & Stats.Unresolved'Image);
   end;
end Example_Minute_Account_Feedback;
```

Expected output:

```text
Replacement B 1.80952380
2024-01-02T14:33:00Z cash 100.00000000 equity 100.00000000
2024-01-02T14:34:00Z cash 39.00000000 equity 105.00000000
2024-01-02T14:35:00Z cash 1.80952400 equity 111.80952380
2024-01-02T14:36:00Z cash 48.80952400 equity 114.61904760
2024-01-02T14:37:00Z cash 48.80952400 equity 107.19047620
2024-01-02T14:38:00Z cash 87.61904760 equity 111.61904760
2024-01-02T14:39:00Z cash 87.61904760 equity 113.61904760
2024-01-02T14:40:00Z cash 87.61904760 equity 113.61904760
2024-01-02T14:41:00Z cash 87.61904760 equity 113.61904760
Cash 87.61904760 basis 20.33333333
Realized 7.95238093 unrealized 5.66666667
Unresolved targets 1
```
