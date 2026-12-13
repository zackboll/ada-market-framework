--  SPDX-License-Identifier: Apache-2.0

with Market.Replay;
with Market.Strategies;

package Market.Reference.Cash is
   --  Receives each release without proposing any target.

   --  Caller-owned strategy; serialize configuration and runs on one object.
   type Instance is limited new Market.Strategies.Strategy with private;

   --  Starts a fresh run, discarding any previous per-slot history.
   --  @param Self Previously configured instance when parameters are required.
   overriding procedure Start (Self : in out Instance);

   --  Processes one complete batch; warm-up never proposes targets.
   --  @param Self Active instance.
   --  @param Batch Current complete release.
   --  @param Decisions Current empty decision set to populate, if applicable.
   overriding procedure On_Release
     (Self : in out Instance; Batch : Market.Replay.Batch; Decisions : in out Market.Strategies.Decision_Set);

   --  Ends the run without creating any new target.
   --  @param Self Active or partly initialized instance.
   --  @param Outcome Completion or failure status.
   overriding procedure Finish (Self : in out Instance; Outcome : Market.Strategies.Run_Outcome);

private
   --  No state: every release proposes nothing.
   type Instance is limited new Market.Strategies.Strategy with null record;
end Market.Reference.Cash;
