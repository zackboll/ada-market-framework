--  SPDX-License-Identifier: Apache-2.0

with Market.Replay.Intraday;
with Market.Strategies.Intraday;

package Market.Reference.Intraday.Cash is
   --  Receives every release without proposing a target.

   --  Caller-owned strategy; serialize configuration and runs on one object.
   type Instance is limited new Market.Strategies.Intraday.Strategy with private;

   --  Starts a fresh run, discarding all per-slot state of an earlier one.
   --  @param Self Instance to start.
   overriding procedure Start (Self : in out Instance);

   --  Processes one complete release; proposes nothing.
   --  @param Self Active instance.
   --  @param Batch Current complete release.
   --  @param Decisions Empty decision set of this release; left empty.
   overriding procedure On_Release
     (Self : in out Instance; Batch : Market.Replay.Intraday.Batch;
      Decisions : in out Market.Strategies.Intraday.Decision_Set);

   --  Ends the run without proposing a target.
   --  @param Self Active or partly initialized instance.
   --  @param Outcome Completion or failure status.
   overriding procedure Finish (Self : in out Instance; Outcome : Market.Strategies.Run_Outcome);

private
   --  No state: this strategy never proposes a target.
   type Instance is limited new Market.Strategies.Intraday.Strategy with null record;
end Market.Reference.Intraday.Cash;
