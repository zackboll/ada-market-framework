--  SPDX-License-Identifier: Apache-2.0

with Market.Optimization.Sweeps;

generic
   --  Typed sweep instance providing completed experiments, regardless of runner or execution policy.
   with package Sweep is new Market.Optimization.Sweeps (<>);
package Market.Optimization.Analysis.From_Sweeps is
   --  Read-only integration with typed sweep results. Does not invoke any of
   --  the sweep's parameter, factory, replay or simulation callbacks.
   --  @formal Sweep Instance defining the experiment type.

   --  Project only completed outcomes and owned metadata, without copying parameters.
   --  @param Item Completed experiment; serialize calls borrowing this object.
   --  @return Owned summaries, usable after Item and the original simulation inputs finalize.
   --  @exception Invalid_Metric A report contains a nonfinite available ratio.
   function Capture (Item : Sweep.Experiment) return Summary_Set;
end Market.Optimization.Analysis.From_Sweeps;
