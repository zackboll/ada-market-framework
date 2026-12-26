--  SPDX-License-Identifier: Apache-2.0

with Market.Validation.Intraday.Stability;

private package Market.Validation.Intraday.Stability_Builder is
   --  The only accounting, admission and identity code behind minute stability
   --  reports. Callers supply completed evidence; this unit has no access to a
   --  replay, sweep, strategy or portfolio run.

   --  Public report, policy and evidence types.
   package St renames Intraday.Stability;

   --  Charge a homogeneous history; see Stability.Reserve.
   --  @param Folds Scheduled folds.
   --  @param Grid Training grid of every fold.
   --  @param Instruments Continuous instruments, or zero.
   --  @param Rules Diagnostic policy, validated first.
   --  @param Bounds Ceilings to enforce.
   --  @return Exact charges.
   function Reserve
     (Folds : St.Work_Count; Grid : Optimization.Grid; Instruments : Natural; Rules : St.Policy; Bounds : St.Limits)
      return St.Limits;

   --  Charge the financial rows of another result of one frozen schedule.
   --  @param Folds Scheduled folds.
   --  @param Instruments Continuous instruments.
   --  @param Bounds Ceilings; only Folds and Cells apply.
   --  @return Exact charges, zero for training work.
   function Reserve_Financial (Folds : St.Work_Count; Instruments : Natural; Bounds : St.Limits) return St.Limits;

   --  Compare two rankings; see Stability.Compare.
   --  @param Left Earlier ranking.
   --  @param Right Later ranking.
   --  @param Same Whether both grid digests are equal.
   --  @param K Requested top-set size.
   --  @return Transition, a gap without two winners.
   function Edge (Left, Right : St.A.Selection; Same : Boolean; K : Positive) return St.Transition;

   --  Identify the ordered axes and the parameter identity at every ordinal.
   --  @param List Completed ranking.
   --  @return market-intraday-stability-grid-v1 digest.
   function Geometry (List : St.A.Selection) return Optimization.Digest;

   --  Identify a report from its parent and its training evidence.
   --  @param Funding Funding mode.
   --  @param Parent Validation or scenario result identity.
   --  @param Evidence Training evidence digest.
   --  @return market-intraday-parameter-stability-v1 digest.
   function Report_ID (Funding : St.Funding_Mode; Parent, Evidence : Optimization.Digest) return Optimization.Digest;

   --  Admit the whole history, then copy and diagnose one fold at a time.
   --  @param Parent Validation identity.
   --  @param Funding Funding mode of every outcome.
   --  @param Count Scheduled folds.
   --  @param Instruments Continuous instruments, or zero.
   --  @param Rules Diagnostic policy.
   --  @param Bounds Ceilings, all checked before the first Read.
   --  @param Grid_At Grid of a fold, without copying its ranking.
   --  @param Read Fold with coordinates, training identities, ranking, winner
   --  identities and outcome; every other component is computed here.
   --  @return Complete report.
   function Build
     (Parent : Optimization.Digest; Funding : St.Funding_Mode; Count, Instruments : Natural; Rules : St.Policy;
      Bounds : St.Limits;
      Grid_At : not null access function (Index : Positive) return Optimization.Grid;
      Read : not null access function (Index : Positive) return St.Fold) return St.Report;
end Market.Validation.Intraday.Stability_Builder;
