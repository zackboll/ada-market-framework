--  SPDX-License-Identifier: Apache-2.0

with Market.Replay.Intraday;
with Market.Strategies.Intraday;
with Market.Indicators.RSI;
with Market.Reference.RSI;

package Market.Reference.Intraday.RSI is
   --  Trades inclusive Wilder RSI thresholds after updating the entire release.
   --  Between the thresholds it proposes nothing, which keeps the desired
   --  regime. That regime is not a holding.

   --  Wilder period, inclusive entry and exit thresholds, and the target.
   subtype Parameters is Market.Reference.RSI.Parameters;

   --  Caller-owned strategy; serialize configuration and runs on one object.
   type Instance is limited new Market.Strategies.Intraday.Strategy with private;

   --  Stores configuration for the next Start; do not call during a run.
   --  @param Self Instance to configure.
   --  @param Settings Exact share target and any indicator parameters.
   --  @exception Invalid_Parameter (Market.Indicators) Not
   --    0 <= Entry_Level < Exit_Level <= 100; the previous configuration is kept.
   procedure Configure (Self : in out Instance; Settings : Parameters);

   --  Starts a fresh run, discarding all per-slot state of an earlier one.
   --  @param Self Instance to start, configured before.
   --  @exception Invalid_Decision (Market.Strategies) Configure was not called.
   overriding procedure Start (Self : in out Instance);

   --  Processes one complete release; warm-up only updates the index.
   --  @param Self Active instance.
   --  @param Batch Current complete release.
   --  @param Decisions Empty decision set of this release.
   --  @exception Invalid_Decision (Market.Strategies) `Long_Target` exceeds the run's ceiling.
   overriding procedure On_Release
     (Self : in out Instance; Batch : Market.Replay.Intraday.Batch;
      Decisions : in out Market.Strategies.Intraday.Decision_Set);

   --  Ends the run without proposing a target.
   --  @param Self Active or partly initialized instance.
   --  @param Outcome Completion or failure status.
   overriding procedure Finish (Self : in out Instance; Outcome : Market.Strategies.Run_Outcome);

private
   --  The index indicator.
   package Indicator renames Market.Indicators.RSI;
   --  One index per replay slot.
   type Streams is array (1 .. Market.Replay.Max_Series) of Indicator.State;
   --  `Start` initializes every index, so an instance can be run again.
   --  @field Settings Parameters from `Configure`.
   --  @field Configured `Configure` succeeded; `Start` requires it.
   --  @field History Index of each slot, updated during warm-up too.
   type Instance is limited new Market.Strategies.Intraday.Strategy with record
      Settings : Parameters;
      Configured : Boolean := False;
      History : Streams;
   end record;
end Market.Reference.Intraday.RSI;
