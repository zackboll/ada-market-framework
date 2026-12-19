--  SPDX-License-Identifier: Apache-2.0

with Market.Optimization.Intraday_Sweeps;

generic
   --  Typed minute sweep instance, for either runner and any execution or capture policy.
   with package Sweep is new Market.Optimization.Intraday_Sweeps (<>);
package Market.Optimization.Intraday_Analysis.From_Sweeps is
   --  Read-only integration with completed minute sweeps. Reads only
   --  Outcome_At and owned metadata: never Candidate_At, typed parameters or
   --  any shape, field, build, canonical, admission, factory, replay,
   --  settlement, storage or trace operation.
   --  @formal Sweep Instance defining the experiment type.

   --  Project completed outcomes, axes, identities and per-row parameter and
   --  configuration digests, including those of excluded rows.
   --  @param Item Completed experiment; serialize calls borrowing this object.
   --  @return Owned summaries, usable after Item, the replay, axes and strategies finalize.
   --  @exception Invalid_Metric An outcome contains an invalid metric.
   function Capture (Item : Sweep.Experiment) return Summary_Set;
end Market.Optimization.Intraday_Analysis.From_Sweeps;
