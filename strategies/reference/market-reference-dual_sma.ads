--  SPDX-License-Identifier: Apache-2.0

with Market.Replay;
with Market.Strategies;
with Market.Indicators.SMA;

package Market.Reference.Dual_SMA is
   --  Updates both averages for the entire release before comparing ready samples.
   --  Strictly greater is long; equality of the approximate samples is flat.

   --  Typed configuration, copied into each instance.
   type Parameters is record
      --  Number of present closes in the fast average.
      Fast : Market.Indicators.Period_Type;
      --  Number of present closes in the slow average; greater than Fast.
      Slow : Market.Indicators.Period_Type;
      --  Exact long shares applied independently to each selected series.
      Long_Target : Market.Strategies.Target_Quantity;
   end record;

   --  Caller-owned strategy; serialize configuration and runs on one object.
   type Instance is limited new Market.Strategies.Strategy with private;

   --  Stores configuration for the next Start; do not call during a run.
   --  @param Self Instance to configure.
   --  @param Settings Exact share target and any indicator parameters.
   --  @exception Invalid_Parameter (Market.Indicators) Fast is not less than Slow.
   procedure Configure (Self : in out Instance; Settings : Parameters);

   --  Starts a fresh run, discarding any previous per-slot history.
   --  @param Self Previously configured instance when parameters are required.
   --  @exception Invalid_Decision (Market.Strategies) Configure was not called.
   overriding procedure Start (Self : in out Instance);

   --  Processes one complete batch; warm-up never proposes targets.
   --  @param Self Active instance.
   --  @param Batch Current complete release.
   --  @param Decisions Current empty decision set to populate, if applicable.
   --  @exception Invalid_Decision (Market.Strategies) `Long_Target` exceeds the run's ceiling.
   overriding procedure On_Release
     (Self : in out Instance; Batch : Market.Replay.Batch; Decisions : in out Market.Strategies.Decision_Set);

   --  Ends the run without creating any new target.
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
   type Instance is limited new Market.Strategies.Strategy with record
      Settings : Parameters;
      Configured : Boolean := False;
      Fast, Slow : Streams;
   end record;
end Market.Reference.Dual_SMA;
