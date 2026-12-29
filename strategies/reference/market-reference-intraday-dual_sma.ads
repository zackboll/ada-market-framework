--  SPDX-License-Identifier: Apache-2.0

with Market.Replay.Intraday;
with Market.Strategies.Intraday;
with Market.Indicators.SMA;
with Market.Reference.Dual_SMA;

package Market.Reference.Intraday.Dual_SMA is
   --  Updates both averages for the entire release before comparing ready samples.
   --  Strictly greater is long; equality of the approximate samples is flat.

   --  Fast and slow periods in present closes, with Fast < Slow, and the target.
   subtype Parameters is Market.Reference.Dual_SMA.Parameters;

   --  Caller-owned strategy; serialize configuration and runs on one object.
   type Instance is limited new Market.Strategies.Intraday.Strategy with private;

   --  Stores configuration for the next Start; do not call during a run.
   --  @param Self Instance to configure.
   --  @param Settings Exact share target and any indicator parameters.
   --  @exception Invalid_Parameter (Market.Indicators) Fast is not less than Slow.
   procedure Configure (Self : in out Instance; Settings : Parameters);

   --  Starts a fresh run, discarding all per-slot state of an earlier one.
   --  @param Self Instance to start, configured before.
   --  @exception Invalid_Decision (Market.Strategies) Configure was not called.
   overriding procedure Start (Self : in out Instance);

   --  Processes one complete release; warm-up only updates the averages.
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
   --  The averaging indicator.
   package Indicator renames Market.Indicators.SMA;
   --  One average per replay slot.
   type Streams is array (1 .. Market.Replay.Max_Series) of Indicator.State;
   --  `Start` initializes every average, so an instance can be run again.
   --  @field Settings Parameters from `Configure`.
   --  @field Configured `Configure` succeeded; `Start` requires it.
   --  @field Fast Fast average of each slot.
   --  @field Slow Slow average of each slot.
   type Instance is limited new Market.Strategies.Intraday.Strategy with record
      Settings : Parameters;
      Configured : Boolean := False;
      Fast, Slow : Streams;
   end record;
end Market.Reference.Intraday.Dual_SMA;
