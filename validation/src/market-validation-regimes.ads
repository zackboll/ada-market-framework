--  SPDX-License-Identifier: Apache-2.0

private with Ada.Containers.Vectors;
with Market.Backtest.Performance;
with Market.Collection;
with Market.Optimization;
with Market.Replay;
with Market.Storage;

package Market.Validation.Regimes is
   --  Offline classification of scheduled openings from a caller-selected
   --  daily reference. Results own all evidence. Serialize use of each copy.

   --  Approximate return and dispersion coordinates.
   package Perf renames Backtest.Performance;

   --  Direction of the trailing simple price return.
   type Direction is (
      --  Not enough usable evidence.
      Unclassified,
      --  At least the positive threshold.
      Rising,
      --  Strictly inside the threshold band.
      Sideways,
      --  At or below the negative threshold.
      Falling);

   --  Sample dispersion of trailing simple returns.
   type Volatility is (
      --  No complete causal window.
      Unmeasured,
      --  Strictly below threshold.
      Low,
      --  At or above threshold.
      High);

   --  Mutually exclusive pre-opening labels.
   type Regime is (
      --  At least one dimension is unavailable.
      Unknown,
      --  Positive breakout with lower dispersion.
      Rising_Low,
      --  Positive breakout with higher dispersion.
      Rising_High,
      --  Inside band with lower dispersion.
      Sideways_Low,
      --  Inside band with higher dispersion.
      Sideways_High,
      --  Negative breakout with lower dispersion.
      Falling_Low,
      --  Negative breakout with higher dispersion.
      Falling_High);

   --  Readiness of an individual window.
   type Reason is (
      --  All required observations present and released.
      Ready,
      --  Window starts before the supplied calendar.
      Insufficient_History,
      --  Absent bar in an otherwise released window.
      Missing_Bar,
      --  Last required release at or after the opening.
      Not_Released);

   --  Structural failure, never converted into a market label.
   Invalid_Reference : exception;

   --  Fixed ex ante policy; both lengths count returns, not closes.
   type Policy is record
      --  Directional lag in scheduled sessions.
      Trend : Positive range 1 .. Replay.Max_Sessions;
      --  Positive absolute trend threshold in basis points.
      Trend_Bps : Positive;
      --  Number of simple returns for the sample deviation.
      Window : Positive range 2 .. Replay.Max_Sessions;
      --  Positive threshold in basis points after scaling.
      Volatility_Bps : Positive;
      --  Multiply dispersion by the square root of this count; one for daily.
      Periods : Perf.Periods_Per_Year;
   end record;

   --  Independent ceilings checked before allocating variable storage.
   type Budget is record
      --  Maximum scheduled reference releases including history.
      Source : Natural;
      --  Maximum scheduled evaluation sessions.
      Evaluation : Natural;
      --  Maximum owned classifications.
      Rows : Natural;
      --  Maximum label summaries (seven required).
      Regimes : Natural;
      --  Maximum ordered transition cells (49 required).
      Transitions : Natural;
   end record;

   --  One dimension's contributing window, inclusive when ready.
   --  @field Status Why the value is available or absent.
   type Reading (Status : Reason := Insufficient_History) is record
      case Status is
         when Ready =>
            --  Return or scaled dispersion as a fraction, not percent.
            Value : Perf.Ratio;
            --  Oldest and most recent contributing scheduled observations,
            --  including their modeled UTC availability (Eligible_UTC).
            First, Last : Collection.Session;
         when others => null;
      end case;
   end record;

   --  One evaluation release classified immediately before its opening.
   type Classification is record
      --  One-based evaluation ordinal and original replay sequence.
      Ordinal, Sequence : Positive;
      --  Evaluation date and classification cutoff in UTC (exclusive).
      Opening : Backtest.Session_Opening;
      --  Evaluation session, including modeled completion availability.
      Session : Collection.Session;
      --  Independent trailing price return and scaled sample deviation.
      Change, Sigma : Reading;
      --  Return band, or Unclassified.
      Trend : Direction := Unclassified;
      --  Dispersion band, or Unmeasured.
      Risk : Volatility := Unmeasured;
      --  Joint label, Unknown unless both readings are ready.
      Label : Regime := Unknown;
   end record;

   --  Scheduled counts by joint label, including Unknown.
   type Counts is array (Regime) of Natural;

   --  Chronological coverage for a single label.
   type Coverage is record
      --  Total sessions, contiguous runs and maximum run length in sessions.
      Sessions, Episodes, Longest : Natural := 0;
      --  First and last evaluation ordinals, zero if absent.
      First, Last : Natural := 0;
      --  Share of the evaluation calendar; mean run length absent without runs.
      Fraction, Mean_Length : Perf.Metric;
      --  Adjacent transition counts from this label, including self transitions.
      To_Label : Counts := [others => 0];
   end record;

   --  Owned immutable calendar and classification evidence; no replay handle.
   type Timeline (<>) is private;

   --  Classify First through the final release. Earlier releases supply history.
   --  @param Input Admitted reference replay, with explicit calendar.
   --  @param Slot One-based canonical reference series slot; its key must be raw 1Day USD.
   --  @param Schedule One opening per release including history. Each must fall on its
   --  session's date, at or after Label_UTC and before Eligible_UTC.
   --  @param First First evaluation sequence in Input.
   --  @param Rules Fixed window and threshold policy.
   --  @param Limits Caller ceilings; no truncation.
   --  @return Owned chronological timeline including all Unknown rows.
   --  @exception Invalid_Reference Unadmitted input, invalid slot, series, schedule
   --  length or opening clock, or empty evaluation interval.
   --  @exception Limit_Exceeded A caller ceiling is insufficient.
   function Classify
     (Input : Replay.Snapshot; Slot : Positive; Schedule : Backtest.Execution_Schedule;
      First : Positive; Rules : Policy; Limits : Budget) return Timeline;

   --  Read the full key, including feed, adjustment, currency and as-of date.
   --  @param Item Completed timeline.
   --  @return Independently owned series identity.
   function Reference (Item : Timeline) return Storage.Series;

   --  Identify source, schedule, policy and ordered labels and readiness.
   --  @param Item Completed timeline.
   --  @return Versioned SHA-256 evidence, excluding approximate coordinates.
   function Identity (Item : Timeline) return Optimization.Digest;

   --  Count evaluation sessions.
   --  @param Item Completed timeline.
   --  @return Denominator including Unknown.
   function Count (Item : Timeline) return Positive;

   --  Copy one evaluation row.
   --  @param Item Completed timeline.
   --  @param Index One-based evaluation ordinal.
   --  @return Original classification with component evidence.
   --  @exception Constraint_Error Index exceeds Count.
   function Row (Item : Timeline; Index : Positive) return Classification;

   --  Describe episodes and adjacency.
   --  @param Item Completed timeline.
   --  @param Label Joint label of interest.
   --  @return Coverage including zero counts for absent labels.
   function Summary (Item : Timeline; Label : Regime) return Coverage;

   --  Count sessions with either component in a specified nonready state.
   --  @param Item Completed timeline.
   --  @param Why Missing reason; Ready counts fully classified sessions.
   --  @return Sessions, not windows; distinct reasons may overlap.
   function Frequency (Item : Timeline; Why : Reason) return Natural;

private
   --  Heap-backed chronological evaluation rows.
   package Rows is new Ada.Containers.Vectors (Positive, Classification);
   --  One fixed summary per possible label.
   type Summaries is array (Regime) of Coverage;
   --  Number of sessions affected by each condition.
   type Reasons is array (Reason) of Natural;
   --  No default object escapes the classifier.
   --  @field Key Explicit reference instrument.
   --  @field Data Scheduled classifications.
   --  @field Stats Episode summaries.
   --  @field Totals Readiness counters.
   --  @field ID Versioned evidence digest.
   type Timeline is record
      Key : Storage.Series;
      Data : Rows.Vector;
      Stats : Summaries;
      Totals : Reasons := [others => 0];
      ID : Optimization.Digest;
   end record;
end Market.Validation.Regimes;
