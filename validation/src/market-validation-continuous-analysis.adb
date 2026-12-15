--  SPDX-License-Identifier: Apache-2.0

package body Market.Validation.Continuous.Analysis is
   use type Backtest.Money.Amount;

   function Describe (Item : Result) return Summary is
      Ledger : constant Backtest.Portfolios.Report := Backtest.Portfolios.Summary (Item.Ledger.all);
      Info : Summary := (Count (Item), 0, Backtest.Portfolios.Release_Count (Item.Ledger.all, Replay.Evaluation),
                         0, 0, 0, 0, 0);
      Prior : Optimization.Digest := Item.Frozen.Data (1).Winner.Parameter_ID;
   begin
      for I in 1 .. Count (Item) loop
         declare
            Pick : Selection renames Item.Frozen.Data (I);
            Fold : Evaluation_Fold renames Item.Data (I);
            Entry_Account : Backtest.Portfolios.Balances renames Fold.Entry_State.Account;
            Exit_Account : Backtest.Portfolios.Balances renames Fold.Exit_State.Account;
         begin
            if Pick.Winner.Parameter_ID /= Prior then
               Info.Parameter_Changes := Info.Parameter_Changes + 1;
            end if;
            Prior := Pick.Winner.Parameter_ID;
            Info.Warm_Up_Releases := Info.Warm_Up_Releases +
              (Pick.Window.Testing.First.Sequence - Pick.Window.Test_Replay_First.Sequence);
            Info.Training_Runs := Info.Training_Runs + Long_Long_Integer (Pick.Raw - Pick.Excluded);
            Info.Net_Profit := Info.Net_Profit + (Exit_Account.Equity - Entry_Account.Equity);
            Info.Commissions := Info.Commissions + (Exit_Account.Commissions - Entry_Account.Commissions);
            Info.Slippage := Info.Slippage + (Exit_Account.Slippage - Entry_Account.Slippage);
         end;
      end loop;
      if Info.Net_Profit /= Ledger.Metrics.Net_Profit or else Info.Commissions /= Ledger.Final.Commissions or else
        Info.Slippage /= Ledger.Final.Slippage
      then
         raise Backtest.Execution_Failure with "continuous_unreconciled_totals";
      end if;
      return Info;
   end Describe;
end Market.Validation.Continuous.Analysis;