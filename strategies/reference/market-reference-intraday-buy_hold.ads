--  SPDX-License-Identifier: Apache-2.0

with Market.Replay.Intraday;
with Market.Strategies.Intraday;
with Market.Reference.Buy_Hold;

package Market.Reference.Intraday.Buy_Hold is
   --  Proposes one fixed target at the first present evaluation bar per slot.

   --  Exact long shares, applied independently to each selected series.
   subtype Parameters is Market.Reference.Buy_Hold.Parameters;

   --  Caller-owned strategy; serialize configuration and runs on one object.
   type Instance is limited new Market.Strategies.Intraday.Strategy with private;

   --  Stores configuration for the next Start; do not call during a run.
   --  @param Self Instance to configure.
   --  @param Settings Exact share target and any indicator parameters.
   procedure Configure (Self : in out Instance; Settings : Parameters);

   --  Starts a fresh run, discarding all per-slot state of an earlier one.
   --  @param Self Instance to start, configured before.
   --  @exception Invalid_Decision (Market.Strategies) Configure was not called.
   overriding procedure Start (Self : in out Instance);

   --  Processes one complete release; warm-up never proposes targets.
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
   --  One flag per replay slot.
   type Slot_Flags is array (1 .. Market.Replay.Max_Series) of Boolean;
   --  `Start` clears the flags, so an instance can be run again.
   --  @field Settings Parameters from `Configure`.
   --  @field Configured `Configure` succeeded; `Start` requires it.
   --  @field Proposed The slot's single target has been set.
   type Instance is limited new Market.Strategies.Intraday.Strategy with record
      Settings : Parameters;
      Configured : Boolean := False;
      Proposed : Slot_Flags;
   end record;
end Market.Reference.Intraday.Buy_Hold;
