--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Generic_Array_Sort;

package body Market.Validation.Sensitivity.Analysis is
   package P renames Backtest.Performance;
   use type P.Ratio, Experiments.Status, Backtest.Money.Amount;
   type Returns is array (Positive range <>) of P.Ratio;
   procedure Sort is new Ada.Containers.Generic_Array_Sort (Positive, P.Ratio, Returns);

   function Describe (Rows : Experiments.Outcomes) return Summary is
      Values : Returns (1 .. Rows'Length);
      Total, Degradation, Drawdown : P.Ratio := 0.0;
   begin
      return Result : Summary := (Scheduled => Rows'Length, Evaluated => 0, Unevaluated => 0,
        Profitable => 0, Break_Even => 0, Unprofitable => 0, Coverage => (others => 0), Paired => 0,
        Lost_Profitability => 0, Improved => 0, Commissions => 0, Slippage => 0, others => <>) do
         for Row of Rows loop
            if Row.State = Experiments.Evaluated then
               declare
                  Report : Backtest.Portfolios.Report renames Row.Report;
                  M : P.Summary renames Report.Metrics;
                  C : Comparison renames Row.Versus_Baseline;
               begin
                  Result.Evaluated := Result.Evaluated + 1;
                  Values (Result.Evaluated) := M.Total_Return;
                  Total := Total + M.Total_Return;
                  Drawdown := P.Ratio'Max (Drawdown, M.Maximum_Drawdown.Magnitude);
                  Result.Coverage (CAGR) := Result.Coverage (CAGR) + Boolean'Pos (M.CAGR.Available);
                  Result.Coverage (Sharpe) := Result.Coverage (Sharpe) + Boolean'Pos (M.Sharpe.Available);
                  Result.Coverage (Annualized_Volatility) :=
                    Result.Coverage (Annualized_Volatility) + Boolean'Pos (M.Annualized_Volatility.Available);
                  case Classify (M.Net_Profit) is
                     when Profitable => Result.Profitable := Result.Profitable + 1;
                     when Break_Even => Result.Break_Even := Result.Break_Even + 1;
                     when Unprofitable => Result.Unprofitable := Result.Unprofitable + 1;
                  end case;
                  Result.Paired := Result.Paired + 1;
                  Degradation := Degradation - C.Total_Return;
                  Result.Lost_Profitability := Result.Lost_Profitability + Boolean'Pos (C.Loses_Profitability);
                  Result.Improved := Result.Improved + Boolean'Pos (C.Net_Profit > 0);
                  Result.Commissions := Result.Commissions + Exact_Change (Report.Final.Commissions);
                  Result.Slippage := Result.Slippage + Exact_Change (Report.Final.Slippage);
               end;
            end if;
         end loop;
         declare
            N : constant Natural := Result.Evaluated;
         begin
            Result.Unevaluated := Result.Scheduled - N;
            Result.Coverage (Total_Return) := N;
            Result.Coverage (Maximum_Drawdown) := N;
            if N > 0 then
               Sort (Values (1 .. N));
               Result.Profitable_Fraction := (True, P.Ratio (Result.Profitable) / P.Ratio (N));
               Result.Best_Return := (True, Values (N));
               Result.Worst_Return := (True, Values (1));
               Result.Mean_Return := (True, Total / P.Ratio (N));
               Result.Median_Return := (True, (Values ((N + 1) / 2) + Values (N / 2 + 1)) / 2.0);
               Result.Worst_Drawdown := (True, Drawdown);
               Result.Mean_Degradation := (True, Degradation / P.Ratio (Result.Paired));
            end if;
         end;
      end return;
   end Describe;

   function Level_Of (Costs : Scenarios.Policy; Along : Axis) return Level is
     (case Along is
         when Fixed_Commission => Costs.Commission.Fixed,
         when Proportional_Commission => Level (Costs.Commission.Rate),
         when Adverse_Slippage => Level (Costs.Slippage));

   function Line (Rows : Experiments.Outcomes; Along : Axis; Holding : Scenarios.Policy)
                  return Experiments.Outcomes is
      function Matches (Row : Experiments.Outcome) return Boolean is
         Costs : constant Scenarios.Policy := Scenarios.Costs_Of (Row.Definition);
      begin
         return (for all A in Axis => A = Along or else Level_Of (Costs, A) = Level_Of (Holding, A));
      end Matches;
   begin
      return [for Row of Rows when Matches (Row) => Row];
   end Line;

   function Adjacent (Ordered : Experiments.Outcomes) return Neighbors is
      function Pair (Index : Positive) return Neighbor is
         Earlier : Experiments.Outcome renames Ordered (Index);
         Later : Experiments.Outcome renames Ordered (Index + 1);
      begin
         if Earlier.State = Experiments.Evaluated and then Later.State = Experiments.Evaluated then
            declare
               B : constant Profitability := Classify (Earlier.Report.Metrics.Net_Profit);
               A : constant Profitability := Classify (Later.Report.Metrics.Net_Profit);
            begin
               return (True, Earlier.Scenario, Later.Scenario, B, A, B /= A, Compare (Later.Report, Earlier.Report));
            end;
         end if;
         return (False, Earlier.Scenario, Later.Scenario);
      end Pair;
   begin
      return [for I in Ordered'First .. Ordered'Last - 1 => Pair (I)];
   end Adjacent;

   function Table (Rows : Experiments.Outcomes; First, Second : Axis; Holding : Scenarios.Policy) return Cells is
      Third : Axis := Axis'First;
      function Observed (Row : Experiments.Outcome) return Cell is
         Costs : constant Scenarios.Policy := Scenarios.Costs_Of (Row.Definition);
      begin
         return (Level_Of (Costs, First), Level_Of (Costs, Second), Row);
      end Observed;
      function Matches (Row : Experiments.Outcome) return Boolean is
        (Level_Of (Scenarios.Costs_Of (Row.Definition), Third) = Level_Of (Holding, Third));
   begin
      if First = Second then
         raise Constraint_Error with "same_sensitivity_axes";
      end if;
      for A in Axis loop
         if A /= First and A /= Second then
            Third := A;
         end if;
      end loop;
      return [for Row of Rows when Matches (Row) => Observed (Row)];
   end Table;
end Market.Validation.Sensitivity.Analysis;