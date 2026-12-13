--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings;
with Ada.Strings.Fixed;
with Ada.Text_IO;
with GNAT.SHA256;
with Market.Backtest.Money;
with Market.Backtest.Performance;
with Market.Bars;
with Market.Indicators;
with Market.Reference;
with Market.Storage;
with Market.Strategies;
with Sparrow.Buffers;
with Sparrow.Json.Writers;

package body Research_Report is
   use Research_Config;
   use Ada.Text_IO;
   package W renames Sparrow.Json.Writers;
   package H renames GNAT.SHA256;
   package M renames BT.Money;
   package F renames BT.Performance;
   package B renames Market.Bars;
   package S renames Market.Strategies;

   function Trim (Text : String) return String is (Ada.Strings.Fixed.Trim (Text, Ada.Strings.Both));

   function Shares (Value : S.Target_Quantity) return String is
     (M.Image (M.Amount'Integer_Value (Value)));

   function Threshold (Value : Market.Indicators.Value) return String is
      use type Market.Indicators.Value;
   begin
      --  The application admits at most eight decimal places in 0 .. 100.
      --  Rounding back to this grid recovers the typed parameter's decimal.
      return M.Image (M.Amount (Value * 100_000_000.0));
   end Threshold;

   procedure Frame (Ctx : in out H.Context; Text : String) is
   begin
      H.Update (Ctx, Trim (Text'Length'Image) & ":");
      H.Update (Ctx, Text);
   end Frame;

   procedure Write (Item : P.Result; Settings : Configuration; Mode : Format) is
      Trace_Hash, Schedule_Hash, Identity : H.Context := H.Initial_Context;
      Buffer : Sparrow.Buffers.Buffer;
      Writer : W.Writer;
      Depth : Natural := 0;
      Finance : constant P.Configuration := P.Settings_Of (Item);
      Report : constant P.Report := P.Summary (Item);
      A : P.Balances renames Report.Final;
      Metrics : F.Summary renames Report.Metrics;

      procedure Hash_Trace (Bytes : String) is
      begin
         H.Update (Trace_Hash, Bytes);
      end Hash_Trace;

      procedure Emit_Trace (Bytes : String) is
      begin
         Put (Bytes);
      end Emit_Trace;

      procedure Label (Name, Value : String) is
      begin
         Put_Line ((1 .. Depth * 2 => ' ') & Name & ": " & Value);
      end Label;

      procedure Text (Name, Value : String) is
      begin
         if Mode = JSON then
            W.Member (Writer, Buffer, Sparrow.UTF8_String (Name), Sparrow.UTF8_String (Value));
         else
            Label (Name, Value);
         end if;
      end Text;

      procedure Count (Name : String; Value : Natural) is
      begin
         if Mode = JSON then
            W.Member (Writer, Buffer, Sparrow.UTF8_String (Name), Long_Long_Integer (Value));
         else
            Label (Name, Trim (Value'Image));
         end if;
      end Count;

      procedure Missing (Name : String) is
      begin
         if Mode = JSON then
            W.Key (Writer, Buffer, Sparrow.UTF8_String (Name));
            W.Null_Value (Writer, Buffer);
         else
            Label (Name, "unavailable");
         end if;
      end Missing;

      procedure Ratio (Name : String; Value : F.Ratio) is
         use type F.Ratio;
      begin
         if not (Value >= F.Ratio'First and then Value <= F.Ratio'Last) then
            Missing (Name);
         elsif Mode = JSON then
            W.Key (Writer, Buffer, Sparrow.UTF8_String (Name));
            --  Preserve the framework's extended-precision exponent range.
            W.Raw_Value (Writer, Buffer, Sparrow.UTF8_String (Trim (Value'Image)));
         else
            Label (Name, Trim (Value'Image));
         end if;
      end Ratio;

      procedure Ratio (Name : String; Value : F.Metric) is
      begin
         if Value.Available then
            Ratio (Name, Value.Value);
         else
            Missing (Name);
         end if;
      end Ratio;

      procedure Open_Object (Name : String := "") is
      begin
         if Mode = JSON then
            if Name /= "" then
               W.Key (Writer, Buffer, Sparrow.UTF8_String (Name));
            end if;
            W.Begin_Object (Writer, Buffer);
         elsif Name /= "" then
            Label (Name, "");
            Depth := Depth + 1;
         end if;
      end Open_Object;

      procedure Close_Object (Named : Boolean := True) is
      begin
         if Mode = JSON then
            W.End_Object (Writer, Buffer);
         elsif Named then
            Depth := Depth - 1;
         end if;
      end Close_Object;

      procedure Series (Key : Market.Storage.Series) is
         use U;
      begin
         Open_Object ("series");
         Text ("provider", B.Image (Key.Provider));
         Text ("symbol", To_String (Key.Symbol));
         Text ("feed", B.Image (Key.Feed));
         Text ("adjustment", B.Image (Key.Adjustment));
         Text ("timeframe", To_String (Key.Timeframe));
         Text ("currency", To_String (Key.Currency));
         Text ("asof", To_String (Key.Asof));
         Close_Object;
      end Series;

      procedure Target (Name : String; Value : BT.Target_Intent) is
      begin
         if Value.Present then
            Open_Object (Name);
            Text ("shares", Shares (Value.Target));
            Count ("origin_sequence", Value.Origin.Sequence);
            Text ("origin_available_at", Value.Origin.Available_At);
            Close_Object;
         else
            Missing (Name);
         end if;
      end Target;

      procedure Parameter (Name, Value : String) is
      begin
         Frame (Identity, Name);
         Frame (Identity, Value);
         Text (Name, Value);
      end Parameter;

      procedure Parameters is
         Choice : Rule renames Settings.Strategy;
      begin
         Open_Object ("parameters");
         case Choice.Kind is
            when Cash => null;
            when Buy_Hold => Parameter ("target_shares", Shares (Choice.Buy.Long_Target));
            when Dual_SMA =>
               Parameter ("fast_period", Trim (Choice.SMA.Fast'Image));
               Parameter ("slow_period", Trim (Choice.SMA.Slow'Image));
               Parameter ("target_shares", Shares (Choice.SMA.Long_Target));
            when RSI =>
               Parameter ("period", Trim (Choice.RSI_Settings.Period'Image));
               Parameter ("entry_threshold", Threshold (Choice.RSI_Settings.Entry_Level));
               Parameter ("exit_threshold", Threshold (Choice.RSI_Settings.Exit_Level));
               Parameter ("target_shares", Shares (Choice.RSI_Settings.Long_Target));
         end case;
         Close_Object;
      end Parameters;

      Annualization : constant String := "scheduled-sample-returns-zero-risk-free-act365-v1";
   begin
      if Mode = Trace then
         P.Write_Trace (Item, Emit_Trace'Access);
         New_Line; --  Console framing, not part of the canonical trace or hash.
         return;
      end if;
      P.Write_Trace (Item, Hash_Trace'Access);
      if Mode = JSON then
         Sparrow.Buffers.Allocate (Buffer, 65_536);
      end if;
      Frame (Schedule_Hash, "market-opening-schedule-v1");
      Frame (Schedule_Hash, Trim (Settings.Sessions'Image));
      for Opening of Settings.Schedule loop
         Frame (Schedule_Hash, Opening.Day);
         Frame (Schedule_Hash, Opening.Opens_At);
      end loop;

      Open_Object;
      Count ("schema_version", 1);
      Open_Object ("run");
      Frame (Identity, "market-research-run-v1");
      Frame (Identity, P.Replay_Digest (Item));
      Frame (Identity, H.Digest (Schedule_Hash));
      Frame (Identity, H.Digest (Trace_Hash));
      Frame (Identity, Annualization);
      Frame (Identity, Name (Settings.Strategy.Kind));
      Frame (Identity, Trim (Market.Reference.Implementation_Version'Image));
      Text ("strategy", Name (Settings.Strategy.Kind));
      Count ("strategy_version", Market.Reference.Implementation_Version);
      Parameters;
      Text ("run_sha256", H.Digest (Identity));
      Text ("replay_sha256", P.Replay_Digest (Item));
      Text ("opening_schedule_sha256", H.Digest (Schedule_Hash));
      Text ("financial_trace_sha256", H.Digest (Trace_Hash));
      Text ("replay_start", Settings.Scope.Replay_Start);
      Text ("evaluation_start", Settings.Scope.Evaluation_Start);
      Text ("replay_end", Settings.Scope.Replay_End);
      Text ("availability_cutoff", Settings.Scope.Availability_Cutoff);
      Text ("missing_policy", (case Settings.Scope.Missing is
                                  when R.Require_Complete => "complete", when R.Allow_Missing => "allow-missing"));
      Text ("execution_model", "cash-constrained-next-open");
      Count ("execution_version", P.Execution_Version);
      Text ("accounting_model", "weighted-average-usd");
      Count ("accounting_version", P.Accounting_Version);
      Text ("annualization", Annualization);
      Count ("periods_per_year", Finance.Periods);
      Text ("maximum_target_quantity", Shares (Finance.Ceiling));
      Text ("fixed_commission", M.Image (Finance.Commission.Fixed));
      Count ("commission_bps", Finance.Commission.Rate);
      Count ("slippage_bps", Finance.Slippage);
      Close_Object;

      Open_Object ("portfolio");
      Text ("starting_capital", M.Image (Finance.Starting_Capital));
      Text ("final_cash", M.Image (A.Cash));
      Text ("final_invested_value", M.Image (A.Market_Value));
      Text ("final_equity", M.Image (A.Equity));
      Text ("net_profit", M.Image (Metrics.Net_Profit));
      Text ("remaining_basis", M.Image (A.Basis));
      Text ("realized_pnl", M.Image (A.Realized));
      Text ("unrealized_pnl", M.Image (A.Unrealized));
      Text ("commissions", M.Image (A.Commissions));
      Text ("modeled_slippage", M.Image (A.Slippage));
      Text ("buy_notional", M.Image (A.Buy_Notional));
      Text ("sell_notional", M.Image (A.Sell_Notional));
      Close_Object;

      Open_Object ("performance");
      Ratio ("total_return", Metrics.Total_Return);
      Ratio ("cagr", Metrics.CAGR);
      Ratio ("maximum_drawdown", Metrics.Maximum_Drawdown.Magnitude);
      if Metrics.Maximum_Drawdown.Has_Loss then
         Text ("peak_at", Metrics.Maximum_Drawdown.Peak_At);
         Text ("trough_at", Metrics.Maximum_Drawdown.Trough_At);
      else
         Missing ("peak_at");
         Missing ("trough_at");
      end if;
      Ratio ("annualized_volatility", Metrics.Annualized_Volatility);
      Ratio ("sharpe", Metrics.Sharpe);
      Count ("evaluation_valuations", P.Release_Count (Item, R.Evaluation));
      Count ("stale_valuations", Metrics.Stale_Valuations);
      Count ("undefined_returns", Metrics.Undefined_Returns);
      Close_Object;

      Open_Object ("execution");
      Count ("accepted_intentions", Report.Intentions);
      Count ("buy_fills", Report.Buys);
      Count ("sell_fills", Report.Sells);
      Count ("cash_deferrals", Report.Cash_Deferrals);
      Count ("missing_openings", Report.Missing_Openings);
      Count ("unresolved_final_targets", Report.Unresolved_Targets);
      Close_Object;

      if Mode = JSON then
         W.Key (Writer, Buffer, "positions");
         W.Begin_Array (Writer, Buffer);
      end if;
      for Slot in 1 .. P.Instrument_Count (Item) loop
         declare
            Position : constant P.Position := P.Position_At (Item, Slot);
         begin
            Open_Object ((if Mode = JSON then "" else "position " & Trim (Slot'Image)));
            Series (Position.Key);
            Text ("shares", Shares (Position.Shares));
            Text ("remaining_basis", M.Image (Position.Basis));
            Text ("invested_value", M.Image (Position.Market_Value));
            Text ("realized_pnl", M.Image (Position.Realized));
            Text ("unrealized_pnl", M.Image (Position.Unrealized));
            Target ("desired", Position.Desired);
            Target ("unresolved", Position.Unresolved);
            Close_Object (Mode /= JSON);
         end;
      end loop;
      if Mode = JSON then
         W.End_Array (Writer, Buffer);
         Close_Object (False);
         if not W.Well_Formed (Writer) or else not W.Complete (Writer) or else Buffer.Overflowed then
            raise Program_Error;
         end if;
         Put_Line (Sparrow.Buffers.Content (Buffer));
         Sparrow.Buffers.Free (Buffer);
      end if;
   exception
      when others =>
         Sparrow.Buffers.Free (Buffer);
         raise;
   end Write;
end Research_Report;