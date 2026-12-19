--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Intraday.Performance;
with Market.Optimization.Intraday_Analysis;

package Minute_Analysis_Text is
   --  Test-only exact text exchange with the Python oracles. A ratio is
   --  written as "M:E" meaning M * 2**E with integer M, so binary values
   --  cross the process boundary without decimal rounding. Absence is "-".

   --  Exact image of a finite ratio.
   --  @param Value Finite approximate ratio.
   --  @return "M:E", or "0:0" for zero.
   function Image (Value : Market.Backtest.Intraday.Performance.Ratio) return String;

   --  Parse "M:E" exactly, or the tokens "nan", "inf" and "-inf".
   --  @param Text Token written by the oracle.
   --  @return Represented value, possibly nonfinite.
   function Value (Text : String) return Market.Backtest.Intraday.Performance.Ratio;

   --  Image of an analysis value: "-", an exact integer, or "M:E".
   --  @param Item Typed value.
   --  @return Token without leading space.
   function Image (Item : Market.Optimization.Intraday_Analysis.Metric_Value) return String;

   --  Image of an optional engine metric: "-" or "M:E".
   --  @param Item Optional ratio.
   --  @return Token without leading space.
   function Image (Item : Market.Backtest.Intraday.Performance.Metric) return String;

   --  Image of an integer without the leading space of 'Image.
   --  @param Item Integer value.
   --  @return Decimal digits with an optional minus sign.
   function Trim (Item : String) return String;
end Minute_Analysis_Text;
