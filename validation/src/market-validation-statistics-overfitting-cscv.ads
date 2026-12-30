--  SPDX-License-Identifier: Apache-2.0

with Interfaces;
with Market.Validation.Statistics.Distributions;
with Market.Validation.Statistics.Inference;
with Market.Validation.Statistics.Multiple_Testing;

package Market.Validation.Statistics.Overfitting.CSCV is
   --  All complementary orientations of equal chronological blocks. Scores
   --  use realized returns only. No strategy execution, retraining, confidence
   --  intervals or automatic model selection. Serialize use of each copy.

   --  Common rule on both halves, higher is better.
   type Scoring is (
      --  Arithmetic mean per scheduled period.
      Average,
      --  Mean divided by sample deviation (active: information ratio).
      --  Each half centers on its own first included return, never on a
      --  complementary observation. Constant halves have no score.
      Sharpe);
   --  Caller ceilings in logical records or operations, all checked up front.
   type Limits is record
      --  Chronological blocks, attempted splits and retained records.
      Blocks, Splits, Records : Work;
      --  Candidate halves and their total underlying observations.
      Evaluations, Observations : Work;
      --  One distribution cell per split plus five per percentile level;
      --  Sharpe also charges one anchor index per aligned trial and block.
      Workspace : Work;
   end record;
   --  Split availability; constant returns have no defined Sharpe.
   type Validity is (
      --  Every candidate has a score on each side.
      Valid,
      --  At least one candidate lacks dispersion in at least one half.
      Undefined_Score);
   --  One lexicographic orientation. Numeric fields apply only when Valid.
   type Split is record
      --  One-based combination index.
      Ordinal : Positive;
      --  Bit zero denotes the earliest block, set for in-sample.
      Mask : Interfaces.Unsigned_64;
      --  Availability of the entire split.
      Status : Validity := Valid;
      --  Raw ordinal of the highest training score, the lowest ordinal on exact
      --  ties; then how many candidates, including the winner, share its training
      --  score and its testing score.
      Winner, Training_Ties, Testing_Ties : Natural := 0;
      --  Winning score and complementary score of the same trial.
      Training, Testing : Real := 0.0;
      --  Worst-first midrank, rank/(N+1) and natural log odds.
      Rank, Omega, Logit : Real := 0.0;
   end record;
   --  One owned row per attempted split, invalid orientations included.
   package Evidence_Rows is new Ada.Containers.Vectors (Positive, Split);
   --  Win frequencies indexed by raw ordinal, zero for exclusions.
   package Wins is new Ada.Containers.Vectors (Positive, Natural);
   --  Quantities summarized over valid splits only.
   type Measure is (
      --  In-sample maximum.
      Winning,
      --  Complementary score of that winner.
      Held_Out,
      --  Winning minus Held_Out.
      Degradation,
      --  Relative rank, worst first.
      Relative_Rank,
      --  Natural-log odds of Relative_Rank.
      Log_Odds);
   --  Type-7 percentile levels in units of 1/20,000.
   type Levels is array (Positive range <>) of Distributions.Rank;
   --  Summaries including medians by quantity.
   type Summaries is array (Measure) of Distributions.Summary;
   --  One requested percentile, absent with no valid split.
   type Percentile is record
      --  Requested distribution and probability grid point.
      Kind : Measure;
      --  Units of 1/20,000.
      Level : Distributions.Rank;
      --  Interpolated value in the quantity's units.
      Value : Metric;
   end record;
   --  Results in measure order then caller level order.
   package Quantiles is new Ada.Containers.Vectors (Positive, Percentile);
   --  Owned diagnostics. PBO requires complete split coverage; descriptive
   --  distributions and frequencies use Successful as their denominator.
   type Report is record
      --  Versioned identity binding the ordered partition evidence.
      ID : Digest;
      --  Original family scope, matrix identity and missing counts.
      Family : Trials.Accounting;
      --  Requested block count and scoring rule.
      Blocks : Positive;
      --  Per-period scoring policy.
      Rule : Scoring;
      --  Charged candidate halves and underlying period observations.
      Evaluations, Observations : Work;
      --  Attempted and fully defined orientations.
      Attempted, Successful : Natural := 0;
      --  Valid ranks below, equal to and above the median.
      Below, Median, Above : Natural := 0;
      --  Negative complementary scores and completely tied orientations.
      Negative, All_Tied : Natural := 0;
      --  True for no evidence or exclusively tied rankings.
      Uninformative : Boolean;
      --  Inclusive median PBO and frequency of negative complementary scores.
      PBO, Negative_Rate : Metric;
      --  Raw trial win counts for valid splits only.
      Frequency : Wins.Vector;
      --  Ordered orientations including invalid ones.
      Rows : Evidence_Rows.Vector;
      --  Available distributions and medians.
      Stats : Summaries;
      --  Requested empirical percentiles.
      Points : Quantiles.Vector;
   end record;
   --  Enumerate every half-block combination and score its complement.
   --  Merge chronological blocks independently within each half. Only exact
   --  score equality ties; there is no dispersion floor or tie tolerance.
   --  @param Item Complete aligned evidence for all executed candidates.
   --  @param Blocks Even divisor of session count, at least four.
   --  @param Rule Higher-is-better policy for both sides.
   --  @param Percentiles Explicitly requested probability grid points.
   --  @param Budget Independent admission ceilings.
   --  @param Sorting Optional elapsed distribution sorting seconds, written on success only.
   --  @return Owned diagnostic, conditional on the reported family scope.
   --  @exception Invalid_Source Invalid geometry, missing curve or fewer than two candidates.
   --  @exception Limit_Exceeded Ceiling, index or mask capacity exceeded.
   function Run (Item : Trials.Family; Blocks : Positive; Rule : Scoring;
                 Percentiles : Levels; Budget : Limits; Sorting : access Duration := null) return Report;

   --  Optional projection of a completed parameter stability report.
   type Stability_Evidence is record
      --  Original stability identity; No_Origin indicates no evidence.
      ID : Digest := No_Origin;
      --  Selected training folds and changes across adjacent selections.
      Selected, Changes : Natural := 0;
   end record;
   --  Independent lines of evidence; no composite score or approval flag.
   type Selection_Report is record
      --  Chosen trial PSR, stale diagnostics and all DSR assumptions.
      Inference_Result : Inference.Sensitivity;
      --  Explicit approximate Sharpe tails corrected over declared tests.
      Corrections : Multiple_Testing.Report;
      --  Cross-candidate dependence evidence.
      Relationships : Dependence;
      --  Complementary selection and degradation evidence.
      Partitions : Report;
      --  Caller-supplied independent training stability projection.
      Stability : Stability_Evidence;
   end record;
   --  Combine completed results and adjust every scheduled executed PSR tail.
   --  @param Item Original admitted family.
   --  @param Sharpe_Result Completed DSR sensitivity for Item.
   --  @param Pairs Completed dependence for Item.
   --  @param Splits Completed CSCV for Item.
   --  @param Method Family correction for approximate one-sided tails.
   --  @param Alpha Significance level strictly between zero and one.
   --  @param Maximum Ceiling on declared hypotheses.
   --  @param Stability Optional independent evidence, linked by caller.
   --  @return Owned separate diagnostics without a recommendation.
   --  @exception Invalid_Source Mismatched experiments or invalid policy.
   --  @exception Limit_Exceeded Hypothesis ceiling exceeded.
   function Combine (Item : Trials.Family; Sharpe_Result : Inference.Sensitivity;
                     Pairs : Dependence; Splits : Report; Method : Multiple_Testing.Method;
                     Alpha : Real; Maximum : Natural; Stability : Stability_Evidence := (others => <>))
                     return Selection_Report;
end Market.Validation.Statistics.Overfitting.CSCV;
