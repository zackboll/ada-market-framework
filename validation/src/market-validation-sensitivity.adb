--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Fixed;

package body Market.Validation.Sensitivity is
   use type Backtest.Money.Amount;

   function Classify (Net_Profit : Backtest.Money.Amount) return Profitability is
     (if Net_Profit > 0 then Profitable elsif Net_Profit < 0 then Unprofitable else Break_Even);

   function Trim (Value : String) return String is
     (Ada.Strings.Fixed.Trim (Value, Ada.Strings.Left));

   procedure Frame (Hash : in out GNAT.SHA256.Context; Value : String) is
   begin
      GNAT.SHA256.Update (Hash, Trim (Value'Length'Image) & ":" & Value);
   end Frame;

   function Compare (Observed, Reference : Backtest.Portfolios.Report) return Comparison is
      use type Backtest.Performance.Ratio;
      O : Backtest.Portfolios.Balances renames Observed.Final;
      B : Backtest.Portfolios.Balances renames Reference.Final;
      X : Backtest.Performance.Summary renames Observed.Metrics;
      Y : Backtest.Performance.Summary renames Reference.Metrics;
      function Count_Change (A, B : Natural) return Long_Long_Integer is
        (Long_Long_Integer (A) - Long_Long_Integer (B));
   begin
      return (Final_Equity => Exact_Change (O.Equity) - Exact_Change (B.Equity),
              Net_Profit => Exact_Change (X.Net_Profit) - Exact_Change (Y.Net_Profit),
              Total_Return => X.Total_Return - Y.Total_Return,
              Maximum_Drawdown => X.Maximum_Drawdown.Magnitude - Y.Maximum_Drawdown.Magnitude,
              Sharpe => (if X.Sharpe.Available and Y.Sharpe.Available
                         then (True, X.Sharpe.Value - Y.Sharpe.Value) else (Available => False)),
              Commissions => Exact_Change (O.Commissions) - Exact_Change (B.Commissions),
              Slippage => Exact_Change (O.Slippage) - Exact_Change (B.Slippage),
              Buy_Notional => Exact_Change (O.Buy_Notional) - Exact_Change (B.Buy_Notional),
              Sell_Notional => Exact_Change (O.Sell_Notional) - Exact_Change (B.Sell_Notional),
              Buys => Count_Change (Observed.Buys, Reference.Buys),
              Sells => Count_Change (Observed.Sells, Reference.Sells),
              Cash_Deferrals => Count_Change (Observed.Cash_Deferrals, Reference.Cash_Deferrals),
              Missing_Openings => Count_Change (Observed.Missing_Openings, Reference.Missing_Openings),
              Unresolved_Targets => Count_Change (Observed.Unresolved_Targets, Reference.Unresolved_Targets),
              Becomes_Unprofitable => Y.Net_Profit > 0 and X.Net_Profit < 0,
              Loses_Profitability => Y.Net_Profit > 0 and X.Net_Profit <= 0);
   end Compare;
end Market.Validation.Sensitivity;