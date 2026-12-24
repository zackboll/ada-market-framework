--  SPDX-License-Identifier: Apache-2.0

with Research_Config.Minute;

package Research_Simulation.Minute is
   --  Typed dispatch to one built-in minute strategy and one portfolio run.
   --
   --  Builds a fresh instance of the `Market.Reference.Intraday` rule that
   --  the settings select and runs `Market.Backtest.Intraday.Portfolios.Run`
   --  once. Hypothetical results only; nothing is sent to a broker. An
   --  internal engineering interface of the research terminal.

   --  Runs the selected strategy over the captured minutes.
   --  @param Input Snapshot admitted with the scope and keys of Settings; it
   --  is read and not changed.
   --  @param Settings Settings validated by `Research_Config.Minute`.
   --  @return Independent ledger that does not refer to Input. Exceptions of
   --  `Market.Backtest.Intraday.Portfolios.Run` propagate unchanged.
   function Run
     (Input : not null access constant Research_Config.Minute.MR.Snapshot;
      Settings : Research_Config.Minute.Configuration) return Research_Config.Minute.MP.Result;
end Research_Simulation.Minute;
