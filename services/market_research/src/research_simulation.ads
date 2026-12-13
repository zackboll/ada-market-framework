--  SPDX-License-Identifier: Apache-2.0

with Research_Config;

package Research_Simulation is
   --  Typed dispatch to one built-in strategy and one portfolio run.
   --
   --  Builds the reference strategy that `Settings.Strategy` selects,
   --  configures it, and runs `Market.Backtest.Portfolios.Run` once with the
   --  configured openings and financial settings. The result is a
   --  hypothetical simulation under the cash-constrained next-open model:
   --  each accepted target executes in full at a later modeled opening, at
   --  the bar's opening price adjusted by the configured slippage and with
   --  the configured commission, or stays pending; nothing is sent to a
   --  broker. An internal engineering interface of the research
   --  applications, not a supported library API.

   --  Runs the selected strategy over the captured replay.
   --  @param Input Snapshot admitted with `Settings.Scope` and
   --  `Settings.Keys`, for example by `Market.Replay.SQLite.Capture`; it is
   --  read and not changed.
   --  @param Settings Settings validated by `Research_Config`, with openings
   --  checked by `Validate_Schedule`.
   --  @return Independent result that does not refer to `Input`.
   --  @exception Invalid_Configuration (`Market.Backtest.Portfolios`) The
   --  settings do not fit the input; this and the other exceptions of
   --  `Market.Backtest.Portfolios.Run` propagate unchanged.
   function Run
     (Input : not null access constant Research_Config.R.Snapshot;
      Settings : Research_Config.Configuration) return Research_Config.P.Result;
end Research_Simulation;
