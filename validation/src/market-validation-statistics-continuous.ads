--  SPDX-License-Identifier: Apache-2.0

with Market.Validation.Benchmarks;
with Market.Validation.Continuous;

generic
   --  Continuous completion instance whose actual ledger is borrowed.
   with package Completed is new Market.Validation.Continuous (<>);
   --  Matched comparison instance for the same continuous completion type.
   with package Comparisons is new Market.Validation.Benchmarks (Completed);
package Market.Validation.Statistics.Continuous is
   --  Capture the uninterrupted held-out evaluation curve of completed
   --  continuous validation, not a concatenation of independent folds.
   --  @formal Completed Continuous validation instance.
   --  @formal Comparisons Benchmark comparison instance for Completed.

   --  Read the actual continuously funded completed ledger once.
   --  @param Item Completed continuous validation; borrowed synchronously.
   --  @param Policy Explicit stale-mark admission.
   --  @param Max_Source Maximum evaluation row count.
   --  @return Owned source including the continuous validation identity.
   --  @exception Stale_Source Policy rejects a retained mark.
   --  @exception Limit_Exceeded Evaluation row count exceeds Max_Source.
   function Capture (Item : Completed.Result; Policy : Stale_Policy; Max_Source : Natural) return Source;

   --  Read the uninterrupted strategy and benchmark series; no reruns.
   --  @param Item Completed continuous comparison, borrowed synchronously.
   --  @param Policy Explicit stale-mark admission.
   --  @param Max_Source Maximum paired row count.
   --  @return Owned paired source including the continuous comparison identity.
   --  @exception Stale_Source Policy rejects a retained mark.
   --  @exception Limit_Exceeded Paired row count exceeds Max_Source.
   function Capture (Item : Comparisons.Result; Policy : Stale_Policy; Max_Source : Natural) return Source;
end Market.Validation.Statistics.Continuous;