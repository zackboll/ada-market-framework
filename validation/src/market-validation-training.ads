--  SPDX-License-Identifier: Apache-2.0

with GNAT.SHA256;
with Market.Backtest.Performance;
with Market.Optimization.Analysis;
with Market.Optimization.Sweeps;
with Market.Validation.Windows;

private package Market.Validation.Training is
   --  Common training-only ranking and v1 evidence encoding. No held-out
   --  replay, financial result or strategy is available to this package.

   --  Strip leading spaces from numeric field images.
   --  @param Value Field image to normalize.
   --  @return Value without leading spaces.
   function Trim (Value : String) return String;

   --  Hash a byte-length-prefixed field.
   --  @param Hash Accumulator to extend.
   --  @param Value Field bytes.
   procedure Frame (Hash : in out GNAT.SHA256.Context; Value : String);

   --  Hash a decimal integer without leading spaces.
   --  @param Hash Accumulator to extend.
   --  @param Value Exact integer field.
   procedure Number (Hash : in out GNAT.SHA256.Context; Value : Long_Long_Integer);

   --  Frame a finite ratio without decimal rounding.
   --  @param Hash Evidence accumulator.
   --  @param Value Finite native ratio, normalizing signed zero.
   procedure Ratio_Field (Hash : in out GNAT.SHA256.Context; Value : Backtest.Performance.Ratio);

   --  Frame the variant and exact native threshold, including all machine digits.
   --  @param Hash Evidence accumulator.
   --  @param Metric Finite metric or absence.
   procedure Metric_Field (Hash : in out GNAT.SHA256.Context; Metric : Optimization.Analysis.Metric_Value);

   --  Hash source sequence, Gregorian day, and exact modeled UTC labels.
   --  @param Hash Accumulator to extend.
   --  @param Item Inclusive interval endpoint.
   procedure Boundary_Field (Hash : in out GNAT.SHA256.Context; Item : Windows.Boundary);

   --  Validate policy syntax and hash effective filters and ordered objectives.
   --  @param Filters Explicit metric bounds, possibly disabled.
   --  @param Objectives Ordered nonempty ranking objectives.
   --  @return Canonical validation policy hash state.
   --  @exception Invalid_Configuration (Optimization.Analysis) Invalid policy.
   --  @exception Invalid_Metric (Optimization.Analysis) Invalid threshold.
   function Policy_Hash
     (Filters : Optimization.Analysis.Filters; Objectives : Optimization.Analysis.Objectives)
      return GNAT.SHA256.Context;

   --  Capture training-only selection for a typed sweep.
   generic
      --  Typed training experiment from either validation executor.
      with package Sweep is new Market.Optimization.Sweeps (<>);
   package Selection is
      --  Capture training-only selection for a typed sweep.
      --  @formal Sweep Completed bounded sweep supplying typed rows.

      --  Rank and capture the entire training assessment, without retained traces.
      --  @param Experiment Completed bounded training sweep.
      --  @param Filters Admission criteria, independent of the execution portfolio.
      --  @param Objectives Ordered training ranking metrics.
      --  @param Raw Expected candidate cardinality from preflight.
      --  @return Owned ranking and eligibility decisions.
      --  @exception Invalid_Definition (Sweep) Cardinality changed after preflight.
      function Rank
        (Experiment : Sweep.Experiment; Filters : Optimization.Analysis.Filters;
         Objectives : Optimization.Analysis.Objectives; Raw : Natural) return Optimization.Analysis.Selection;

      --  Encode the legacy market-validation-selection-v1 training evidence.
      --  @param Experiment Completed training sweep underlying Ranking.
      --  @param Ranking Owned assessment and ordered eligible ordinals.
      --  @param Window Training boundaries; testing information is ignored.
      --  @param Policy Canonical effective policy digest.
      --  @return Lowercase SHA-256 including the exact representation of approximate ranking metrics.
      function Evidence
        (Experiment : Sweep.Experiment; Ranking : Optimization.Analysis.Selection;
         Window : Windows.Fold; Policy : Optimization.Digest) return Optimization.Digest;
   end Selection;
end Market.Validation.Training;