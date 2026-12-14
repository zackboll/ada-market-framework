--  SPDX-License-Identifier: Apache-2.0

generic
package Market.Validation.Continuous.Analysis is
   --  Summarize completed continuous execution without treating folds as
   --  separately funded portfolios or averaging their risk metrics.

   --  Exact cross-fold changes and descriptive counts.
   type Summary is record
      --  Number of successful evaluation folds.
      Folds : Positive;
      --  Number of consecutive replacements with different parameter digests.
      Parameter_Changes : Natural;
      --  Number of scheduled evaluation valuations, including stale valuations.
      Valuations : Natural;
      --  Number of isolated warm-up callbacks, including missing releases.
      Warm_Up_Releases : Natural;
      --  Number of completed training simulations (not raw candidate count).
      Training_Runs : Long_Long_Integer;
      --  Sum of exact equity changes across folds, in USD quanta.
      Net_Profit : Backtest.Money.Amount;
      --  Exact total charged fees across evaluation folds, in USD quanta.
      Commissions : Backtest.Money.Amount;
      --  Exact total modeled slippage across evaluation folds, in USD quanta.
      Slippage : Backtest.Money.Amount;
   end record;

   --  Aggregate retained fold summaries without copying their ranking rows.
   --  @param Item Successful continuous result.
   --  @return Counts and exact totals; for return and risk use the full ledger.
   --  @exception Execution_Failure (Market.Backtest) Fold totals disagree with
   --    the whole-run ledger.
   function Describe (Item : Result) return Summary;
end Market.Validation.Continuous.Analysis;