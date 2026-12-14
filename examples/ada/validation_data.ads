--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest;
with Market.Replay;

package Validation_Data is
   --  Invented daily prices and explicit schedules for the validation demonstration.

   --  Generate a repeating rising, falling, sideways path for one USD series.
   --  @param Input Empty replay to admit. Owns its observations on return.
   --  @param Openings Output schedule. Its nonzero length is the number of sessions.
   procedure Generate (Input : in out Market.Replay.Snapshot; Openings : out Market.Backtest.Execution_Schedule);
end Validation_Data;
