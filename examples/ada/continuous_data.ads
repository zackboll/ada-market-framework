--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest;
with Market.Bars;
with Market.Replay;

package Continuous_Data is
   --  Invented daily data with explicit openings and irregular session labels.

   --  A zero open denotes a missing bar; otherwise both prices are positive.
   type Quote is record
      --  Stored opening price in USD per share, or zero for an absent bar.
      Open : Market.Bars.Price;
      --  Stored closing price in USD per share, ignored when absent.
      Close : Market.Bars.Price;
   end record;

   --  Sessions by canonical instrument slot, both axes based at one.
   type Quotes is array (Positive range <>, Positive range <>) of Quote;

   --  Admit the supplied invented bar grid and fill the modeled openings.
   --  @param Input Snapshot to admit, initially empty.
   --  @param Openings Output schedule with one element per row of Data.
   --  @param Data Synthetic prices, with one to nine instruments.
   procedure Generate (Input : in out Market.Replay.Snapshot;
                       Openings : out Market.Backtest.Execution_Schedule; Data : Quotes);
end Continuous_Data;