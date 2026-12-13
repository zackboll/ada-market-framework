--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Replay;

package Optimization_Data is
   --  Invented daily bars for compiled examples and qualification. No I/O.

   --  Checked execution assumptions shared by the invented examples.
   Finance : constant Market.Backtest.Portfolios.Configuration :=
     (Market.Backtest.Money.Parse ("10000"), 10_000.0,
      (Market.Backtest.Money.Parse ("0.25"), 3), 5, Market.Backtest.Portfolios.Cash_Constrained_Next_Open, 252);

   --  Admit one invented daily snapshot and populate the caller's schedule.
   --  @param Input Empty snapshot; remains admitted independently of Openings.
   --  @param Openings Output buffer; length sets the number of sessions (at least one).
   --  @param Series Number of distinct invented symbols in 1 .. Replay.Max_Series.
   --  @param Reads Number of source invocations, equal to Series on success.
   --  @param Missing Skip release 9 in all slots if present in the range.
   --  @param Shift Whole-dollar shift to the invented price path.
   procedure Generate
     (Input : in out Market.Replay.Snapshot; Openings : out Market.Backtest.Execution_Schedule;
      Series : Positive; Reads : out Natural; Missing : Boolean := False; Shift : Natural := 0);
end Optimization_Data;