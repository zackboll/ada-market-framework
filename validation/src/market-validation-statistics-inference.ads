--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Vectors;
with Market.Validation.Statistics.Trials;

package Market.Validation.Statistics.Inference is
   --  Sequential, approximate period-ratio inference, not a prediction or
   --  serial-dependence correction. Reports own all observations of policy.

   --  Dimensionless binary ratio.
   subtype Real is Performance.Ratio;
   --  Optional estimate; unavailable is not zero.
   subtype Metric is Performance.Metric;
   --  Standard normal lower tail.
   --  @param X Finite standard deviations from zero.
   --  @return Probability rounded to Real.
   --  @exception Invalid_Source Nonfinite argument.
   function CDF (X : Real) return Real;
   --  Direct standard normal upper tail for nonnegative inputs.
   --  @param X Finite standard deviations from zero.
   --  @return Probability, underflowing to zero in the far tail.
   --  @exception Invalid_Source Nonfinite argument.
   function Survival (X : Real) return Real;
   --  Invert the smaller normal tail by bisection.
   --  @param P Finite probability strictly between zero and one.
   --  @return Standard normal quantile.
   --  @exception Invalid_Source Outside the open interval.
   function Quantile (P : Real) return Real;

   --  Why inference is unavailable, distinct from dispersion availability.
   type Reason is (
      --  The conventional approximation is defined.
      Defined,
      --  Excluded, absent or undefined return series.
      Missing_Returns,
      --  Fewer than the required scheduled observations.
      Too_Short,
      --  No dispersion in the observed sample.
      Constant_Returns,
      --  Invalid sampling variance or nonrepresentable statistic.
      Invalid_Variance,
      --  Fewer than two trial Sharpes for a multiple-trial null.
      Missing_Null);
   --  Empirical central moments use n, sample variance uses n-1.
   type Moments is record
      --  Arithmetic mean and second through fourth central powers per period.
      Mean, M2, M3, M4 : Metric;
      --  Sample variance and its square root, absent below two observations.
      Variance, Deviation : Metric;
      --  Standardized third and fourth moments (not excess).
      Skewness, Pearson : Metric;
      --  Period ratio and display-only square-root-scaled ratio.
      Sharpe, Annualized : Metric;
      --  Full-mean centered lag-one cross-products over total centered squares.
      Lag_One : Metric;
   end record;
   --  Sharpe for absolute returns, information ratio for active returns.
   type Estimate is record
      --  Matrix experiment and derived inference identity.
      Matrix_ID, ID : Digest;
      --  Historical coverage; results outside Complete are conditional.
      Scope : Trials.History;
      --  Trial and per-period interpretation.
      Definition : Trials.Basis;
      --  Original raw trial ordinal.
      Selected : Positive;
      --  Scheduled observations, requested minimum and stale session count.
      Count, Minimum, Stale : Natural := 0;
      --  Explicit per-period comparison threshold.
      Reference : Real;
      --  Descriptive moments independent of inference availability.
      Sample : Moments;
      --  Availability of the conventional approximation.
      Status : Reason := Missing_Returns;
      --  Estimated sampling variance, normal statistic, PSR and approximate upper tail.
      Sampling_Variance, Z, Probability, P_Value : Metric;
   end record;
   --  Evaluate the conventional approximation without effective-sample substitution.
   --  @param Item Owned family; access serially.
   --  @param Selected Explicit raw trial ordinal.
   --  @param Reference Finite per-period ratio, not annualized.
   --  @param Minimum Required observations, at least four.
   --  @return Owned inference with descriptive moments where possible.
   --  @exception Invalid_Source Invalid ordinal, reference or minimum.
   function PSR (Item : Trials.Family; Selected : Positive; Reference : Real;
                 Minimum : Positive := 4) return Estimate;
   --  Inspect another lag without changing the inference model.
   --  @param Item Owned family.
   --  @param Selected Original ordinal with aligned evidence.
   --  @param Lag Positive separation in sessions.
   --  @return Sample autocorrelation or absence for constant or insufficient data.
   --  @exception Constraint_Error Invalid or unaligned ordinal.
   function Correlation (Item : Trials.Family; Selected, Lag : Positive) return Metric;

   --  Caller scenarios, never estimated from average correlation.
   type Counts is array (Positive range <>) of Positive;
   --  One independent-trial null assumption, in period units.
   type Scenario is record
      --  Assumed number of independent draws.
      Effective : Positive;
      --  Approximate expected maximum and deflated probability.
      Null_Sharpe, DSR : Metric;
      --  Availability of DSR under this assumption.
      Status : Reason;
   end record;
   --  All scenarios in original order.
   package Scenarios is new Ada.Containers.Vectors (Positive, Scenario);
   --  Conditionality and cross-sectional evidence for a named trial.
   type Sensitivity is record
      --  Versioned identity binding all ordered scenario assumptions.
      ID : Digest;
      --  Scheduled, executed and declared campaign evidence.
      Family : Trials.Accounting;
      --  Conditional on observed subset or incomplete Sharpe evidence.
      Conditional : Boolean;
      --  Selected trial against zero, including its raw ordinal.
      Unadjusted : Estimate;
      --  Number of available period Sharpes including losing configurations.
      Available : Natural := 0;
      --  Observed cross-trial sample variance and standard deviation.
      Variance, Deviation : Metric;
      --  All caller-selected effective counts, without optimization.
      Cases : Scenarios.Vector;
   end record;
   --  Use a zero-mean normal null with observed cross-trial sample variance.
   --  @param Item Absolute-return campaign; an active-return family is rejected.
   --  @param Selected Raw ordinal explicitly identified by the caller, not Excluded.
   --  @param Assumptions Nonempty; each count in 1 .. declared; one means prespecified.
   --    This counterfactual is conditional when the actual campaign is larger.
   --  @param Minimum Observation requirement for PSR, at least four.
   --  @return Owned conditional or complete results in caller order.
   --  @exception Invalid_Source Active-return family, Excluded or out-of-range trial,
   --  Minimum below four, or an empty or out-of-range assumption list.
   --  @exception Limit_Exceeded More scenarios than declared trials.
   function Deflate (Item : Trials.Family; Selected : Positive; Assumptions : Counts;
                     Minimum : Positive := 4) return Sensitivity;
end Market.Validation.Statistics.Inference;
