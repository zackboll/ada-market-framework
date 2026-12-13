--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest.Money;
with Market.Backtest.Performance;
with Market.Backtest.Portfolios;
with Market.Bars;
with Market.Collection;
with Market.Replay;
with Market.Storage;
with Market.Strategies;

procedure Example_Portfolio is
   package BT renames Market.Backtest;
   package P renames BT.Portfolios;
   package M renames BT.Money;
   package F renames BT.Performance;
   package B renames Market.Bars;
   package C renames Market.Collection;
   package R renames Market.Replay;
   package K renames Market.Storage;
   package S renames Market.Strategies;
   use type B.Price, S.Quantity, R.Phase;

   Days : constant array (1 .. 8) of C.Date :=
     ("2024-01-02", "2024-01-03", "2024-01-04", "2024-01-05", "2024-01-08", "2024-01-09", "2024-01-10", "2024-01-11");
   Symbols : constant array (1 .. 3) of String (1 .. 5) := ("TESTA", "TESTB", "TESTC");
   Opens : constant array (Days'Range, Symbols'Range) of B.Price :=
     ((10.0, 20.0, 40.0), (10.0, 20.0, 40.0), (10.0, 20.0, 40.0), (13.0, 20.0, 40.0),
      (0.0, 22.0, 0.0), (13.0, 21.0, 35.0), (12.0, 0.0, 30.0), (0.0, 0.0, 0.0));
   Closes : constant array (Days'Range, Symbols'Range) of B.Price :=
     ((11.0, 21.0, 41.0), (11.0, 21.0, 41.0), (12.0, 20.0, 39.0), (12.0, 21.0, 38.0),
      (0.0, 24.0, 0.0), (14.0, 18.0, 36.0), (11.0, 0.0, 31.0), (0.0, 0.0, 0.0));
   Targets : constant array (Days'Range, Symbols'Range) of S.Quantity :=
     ((-1.0, -1.0, -1.0), (5.5, 2.5, 3.0), (0.0, 2.5, -1.0), (-1.0, 1.125, 1.0),
      (-1.0, -1.0, -1.0), (1.5, -1.0, -1.0), (-1.0, -1.0, 7.125), (-1.0, -1.0, -1.0));
   Settings : constant P.Configuration :=
     (M.Parse ("85"), 10.0, (M.Parse ("0.75"), 37), 23, P.Cash_Constrained_Next_Open, 252);

   type Strategy is limited new S.Strategy with null record;
   overriding procedure Start (Self : in out Strategy) is null;
   overriding procedure Finish (Self : in out Strategy; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Release (Self : in out Strategy; Batch : R.Batch; Decisions : in out S.Decision_Set);
   overriding procedure On_Release (Self : in out Strategy; Batch : R.Batch; Decisions : in out S.Decision_Set) is
      Info : constant R.Release := R.Information (Batch);
   begin
      for Slot in reverse Symbols'Range loop
         if Info.Stage = R.Evaluation and then Targets (Info.Sequence, Slot) >= 0.0 then
            S.Set_Target (Decisions, Slot, R.Key_At (Batch, Slot), Targets (Info.Sequence, Slot));
         end if;
      end loop;
   end On_Release;

   procedure Read (Key : K.Series; First, Last : C.Timestamp; Limit : Positive;
                   Visit : not null access procedure (Actual : K.Series; Item : B.Bar)) is
      Remaining : Natural := Limit;
   begin
      for Slot in Symbols'Range loop
         if Key.Symbol = Symbols (Slot) then
            for I in Days'Range loop
               declare
                  Label : constant C.Timestamp := Days (I) & "T05:00:00Z";
                  Open : constant B.Price := Opens (I, Slot);
                  Close : constant B.Price := Closes (I, Slot);
               begin
                  if Label >= First and then Label <= Last and then Open > 0.0 then
                     Visit (Key, B.Create (Symbols (Slot), Label, Open, B.Price'Max (Open, Close),
                                           B.Price'Min (Open, Close), Close, 0.0, Key.Provider, Key.Feed, Key.Adjustment));
                     Remaining := Remaining - 1;
                     exit when Remaining = 0;
                  end if;
               end;
            end loop;
            return;
         end if;
      end loop;
   end Read;

   function Image (Value : F.Metric) return String is
     (if Value.Available then Value.Value'Image else " unavailable");

   Input : aliased R.Snapshot;
   Self : Strategy;
   Sessions : C.Session_Lists.Vector;
   Schedule : BT.Execution_Schedule (Days'Range);
   Keys : R.Series_List (Symbols'Range);
begin
   for I in Days'Range loop
      Sessions.Append (C.Session'(Days (I), Days (I) & "T05:00:00Z", Days (I) & "T21:10:00Z"));
      Schedule (I) := (Days (I), Days (I) & "T14:30:00Z");
   end loop;
   for Slot in Keys'Range loop
      Keys (Keys'Last + Keys'First - Slot) :=
        (B.Synthetic, To_Unbounded_String (Symbols (Slot)), B.Synthetic_Feed, B.Raw,
         To_Unbounded_String ("1Day"), To_Unbounded_String ("USD"), To_Unbounded_String ("2024-01-01"));
   end loop;
   R.Admit (Input, (Days (1), Days (2), Days (8), Days (8) & "T23:59:59Z", R.Allow_Missing),
            C.Create_Calendar ("invented-portfolio-v1", "UTC", Days (1), Days (8), Sessions, Days'Length),
            Keys, Read'Access);
   declare
      Item : constant P.Result := P.Run (Input'Access, Self, Schedule, Settings);
      Report : constant P.Report := P.Summary (Item);
      Metrics : F.Summary renames Report.Metrics;
      procedure Emit (Bytes : String) is
      begin
         Put (Bytes);
      end Emit;
   begin
      if Ada.Command_Line.Argument_Count > 0 and then Ada.Command_Line.Argument (1) = "--trace" then
         P.Write_Trace (Item, Emit'Access);
         New_Line; --  Console framing, not part of the canonical trace.
      else
         Put_Line ("starting_usd " & M.Image (P.Initial_Balances (Item).Equity));
         Put_Line ("cash_usd " & M.Image (Report.Final.Cash));
         Put_Line ("invested_usd " & M.Image (Report.Final.Market_Value));
         Put_Line ("equity_usd " & M.Image (Report.Final.Equity));
         Put_Line ("net_profit_usd " & M.Image (Metrics.Net_Profit));
         Put_Line ("commission_usd " & M.Image (Report.Final.Commissions));
         Put_Line ("slippage_usd " & M.Image (Report.Final.Slippage));
         Put_Line ("buys" & Report.Buys'Image);
         Put_Line ("sells" & Report.Sells'Image);
         Put_Line ("cash_deferrals" & Report.Cash_Deferrals'Image);
         Put_Line ("missing_openings" & Report.Missing_Openings'Image);
         Put_Line ("unresolved_targets" & Report.Unresolved_Targets'Image);
         Put_Line ("stale_valuations" & Metrics.Stale_Valuations'Image);
         Put_Line ("total_return " & Metrics.Total_Return'Image);
         Put_Line ("max_drawdown " & Metrics.Maximum_Drawdown.Magnitude'Image);
         if Metrics.Maximum_Drawdown.Has_Loss then
            Put_Line ("peak " & Metrics.Maximum_Drawdown.Peak_At);
            Put_Line ("trough " & Metrics.Maximum_Drawdown.Trough_At);
         end if;
         Put_Line ("annualized_volatility" & Image (Metrics.Annualized_Volatility));
         Put_Line ("sharpe" & Image (Metrics.Sharpe));
         Put_Line ("cagr" & Image (Metrics.CAGR));
      end if;
   end;
end Example_Portfolio;