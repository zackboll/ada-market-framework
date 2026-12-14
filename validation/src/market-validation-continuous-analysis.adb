--  SPDX-License-Identifier: Apache-2.0

package body Market.Validation.Continuous.Analysis is
   use type Backtest.Money.Amount;

   function Describe (Item : Result) return Summary is
      Ledger : constant Backtest.Portfolios.Report := Backtest.Portfolios.Summary (Item.Ledger.all);
      Info : Summary := (Count (Item), 0, Backtest.Portfolios.Release_Count (Item.Ledger.all, Replay.Evaluation),
                         0, 0, 0, 0, 0);
      Prior : Optimization.Digest := Item.Data (1).Selected.Parameter_ID;
   begin
      for Fold of Item.Data loop
         if Fold.Selected.Parameter_ID /= Prior then
            Info.Parameter_Changes := Info.Parameter_Changes + 1;
         end if;
         Prior := Fold.Selected.Parameter_ID;
         Info.Warm_Up_Releases := Info.Warm_Up_Releases +
           (Fold.Window.Testing.First.Sequence - Fold.Window.Test_Replay_First.Sequence);
         Info.Training_Runs := Info.Training_Runs + Long_Long_Integer (Fold.Candidates - Fold.Excluded);
         Info.Net_Profit := Info.Net_Profit + Fold.Equity_Change;
         Info.Commissions := Info.Commissions + Fold.Commissions;
         Info.Slippage := Info.Slippage + Fold.Slippage;
      end loop;
      if Info.Net_Profit /= Ledger.Metrics.Net_Profit or else Info.Commissions /= Ledger.Final.Commissions or else
        Info.Slippage /= Ledger.Final.Slippage
      then
         raise Backtest.Execution_Failure with "continuous_unreconciled_totals";
      end if;
      return Info;
   end Describe;
end Market.Validation.Continuous.Analysis;