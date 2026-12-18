--  SPDX-License-Identifier: Apache-2.0
with Market.Backtest.Money;
with Market.Backtest.Performance;

private package Market.Backtest.Return_Math is
   --  Shared daily and minute arithmetic, independent of sampling cadence.

   --  Convert a trading date to an absolute calendar day.
   --  @param Day Gregorian trading date, validated as a UTC date.
   --  @return One-based ordinal from 0001-01-01.
   --  @exception Invalid_Bar Malformed date.
   function Ordinal (Day : Collection.Date) return Natural;

   --  Compare positive-denominator fractions by continued fractions.
   --  @param A Nonnegative first numerator.
   --  @param B Positive first denominator.
   --  @param C Nonnegative second numerator.
   --  @param D Positive second denominator.
   --  @return Whether A/B strictly exceeds C/D, without rounding.
   function Greater (A, B, C, D : Money.Amount) return Boolean;

   --  Annualize the observed wealth ratio independently of sample frequency.
   --  @param Initial Positive starting ticks.
   --  @param Final Nonnegative ending ticks.
   --  @param Days Calendar days between first and last observed dates.
   --  @return ACT/365 CAGR, unavailable for zero days or overflow.
   function Growth (Initial, Final : Money.Amount; Days : Natural) return Performance.Metric;
end Market.Backtest.Return_Math;
