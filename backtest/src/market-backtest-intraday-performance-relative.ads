--  SPDX-License-Identifier: Apache-2.0
package Market.Backtest.Intraday.Performance.Relative is
   --  Compare two equally funded, aligned paths without replay. Each view
   --  starts at the first evaluation opening. Dates are trading dates, not
   --  UTC dates. Exact USD ticks determine ordering; ratios are fractions.

   --  Different funding, frequency, evaluation counts or clocks.
   Incompatible : exception;
   --  Work exceeds an explicit or hard geometry limit.
   Limit_Exceeded : exception;

   --  Logical rows, not bytes. Absolute reports additionally reserve up to
   --  min(Evaluations,4096) endpoint slots each, even for a single day.
   type Budget is record
      --  Maximum evaluations on each side, excluding warm-up.
      Evaluations : Natural range 0 .. Replay.Intraday.Max_Releases;
      --  Maximum distinct evaluated trading days.
      Sessions : Natural range 0 .. Replay.Max_Sessions;
      --  Maximum retained release plus session pairs.
      Pairs : Natural range 0 .. Replay.Intraday.Max_Releases + Replay.Max_Sessions;
   end record;

   --  Lowercase SHA-256 of framed exact evidence, never of ratios.
   subtype Digest is String (1 .. 64);

   --  Relative wealth drawdown. Locations use evaluation indexes even for
   --  sessions. Zero means funding for peak/trough and absent for recovery.
   type Episode is record
      --  Largest fractional loss; absent if any denominator was zero.
      Magnitude : Metric := (True, 0.0);
      --  Earliest high preceding the winning trough.
      Peak : Natural := 0;
      --  First deepest loss or zero for no loss.
      Trough : Natural := 0;
      --  First subsequent return to or above Peak, retrospective only.
      Recovery : Natural := 0;
   end record;

   --  Full-path paired statistics, unannualized. Undefined pairs break
   --  streaks and suppress all three moments, not endpoint wealth.
   type View is record
      --  Scheduled periods including missing bars.
      Count : Natural := 0;
      --  Periods with either prior equity zero.
      Undefined : Natural := 0;
      --  Strictly positive active returns.
      Wins : Natural := 0;
      --  Strictly negative active returns.
      Losses : Natural := 0;
      --  Equal defined returns.
      Ties : Natural := 0;
      --  Longest uninterrupted positive run.
      Winning_Streak : Natural := 0;
      --  Longest uninterrupted negative run.
      Losing_Streak : Natural := 0;
      --  Arithmetic average of paired differences.
      Mean : Metric;
      --  Sample deviation of differences, needs two defined periods.
      Tracking_Error : Metric;
      --  Mean divided by strictly positive tracking error.
      Information_Ratio : Metric;
      --  Loss on the wealth ratio itself, initially one.
      Maximum_Drawdown : Episode;
   end record;

   --  Complete history, including both absolute performance summaries.
   type Comparison is record
      --  Original active equity, profit and staleness diagnostics.
      Strategy : Summary;
      --  Original passive equity, profit and staleness diagnostics.
      Benchmark : Summary;
      --  Active minus passive net profit in USD ticks.
      Excess_Profit : Money.Amount;
      --  Excess profit divided by common funding.
      Excess_Return : Ratio;
      --  Final active divided by final passive equity if positive denominator.
      Terminal_Wealth : Metric;
      --  Terminal wealth less one, differenced before conversion.
      Cumulative_Return : Metric;
      --  Every evaluation including all-missing releases.
      Releases : View;
      --  Last evaluation per Timing.Day, including partial sessions.
      Sessions : View;
      --  Session tracking error times square root of frequency.
      Annualized_Tracking_Error : Metric;
      --  Session information ratio times square root of frequency.
      Annualized_Information_Ratio : Metric;
      --  Versioned paired observations and explicit frequency.
      Identity : Digest;
   end record;

   --  Prefix evidence. No retrospective recovery data.
   type Pair is record
      --  Active endpoint including local timing and stale diagnostics.
      Strategy : Point;
      --  Passive endpoint with independent sequence and interval.
      Benchmark : Point;
      --  Active equity divided by initial funding.
      Strategy_Wealth : Ratio;
      --  Passive equity divided by initial funding.
      Benchmark_Wealth : Ratio;
      --  Ratio of normalized wealth; unavailable at zero passive equity.
      Relative_Wealth : Metric;
      --  Relative wealth minus one when defined.
      Cumulative_Return : Metric;
      --  Difference of period returns when both defined.
      Active_Return : Metric;
      --  Loss from running relative high, absent after undefined wealth.
      Drawdown : Metric;
   end record;

   --  Limited immutable owner. Read concurrently until finalization.
   --  Both reports and derivatives are finalized on construction failure;
   --  no partially populated result escapes either Analyze overload.
   type Result (<>) is limited private;

   --  Optional elapsed seconds for completed portfolio analysis.
   type Timings is record
      --  Both absolute reports and pairing storage.
      Construction : Duration;
      --  Relative moments and drawdown scans.
      Analytics : Duration;
      --  Paired identity generation.
      Identity : Duration;
   end record;

   --  Validate two complete paths and analyze in linear time. Active
   --  moments use integer accumulation at 168 fractional decimal places.
   --  @param Strategy_Initial Positive active funding in ticks.
   --  @param Benchmark_Initial Matching passive funding in ticks.
   --  @param Strategy Evaluations as for Performance.Analyze, sequence at
   --  most 100000 and interval ordinal at most 16384.
   --  @param Benchmark Same geometry limits, dates, labels and availability in order.
   --  @param Strategy_Rate Explicit trading sessions per year.
   --  @param Benchmark_Rate Matching frequency.
   --  @param Limits Caller ceilings for both views.
   --  @return Independent completed evidence; no input references.
   --  @exception Incompatible Assumptions or schedule differ.
   --  @exception Limit_Exceeded Empty or excessive geometry.
   --  @exception Invalid_Series Invalid individual path (Backtest.Performance).
   function Analyze
     (Strategy_Initial, Benchmark_Initial : Money.Amount; Strategy, Benchmark : Observations;
      Strategy_Rate, Benchmark_Rate : Frequency; Limits : Budget) return Result;

   --  Analyze completed ledgers, requiring equal cash, model and costs.
   --  @param Strategy Borrowed active ledger.
   --  @param Benchmark Borrowed passive ledger.
   --  @param Strategy_Rate Explicit sessions per year.
   --  @param Benchmark_Rate Matching frequency.
   --  @param Limits Paired work ceilings.
   --  @param Profile Optional stage times written only on success.
   --  @return Independently owned evidence.
   --  @exception Incompatible Financial assumptions or schedule differ.
   --  @exception Limit_Exceeded Excessive geometry.
   function Analyze
     (Strategy, Benchmark : Portfolios.Result; Strategy_Rate, Benchmark_Rate : Frequency;
      Limits : Budget; Profile : access Timings := null) return Result;

   --  Check one evaluation pair before running a passive strategy.
   --  @param A Active timing.
   --  @param B Passive timing; sequence and interval need not agree.
   --  @exception Incompatible Different day, opening or availability.
   procedure Check (A, B : Minute_Timing);

   --  Preflight comparison dimensions without reserving memory.
   --  @param N Evaluation count.
   --  @param Days Observed session count.
   --  @param Limits Caller ceilings.
   --  @exception Limit_Exceeded Empty or excessive geometry.
   procedure Admit (N, Days : Natural; Limits : Budget);

   --  Read both views.
   --  @param Item Live result.
   --  @return Fixed-size copy including identity and absolute statistics.
   function Summary_Of (Item : Result) return Comparison;
   --  Inspect an evaluation.
   --  @param Item Live result.
   --  @param Index One-based evaluation ordinal.
   --  @return Owned release pair.
   --  @exception Constraint_Error Index beyond Releases.Count.
   function Release_At (Item : Result; Index : Positive) return Pair;
   --  Inspect a trading day.
   --  @param Item Live result.
   --  @param Index One-based group ordinal.
   --  @return Owned session pair.
   --  @exception Constraint_Error Index beyond Sessions.Count.
   function Session_At (Item : Result; Index : Positive) return Pair;
   --  Measure both absolute reports and relative storage.
   --  @param Item Live result.
   --  @return Reserved bytes excluding allocator overhead.
   function Retained_Bytes (Item : Result) return Long_Long_Integer;
private
   --  Extra derivatives only; absolute reports own the endpoints.
   type Details;
   --  Exclusive allocation for paired rows.
   type Pointer is access Details;
   --  Cleanup also applies during construction failure.
   type Owner is limited new Ada.Finalization.Limited_Controlled with record
      --  Initially null, set once after admission.
      Data : Pointer;
   end record;
   --  Free the paired derivatives.
   --  @param Item Owner being finalized; null data means none were allocated.
   overriding procedure Finalize (Item : in out Owner);
   --  Default-initialize all owners before populating either report.
   --  A raising aggregate initializer can strand its completed sibling.
   type Result is limited record
      --  Active and passive reports respectively.
      Left, Right : Report;
      --  Relative periodic evidence.
      Extra : Owner;
      --  Retrospective statistics.
      Totals : Comparison;
   end record;
end Market.Backtest.Intraday.Performance.Relative;
