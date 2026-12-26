--  SPDX-License-Identifier: Apache-2.0

with Market.Replay;
with Market.Strategies;
with Market.Indicators.RSI;

package Market.Reference.RSI is
   --  Proposes targets at inclusive Wilder RSI thresholds; the desired regime is not a holding.

   --  Typed configuration, copied into each instance.
   type Parameters is record
      --  Number of present close changes used to seed Wilder RSI.
      Period : Market.Indicators.Period_Type;
      --  Inclusive long threshold in 0 .. 100, strictly below Exit_Level.
      Entry_Level : Market.Indicators.Value;
      --  Inclusive flat threshold in 0 .. 100, strictly above Entry_Level.
      Exit_Level : Market.Indicators.Value;
      --  Exact long shares applied independently to each selected series.
      Long_Target : Market.Strategies.Target_Quantity;
   end record;

   --  Caller-owned strategy; serialize configuration and runs on one object.
   type Instance is limited new Market.Strategies.Strategy with private;

   --  Stores configuration for the next Start; do not call during a run.
   --  @param Self Instance to configure.
   --  @param Settings Exact share target and any indicator parameters.
   --  @exception Invalid_Parameter (Market.Indicators) Not
   --    0 <= Entry_Level < Exit_Level <= 100; the previous configuration is kept.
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
   --  One flag per replay slot.
   type Slot_Flags is array (1 .. Market.Replay.Max_Series) of Boolean;
   --  The index indicator.
   package Indicator renames Market.Indicators.RSI;
   --  One index per replay slot.
   type Streams is array (1 .. Market.Replay.Max_Series) of Indicator.State;
   --  `Start` initializes every index and clears the regimes, so an instance
   --  can be run again.
   --  @field Settings Parameters from `Configure`.
   --  @field Configured `Configure` succeeded; `Start` requires it.
   --  @field History Index of each slot, updated during warm-up too.
   --  @field Long_Regime The slot's latest crossing was at or below
   --    `Entry_Level` (long) rather than at or above `Exit_Level` (flat).
   type Instance is limited new Market.Strategies.Strategy with record
      Settings : Parameters;
      Configured : Boolean := False;
      History : Streams;
      Long_Regime : Slot_Flags;
   end record;
end Market.Reference.RSI;
