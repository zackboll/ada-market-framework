# Minute research example

This is the complete program behind the [minute research tutorial](tutorial-minute.md). It is
the minute counterpart of the [daily research example](example-daily-research.md): one
synthetic CSV file passes through SQLite, replay, an indicator, a strategy that ends each
day flat, a costed portfolio, a benchmark, a sweep, both kinds of validation, parameter
stability and a session bootstrap.

This is [`examples/ada/example_minute_research.adb`](https://github.com/zackboll/ada-market-framework/blob/main/examples/ada/example_minute_research.adb).

```ada
--  SPDX-License-Identifier: Apache-2.0

--  The complete minute research path on invented data: load, store, replay,
--  indicator, strategy, portfolio, benchmark, sweep, walk-forward and
--  continuous validation, stability and bootstrap. docs/tutorial-minute.md
--  explains each step; example_daily_research.adb is its daily counterpart.
--  Usage: example_minute_research DATABASE DATASET
--  DATABASE must be a new file in an existing owner-only directory outside
--  any Git checkout; DATASET is examples/data/tutorial_minute.csv.

with Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Command_Line;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest.Intraday.Benchmarks;
with Market.Backtest.Intraday.Performance.Relative;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Bars;
with Market.Collection.Intraday;
with Market.Fixtures;
with Market.Indicators.SMA;
with Market.Optimization.Intraday_Analysis;
with Market.Optimization.Intraday_Sweeps;
with Market.Replay.Intraday.SQLite;
with Market.Storage.SQLite;
with Market.Strategies.Intraday.Runner;
with Market.Validation.Intraday.Holdouts.Continuous.Benchmarks.Sources;
with Market.Validation.Intraday.Holdouts.Continuous.Stability;
with Market.Validation.Intraday.Holdouts.Walk_Forward;
with Market.Validation.Intraday.Stability;
with Market.Validation.Statistics.Bootstrap;
with Market.Validation.Windows;

procedure Example_Minute_Research is
   package Bars renames Market.Bars;
   package Storage renames Market.Storage;
   package Calendars renames Market.Collection.Intraday;
   package Replay renames Market.Replay.Intraday;
   package SMA renames Market.Indicators.SMA;
   package Strategies renames Market.Strategies.Intraday;
   package Money renames Market.Backtest.Money;
   package Portfolios renames Market.Backtest.Intraday.Portfolios;
   package Performance renames Market.Backtest.Intraday.Performance;
   package Benchmarks renames Market.Backtest.Intraday.Benchmarks;
   package Optimization renames Market.Optimization;
   package Analysis renames Market.Optimization.Intraday_Analysis;
   package Windows renames Market.Validation.Windows;
   package Statistics renames Market.Validation.Statistics;
   package Bootstrap renames Market.Validation.Statistics.Bootstrap;
   use type Ada.Calendar.Time;
   use type Market.Indicators.Value;
   use type Market.Replay.Phase;
   use type Performance.Ratio;
   use type Portfolios.Disposition;

   Days    : constant := 12;
   Minutes : constant := 30;
   Total   : constant := Days * Minutes;

   Database : constant String := Ada.Command_Line.Argument (1);
   Dataset  : constant String := Ada.Command_Line.Argument (2);

   Key : constant Storage.Series :=
     (Provider   => Bars.Synthetic,
      Symbol     => To_Unbounded_String ("DEMOM"),
      Feed       => Bars.Synthetic_Feed,
      Adjustment => Bars.Raw,
      Timeframe  => To_Unbounded_String ("1Min"),
      Currency   => To_Unbounded_String ("USD"),
      Asof       => To_Unbounded_String ("2024-03-04"));

   --  Weekdays from Monday 2024-03-04, each traded from 14:30 to 15:00 UTC.
   function Date (Number : Positive) return Market.Collection.Date is
     (Ada.Calendar.Formatting.Image
        (Ada.Calendar.Formatting.Time_Of (2024, 3, 4)
         + (7 * ((Number - 1) / 5) + (Number - 1) mod 5) * 86_400.0) (1 .. 10));

   function Percent (Value : Performance.Ratio) return String is
      Hundredths : constant Integer := Integer (Value * 10_000.0);
      Whole      : constant String := Integer'Image (abs Hundredths / 100);
      Part       : constant String := Integer'Image (100 + abs Hundredths mod 100);
   begin
      return (if Hundredths < 0 then "-" else "") & Whole (2 .. Whole'Last) & "." & Part (3 .. 4) & "%";
   end Percent;

   function Percent (Value : Performance.Metric) return String is
     (if Value.Available then Percent (Value.Value) else "unavailable");

   ------------------------------------------------------------------
   --  Steps 1 to 3: a validated dataset in SQLite
   ------------------------------------------------------------------

   procedure Store is
      Rows     : constant Market.Fixtures.Bar_Vectors.Vector := Market.Fixtures.Load (Dataset);
      DB       : Storage.SQLite.Connection;
      Metadata : constant Storage.Dataset_Metadata :=
        (Provider       => Bars.Synthetic,
         Run_ID         => To_Unbounded_String ("tutorial-minute"),
         Parser         => To_Unbounded_String ("example-csv"),
         Build          => To_Unbounded_String ("example"),
         Schema_Version => 1,
         Started_At     => To_Unbounded_String ("2024-03-20T00:00:00Z"),
         Retrieved_At   => To_Unbounded_String ("2024-03-20T00:00:01Z"),
         Pages          => 1,
         Rows           => Positive (Rows.Length),
         Manifest       => To_Unbounded_String ("{""example"":""tutorial_minute""}"));
   begin
      Put_Line ("2. bars accepted" & Rows.Length'Image);
      DB.Open (Database, Storage.Initialize);
      declare
         Result : constant Storage.Import_Result :=
           DB.Import_Dataset (Metadata, Bars.Synthetic_Feed, Bars.Raw, "1Min", "USD", "2024-03-04", Rows);
      begin
         Put_Line ("3. " & Result.Disposition'Image & ", new bars" & Result.New_Bars'Image);
      end;
      DB.Close;
   end Store;

   ------------------------------------------------------------------
   --  Step 4: replay
   ------------------------------------------------------------------

   --  The trading intervals state which minutes should have a bar.
   function Trading_Hours return Calendars.Schedule is
      Intervals : Calendars.Interval_Lists.Vector;
   begin
      for Number in 1 .. Days loop
         Intervals.Append
           (Calendars.Interval'(Date (Number), Date (Number) & "T14:30:00Z", Date (Number) & "T15:00:00Z"));
      end loop;
      return Calendars.Create ("tutorial-half-hour", "UTC", Date (1), Date (Days), Intervals);
   end Trading_Hours;

   Input : aliased Replay.Snapshot;

   --  The first day only warms the indicators up.
   procedure Capture is
   begin
      Market.Replay.Intraday.SQLite.Capture
        (Target   => Input,
         Path     => Database,
         Request  =>
           (First               => Date (1) & "T14:30:00Z",
            Evaluation_Start    => Date (2) & "T14:30:00Z",
            Last                => Date (Days) & "T14:59:00Z",
            Lag                 => 0,
            Availability_Cutoff => Date (Days) & "T15:00:00Z",
            Missing             => Market.Replay.Allow_Missing),
         Calendar => Trading_Hours,
         Keys     => [Key]);
      Put_Line ("4. minutes expected" & Replay.Totals (Input).Expected'Image
                & ", missing" & Replay.Totals (Input).Missing'Image);
   end Capture;

   ------------------------------------------------------------------
   --  Step 5: an indicator, fed one completed minute at a time
   ------------------------------------------------------------------

   procedure Average_Closes is
      Run     : Replay.Session := Replay.Initialize (Input'Access);
      Batch   : Replay.Batch;
      Average : SMA.State;
      Updates : Natural := 0;
   begin
      SMA.Initialize (Average, 20);
      while Replay.Has_Next (Run) loop
         Replay.Advance (Run, Batch);
         if Replay.Available (Batch, 1) then
            SMA.Update (Average, Replay.Observation (Batch, 1));
            Updates := Updates + 1;
         else
            Put_Line ("5. no bar labelled " & Replay.Information (Batch).Label & "; its absence was known at "
                      & Replay.Information (Batch).Available_At);
         end if;
      end loop;
      Put_Line ("5. average updated" & Updates'Image & " times in" & Replay.Totals (Input).Releases'Image
                & " releases");
   end Average_Closes;

   ------------------------------------------------------------------
   --  Step 6: a strategy
   ------------------------------------------------------------------

   --  Hold 100 shares while the close is above its own average, and nothing
   --  overnight: from the minute labelled 14:55 the target is zero.
   type Trend is limited new Strategies.Strategy with record
      Window  : Positive;
      Average : SMA.State;
   end record;
   overriding procedure Start (Self : in out Trend);
   overriding procedure On_Release
     (Self : in out Trend; Batch : Replay.Batch; Decisions : in out Strategies.Decision_Set);
   overriding procedure Finish (Self : in out Trend; Outcome : Market.Strategies.Run_Outcome) is null;

   overriding procedure Start (Self : in out Trend) is
   begin
      SMA.Initialize (Self.Average, Self.Window);
   end Start;

   overriding procedure On_Release
     (Self : in out Trend; Batch : Replay.Batch; Decisions : in out Strategies.Decision_Set)
   is
      Clock   : constant Replay.Release := Replay.Information (Batch);
      Closing : constant Boolean := Clock.Label (12 .. 16) >= "14:55";
   begin
      --  A target needs a bar: naming an absent slot fails the run.
      if not Replay.Available (Batch, 1) then
         return;
      end if;
      SMA.Update (Self.Average, Replay.Observation (Batch, 1));
      if Clock.Stage = Market.Replay.Evaluation and then SMA.Is_Ready (Self.Average) then
         Strategies.Set_Target
           (Decisions, 1, Replay.Key_At (Batch, 1),
            (if not Closing
               and then Market.Indicators.Value (Bars.Close_Price (Replay.Observation (Batch, 1)))
                          > SMA.Current (Self.Average).Amount
             then 100.0 else 0.0));
      end if;
   end On_Release;

   procedure Decide is
      Rule      : Trend := (Strategies.Strategy with Window => 10, Average => <>);
      Session   : Replay.Session := Replay.Initialize (Input'Access);
      Published : Natural := 0;

      procedure Consume (Batch : Strategies.Runner.Decision_Batch) is
      begin
         Published := Published + 1;
         if Published = 1 then
            Put_Line ("6. first decision: minute " & Strategies.Runner.Information (Batch).Label
                      & ", known at " & Strategies.Runner.Information (Batch).Available_At);
         end if;
      end Consume;
   begin
      Strategies.Runner.Run (Rule, Session, Ceiling => 100.0, Consume => Consume'Access);
      Put_Line ("6. decision batches" & Published'Image);
   end Decide;

   ------------------------------------------------------------------
   --  Steps 7 and 8: portfolio, performance and benchmark
   ------------------------------------------------------------------

   --  $10,000; $0.10 per fill; fills one basis point worse than the open.
   Finance : constant Portfolios.Configuration :=
     (Starting_Capital => Money.Parse ("10000"),
      Ceiling          => 100.0,
      Commission       => (Fixed => Money.Parse ("0.10"), Rate => 0),
      Slippage         => 1,
      Model            => Portfolios.Cash_Constrained_Next_Eligible_Minute_Open);
   Sessions_Per_Year : constant Performance.Frequency := 252;
   Hold : constant Benchmarks.Definition := (Benchmarks.Fixed_Shares, Key, 100.0);

   procedure Simulate is
      Rule    : Trend := (Strategies.Strategy with Window => 10, Average => <>);
      Ledger  : constant Portfolios.Result := Portfolios.Run (Input'Access, Rule, Finance);
      Report  : constant Portfolios.Statistics := Portfolios.Summary (Ledger);
      Risk    : constant Performance.Summary := Performance.Summarize (Ledger, Sessions_Per_Year);
      Passive : constant Benchmarks.Result := Benchmarks.Compare
        (Ledger, Input'Access, Hold, Finance, Sessions_Per_Year, Sessions_Per_Year,
         Limits => (Scheduled => Total, Slots => Total,
                    Rows => (Evaluations => Total, Sessions => Days, Pairs => Total + Days)));
      Pair    : constant Performance.Relative.Comparison := Benchmarks.Summary_Of (Passive);
   begin
      for Index in 1 .. Portfolios.Event_Count (Ledger) loop
         declare
            Event : constant Portfolios.Opening_Event := Portfolios.Event_At (Ledger, Index);
         begin
            if Event.Outcome = Portfolios.Filled then
               Put_Line ("7. first fill: decided in minute " & Event.Pending.Origin.Label
                         & ", filled at the open of " & Portfolios.Minute_At (Ledger, Event.Sequence).Label);
               exit;
            end if;
         end;
      end loop;
      Put_Line ("   buys" & Report.Buys'Image & ", sells" & Report.Sells'Image
                & ", commissions " & Money.Image (Report.Final.Commissions)
                & ", slippage " & Money.Image (Report.Final.Slippage));
      Put_Line ("   final equity " & Money.Image (Report.Final.Equity)
                & ", shares held" & Portfolios.Position_At (Ledger, 1).Shares'Image);
      Put_Line ("8. return " & Percent (Risk.Releases.Total_Return)
                & ", drawdown by minute " & Percent (Risk.Releases.Maximum_Drawdown.Magnitude)
                & ", by session " & Percent (Risk.Sessions.Maximum_Drawdown.Magnitude));
      Put_Line ("   buy and hold " & Percent (Pair.Benchmark.Releases.Total_Return)
                & ", excess " & Percent (Pair.Excess_Return));
   end Simulate;

   ------------------------------------------------------------------
   --  Step 9: a parameter sweep
   ------------------------------------------------------------------

   type Window_Axis is array (Positive range <>) of Positive;
   function Shape (Values : Window_Axis) return Optimization.Extents is ([Values'Length]);
   function Axis_Field
     (Values : Window_Axis; Axis : Positive with Unreferenced; Index : Natural) return String is
     (if Index = 0 then "window" else Values (Index)'Image);
   function Build (Values : Window_Axis; Indices : Optimization.Coordinates) return Positive is
     (Values (Indices (1)));
   function Canonical (Window : Positive) return String is ("trend-v1/window=" & Window'Image);
   function Admit
     (Window : Positive; Settings : Portfolios.Configuration with Unreferenced) return Boolean is
     (Window <= Minutes);
   package Sweep is new Optimization.Intraday_Sweeps
     (Positive, Window_Axis, Shape, Axis_Field, Build, Canonical, Admit);

   --  Every candidate gets a fresh strategy and a fresh account.
   function Create
     (Window : Positive; Settings : Portfolios.Configuration with Unreferenced) return Strategies.Strategy'Class is
   begin
      return Trend'(Strategies.Strategy with Window => Window, Average => <>);
   end Create;

   Values     : constant Window_Axis := [3, 5, 10, 15, 20];
   Source     : constant Sweep.Provenance :=
     (Strategy => To_Unbounded_String ("tutorial-minute-trend"),
      Version  => To_Unbounded_String ("1"),
      Policy   => To_Unbounded_String ("window<=session"));
   No_Filter  : constant Analysis.Filters := [others => <>];
   Objectives : constant Analysis.Objectives :=
     [(Analysis.Net_Profit, Analysis.Maximize), (Analysis.Session_Maximum_Drawdown, Analysis.Minimize)];

   procedure Explore is
      Tried : constant Sweep.Experiment := Sweep.Run_Fixed
        (Values, Source, (Candidates => 5, Slot_Releases => 5 * Total), Input'Access, Finance,
         Sessions_Per_Year, Create'Access);
   begin
      for Ordinal in 1 .. Sweep.Count (Tried) loop
         declare
            Item : constant Sweep.Candidate := Sweep.Candidate_At (Tried, Ordinal);
         begin
            Put_Line ("9. window" & Item.Settings'Image & ": net profit "
                      & Money.Image (Item.Result.Report.Net_Profit)
                      & ", fills" & Natural'Image (Item.Result.Report.Buys + Item.Result.Report.Sells));
         end;
      end loop;
   end Explore;

   ------------------------------------------------------------------
   --  Step 10: validation on sessions the selection has not seen
   ------------------------------------------------------------------

   package Holdouts is new Market.Validation.Intraday.Holdouts (Sweep);
   package Walk is new Holdouts.Walk_Forward;
   package Live is new Holdouts.Continuous;

   --  First and Last count minutes; every other number counts sessions.
   --  Train on four sessions, test on the next two, then move on by two.
   Split : constant Windows.Configuration :=
     (Kind => Windows.Rolling, First => 1, Last => Total, Training => 4, Testing => 2, Step => 2,
      Gap => 0, Warm_Up => 1, Incomplete => Windows.Reject);

   procedure Walk_Forward is
      Item : constant Walk.Result := Walk.Run_Fixed
        (Input, Split, Values, Source, Finance, Sessions_Per_Year, No_Filter, Objectives, Create'Access);
   begin
      for Ordinal in 1 .. Walk.Count (Item) loop
         declare
            procedure Print (Evidence : Holdouts.Report) is
               Winner : Sweep.Candidate renames Evidence.Result.Winner;
            begin
               Put_Line ("10. fold" & Ordinal'Image & " tests from "
                         & Replay.Scheduled (Input, Evidence.Bounds.Holdout_First).Day
                         & " to " & Replay.Scheduled (Input, Evidence.Bounds.Holdout_Last).Day
                         & ": window" & Winner.Settings'Image
                         & ", training " & Money.Image (Winner.Result.Report.Net_Profit)
                         & ", held out " & Money.Image (Evidence.Result.Testing.Report.Net_Profit));
            end Print;
         begin
            Walk.Visit (Item, Ordinal, Print'Access);
         end;
      end loop;
   end Walk_Forward;

   ------------------------------------------------------------------
   --  Steps 10 and 11 on one continuously funded account
   ------------------------------------------------------------------

   package Paired is new Live.Benchmarks;
   package Sources is new Paired.Sources;
   package Stability is new Live.Stability;

   procedure Continuous is
      Item   : constant Live.Result := Live.Run_Fixed
        (Input, Split, Values, Source, Finance, Sessions_Per_Year, No_Filter, Objectives, Create'Access);
      Before : constant Money.Amount := Live.Fold_At (Item, 1).Opening.Equity;
      After  : constant Money.Amount := Live.Fold_At (Item, Live.Count (Item)).Closing.Equity;

      --  The held-out sessions alone, after their warm-up is over.
      First    : constant Positive := Live.Fold_At (Item, 1).Geometry.Bounds.Holdout_First;
      Held_Out : aliased constant Replay.Snapshot := Replay.Slice (Input, First, First, Total);
      Passive  : constant Paired.Comparison :=
        Paired.Compare (Item, Held_Out'Access, Hold, Finance, Sessions_Per_Year);

      Chosen : constant Market.Validation.Intraday.Stability.Report := Stability.Describe
        (Item, (K => 2, Target => (Analysis.Net_Profit, Analysis.Maximize),
                Threshold => (Analysis.Monetary, 0), Axis => 1, Second => 0)).Report;

      Evidence : constant Statistics.Source := Sources.Capture (Passive, Statistics.Allow_Stale, Max_Source => Days);
      Count    : constant Positive := Statistics.Source_Evidence (Evidence).Count;
      Design   : constant Bootstrap.Configuration :=
        (Confidence_Count => 0, Percentile_Count => 2, Query_Count => 1,
         Method => Bootstrap.Circular_Block, Replicates => 500, Horizon => Count, Block_Length => 2,
         Seed => 20_240_304, Periods => Sessions_Per_Year, Stale => Statistics.Allow_Stale, Minimum_Coverage => 0,
         Retain_Replicates => False, Confidence => [], Percentiles => [500, 9_500],
         Events => [(Bootstrap.Negative_Excess, 0)]);
      Sample   : constant Bootstrap.Result := Bootstrap.Run
        (Evidence, Design,
         (Source_Count => Days, Replicates => 500, Horizon => Days, Samples => 6_000,
          Levels => 2, Queries => 1, Retained => 0, Distribution_Cells => 20_000));
      Behind   : constant Bootstrap.Frequency := Bootstrap.Frequency_At (Sample, 1);
   begin
      Put_Line ("10. one account through all folds: " & Money.Image (Before) & " to " & Money.Image (After));
      Put_Line ("11. winners:" & Chosen.Distinct'Image & " distinct," & Chosen.Changes'Image & " changes in"
                & Chosen.Adjacent'Image & " transitions");
      Put_Line ("   " & Count'Image & " sessions, excess over buy and hold "
                & Percent (Bootstrap.Historical (Sample) (Bootstrap.Excess_Return)));
      Put_Line ("    resampled 5% to 95%: "
                & Percent (Bootstrap.Percentile (Sample, Bootstrap.Excess_Return, 1)) & " to "
                & Percent (Bootstrap.Percentile (Sample, Bootstrap.Excess_Return, 2)));
      Put_Line ("    behind buy and hold in" & Behind.Occurrences'Image & " of" & Behind.Valid'Image & " paths");
   end Continuous;
begin
   Store;
   Capture;
   Average_Closes;
   Decide;
   Simulate;
   Explore;
   Walk_Forward;
   Continuous;
end Example_Minute_Research;
```

## Run it

From the repository root:

```sh
alr exec -- make test-examples-storage
dir=$(mktemp -d)
./build/bin/example_minute_research "$dir/minute.sqlite" examples/data/tutorial_minute.csv
```

## Output

```text
2. bars accepted 359
3. IMPORTED, new bars 359
4. minutes expected 360, missing 1
5. no bar labelled 2024-03-05T14:47:00Z; its absence was known at 2024-03-05T14:48:00Z
5. average updated 359 times in 360 releases
6. first decision: minute 2024-03-05T14:30:00Z, known at 2024-03-05T14:31:00Z
6. decision batches 330
7. first fill: decided in minute 2024-03-05T14:30:00Z, filled at the open of 2024-03-05T14:32:00Z
   buys 19, sells 19, commissions 3.80000000, slippage 19.18560000
   final equity 10047.01440000, shares held 0.00000000
8. return 0.47%, drawdown by minute 0.71%, by session 0.48%
   buy and hold -0.07%, excess 0.54%
9. window 3: net profit 215.62940000, fills 80
9. window 5: net profit 205.95770000, fills 48
9. window 10: net profit 47.01440000, fills 38
9. window 15: net profit -137.99010000, fills 38
9. window 20: net profit -259.20190000, fills 40
10. fold 1 tests from 2024-03-08 to 2024-03-11: window 3, training 109.11380000, held out -11.25680000
10. fold 2 tests from 2024-03-12 to 2024-03-13: window 3, training 58.28040000, held out 32.53470000
10. fold 3 tests from 2024-03-14 to 2024-03-15: window 5, training 63.32710000, held out 20.73440000
10. fold 4 tests from 2024-03-18 to 2024-03-19: window 3, training 61.63190000, held out 45.13940000
10. one account through all folds: 10000.00000000 to 10087.15170000
11. winners: 2 distinct, 2 changes in 3 transitions
    8 sessions, excess over buy and hold 1.22%
    resampled 5% to 95%: 0.66% to 1.79%
    behind buy and hold in 0 of 500 paths
```

## What it shows

- A decision on the minute labelled 14:30 fills at the 14:32 opening: the 14:31 opening
  coincides with the moment the bar is known.
- The absent minute produces a release and no indicator update. The strategy sets no target
  there: a target for an instrument without a bar fails the run.
- Validation windows count sessions, while `First` and `Last` in the same record count
  minutes.
- The bootstrap has one observation per session, eight in all. Its narrow range describes
  those eight invented days and nothing more.
