--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar.Arithmetic;
with Ada.Calendar.Formatting;
with GNAT.SHA256;
with Market.Backtest.Intraday;
with Market.Backtest.Money;
with Market.Bars;
with Market.Reference.Intraday;
with Market.Storage;
with Sparrow.Buffers;
with Sparrow.Json.Builders; use Sparrow.Json.Builders;

package body Research_Report.Minute is
   use Research_Config, Research_Config.Minute;
   package H renames GNAT.SHA256;
   package M renames BT.Money;
   package B renames Market.Bars;
   use type MF.Ratio, M.Amount, Market.Storage.Series, Market.Strategies.Target_Quantity;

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

   function Seconds_Between (First, Last : Market.Collection.Timestamp) return Long_Long_Integer is
      use Ada.Calendar;
      function UTC (Stamp : Market.Collection.Timestamp) return Time is
         Image : constant String := Stamp (1 .. 10) & ' ' & Stamp (12 .. 19);
      begin
         return Formatting.Value (Image, Time_Zone => 0);
      end UTC;
      Days : Arithmetic.Day_Count;
      Seconds : Duration;
      Leaps : Arithmetic.Leap_Seconds_Count;
   begin
      Arithmetic.Difference (UTC (Last), UTC (First), Days, Seconds, Leaps);
      return Long_Long_Integer (Days) * 86_400 + Long_Long_Integer (Seconds);
   end Seconds_Between;

   --  Members that the summary and the comparison share.

   procedure Text (Json : in out Builder; Name : Sparrow.UTF8_String; Value : String) is
   begin
      Json.Member (Name, Sparrow.UTF8_String (Value));
   end Text;

   procedure Count (Json : in out Builder; Name : Sparrow.UTF8_String; Value : Natural) is
   begin
      Json.Member (Name, Long_Long_Integer (Value));
   end Count;

   procedure Exact (Json : in out Builder; Name : Sparrow.UTF8_String; Value : M.Amount) is
   begin
      Text (Json, Name, M.Image (Value));
   end Exact;

   procedure Open (Json : in out Builder; Name : Sparrow.UTF8_String) is
   begin
      Json.Key (Name);
      Json.Begin_Object;
   end Open;

   procedure Ratio (Json : in out Builder; Name : Sparrow.UTF8_String; Value : MF.Metric) is
   begin
      if Value.Available and then Value.Value in MF.Ratio'First .. MF.Ratio'Last then
         Text (Json, Name, Image (Value.Value));
      else
         Json.Null_Member (Name);
      end if;
   end Ratio;

   procedure Series (Json : in out Builder; Key : Market.Storage.Series) is
   begin
      Open (Json, "series");
      Text (Json, "provider", B.Image (Key.Provider));
      Text (Json, "symbol", U.To_String (Key.Symbol));
      Text (Json, "feed", B.Image (Key.Feed));
      Text (Json, "adjustment", B.Image (Key.Adjustment));
      Text (Json, "timeframe", U.To_String (Key.Timeframe));
      Text (Json, "currency", U.To_String (Key.Currency));
      Text (Json, "asof", U.To_String (Key.Asof));
      Json.End_Object;
   end Series;

   procedure Target (Json : in out Builder; Name : Sparrow.UTF8_String; Value : BT.Intraday.Target_Intent) is
   begin
      if Value.Present then
         Open (Json, Name);
         Count (Json, "sequence", Value.Origin.Sequence);
         Text (Json, "label", Value.Origin.Label);
         Text (Json, "available_at", Value.Origin.Available_At);
         Text (Json, "target", Shares (Value.Target));
         Json.End_Object;
      else
         Json.Null_Member (Name);
      end if;
   end Target;

   procedure Location (Json : in out Builder; Name : Sparrow.UTF8_String; Present : Boolean; Value : MF.Location) is
   begin
      if Present then
         Open (Json, Name);
         Count (Json, "evaluation", Value.Evaluation);
         Count (Json, "sequence", Value.Timing.Sequence);
         Text (Json, "day", Value.Timing.Day);
         Count (Json, "interval", Value.Timing.Interval_Index);
         Text (Json, "label", Value.Timing.Label);
         Text (Json, "at", Value.At_Time);
         Exact (Json, "equity", Value.Equity);
         Json.End_Object;
      else
         Json.Null_Member (Name);
      end if;
   end Location;

   procedure View (Json : in out Builder; Name : Sparrow.UTF8_String; Value : MF.Statistics) is
      Loss : MF.Drawdown renames Value.Maximum_Drawdown;
   begin
      Open (Json, Name);
      Count (Json, "count", Value.Count);
      Count (Json, "undefined_returns", Value.Undefined);
      Count (Json, "stale_valuations", Value.Stale_Valuations);
      Exact (Json, "net_profit", Value.Net_Profit);
      Text (Json, "total_return", Image (Value.Total_Return));
      Ratio (Json, "mean_return", Value.Mean);
      Ratio (Json, "deviation", Value.Deviation);
      Ratio (Json, "sharpe", Value.Sharpe);
      Open (Json, "maximum_drawdown");
      Exact (Json, "loss", Loss.Loss);
      Text (Json, "fraction", Image (Loss.Magnitude));
      Location (Json, "peak", Loss.Has_Loss, Loss.Peak);
      Location (Json, "trough", Loss.Has_Loss, Loss.Trough);
      Location (Json, "recovery", Loss.Has_Loss and then Loss.Recovered, Loss.Recovery);
      Json.End_Object;
      Json.End_Object;
   end View;

   procedure Performance (Json : in out Builder; Totals : MF.Summary) is
   begin
      Open (Json, "performance");
      View (Json, "releases", Totals.Releases);
      View (Json, "sessions", Totals.Sessions);
      Count (Json, "sessions_with_stale", Totals.Sessions_With_Stale);
      Ratio (Json, "annualized_volatility", Totals.Annualized_Volatility);
      Ratio (Json, "annualized_sharpe", Totals.Annualized_Sharpe);
      Ratio (Json, "cagr", Totals.CAGR);
      Json.End_Object;
   end Performance;

   --  Final balances without the enclosing object.
   procedure Balances (Json : in out Builder; Stats : MP.Statistics) is
   begin
      Exact (Json, "final_cash", Stats.Final.Cash);
      Exact (Json, "final_invested_value", Stats.Final.Market_Value);
      Exact (Json, "final_equity", Stats.Final.Equity);
      Exact (Json, "net_profit", Stats.Net_Profit);
      Exact (Json, "remaining_basis", Stats.Final.Basis);
      Exact (Json, "realized_pnl", Stats.Final.Realized);
      Exact (Json, "unrealized_pnl", Stats.Final.Unrealized);
      Exact (Json, "commissions", Stats.Final.Commissions);
      Exact (Json, "modeled_slippage", Stats.Final.Slippage);
      Exact (Json, "buy_notional", Stats.Final.Buy_Notional);
      Exact (Json, "sell_notional", Stats.Final.Sell_Notional);
   end Balances;

   --  Encodes one object into a bounded buffer.
   function Encoded (Write : not null access procedure (Json : in out Builder)) return String is
      Buffer : aliased Sparrow.Buffers.Buffer;
      procedure Fill is
         Json : Builder (Buffer'Access);
      begin
         Json.Begin_Object;
         Write (Json);
         Json.End_Object;
         if not Json.Complete or else Buffer.Overflowed then
            raise Program_Error with "minute_report_limit";
         end if;
      end Fill;
   begin
      Sparrow.Buffers.Allocate (Buffer, Max_Report);
      Fill;
      return Result : constant String := Sparrow.Buffers.Content (Buffer) do
         Sparrow.Buffers.Free (Buffer);
      end return;
   exception
      when others =>
         Sparrow.Buffers.Free (Buffer);
         raise;
   end Encoded;

   function Summary
     (Item : MP.Result; Totals : MF.Summary; Settings : Research_Config.Minute.Configuration;
      Trace_Hash, Run_Hash : Digest) return String
   is
      procedure Write (Json : in out Builder) is
         Finance : constant MP.Configuration := MP.Settings_Of (Item);
         Stats : constant MP.Statistics := MP.Summary (Item);

         procedure Parameter (Name, Value : String) is
         begin
            Text (Json, Sparrow.UTF8_String (Name), Value);
         end Parameter;

         procedure Position (Slot : Positive) is
            Value : constant MP.Position := MP.Position_At (Item, Slot);
            Mark : constant MP.Closing_Mark := MP.Mark_At (Item, Stats.Coverage.Releases, Slot);
         begin
            Json.Begin_Object;
            Series (Json, Value.Key);
            Text (Json, "shares", Shares (Value.Shares));
            Exact (Json, "remaining_basis", Value.Basis);
            Exact (Json, "invested_value", Value.Market_Value);
            Exact (Json, "realized_pnl", Value.Realized);
            Exact (Json, "unrealized_pnl", Value.Unrealized);
            if Mark.Present then
               Open (Json, "mark");
               Exact (Json, "price", M.Amount'Integer_Value (Mark.Price));
               Count (Json, "sequence", Mark.Origin.Sequence);
               Text (Json, "day", Mark.Origin.Day);
               Text (Json, "label", Mark.Origin.Label);
               Text (Json, "available_at", Mark.Origin.Available_At);
               Json.Member ("stale", Mark.Stale);
               Json.End_Object;
            else
               Json.Null_Member ("mark");
            end if;
            Target (Json, "desired", Value.Desired);
            Target (Json, "unresolved", Value.Unresolved);
            Json.End_Object;
         end Position;
      begin
         Open (Json, "run");
         Text (Json, "strategy", Name (Settings.Strategy.Kind));
         Count (Json, "strategy_version", Market.Reference.Intraday.Implementation_Version);
         Open (Json, "parameters");
         Parameters (Settings.Strategy, Parameter'Access);
         Json.End_Object;
         Text (Json, "run_sha256", Run_Hash);
         Text (Json, "replay_sha256", MP.Replay_Digest (Item));
         Text (Json, "financial_trace_sha256", Trace_Hash);
         Text (Json, "replay_start", Settings.Scope.First);
         Text (Json, "evaluation_start", Settings.Scope.Evaluation_Start);
         Text (Json, "replay_end", Settings.Scope.Last);
         Count (Json, "availability_lag_seconds", Settings.Scope.Lag);
         Text (Json, "availability_cutoff", Settings.Scope.Availability_Cutoff);
         Text (Json, "missing_policy", (case Settings.Scope.Missing is
                                           when R.Require_Complete => "complete", when R.Allow_Missing => "allow-missing"));
         Text (Json, "execution_model", Execution_Model);
         Text (Json, "accounting_model", "weighted-average-usd-v1");
         Text (Json, "performance_model", Performance_Model);
         Count (Json, "sessions_per_year", Settings.Frequency);
         Text (Json, "maximum_target_quantity", Shares (Finance.Ceiling));
         Exact (Json, "fixed_commission", Finance.Commission.Fixed);
         Count (Json, "commission_bps", Finance.Commission.Rate);
         Count (Json, "slippage_bps", Finance.Slippage);
         Json.End_Object;

         Open (Json, "portfolio");
         Exact (Json, "starting_capital", Finance.Starting_Capital);
         Balances (Json, Stats);
         Json.End_Object;

         Performance (Json, Totals);

         Open (Json, "execution");
         Count (Json, "scheduled_slots", Stats.Coverage.Expected);
         Count (Json, "observations", Stats.Coverage.Present);
         Count (Json, "accepted_intentions", Stats.Intentions);
         Count (Json, "buy_fills", Stats.Buys);
         Count (Json, "sell_fills", Stats.Sells);
         Count (Json, "cash_deferrals", Stats.Cash_Deferrals);
         Count (Json, "missing_openings", Stats.Missing_Openings);
         Count (Json, "unresolved_final_targets", Stats.Unresolved);
         Json.End_Object;

         Json.Key ("positions");
         Json.Begin_Array;
         for Slot in 1 .. MP.Instrument_Count (Item) loop
            Position (Slot);
         end loop;
         Json.End_Array;
      end Write;
   begin
      return Encoded (Write'Access);
   end Summary;

   function Comparison (Item : MB.Result; Ledger : MP.Result) return String is
      Log : constant MB.Evidence := MB.Execution (Item);
      Choice : constant MB.Definition := MB.Policy_Of (Item);
      Totals : constant ML.Comparison := MB.Summary_Of (Item);

      --  Canonical slot of the purchased series, or 0 for cash.
      function Chosen_Slot return Natural is
      begin
         if Choice.Mode in MB.Cash then
            return 0;
         end if;
         for Slot in 1 .. MP.Instrument_Count (Ledger) loop
            if MP.Position_At (Ledger, Slot).Key = Choice.Key then
               return Slot;
            end if;
         end loop;
         raise Program_Error with "benchmark_slot";
      end Chosen_Slot;
      Slot : constant Natural := Chosen_Slot;

      procedure Write (Json : in out Builder) is
         Finance : MP.Configuration renames Log.Benchmark_Settings;
         Active : constant MP.Statistics := MP.Summary (Ledger);
         Own_Costs : constant M.Amount := Active.Final.Commissions + Active.Final.Slippage;
         Passive_Costs : constant M.Amount := Log.Account.Final.Commissions + Log.Account.Final.Slippage;

         procedure Relative (Name : Sparrow.UTF8_String; Value : ML.View) is
            Worst : ML.Episode renames Value.Maximum_Drawdown;
         begin
            Open (Json, Name);
            Count (Json, "count", Value.Count);
            Count (Json, "undefined", Value.Undefined);
            Count (Json, "wins", Value.Wins);
            Count (Json, "losses", Value.Losses);
            Count (Json, "ties", Value.Ties);
            Count (Json, "winning_streak", Value.Winning_Streak);
            Count (Json, "losing_streak", Value.Losing_Streak);
            Ratio (Json, "mean", Value.Mean);
            Ratio (Json, "tracking_error", Value.Tracking_Error);
            Ratio (Json, "information_ratio", Value.Information_Ratio);
            Open (Json, "maximum_drawdown");
            Ratio (Json, "fraction", Worst.Magnitude);
            --  Evaluation numbers; peak 0 is the starting capital.
            if Worst.Trough = 0 then
               Json.Null_Member ("peak");
               Json.Null_Member ("trough");
            else
               Count (Json, "peak", Worst.Peak);
               Count (Json, "trough", Worst.Trough);
            end if;
            if Worst.Recovery = 0 then
               Json.Null_Member ("recovery");
            else
               Count (Json, "recovery", Worst.Recovery);
            end if;
            Json.End_Object;
            Json.End_Object;
         end Relative;

         procedure Acquisition (Event : MP.Opening_Event; Opening : BT.Intraday.Minute_Timing) is
         begin
            Open (Json, "acquisition");
            Count (Json, "sequence", Event.Sequence);
            Text (Json, "day", Opening.Day);
            Count (Json, "interval", Opening.Interval_Index);
            Text (Json, "opens_at", Opening.Label);
            Json.Member ("delay_seconds", Seconds_Between (Event.Pending.Origin.Available_At, Opening.Label));
            Text (Json, "quantity", Shares (Event.Quantity));
            Exact (Json, "open", M.Amount'Integer_Value (Event.Open_Price));
            Exact (Json, "price", M.Amount'Integer_Value (Event.Execution_Price));
            Exact (Json, "notional", Event.Notional);
            Exact (Json, "commission", Event.Commission);
            Exact (Json, "slippage", Event.Slippage);
            Exact (Json, "cash_before", Event.Cash_Before);
            Exact (Json, "cash_after", Event.Cash_After);
            Json.End_Object;
         end Acquisition;
      begin
         Open (Json, "policy");
         case Choice.Mode is
            when MB.Cash => Text (Json, "mode", "cash");
            when MB.Fixed_Shares =>
               Text (Json, "mode", "fixed_shares");
               Count (Json, "slot", Slot);
               Series (Json, Choice.Key);
               Text (Json, "shares", Shares (Choice.Shares));
            when MB.Allocated_Capital =>
               Text (Json, "mode", "allocated_capital");
               Count (Json, "slot", Slot);
               Series (Json, Choice.Key);
               Count (Json, "allocation_bps", Choice.Allocation);
         end case;
         Json.End_Object;

         Open (Json, "assumptions");
         Exact (Json, "starting_capital", Finance.Starting_Capital);
         Text (Json, "maximum_target_quantity", Shares (Finance.Ceiling));
         Exact (Json, "fixed_commission", Finance.Commission.Fixed);
         Count (Json, "commission_bps", Finance.Commission.Rate);
         Count (Json, "slippage_bps", Finance.Slippage);
         Count (Json, "sessions_per_year", Totals.Benchmark.Sessions_Per_Year);
         Text (Json, "execution_model", Execution_Model);
         Text (Json, "return_model", "price-return-no-dividends-zero-interest");
         Json.End_Object;

         Open (Json, "identity");
         Text (Json, "strategy_replay_sha256", Totals.Strategy.Replay_Digest);
         Text (Json, "benchmark_replay_sha256", Totals.Benchmark.Replay_Digest);
         Text (Json, "strategy_trace_sha256", Log.Strategy_Trace);
         Text (Json, "benchmark_trace_sha256", Log.Benchmark_Trace);
         Text (Json, "benchmark_sha256", Log.Benchmark_ID);
         Text (Json, "relative_sha256", Totals.Identity);
         Text (Json, "comparison_sha256", Log.Comparison_ID);
         Json.End_Object;

         Open (Json, "execution");
         Text (Json, "outcome",
               (if Choice.Mode in MB.Cash then "cash" elsif not Log.Desired.Present then "no_decision"
                elsif Log.Fill.Present then "acquired" elsif Log.Unresolved.Present then "pending" else "zero_target"));
         Count (Json, "passive_runs", Log.Passive_Runs);
         Target (Json, "desired", Log.Desired);
         --  The completed close that the decision was made from.
         if Log.Desired.Present then
            Exact (Json, "decision_close",
                   M.Amount'Integer_Value (MP.Mark_At (Ledger, Log.Desired.Origin.Sequence, Slot).Price));
         else
            Json.Null_Member ("decision_close");
         end if;
         Target (Json, "unresolved", Log.Unresolved);
         if Log.Fill.Present then
            Acquisition (Log.Fill.Event, Log.Fill.Opening);
         else
            Json.Null_Member ("acquisition");
         end if;
         Text (Json, "shares", Shares (Log.Held));
         Count (Json, "buy_fills", Log.Account.Buys);
         Count (Json, "cash_deferrals", Log.Account.Cash_Deferrals);
         Json.End_Object;

         Open (Json, "account");
         Balances (Json, Log.Account);
         Json.End_Object;

         Open (Json, "costs");
         Exact (Json, "strategy", Own_Costs);
         Exact (Json, "benchmark", Passive_Costs);
         Exact (Json, "difference", Own_Costs - Passive_Costs);
         Exact (Json, "excess_before_costs", Totals.Excess_Profit + (Own_Costs - Passive_Costs));
         Json.End_Object;

         Performance (Json, Totals.Benchmark);

         Open (Json, "relative");
         Exact (Json, "excess_profit", Totals.Excess_Profit);
         Text (Json, "excess_return", Image (Totals.Excess_Return));
         Ratio (Json, "terminal_wealth", Totals.Terminal_Wealth);
         Ratio (Json, "cumulative_return", Totals.Cumulative_Return);
         Relative ("releases", Totals.Releases);
         Relative ("sessions", Totals.Sessions);
         Ratio (Json, "annualized_tracking_error", Totals.Annualized_Tracking_Error);
         Ratio (Json, "annualized_information_ratio", Totals.Annualized_Information_Ratio);
         Json.End_Object;
      end Write;
   begin
      return Encoded (Write'Access);
   end Comparison;
end Research_Report.Minute;
