--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Return_Math; use Market.Backtest.Return_Math;
with Ada.Numerics.Generic_Elementary_Functions;

package body Market.Backtest.Performance is
   use type Money.Amount;
   package Math is new Ada.Numerics.Generic_Elementary_Functions (Ratio);

   function Period_Return (Before, After : Money.Amount) return Metric is
   begin
      if Before < 0 or else After < 0 then
         raise Invalid_Series with "negative_equity";
      end if;
      return (if Before = 0 then (Available => False)
              else (True, Ratio (After - Before) / Ratio (Before)));
   end Period_Return;

   procedure Drawdown_Step (Peak : in out Money.Amount; Equity : Money.Amount; Loss : out Money.Amount) is
   begin
      if Peak <= 0 or else Equity < 0 then
         raise Invalid_Series with "invalid_drawdown_equity";
      end if;
      Peak := Money.Amount'Max (Peak, Equity);
      Loss := Peak - Equity;
   end Drawdown_Step;

   function Analyze
     (Initial : Money.Amount; Baseline_At : Collection.Timestamp; Items : Observations;
      Periods : Periods_Per_Year) return Summary
   is
      Result : Summary := (Net_Profit => 0, Total_Return => 0.0, Maximum_Drawdown => <>,
                           Annualized_Volatility => <>, Sharpe => <>, CAGR => <>,
                           Undefined_Returns => 0, Stale_Valuations => 0);
      Previous, Peak, Loss_Base : Money.Amount := Initial;
      Loss : Money.Amount := 0;
      Prior_Time, Peak_Time : Collection.Timestamp := Baseline_At;
      First_Day, Prior_Day, Count : Natural := 0;
      Mean, M2 : Ratio := 0.0;
      First_Change, First_Base : Money.Amount := 0;
      --  Whether every period return so far equals the first one exactly.
      --  Converting an amount to Ratio rounds once it exceeds the
      --  floating-point mantissa, so equal rational returns can produce
      --  unequal Ratio values. A constant series would then get a tiny
      --  positive deviation and a meaningless, very large Sharpe ratio;
      --  instead it gets zero volatility and no Sharpe ratio.
      Constant_Return : Boolean := True;
   begin
      if Initial <= 0 then
         raise Invalid_Series with "nonpositive_initial_equity";
      elsif Items'Length > 0 then
         Bars.Validate_Timestamp (Baseline_At);
      end if;
      for Item of Items loop
         declare
            Day : constant Natural := Ordinal (Item.Day);
            Period : constant Metric := Period_Return (Previous, Item.Equity);
            Prior_Peak : constant Money.Amount := Peak;
            Current_Loss : Money.Amount;
         begin
            Bars.Validate_Timestamp (Item.At_Time);
            if Item.At_Time <= Prior_Time or else Day <= Prior_Day then
               raise Invalid_Series with "nonchronological_equity";
            end if;
            if First_Day = 0 then
               First_Day := Day;
            end if;
            Prior_Day := Day;
            Prior_Time := Item.At_Time;
            if Item.Stale then
               Result.Stale_Valuations := Result.Stale_Valuations + 1;
            end if;
            --  Loss fractions are compared exactly. Two different drawdowns
            --  can convert to the same Ratio, and a floating-point comparison
            --  would then let rounding choose the reported trough. Only a
            --  strictly larger fraction replaces the maximum, so the first
            --  trough attaining it is reported. Peak_Time moves only when the
            --  peak rises, so it is the first time the peak level was reached.
            Drawdown_Step (Peak, Item.Equity, Current_Loss);
            if Peak > Prior_Peak then
               Peak_Time := Item.At_Time;
            elsif Greater (Current_Loss, Peak, Loss, Loss_Base) then
               Loss := Current_Loss;
               Loss_Base := Peak;
               Result.Maximum_Drawdown := (True, Ratio (Loss) / Ratio (Loss_Base), Peak_Time, Item.At_Time);
            end if;
            if Period.Available then
               Count := Count + 1;
               if Count = 1 then
                  First_Change := Item.Equity - Previous;
                  First_Base := Previous;
               elsif Constant_Return then
                  declare
                     Change : constant Money.Amount := Item.Equity - Previous;
                  begin
                     Constant_Return := (Change < 0) = (First_Change < 0) and then
                       not Greater (abs Change, Previous, abs First_Change, First_Base) and then
                       not Greater (abs First_Change, First_Base, abs Change, Previous);
                  end;
               end if;
               --  Welford's update of the mean and of M2, the sum of squared
               --  deviations; it avoids the cancellation of the sum-of-squares
               --  formula. The sample variance is M2 / (Count - 1).
               declare
                  Difference : constant Ratio := Period.Value - Mean;
               begin
                  Mean := Mean + Difference / Ratio (Count);
                  M2 := M2 + Difference * (Period.Value - Mean);
               end;
            else
               Result.Undefined_Returns := Result.Undefined_Returns + 1;
            end if;
            Previous := Item.Equity;
         end;
      end loop;
      Result.Net_Profit := Previous - Initial;
      Result.Total_Return := Period_Return (Initial, Previous).Value;
      Result.CAGR := Growth (Initial, Previous, Prior_Day - First_Day);
      if Result.Undefined_Returns = 0 and then Count >= 2 then
         declare
            Sigma : constant Ratio := (if Constant_Return then 0.0 else Math.Sqrt (M2 / Ratio (Count - 1)));
            Annualizer : constant Ratio := Math.Sqrt (Ratio (Periods));
         begin
            Result.Annualized_Volatility := (True, Sigma * Annualizer);
            if Sigma > 0.0 then
               Result.Sharpe := (True, Mean / Sigma * Annualizer);
            end if;
         end;
      end if;
      return Result;
   exception
      when Bars.Invalid_Bar =>
         raise Invalid_Series with "invalid_equity_timestamp";
   end Analyze;
end Market.Backtest.Performance;