--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Vectors;
with Market.Validation.Statistics.Trials;

package Market.Validation.Statistics.Overfitting is
   --  Descriptive dependence of realized period returns. Sequential, without
   --  implicit independent-count estimation. Serialize access to each family.

   --  Approximate dimensionless ratios.
   subtype Real is Performance.Ratio;
   --  Optional covariance or correlation.
   subtype Metric is Performance.Metric;
   --  Work units, independent of platform address size.
   subtype Work is Long_Long_Integer range 0 .. Long_Long_Integer'Last;
   --  Explicit pairwise resource limits.
   type Pair_Budget is record
      --  Unordered pairs, pair-session products and retained triangular cells.
      Pairs, Observations, Cells : Work;
   end record;
   --  One aligned pair; absence of correlation never means zero.
   type Pair is record
      --  Raw left and right ordinals and number of common sessions.
      Left, Right, Count : Positive;
      --  Sample covariance (n-1) and signed Pearson correlation.
      Covariance, Correlation : Metric;
      --  Equal realized returns on every release.
      Identical : Boolean;
   end record;
   --  Packed strict upper triangle, in lexicographic pair order.
   package Triangle is new Ada.Containers.Vectors (Positive, Pair);
   --  Owned off-diagonal evidence, with optional packed matrix.
   type Dependence is record
      --  Versioned identity of ordered membership, policy and sources.
      ID : Digest;
      --  Complete campaign accounting, not an independent-count estimate.
      Family : Trials.Accounting;
      --  Strict signed correlation threshold.
      Threshold : Real;
      --  Attempted, unavailable, strictly above threshold and identical pairs.
      Total, Undefined, Above, Identical : Natural := 0;
      --  Available signed off-diagonal summaries only.
      Mean, Minimum, Maximum : Metric;
      --  Empty unless retention is requested.
      Matrix : Triangle.Vector;
   end record;
   --  Compute dependence over all complete aligned curves.
   --  @param Item Admitted family; Missing rows remain in accounting.
   --  @param Threshold Finite correlation in [-1,1].
   --  @param Retain Request one record per unordered pair.
   --  @param Budget Ceilings checked before allocation and scoring.
   --  @return Owned pair summary and optional triangular matrix.
   --  @exception Invalid_Source Invalid threshold.
   --  @exception Limit_Exceeded Work or retained storage exceeds capacity.
   function Compare (Item : Trials.Family; Threshold : Real; Retain : Boolean;
                     Budget : Pair_Budget) return Dependence;
end Market.Validation.Statistics.Overfitting;
