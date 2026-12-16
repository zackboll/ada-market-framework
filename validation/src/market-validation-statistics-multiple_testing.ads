--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Vectors;

package Market.Validation.Statistics.Multiple_Testing is
   --  Owned sequential adjustments for identified hypotheses, not bootstrap
   --  frequencies or PBO. Missing tests consume full family membership.

   --  Error criterion and adjustment algorithm.
   type Method is (
      --  Single-step family-wise adjustment.
      Bonferroni,
      --  Step-down family-wise adjustment.
      Holm,
      --  Benjamini-Hochberg false discovery rate.
      BH,
      --  Benjamini-Yekutieli harmonic adjustment.
      BY_Method);
   --  Statistical origin, retained even when adjusted.
   type Origin is (
      --  Caller supplies the validity assumptions.
      Caller_Test,
      --  Approximate one-sided conventional Sharpe tail.
      Approximate_PSR);
   --  Identified formal or explicitly approximate test input.
   type Hypothesis is record
      --  Unique positive identifier in this experiment.
      ID : Positive;
      --  Interpretation of the input tail.
      Kind : Origin;
      --  Optional probability on the closed unit interval.
      Raw : Performance.Metric;
   end record;
   --  Inputs in caller order, independent of numeric identifiers.
   type Tests is array (Positive range <>) of Hypothesis;
   --  Missing inputs remain visibly missing and unrejected.
   type Decision is record
      --  Original identity and input probability.
      Input : Hypothesis;
      --  Optional adjusted probability.
      Adjusted : Performance.Metric;
      --  Available adjusted probability at or below Alpha.
      Reject : Boolean;
   end record;
   --  One-based decisions in input order.
   package Decisions is new Ada.Containers.Vectors (Positive, Decision);
   --  Owned experiment, independent of the original array.
   type Report is record
      --  Versioned identity of policy and ordered input evidence.
      ID : Digest;
      --  Requested correction.
      Rule : Method;
      --  Rejection threshold.
      Alpha : Performance.Ratio;
      --  Family size, present p-values, missing p-values and unlisted tests.
      Declared, Available, Missing, Additional : Natural := 0;
      --  Supplied hypotheses only, in original order.
      Rows : Decisions.Vector;
   end record;
   --  Apply monotone adjustments with exact ties resolved by input position.
   --  @param Items Explicitly listed tests, possibly unavailable.
   --  @param Declared Total family size including unlisted tests.
   --  @param Rule Error-control method.
   --  @param Alpha Finite significance level strictly between zero and one.
   --  @param Maximum Caller ceiling on Declared.
   --  @return Owned decisions; omitted tests are charged as p=1.
   --  @exception Invalid_Source Duplicate identifiers, understated family or invalid probabilities.
   --  @exception Limit_Exceeded Declared exceeds Maximum or implementation capacity.
   function Adjust (Items : Tests; Declared : Positive; Rule : Method;
                    Alpha : Performance.Ratio; Maximum : Natural) return Report;
end Market.Validation.Statistics.Multiple_Testing;
