--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Vectors;
with Market.Validation.Statistics.Distributions;
with Market.Validation.Statistics.Random;

package Market.Validation.Statistics.Bootstrap is
   --  Sequential historical return bootstrap with optional paired inference.
   --  Experiments own all returned data. Serialize access to the same source,
   --  result or timing destination; there is no shared simulation state.

   --  Algorithm and evidence version used in the experiment digest.
   Version : constant String := "market-bootstrap-v1";

   --  How indices are selected for each synthetic path.
   type Sampling_Method is (
      --  Independent uniforms with replacement; removes serial dependence.
      Independent,
      --  Uniform starts, chronological blocks and wraparound at the source end.
      Circular_Block);

   --  One synthetic path of one-based source ordinals.
   type Indices is array (Positive range <>) of Positive;

   --  Fill exactly the destination horizon. Circular blocks retain order,
   --  wrap at Source_Count, and truncate only the last block.
   --  @param State Local random stream, advanced only for a block start.
   --  @param Method Independent or circular block sampling.
   --  @param Source_Count Number of eligible source observations.
   --  @param Block_Length In 1 .. Source_Count; must be one for Independent.
   --  @param Into Nonempty caller-owned destination. Length is the horizon.
   --  @exception Invalid_Configuration Bad length or empty destination, before drawing.
   procedure Generate
     (State : in out Random.Generator; Method : Sampling_Method; Source_Count, Block_Length : Positive;
      Into : out Indices);

   --  A proportion in basis points (1/10,000). Percentiles and coverage may
   --  include endpoints; confidence levels must be strictly interior.
   subtype Basis_Points is Natural range 0 .. 10_000;

   --  Ordered exact requests, each strictly increasing within its list.
   type Levels is array (Positive range <>) of Basis_Points;

   --  Identities of metrics; ratios are fractions, not percentage points.
   type Statistic is (
      --  Ending normalized strategy wealth, initially one.
      Terminal_Wealth,
      --  Compounded strategy return, terminal wealth minus one.
      Total_Return,
      --  Arithmetic mean of sampled strategy returns, including after ruin.
      Mean_Return,
      --  Sample variance of those returns, absent for a singleton path.
      Sample_Variance,
      --  Sample standard deviation times sqrt(periods/year), absent with one period.
      Annualized_Volatility,
      --  Zero risk-free Sharpe; absent at zero dispersion or with one period.
      Sharpe,
      --  Worst strategy peak-relative loss, including the baseline peak.
      Maximum_Drawdown,
      --  Strategy peak-relative loss at the final sampled period.
      Current_Drawdown,
      --  One for actual zero wealth during the path, otherwise zero.
      Ruin,
      --  Greatest sampled strategy loss magnitude, zero if no losses.
      Largest_Period_Loss,
      --  Compounded benchmark return, under its own normalized baseline.
      Benchmark_Return,
      --  Strategy minus benchmark compounded total return, not active compounding.
      Excess_Return,
      --  Ending strategy wealth divided by matched benchmark wealth.
      Relative_Wealth,
      --  Relative_Wealth minus one.
      Relative_Return,
      --  Mean strategy minus benchmark period return.
      Mean_Active,
      --  Sample active standard deviation times sqrt(periods/year), absent with one period.
      Tracking_Error,
      --  Mean active divided by sample active deviation times sqrt(periods/year);
      --  absent at zero active dispersion or with one period.
      Information_Ratio,
      --  Strategy/benchmark covariance divided by benchmark sample variance;
      --  absent at zero benchmark variance or with one period.
      Beta,
      --  Arithmetic annualized regression intercept, at zero risk-free rate;
      --  absent whenever Beta is.
      Alpha,
      --  Worst peak-relative loss of the relative wealth path (baseline one).
      Relative_Drawdown);

   --  Owned metric summary for one synthetic path or the historical order.
   --  Paired metrics are unavailable on standalone paths. Benchmark ruin
   --  makes relative wealth, return and whole-path drawdown unavailable.
   type Metrics is array (Statistic) of Performance.Metric;

   --  Strict event comparisons. Unavailable metrics are not counted as false.
   type Event_Kind is (
      --  Compounded strategy return below zero.
      Negative_Return,
      --  Strategy wealth reached exactly zero.
      Ruined,
      --  Strategy maximum drawdown strictly exceeds the threshold.
      Drawdown_Above,
      --  Strategy terminal normalized wealth strictly below the threshold.
      Wealth_Below,
      --  Arithmetic excess total return below zero.
      Negative_Excess,
      --  Relative terminal wealth below one.
      Relative_Below_One,
      --  Mean active period return below zero.
      Negative_Active,
      --  Annualized arithmetic alpha below zero.
      Negative_Alpha);

   --  Exact descriptive event request; not a null test or a p-value.
   type Query is record
      --  Comparison and metric to use.
      Event : Event_Kind;
      --  Nonnegative threshold in units of 1/10,000, at most 10,000 for
      --  Drawdown_Above, unrestricted for Wealth_Below, zero for other events.
      Threshold : Natural;
   end record;

   --  Ordered event requests (ordering is included in canonical evidence).
   type Queries is array (Positive range <>) of Query;

   --  Event frequency of this resampling experiment, not a forecast.
   type Frequency is record
      --  Exact number of matching events among available replicates.
      Occurrences : Natural;
      --  Replicates for which the predicate can be tested.
      Valid : Natural;
      --  Replicates excluded from the denominator.
      Unavailable : Natural;
      --  Occurrences / Valid, or unavailable at zero valid denominator.
      Fraction : Performance.Metric;
   end record;

   --  Count-based limits checked before generating any indices.
   type Budget is record
      --  Maximum admitted source releases.
      Source_Count : Natural;
      --  Maximum replicate count.
      Replicates : Natural;
      --  Maximum periods per synthetic path.
      Horizon : Natural;
      --  Cumulative replicate periods, regardless of paired mode.
      Samples : Long_Long_Integer range 0 .. Long_Long_Integer'Last;
      --  Combined number of confidence levels and percentile requests.
      Levels : Natural;
      --  Maximum threshold/event requests, including fixed thresholds.
      Queries : Natural;
      --  Maximum individually retained replicate metric rows.
      Retained : Natural;
      --  Approximate-value workspace cells, including one sortable copy of a
      --  metric column and the retained percentile/interval projections.
      Distribution_Cells : Long_Long_Integer range 0 .. Long_Long_Integer'Last;
   end record;

   --  Explicit experiment design; counts may be zero for optional requests.
   --  @field Confidence_Count Number of requested confidence levels.
   --  @field Percentile_Count Number of requested empirical percentiles.
   --  @field Query_Count Number of loss or underperformance queries.
   type Configuration (Confidence_Count, Percentile_Count, Query_Count : Natural) is record
      --  Selected resampling method.
      Method : Sampling_Method;
      --  Strictly positive count of sequential replicates.
      Replicates : Natural;
      --  Strictly positive path length in scheduled periods.
      Horizon : Natural;
      --  In 1 .. source count, exactly one for Independent.
      Block_Length : Natural;
      --  Initial SplitMix64 state; one master output seeds each replicate.
      Seed : Random.Word;
      --  Explicit annualization, must match the admitted source.
      Periods : Performance.Periods_Per_Year;
      --  Explicit retained-mark policy, must match the admitted source.
      Stale : Stale_Policy;
      --  Minimum available share in basis points; empty subsets never qualify.
      Minimum_Coverage : Basis_Points;
      --  True to preserve every replicate metric row in sampling order.
      Retain_Replicates : Boolean;
      --  Strictly increasing interior confidence levels; requires equal horizons.
      Confidence : Levels (1 .. Confidence_Count);
      --  Strictly increasing quantile ranks; endpoints are accepted.
      Percentiles : Levels (1 .. Percentile_Count);
      --  Ordered event requests.
      Events : Queries (1 .. Query_Count);
   end record;

   --  Interpretation of an experiment's sampled horizon.
   type Interpretation is (
      --  Horizon equals the observed count; percentile inference may be requested.
      Historical_Horizon,
      --  Different horizon; empirical scenarios only, not confidence intervals.
      Scenario);

   --  One two-sided percentile interval, with its design and coverage evidence.
   type Confidence_Interval is record
      --  Statistic, whose historical-order estimate is separate from the replicates.
      Kind : Statistic;
      --  Requested confidence in basis points.
      Level : Basis_Points;
      --  Estimate in original chronological order, regardless of replicate availability.
      Historical : Performance.Metric;
      --  Empirical lower bound, absent with inadequate coverage or no estimate.
      Lower : Performance.Metric;
      --  Empirical upper bound, absent with inadequate coverage or no estimate.
      Upper : Performance.Metric;
      --  Count of available replicate statistics.
      Available : Natural;
      --  Selected resampling method.
      Method : Sampling_Method;
      --  Consecutive source observations per full block.
      Block_Length : Positive;
      --  Scheduled periods per synthetic path.
      Horizon : Positive;
      --  Original evaluation release count.
      Source_Count : Positive;
   end record;

   --  Optional timing output (monotonic seconds; excluded from identity).
   type Timings is record
      --  Index generation and canonical index hashing.
      Sampling : Duration;
      --  Historical and synthetic path statistics and metric collection.
      Analysis : Duration;
      --  Distribution sorting, excluding quantiles and summaries.
      Sorting : Duration;
   end record;

   --  Owned immutable experiment report, independent of the admitted Source.
   type Result (<>) is private;

   --  Configuration violates a sampling, inference or threshold contract.
   Invalid_Configuration : exception;

   --  Source has a zero prior-equity denominator; no observations were drawn.
   Undefined_Return : exception;

   --  Run the experiment; calculations use sampled return factors, not
   --  synthetic executions. Positive wealth is tracked in compensated log
   --  space. An unrepresentable wealth scalar is absent, not confused with
   --  a true zero. Results are approximate; identities exclude these ratios.
   --  @param Item Admitted chronological source, borrowed only for this call.
   --  @param Settings Explicit resampling and inference configuration.
   --  @param Limits Caller work and storage ceilings.
   --  @param Profile Optional wall-time breakdown, updated only on success.
   --  @return Owned experiment and historical estimates; no matrix of paths is retained.
   --  @exception Invalid_Configuration Invalid sampling or inference choices.
   --  @exception Undefined_Return At least one side has zero prior equity in a source period.
   --  @exception Limit_Exceeded (Market.Validation.Statistics) Work or storage budget would be exceeded.
   function Run (Item : Source; Settings : Configuration; Limits : Budget; Profile : access Timings := null) return Result;

   --  Read exact source evidence and retained-mark/undefined-return counts.
   --  @param Item Completed experiment.
   --  @return Independent copy of admission evidence.
   function Source_Of (Item : Result) return Evidence;

   --  Read the exact experiment settings, including requested thresholds.
   --  @param Item Completed experiment.
   --  @return Owned copy of the selected design.
   function Settings_Of (Item : Result) return Configuration;

   --  Distinguish same-horizon sampling from different-horizon scenarios.
   --  @param Item Completed experiment.
   --  @return Interpretation of its horizon.
   function Interpretation_Of (Item : Result) return Interpretation;

   --  Read original metrics in chronological order, not the bootstrap mean.
   --  @param Item Completed experiment.
   --  @return Owned metrics in original scheduled order.
   function Historical (Item : Result) return Metrics;

   --  Read an empirical distribution summary for one metric.
   --  @param Item Completed experiment.
   --  @param Kind Statistic whose replicate distribution is requested.
   --  @return Owned summary with coverage and availability counts.
   function Distribution (Item : Result; Kind : Statistic) return Distributions.Summary;

   --  Read a configured empirical percentile after applying coverage.
   --  @param Item Completed experiment.
   --  @param Kind Statistic whose percentile is requested.
   --  @param Index One-based index into the configuration's Percentiles.
   --  @return Value if coverage qualifies; otherwise unavailable.
   --  @exception Constraint_Error Index exceeds configured percentile count.
   function Percentile (Item : Result; Kind : Statistic; Index : Positive) return Performance.Metric;

   --  Read a configured equal-horizon percentile confidence interval.
   --  @param Item Completed experiment.
   --  @param Kind Statistic whose interval is requested.
   --  @param Index One-based index into the configuration's Confidence levels.
   --  @return Interval and diagnostics, even if bounds are unavailable.
   --  @exception Constraint_Error Index exceeds configured confidence count.
   function Interval (Item : Result; Kind : Statistic; Index : Positive) return Confidence_Interval;

   --  Read a descriptive event frequency, conditional on this resampling design.
   --  @param Item Completed experiment.
   --  @param Index One-based event request ordinal.
   --  @return Owned counts and fraction for that query.
   --  @exception Constraint_Error Index exceeds configured query count.
   function Frequency_At (Item : Result; Index : Positive) return Frequency;

   --  Read retained replicate evidence in generation order.
   --  @param Item Completed experiment with Retain_Replicates selected.
   --  @param Index One-based replicate ordinal.
   --  @return Independent copy of path metrics, not sampled positions.
   --  @exception Constraint_Error Retention disabled or Index exceeds replicate count.
   function Replicate (Item : Result; Index : Positive) return Metrics;

   --  Read the SHA-256 of the sampled index byte stream, in replicate order.
   --  @param Item Completed experiment.
   --  @return Lowercase SHA-256 over unsigned 16-bit big-endian one-based indices.
   function Index_Identity (Item : Result) return Digest;

   --  Read the versioned identity of source, design and ordered sampled indices.
   --  @param Item Completed experiment.
   --  @return Lowercase SHA-256; excludes floating outputs, budget and timing.
   function Identity (Item : Result) return Digest;

   --  Report the in-object payload and retained replicate element bytes.
   --  @param Item Completed experiment.
   --  @return Approximate payload bytes, excluding container/allocator overhead.
   function Payload_Bytes (Item : Result) return Long_Long_Integer;

private
   --  Metric projection indexed by one-based percentile request and statistic.
   type Quantiles is array (Positive range <>, Statistic range <>) of Performance.Metric;
   --  Interval projection indexed by confidence request and statistic.
   type Intervals is array (Positive range <>, Statistic range <>) of Confidence_Interval;
   --  Event counters in request order.
   type Frequencies is array (Positive range <>) of Frequency;
   --  Fixed summary slots, even when a metric has no values.
   type Summaries is array (Statistic) of Distributions.Summary;
   --  Own optional metric rows, without constructing any individual portfolio.
   package Replicates is new Ada.Containers.Vectors (Positive, Metrics);

   --  Store only the projected report and optional retained summary rows.
   --  @field C Confidence query count.
   --  @field P Percentile query count.
   --  @field Q Event query count.
   --  @field Info Source diagnostics and exact source identity.
   --  @field Design Full selected configuration.
   --  @field Original Metric estimates using the unsampled order.
   --  @field Aggregates Empirical distributions and coverage diagnostics.
   --  @field Percentile_Data Empirical quantile projections.
   --  @field Interval_Data Confidence projections and metadata.
   --  @field Losses Exact event counters and available fractions.
   --  @field Retained Optional metric rows in replicate order.
   --  @field Index_ID Incremental digest of all sampled index bytes.
   --  @field ID Experiment identity.
   type Result (C, P, Q : Natural) is record
      Info : Evidence;
      Design : Configuration (C, P, Q);
      Original : Metrics;
      Aggregates : Summaries;
      Percentile_Data : Quantiles (1 .. P, Statistic);
      Interval_Data : Intervals (1 .. C, Statistic);
      Losses : Frequencies (1 .. Q);
      Retained : Replicates.Vector;
      Index_ID, ID : Digest;
   end record;
end Market.Validation.Statistics.Bootstrap;