--  SPDX-License-Identifier: Apache-2.0

with Market.Optimization.Sweeps;

generic
   --  Typed experiment; factories are never called during import.
   with package Sweep is new Market.Optimization.Sweeps (<>);
package Market.Validation.Statistics.Trials.From_Sweeps is
   --  Import every raw position from one completed experiment.
   --  @formal Sweep Original fixed or account-aware sweep instance.

   --  Preserve summaries even where no observations were retained.
   --  @param Item Completed experiment, borrowed synchronously.
   --  @param Purpose Caller-declared intent of the experiment.
   --  @param Training Digest of training interval or explicit absence.
   --  @param Evaluation Digest of evaluated interval.
   --  @param Scope Caller-declared campaign coverage.
   --  @param Additional Historical trials not in Item.
   --  @param Policy Explicit stale admission.
   --  @param Budget Register and cumulative observation ceilings.
   --  @return Owned absolute-return family, never reconstructed or replayed.
   --  @exception Invalid_Source Empty experiment or invalid family declarations.
   --  @exception Stale_Source Disallowed retained marks.
   --  @exception Limit_Exceeded Admission budget exceeded.
   function Capture (Item : Sweep.Experiment; Purpose : String; Training, Evaluation : Digest;
                     Scope : History; Additional : Natural; Policy : Stale_Policy;
                     Budget : Limits) return Family;
end Market.Validation.Statistics.Trials.From_Sweeps;
