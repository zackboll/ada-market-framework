--  SPDX-License-Identifier: Apache-2.0

with Market.Validation.Intraday.Stability;

generic
package Market.Validation.Intraday.Holdouts.Continuous.Stability is
   --  Parameter stability of a completed continuously funded validation, for
   --  fixed-share and account-aware runs, and of cost scenarios borrowed
   --  through Sensitivity.Visit. Fold outcomes are actual entry and exit states
   --  of the one ledger. No grid callback, factory, portfolio or replay runs.
   --  Copying a winner copies its typed parameters, so a caller-defined Adjust
   --  runs then.

   --  Evidence, policy and report types shared with independent validation.
   package Common renames Validation.Intraday.Stability;

   --  Typed winners in fold order; every completed continuous fold has one.
   package Winners is new Ada.Containers.Vectors (Positive, Sweep.Candidate, Sweep."=");

   --  Owned analysis, usable after every input is finalized.
   type Analysis is record
      --  Stability evidence with inherited capital, positions and costs.
      Report : Common.Report;
      --  Typed winners, one per scheduled fold.
      Chosen : Winners.Vector;
      --  market-validation-minute-frozen-schedule-v1 digest of the selections.
      Schedule_ID : Optimization.Digest;
   end record;

   --  Describe a completed validation or one visited cost scenario.
   --  @param Item Completed result, borrowed for this call.
   --  @param Rules Top-set and training-surface policy.
   --  @param Bounds Cumulative ceilings, checked before any ranking is copied.
   --  @return Owned chronological analysis.
   --  @exception Limit_Exceeded (Market.Validation) A ceiling is exceeded.
   --  @exception Invalid_Configuration (Intraday_Analysis) Wrong threshold kind or axes.
   --  @exception Invalid_Metric (Intraday_Analysis) Nonfinite threshold or
   --  unrepresentable ratio difference.
   function Describe (Item : Result; Rules : Common.Policy; Bounds : Common.Limits := (others => <>)) return Analysis;

   --  The result does not share the analyzed frozen schedule.
   Schedule_Mismatch : exception;

   --  Financial evidence of another result of an analyzed schedule. Training
   --  evidence is referenced by digest and not copied.
   type Scenario_Evidence is record
      --  Continuous validation identity of this result, including its costs.
      Parent : Optimization.Digest;
      --  Shared training evidence digest, equal to the analyzed report's.
      Evidence_ID : Optimization.Digest;
      --  Report identity, equal to that of Describe on the same result.
      ID : Optimization.Digest;
      --  Actual fold outcomes in chronological order.
      Folds : Common.Outcomes.Vector;
      --  Charges; training work is zero.
      Used : Common.Limits;
   end record;

   --  Attach the financial outcomes of another cost scenario.
   --  @param Base Unmodified analysis of any result of the same experiment.
   --  @param Item Completed scenario result, borrowed for this call.
   --  @param Bounds Ceilings; only Folds and Cells apply.
   --  @return Owned outcomes and scenario-specific identities.
   --  @exception Schedule_Mismatch Item has another frozen schedule.
   --  @exception Limit_Exceeded (Market.Validation) A ceiling is exceeded.
   function Scenario
     (Base : Analysis; Item : Result; Bounds : Common.Limits := (others => <>)) return Scenario_Evidence;
end Market.Validation.Intraday.Holdouts.Continuous.Stability;
