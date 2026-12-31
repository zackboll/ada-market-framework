--  SPDX-License-Identifier: Apache-2.0
with Ada.Finalization;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Backtest.Performance;

package Market.Backtest.Intraday.Performance is
   --  Offline statistics over every evaluation and independently over the
   --  last evaluation per trading day. No settlement, interpolation or new
   --  market observations. Money counts exact USD ticks of 0.00000001;
   --  ratios are approximate fractions. Calls share no mutable state.

   --  Dimensionless derivative, not a percentage.
   subtype Ratio is Backtest.Performance.Ratio;
   --  Check Available before reading Value; absence is not zero.
   subtype Metric is Backtest.Performance.Metric;
   --  Caller-selected session frequency, 1 through 366.
   subtype Frequency is Backtest.Performance.Periods_Per_Year;

   --  Source valuation stripped of unrelated ledger fields.
   type Observation is record
      --  Original evaluation sequence, trading day, interval and UTC clocks.
      Timing : Minute_Timing;
      --  Nonnegative marked equity after costs.
      Equity : Money.Amount;
      --  Number of carried marks on positive positions.
      Stale_Held : Natural;
      --  Number of carried marks on zero positions.
      Stale_Flat : Natural;
   end record;

   --  Caller-owned evaluation sequence for standalone calculations.
   type Observations is array (Positive range <>) of Observation;

   --  Equity and causal provenance in either view.
   type Location is record
      --  One-based evaluation index, or zero for starting cash.
      Evaluation : Natural;
      --  Original evaluation metadata; for cash, identifies the first opening.
      Timing : Minute_Timing;
      --  UTC availability, except cash uses the first evaluation label.
      At_Time : Collection.Timestamp;
      --  Exact equity at this instant.
      Equity : Money.Amount;
   end record;

   --  Retrospective evidence. Ignore Peak and Trough unless Has_Loss;
   --  ignore Recovery unless Recovered. No loss has magnitude zero.
   type Drawdown is record
      --  Whether a strictly positive loss occurred.
      Has_Loss : Boolean;
      --  Earliest occurrence of the relevant high water mark.
      Peak : Location;
      --  First observation attaining the greatest loss fraction.
      Trough : Location;
      --  Exact peak less trough.
      Loss : Money.Amount;
      --  Positive loss divided by peak, ordered before conversion.
      Magnitude : Ratio;
      --  Whether this view subsequently reached the peak again.
      Recovered : Boolean;
      --  First such observation after the selected trough.
      Recovery : Location;
   end record;

   --  Prefix evidence through one release or observed session endpoint.
   type Point is record
      --  First evaluation in the group; equals Last.Evaluation for releases.
      First_Evaluation : Positive;
      --  Evaluations in this group, including unchanged and empty releases.
      Count : Positive;
      --  Final evaluation in the group, not necessarily a market close.
      Last : Location;
      --  Held stale instruments at Last.
      Stale_Held : Natural;
      --  Flat stale instruments at Last, not stale equity.
      Stale_Flat : Natural;
      --  True if any evaluation in this group used a stale holding.
      Any_Stale : Boolean;
      --  Exact difference from prior point of this view or starting cash.
      Change : Money.Amount;
      --  Change divided by prior equity; unavailable for zero prior.
      Period_Return : Metric;
      --  Earliest peak through Last, including starting cash.
      Peak : Location;
      --  Exact peak less current equity.
      Loss : Money.Amount;
      --  Nonnegative loss divided by peak.
      Drawdown_Fraction : Ratio;
   end record;

   --  Whole-series statistics, with zero risk-free rate. Any undefined
   --  return suppresses mean, dispersion and Sharpe for the entire view.
   type Statistics is record
      --  Number of observations, excluding cash baseline and warm-up.
      Count : Natural := 0;
      --  Returns with positive prior equity.
      Defined : Natural := 0;
      --  Zero-denominator periods, including zero to zero.
      Undefined : Natural := 0;
      --  Endpoints with stale holdings, not a count of instruments.
      Stale_Valuations : Natural := 0;
      --  Last equity less starting capital in exact ticks.
      Net_Profit : Money.Amount;
      --  Net profit divided by starting capital.
      Total_Return : Ratio;
      --  Arithmetic period mean from signed tick ratios truncated toward
      --  zero at 108 fractional decimal places before exact summation.
      --  Mean truncation error is below 1E-108 before floating conversion;
      --  no relative guarantee for arbitrarily small residuals.
      Mean : Metric;
      --  Sample standard deviation, requiring two periods.
      Deviation : Metric;
      --  Mean divided by positive deviation, without annualization.
      Sharpe : Metric;
      --  Largest peak-relative loss with subsequent recovery evidence.
      Maximum_Drawdown : Drawdown;
   end record;

   --  Fixed-size copy independent of the number of releases.
   type Summary is record
      --  SHA-256 hex of the replay, spaces for standalone observations.
      Replay_Digest : String (1 .. 64);
      --  Positive initial cash, not a return observation.
      Baseline : Location;
      --  Final marked equity in both views.
      Ending_Equity : Money.Amount;
      --  Per scheduled evaluation, never annualized.
      Releases : Statistics;
      --  Per represented trading day, before annualization.
      Sessions : Statistics;
      --  Sum of stale held instruments over all evaluations.
      Stale_Held : Natural := 0;
      --  Sum of stale flat instruments over all evaluations.
      Stale_Flat : Natural := 0;
      --  Groups with stale held marks anywhere, even if fresh at the end.
      Sessions_With_Stale : Natural := 0;
      --  Caller assumption, not estimated from timestamps.
      Sessions_Per_Year : Frequency;
      --  Session deviation times square root of frequency when defined.
      Annualized_Volatility : Metric;
      --  Session Sharpe times square root of frequency when defined.
      Annualized_Sharpe : Metric;
      --  ACT/365 from first to last observed trading date. Uses the same
      --  near-zero log and exponential series as daily performance. Unavailable
      --  for one date or overflow. With duration, zero ending equity or a ratio
      --  too small to represent gives -1.
      CAGR : Metric;
   end record;

   --  Immutable, noncopyable report owning heap rows until finalization.
   --  Concurrent readers are safe; do not finalize while in use.
   type Report (<>) is limited private;

   --  Scan once in constant workspace; borrow Source only during the call.
   --  @param Source Completed plain or account-aware portfolio.
   --  @param Sessions_Per_Year Explicit annualization assumption.
   --  @return Both observation views including all retained marks.
   function Summarize (Source : Portfolios.Result; Sessions_Per_Year : Frequency) return Summary;

   --  Retain both views in linear time and space. No partial publication.
   --  @param Source Completed portfolio borrowed only during this call.
   --  @param Sessions_Per_Year Explicit annualization assumption.
   --  @return Independent report, including the same statistics as Summarize.
   function Analyze (Source : Portfolios.Result; Sessions_Per_Year : Frequency) return Report;

   --  Standalone numerical path. No replay identity or calendar validation.
   --  @param Initial Positive cash ticks.
   --  @param Items One to 100000 nonnegative evaluations, consecutive positive
   --  sequences, strictly increasing UTC labels and availabilities, each
   --  availability after its label, stage Evaluation, nondecreasing trading
   --  dates (up to 4096), at most 32 stale marks per evaluation.
   --  @param Sessions_Per_Year Explicit annualization assumption.
   --  @return Independent report with indexes starting at one.
   --  @exception Invalid_Series Market.Backtest.Performance.Invalid_Series
   --  for invalid inputs; no report is returned.
   function Analyze (Initial : Money.Amount; Items : Observations; Sessions_Per_Year : Frequency) return Report;

   --  Read the fixed-size results without traversing the retained history.
   --  @param Item Live report.
   --  @return Copy of both sets of metrics.
   function Summary_Of (Item : Report) return Summary;

   --  Look up a scheduled evaluation in constant time.
   --  @param Item Live report.
   --  @param Index One-based evaluation number, not replay sequence.
   --  @return Copy of the release point.
   --  @exception Constraint_Error Index exceeds Releases.Count.
   function Release_At (Item : Report; Index : Positive) return Point;

   --  Look up a represented trading day in constant time.
   --  @param Item Live report.
   --  @param Index One-based represented trading day number.
   --  @return Copy of the group endpoint.
   --  @exception Constraint_Error Index exceeds Sessions.Count.
   function Session_At (Item : Report; Index : Positive) return Point;

   --  Measure the storage owned by this report.
   --  @param Item Live report.
   --  @return Inline and reserved row bytes excluding allocator overhead.
   function Retained_Bytes (Item : Report) return Long_Long_Integer;
private
   --  One allocation holds both views; session capacity is capped separately.
   type Storage;
   --  Exclusive heap ownership, never shared across reports.
   type Handle is access Storage;
   --  Constructed in place and returned only after both views are complete.
   type Report is limited new Ada.Finalization.Limited_Controlled with record
      --  Null before allocation and after release.
      Data : Handle;
   end record;
   --  Release reserved rows.
   --  @param Item Report at end of lifetime.
   overriding procedure Finalize (Item : in out Report);

   --  Populate a fresh report once. Item owns storage even if scanning fails.
   --  @param Item Empty, initialized owner; never reuse after failure.
   --  @param Source Completed ledger borrowed for the scan.
   --  @param Sessions_Per_Year Annualization frequency for session statistics.
   procedure Populate
     (Item : in out Report; Source : Portfolios.Result; Sessions_Per_Year : Frequency);

   --  Populate a fresh report once. Item owns storage even if scanning fails.
   --  @param Item Empty, initialized owner; never reuse after failure.
   --  @param Initial Positive starting equity in monetary ticks.
   --  @param Items Borrowed evaluations, validated during the scan.
   --  @param Sessions_Per_Year Annualization frequency for session statistics.
   --  @exception Invalid_Series Invalid funding, length or evaluation as in Analyze.
   procedure Populate
     (Item : in out Report; Initial : Money.Amount; Items : Observations; Sessions_Per_Year : Frequency);
end Market.Backtest.Intraday.Performance;
