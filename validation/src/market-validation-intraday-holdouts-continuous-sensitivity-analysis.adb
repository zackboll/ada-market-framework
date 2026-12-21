--  SPDX-License-Identifier: Apache-2.0

with Ada.Unchecked_Deallocation;

package body Market.Validation.Intraday.Holdouts.Continuous.Sensitivity.Analysis is
   package P renames Backtest.Intraday.Portfolios;
   package Perf renames Backtest.Intraday.Performance;
   use type Backtest.Money.Amount, Exact_Change, Perf.Ratio, Profitability;

   function Wide (Value : Backtest.Money.Amount) return Exact_Change is (Exact_Change (Value));

   function Describe (Item : Experiment) return Description is
      Base : constant Outcome := At_Ordinal (Item, Baseline (Item));
      Reference : constant Profitability := Validation.Sensitivity.Classify (Base.Observed.Net_Profit);
      D : Description;
   begin
      D.Best_Equity := At_Ordinal (Item, 1).Observed.Final_Equity;
      D.Worst_Equity := D.Best_Equity;
      for I in 1 .. Count (Item) loop
         declare
            X : constant Outcome := At_Ordinal (Item, I);
            Sign : constant Profitability := Validation.Sensitivity.Classify (X.Observed.Net_Profit);
         begin
            case Sign is
               when Validation.Sensitivity.Profitable => D.Profitable := D.Profitable + 1;
               when Validation.Sensitivity.Break_Even => D.Break_Even := D.Break_Even + 1;
               when Validation.Sensitivity.Unprofitable => D.Unprofitable := D.Unprofitable + 1;
            end case;
            if Sign /= Reference then
               D.Transitions := D.Transitions + 1;
            end if;
            if X.Observed.Final_Equity > D.Best_Equity then
               D.Best := I;
               D.Best_Equity := X.Observed.Final_Equity;
            end if;
            if X.Observed.Final_Equity < D.Worst_Equity then
               D.Worst := I;
               D.Worst_Equity := X.Observed.Final_Equity;
            end if;
            if X.Change.Final_Equity > 0 then
               D.Above_Baseline := D.Above_Baseline + 1;
            elsif X.Change.Final_Equity < 0 then
               D.Below_Baseline := D.Below_Baseline + 1;
            end if;
            if X.Change.Release_Drawdown.Available then
               D.Deepest_Drawdown_Change := Perf.Ratio'Max (D.Deepest_Drawdown_Change, X.Change.Release_Drawdown.Value);
            end if;
            if not X.Observed.Performance.CAGR.Available then
               D.Missing_CAGR := D.Missing_CAGR + 1;
            end if;
            if not X.Observed.Performance.Annualized_Sharpe.Available then
               D.Missing_Sharpe := D.Missing_Sharpe + 1;
            end if;
         end;
      end loop;
      return D;
   end Describe;

   function Level_Of (Costs : Scenarios.Policy; Along : Axis) return Level is
     (case Along is
         when Fixed_Commission => Costs.Commission.Fixed,
         when Proportional_Commission => Level (Costs.Commission.Rate),
         when Adverse_Slippage => Level (Costs.Slippage));

   function Matches (Costs, Holding : Scenarios.Policy; Free : Axis; Other : Axis := Fixed_Commission;
                     Two : Boolean := False) return Boolean is
     (for all X in Axis =>
        X = Free or else (Two and then X = Other) or else Level_Of (Costs, X) = Level_Of (Holding, X));

   function Line (Item : Experiment; Along : Axis; Holding : Scenarios.Policy) return Ordinals is
      Found : Ordinals (1 .. Count (Item));
      Last : Natural := 0;
   begin
      for I in Found'Range loop
         if Matches (Scenarios.Costs_Of (At_Ordinal (Item, I).Definition), Holding, Along) then
            Last := Last + 1;
            Found (Last) := I;
         end if;
      end loop;
      return Found (1 .. Last);
   end Line;

   --  Reject before allocating: at most Count distinct ordinals, each in range.
   function Admitted (Item : Experiment; Ordered : Ordinals) return Natural is
      Total : constant Positive := Count (Item);
   begin
      if Ordered'Length > Total then
         raise Constraint_Error with "minute_cost_adjacent_length";
      end if;
      declare
         Used : array (1 .. Total) of Boolean := [others => False];
      begin
         for X of Ordered loop
            if X > Total then
               raise Constraint_Error with "minute_cost_adjacent_ordinal";
            elsif Used (X) then
               raise Constraint_Error with "minute_cost_adjacent_repeated";
            end if;
            Used (X) := True;
         end loop;
      end;
      return Ordered'Length;
   end Admitted;

   function Adjacent (Item : Experiment; Ordered : Ordinals) return Neighbors is
      Length : constant Natural := Admitted (Item, Ordered);
      Result : Neighbors (1 .. Natural'Max (0, Length - 1));
   begin
      for K in Result'Range loop
         declare
            L : constant Evidence := At_Ordinal (Item, Ordered (Ordered'First + K - 1)).Observed;
            R : constant Evidence := At_Ordinal (Item, Ordered (Ordered'First + K)).Observed;
            A : constant Profitability := Validation.Sensitivity.Classify (L.Net_Profit);
            B : constant Profitability := Validation.Sensitivity.Classify (R.Net_Profit);
         begin
            Result (K) := (Ordered (Ordered'First + K - 1), Ordered (Ordered'First + K), A, B, A /= B,
                           Wide (R.Final_Equity) - Wide (L.Final_Equity),
                           Long_Long_Integer (R.Cash_Deferrals) - Long_Long_Integer (L.Cash_Deferrals),
                           Long_Long_Integer (R.Buys + R.Sells) - Long_Long_Integer (L.Buys + L.Sells));
         end;
      end loop;
      return Result;
   end Adjacent;

   function Table (Item : Experiment; First, Second : Axis; Holding : Scenarios.Policy) return Cells is
      Found : Cells (1 .. Count (Item));
      Last : Natural := 0;
   begin
      if First = Second then
         raise Constraint_Error with "same_axis";
      end if;
      for I in Found'Range loop
         declare
            X : constant Outcome := At_Ordinal (Item, I);
            Costs : constant Scenarios.Policy := Scenarios.Costs_Of (X.Definition);
         begin
            if Matches (Costs, Holding, First, Second, True) then
               Last := Last + 1;
               Found (Last) := (Level_Of (Costs, First), Level_Of (Costs, Second), I,
                                X.Observed.Final_Equity, X.Observed.Net_Profit);
            end if;
         end;
      end loop;
      return Found (1 .. Last);
   end Table;

   type Series_Access is access Perf.Observations;
   procedure Free is new Ada.Unchecked_Deallocation (Perf.Observations, Series_Access);

   --  Copy only completed valuations; no strategy or replay is involved.
   function Curve (Item : Experiment; Ordinal : Positive; Limit : Natural) return Series_Access is
      Data : Series_Access;
      procedure Copy (Run : Result) is
         procedure Ledger (L : P.Result) is
            N : constant Natural := P.Valuation_Count (L);
         begin
            if N > Limit then
               raise Relative.Limit_Exceeded with "minute_cost_alignment_rows";
            end if;
            Data := new Perf.Observations (1 .. N);
            for I in 1 .. N loop
               declare
                  V : constant P.Valuation := P.Valuation_At (L, I);
               begin
                  Data (I) := (V.Timing, V.Account.Equity, V.Stale_Held, V.Stale_Flat);
               end;
            end loop;
         end Ledger;
      begin
         Visit_Portfolio (Run, Ledger'Access);
      end Copy;
   begin
      Visit (Item, Ordinal, Copy'Access);
      return Data;
   exception
      when others =>
         Free (Data);
         raise;
   end Curve;

   --  Check every Relative budget from completed summaries, before copying.
   function Admit (X, Y : Outcome; Limits : Relative.Budget) return Boolean is
      procedure Check (Side : Perf.Summary) is
      begin
         if Side.Releases.Count > Limits.Evaluations or else Side.Sessions.Count > Limits.Sessions
           or else Long_Long_Integer (Side.Releases.Count) + Long_Long_Integer (Side.Sessions.Count) >
             Long_Long_Integer (Limits.Pairs)
         then
            raise Relative.Limit_Exceeded with "minute_cost_alignment_rows";
         end if;
      end Check;
   begin
      Check (X.Observed.Performance);
      Check (Y.Observed.Performance);
      return True;
   end Admit;

   function Align (Item : Experiment; Scenario : Positive; Limits : Relative.Budget) return Relative.Result is
      X : constant Outcome := At_Ordinal (Item, Scenario);
      Y : constant Outcome := At_Ordinal (Item, Baseline (Item));
      Checked : constant Boolean := Admit (X, Y, Limits);
      pragma Unreferenced (Checked);
      Left : Series_Access := Curve (Item, Scenario, Limits.Evaluations);
      Right : Series_Access;
   begin
      Right := Curve (Item, Baseline (Item), Limits.Evaluations);
      declare
         Rate_X : constant Perf.Frequency := X.Observed.Performance.Sessions_Per_Year;
         Rate_Y : constant Perf.Frequency := Y.Observed.Performance.Sessions_Per_Year;
      begin
         return R : constant Relative.Result := Relative.Analyze
           (X.Settings.Starting_Capital, Y.Settings.Starting_Capital, Left.all, Right.all, Rate_X, Rate_Y, Limits)
         do
            Free (Left);
            Free (Right);
         end return;
      end;
   exception
      when others =>
         Free (Left);
         Free (Right);
         raise;
   end Align;

   function Equity_Change (Pair : Relative.Pair) return Exact_Change is
     (Wide (Pair.Strategy.Last.Equity) - Wide (Pair.Benchmark.Last.Equity));
end Market.Validation.Intraday.Holdouts.Continuous.Sensitivity.Analysis;
