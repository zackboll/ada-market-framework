--  SPDX-License-Identifier: Apache-2.0

with GNAT.SHA256;
with Market.Backtest.Intraday;
with Market.Backtest.Money;
with Market.Bars;
with Market.Reference.Intraday;
with Market.Storage;
with Sparrow.Buffers;
with Sparrow.Json.Builders;

package body Research_Report.Minute is
   use Research_Config, Research_Config.Minute;
   package H renames GNAT.SHA256;
   package M renames BT.Money;
   package B renames Market.Bars;
   use type MF.Ratio;

   Max_Report : constant := 64_512;

   function Image (Value : MF.Ratio) return String is (Trim (Value'Image));

   function Trace_Digest (Item : MP.Result) return Digest is
      Context : H.Context := H.Initial_Context;
      procedure Add (Bytes : String) is
      begin
         H.Update (Context, Bytes);
      end Add;
   begin
      MP.Write_Trace (Item, Add'Access);
      return H.Digest (Context);
   end Trace_Digest;

   function Identity
     (Item : MP.Result; Settings : Research_Config.Minute.Configuration; Trace_Hash : Digest) return Digest
   is
      Context : H.Context := H.Initial_Context;
      Finance : constant MP.Configuration := MP.Settings_Of (Item);
      procedure Parameter (Name, Value : String) is
      begin
         Frame (Context, Name);
         Frame (Context, Value);
      end Parameter;
   begin
      Frame (Context, "market-research-minute-run-v1");
      Frame (Context, MP.Replay_Digest (Item));
      Frame (Context, Trace_Hash);
      Frame (Context, Execution_Model);
      Frame (Context, M.Image (Finance.Starting_Capital));
      Frame (Context, Shares (Finance.Ceiling));
      Frame (Context, M.Image (Finance.Commission.Fixed));
      Frame (Context, Trim (Finance.Commission.Rate'Image));
      Frame (Context, Trim (Finance.Slippage'Image));
      Frame (Context, Performance_Model);
      Frame (Context, Trim (Settings.Frequency'Image));
      Frame (Context, Name (Settings.Strategy.Kind));
      Frame (Context, Trim (Market.Reference.Intraday.Implementation_Version'Image));
      Parameters (Settings.Strategy, Parameter'Access);
      return H.Digest (Context);
   end Identity;

   function Summary
     (Item : MP.Result; Totals : MF.Summary; Settings : Research_Config.Minute.Configuration;
      Trace_Hash, Run_Hash : Digest) return String
   is
      Buffer : aliased Sparrow.Buffers.Buffer;

      procedure Write is
         Json : Sparrow.Json.Builders.Builder (Buffer'Access);
         Finance : constant MP.Configuration := MP.Settings_Of (Item);
         Stats : constant MP.Statistics := MP.Summary (Item);

         procedure Text (Name : Sparrow.UTF8_String; Value : String) is
         begin
            Json.Member (Name, Sparrow.UTF8_String (Value));
         end Text;
         procedure Count (Name : Sparrow.UTF8_String; Value : Natural) is
         begin
            Json.Member (Name, Long_Long_Integer (Value));
         end Count;
         procedure Exact (Name : Sparrow.UTF8_String; Value : M.Amount) is
         begin
            Text (Name, M.Image (Value));
         end Exact;
         procedure Open (Name : Sparrow.UTF8_String) is
         begin
            Json.Key (Name);
            Json.Begin_Object;
         end Open;
         procedure Ratio (Name : Sparrow.UTF8_String; Value : MF.Metric) is
         begin
            if Value.Available and then Value.Value in MF.Ratio'First .. MF.Ratio'Last then
               Text (Name, Image (Value.Value));
            else
               Json.Null_Member (Name);
            end if;
         end Ratio;
         procedure Parameter (Name, Value : String) is
         begin
            Text (Sparrow.UTF8_String (Name), Value);
         end Parameter;

         procedure Target (Name : Sparrow.UTF8_String; Value : BT.Intraday.Target_Intent) is
         begin
            if Value.Present then
               Open (Name);
               Count ("sequence", Value.Origin.Sequence);
               Text ("label", Value.Origin.Label);
               Text ("available_at", Value.Origin.Available_At);
               Text ("target", Shares (Value.Target));
               Json.End_Object;
            else
               Json.Null_Member (Name);
            end if;
         end Target;

         procedure Location (Name : Sparrow.UTF8_String; Present : Boolean; Value : MF.Location) is
         begin
            if Present then
               Open (Name);
               Count ("evaluation", Value.Evaluation);
               Count ("sequence", Value.Timing.Sequence);
               Text ("day", Value.Timing.Day);
               Count ("interval", Value.Timing.Interval_Index);
               Text ("label", Value.Timing.Label);
               Text ("at", Value.At_Time);
               Exact ("equity", Value.Equity);
               Json.End_Object;
            else
               Json.Null_Member (Name);
            end if;
         end Location;

         procedure View (Name : Sparrow.UTF8_String; Value : MF.Statistics) is
            Loss : MF.Drawdown renames Value.Maximum_Drawdown;
         begin
            Open (Name);
            Count ("count", Value.Count);
            Count ("undefined_returns", Value.Undefined);
            Count ("stale_valuations", Value.Stale_Valuations);
            Exact ("net_profit", Value.Net_Profit);
            Text ("total_return", Image (Value.Total_Return));
            Ratio ("mean_return", Value.Mean);
            Ratio ("deviation", Value.Deviation);
            Ratio ("sharpe", Value.Sharpe);
            Open ("maximum_drawdown");
            Exact ("loss", Loss.Loss);
            Text ("fraction", Image (Loss.Magnitude));
            Location ("peak", Loss.Has_Loss, Loss.Peak);
            Location ("trough", Loss.Has_Loss, Loss.Trough);
            Location ("recovery", Loss.Has_Loss and then Loss.Recovered, Loss.Recovery);
            Json.End_Object;
            Json.End_Object;
         end View;

         procedure Position (Slot : Positive) is
            Value : constant MP.Position := MP.Position_At (Item, Slot);
            Mark : constant MP.Closing_Mark := MP.Mark_At (Item, Stats.Coverage.Releases, Slot);
            Key : Market.Storage.Series renames Value.Key;
         begin
            Json.Begin_Object;
            Open ("series");
            Text ("provider", B.Image (Key.Provider));
            Text ("symbol", U.To_String (Key.Symbol));
            Text ("feed", B.Image (Key.Feed));
            Text ("adjustment", B.Image (Key.Adjustment));
            Text ("timeframe", U.To_String (Key.Timeframe));
            Text ("currency", U.To_String (Key.Currency));
            Text ("asof", U.To_String (Key.Asof));
            Json.End_Object;
            Text ("shares", Shares (Value.Shares));
            Exact ("remaining_basis", Value.Basis);
            Exact ("invested_value", Value.Market_Value);
            Exact ("realized_pnl", Value.Realized);
            Exact ("unrealized_pnl", Value.Unrealized);
            if Mark.Present then
               Open ("mark");
               Text ("price", M.Image (M.Amount'Integer_Value (Mark.Price)));
               Count ("sequence", Mark.Origin.Sequence);
               Text ("day", Mark.Origin.Day);
               Text ("label", Mark.Origin.Label);
               Text ("available_at", Mark.Origin.Available_At);
               Json.Member ("stale", Mark.Stale);
               Json.End_Object;
            else
               Json.Null_Member ("mark");
            end if;
            Target ("desired", Value.Desired);
            Target ("unresolved", Value.Unresolved);
            Json.End_Object;
         end Position;
      begin
         Json.Begin_Object;
         Open ("run");
         Text ("strategy", Name (Settings.Strategy.Kind));
         Count ("strategy_version", Market.Reference.Intraday.Implementation_Version);
         Open ("parameters");
         Parameters (Settings.Strategy, Parameter'Access);
         Json.End_Object;
         Text ("run_sha256", Run_Hash);
         Text ("replay_sha256", MP.Replay_Digest (Item));
         Text ("financial_trace_sha256", Trace_Hash);
         Text ("replay_start", Settings.Scope.First);
         Text ("evaluation_start", Settings.Scope.Evaluation_Start);
         Text ("replay_end", Settings.Scope.Last);
         Count ("availability_lag_seconds", Settings.Scope.Lag);
         Text ("availability_cutoff", Settings.Scope.Availability_Cutoff);
         Text ("missing_policy", (case Settings.Scope.Missing is
                                     when R.Require_Complete => "complete", when R.Allow_Missing => "allow-missing"));
         Text ("execution_model", Execution_Model);
         Text ("accounting_model", "weighted-average-usd-v1");
         Text ("performance_model", Performance_Model);
         Count ("sessions_per_year", Settings.Frequency);
         Text ("maximum_target_quantity", Shares (Finance.Ceiling));
         Exact ("fixed_commission", Finance.Commission.Fixed);
         Count ("commission_bps", Finance.Commission.Rate);
         Count ("slippage_bps", Finance.Slippage);
         Json.End_Object;

         Open ("portfolio");
         Exact ("starting_capital", Finance.Starting_Capital);
         Exact ("final_cash", Stats.Final.Cash);
         Exact ("final_invested_value", Stats.Final.Market_Value);
         Exact ("final_equity", Stats.Final.Equity);
         Exact ("net_profit", Stats.Net_Profit);
         Exact ("remaining_basis", Stats.Final.Basis);
         Exact ("realized_pnl", Stats.Final.Realized);
         Exact ("unrealized_pnl", Stats.Final.Unrealized);
         Exact ("commissions", Stats.Final.Commissions);
         Exact ("modeled_slippage", Stats.Final.Slippage);
         Exact ("buy_notional", Stats.Final.Buy_Notional);
         Exact ("sell_notional", Stats.Final.Sell_Notional);
         Json.End_Object;

         Open ("performance");
         View ("releases", Totals.Releases);
         View ("sessions", Totals.Sessions);
         Count ("sessions_with_stale", Totals.Sessions_With_Stale);
         Ratio ("annualized_volatility", Totals.Annualized_Volatility);
         Ratio ("annualized_sharpe", Totals.Annualized_Sharpe);
         Ratio ("cagr", Totals.CAGR);
         Json.End_Object;

         Open ("execution");
         Count ("scheduled_slots", Stats.Coverage.Expected);
         Count ("observations", Stats.Coverage.Present);
         Count ("accepted_intentions", Stats.Intentions);
         Count ("buy_fills", Stats.Buys);
         Count ("sell_fills", Stats.Sells);
         Count ("cash_deferrals", Stats.Cash_Deferrals);
         Count ("missing_openings", Stats.Missing_Openings);
         Count ("unresolved_final_targets", Stats.Unresolved);
         Json.End_Object;

         Json.Key ("positions");
         Json.Begin_Array;
         for Slot in 1 .. MP.Instrument_Count (Item) loop
            Position (Slot);
         end loop;
         Json.End_Array;
         Json.End_Object;
         if not Json.Complete or else Buffer.Overflowed then
            raise Program_Error with "minute_report_limit";
         end if;
      end Write;
   begin
      Sparrow.Buffers.Allocate (Buffer, Max_Report);
      Write;
      return Result : constant String := Sparrow.Buffers.Content (Buffer) do
         Sparrow.Buffers.Free (Buffer);
      end return;
   exception
      when others =>
         Sparrow.Buffers.Free (Buffer);
         raise;
   end Summary;
end Research_Report.Minute;
