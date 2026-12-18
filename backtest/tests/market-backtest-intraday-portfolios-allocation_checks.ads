--  SPDX-License-Identifier: Apache-2.0
package Market.Backtest.Intraday.Portfolios.Allocation_Checks is
   --  Exercise defensive paths on private copies; never admit invented ledger states.
   --  @param Account Pre-decision account with absent first and current second slot.
   --  @param Batch Corresponding release.
   procedure Check (Account : Account_Snapshot; Batch : Replay.Intraday.Batch);
end Market.Backtest.Intraday.Portfolios.Allocation_Checks;
