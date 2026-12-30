# Daily research example

This is the complete program behind the [daily research tutorial](tutorial-daily.md), which
explains it step by step. It takes a synthetic CSV file through SQLite, replay, an
indicator, a strategy, a costed portfolio, a benchmark, a parameter sweep, walk-forward and
continuous validation, parameter stability and a bootstrap.

This is [`examples/ada/example_daily_research.adb`](https://github.com/zackboll/ada-market-framework/blob/main/examples/ada/example_daily_research.adb).

```ada
--  SPDX-License-Identifier: Apache-2.0

--  The complete daily research path on invented data: load, store, replay,
--  indicator, strategy, portfolio, benchmark, sweep, walk-forward and
--  continuous validation, stability and bootstrap. docs/tutorial-daily.md
--  explains each step.
--  Usage: example_daily_research DATABASE DATASET
--  DATABASE must be a new file in an existing owner-only directory outside
--  any Git checkout; DATASET is examples/data/tutorial_daily.csv.

with Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Command_Line;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest.Benchmarks;
with Market.Backtest.Money;
with Market.Backtest.Performance.Relative;
with Market.Backtest.Portfolios;
with Market.Bars;
with Market.Collection;
with Market.Fixtures;
with Market.Indicators.SMA;
with Market.Optimization.Analysis;
with Market.Optimization.Sweeps;
with Market.Replay.SQLite;
with Market.Storage.SQLite;
with Market.Strategies.Runner;
with Market.Validation.Benchmarks;
with Market.Validation.Continuous;
with Market.Validation.Stability;
with Market.Validation.Statistics.Bootstrap;
with Market.Validation.Statistics.Continuous;
with Market.Validation.Walk_Forward;
with Market.Validation.Windows;

procedure Example_Daily_Research is
   package Bars renames Market.Bars;
   package Storage renames Market.Storage;
   package Collection renames Market.Collection;
   package Replay renames Market.Replay;
   package SMA renames Market.Indicators.SMA;
   package Strategies renames Market.Strategies;
   package Money renames Market.Backtest.Money;
   package Portfolios renames Market.Backtest.Portfolios;
   package Performance renames Market.Backtest.Performance;
   package Benchmarks renames Market.Backtest.Benchmarks;
   package Optimization renames Market.Optimization;
   package Analysis renames Market.Optimization.Analysis;
   package Windows renames Market.Validation.Windows;
   package Statistics renames Market.Validation.Statistics;
   package Bootstrap renames Market.Validation.Statistics.Bootstrap;
   use type Ada.Calendar.Time;
   use type Market.Indicators.Value;
   use type Performance.Ratio;
   use type Portfolios.Disposition;
   use type Replay.Phase;

   Sessions : constant := 90;
   Warm_Up  : constant := 10;

   Database : constant String := Ada.Command_Line.Argument (1);
   Dataset  : constant String := Ada.Command_Line.Argument (2);

   --  Every component of a key selects the series.
   function Key (Symbol : String) return Storage.Series is
     (Provider   => Bars.Synthetic,
      Symbol     => To_Unbounded_String (Symbol),
      Feed       => Bars.Synthetic_Feed,
      Adjustment => Bars.Raw,
      Timeframe  => To_Unbounded_String ("1Day"),
      Currency   => To_Unbounded_String ("USD"),
      Asof       => To_Unbounded_String ("2024-01-01"));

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
   --  Steps 1 and 2: a dataset and its validation
   ------------------------------------------------------------------

   --  Offer a dataset of one bar whose high is 10.50 and report the outcome.
   function Accepts (Closing : String) return Boolean is
      Rows   : Market.Fixtures.Bar_Vectors.Vector;
      Counts : Market.Fixtures.Summary;
   begin
      Market.Fixtures.Parse
        (Market.Bars.CSV_Header & ASCII.LF
         & "DEMOA,2024-01-01T00:00:00Z,10.00000000,10.50000000,9.90000000,"
         & Closing & ",5.00000000,synthetic,synthetic,raw" & ASCII.LF,
         Max_Rows => 1, Max_Symbols => 1, Rows => Rows, Result => Counts);
      return True;
   exception
      when Market.Fixtures.Invalid_Fixture =>
         return False;
   end Accepts;

   function Validated_Rows return Market.Fixtures.Bar_Vectors.Vector is
   begin
      Put_Line ("2. close 10.20 accepted: " & Accepts ("10.20000000")'Image);
      Put_Line ("2. close 11.00, above the high, accepted: " & Accepts ("11.00000000")'Image);
      return Market.Fixtures.Load (Dataset);
   end Validated_Rows;

   ------------------------------------------------------------------
   --  Step 3: SQLite storage
   ------------------------------------------------------------------

   procedure Store (Rows : Market.Fixtures.Bar_Vectors.Vector) is
      DB       : Storage.SQLite.Connection;
      Metadata : constant Storage.Dataset_Metadata :=
        (Provider       => Bars.Synthetic,
         Run_ID         => To_Unbounded_String ("tutorial-daily"),
         Parser         => To_Unbounded_String ("example-csv"),
         Build          => To_Unbounded_String ("example"),
         Schema_Version => 1,
         Started_At     => To_Unbounded_String ("2024-05-04T00:00:00Z"),
         Retrieved_At   => To_Unbounded_String ("2024-05-04T00:00:01Z"),
         Pages          => 1,
         Rows           => Positive (Rows.Length),
         Manifest       => To_Unbounded_String ("{""example"":""tutorial_daily""}"));
      Found    : Natural := 0;

      procedure Count (Item : Bars.Bar) is
         pragma Unreferenced (Item);
      begin
         Found := Found + 1;
      end Count;
   begin
      DB.Open (Database, Storage.Initialize);
      for Attempt in 1 .. 2 loop
         declare
            Result : constant Storage.Import_Result :=
              DB.Import_Dataset (Metadata, Bars.Synthetic_Feed, Bars.Raw, "1Day", "USD", "2024-01-01", Rows);
         begin
            Put_Line ("3. import" & Attempt'Image & ": " & Result.Disposition'Image
                      & ", new bars" & Result.New_Bars'Image);
         end;
      end loop;
      DB.Query (Key ("DEMOB"), "2024-01-08T00:00:00Z", "2024-01-12T00:00:00Z", Count'Access);
      Put_Line ("   DEMOB bars stored for the week of 2024-01-08:" & Found'Image);
      DB.Close;
   end Store;

   ------------------------------------------------------------------
   --  Step 4: replay
   ------------------------------------------------------------------

   Openings : Market.Backtest.Execution_Schedule (1 .. Sessions);

   --  The calendar states when each session should have a bar and when that
   --  bar is known. It must not be derived from the data, which would hide
   --  missing bars. This invented one trades every weekday.
   function Weekdays return Collection.Session_Calendar is
      Monday : constant Ada.Calendar.Time := Ada.Calendar.Formatting.Time_Of (2024, 1, 1);
      Days   : Collection.Session_Lists.Vector;
   begin
      for Offset in 0 .. 7 * Sessions / 5 - 1 loop
         if Offset mod 7 < 5 then
            declare
               Day : constant Collection.Date :=
                 Ada.Calendar.Formatting.Image (Monday + Offset * 86_400.0) (1 .. 10);
            begin
               Days.Append (Collection.Session'(Day, Day & "T00:00:00Z", Day & "T21:00:00Z"));
               Openings (Days.Last_Index) := (Day, Day & "T14:30:00Z");
            end;
         end if;
      end loop;
      return Collection.Create_Calendar
        ("tutorial-weekdays", "UTC", Days.First_Element.Day, Days.Last_Element.Day, Days, Sessions);
   end Weekdays;

   Input : aliased Replay.Snapshot;

   procedure Capture is
      Calendar : constant Collection.Session_Calendar := Weekdays;
   begin
      Replay.SQLite.Capture
        (Target   => Input,
         Path     => Database,
         Request  =>
           (Replay_Start        => Openings (1).Day,
            Evaluation_Start    => Openings (Warm_Up + 1).Day,
            Replay_End          => Openings (Sessions).Day,
            Availability_Cutoff => Openings (Sessions).Day & "T21:00:00Z",
            Missing             => Replay.Allow_Missing),
         Calendar => Calendar,
         Keys     => [Key ("DEMOA"), Key ("DEMOB")]);

      Put_Line ("4. releases" & Replay.Release_Count (Input)'Image
                & ", first evaluated release" & Integer'Image (Warm_Up + 1));
   end Capture;

   ------------------------------------------------------------------
   --  Step 5: an indicator, fed one completed bar at a time
   ------------------------------------------------------------------

   procedure Average_Closes is
      Run     : Replay.Session := Replay.Initialize (Input'Access);
      Batch   : Replay.Batch;
      Average : SMA.State;
   begin
      SMA.Initialize (Average, Warm_Up);
      while not SMA.Is_Ready (Average) loop
         Replay.Advance (Run, Batch);
         if Replay.Available (Batch, 2) then
            SMA.Update (Average, Replay.Observation (Batch, 2));
         else
            Put_Line ("5. release" & Replay.Information (Batch).Sequence'Image & " has no DEMOB bar");
         end if;
      end loop;
      Put_Line ("5. ten-bar average of DEMOB first ready at release"
                & Replay.Information (Batch).Sequence'Image);
   end Average_Closes;

   ------------------------------------------------------------------
   --  Step 6: a strategy
   ------------------------------------------------------------------

   --  Hold 100 shares of DEMOA while its close is above its own average.
   type Trend is limited new Strategies.Strategy with record
      Window  : Positive;
      Average : SMA.State;
   end record;
   overriding procedure Start (Self : in out Trend);
   overriding procedure On_Release
     (Self : in out Trend; Batch : Replay.Batch; Decisions : in out Strategies.Decision_Set);
   overriding procedure Finish (Self : in out Trend; Outcome : Strategies.Run_Outcome) is null;

   overriding procedure Start (Self : in out Trend) is
   begin
      SMA.Initialize (Self.Average, Self.Window);
   end Start;

   overriding procedure On_Release
     (Self : in out Trend; Batch : Replay.Batch; Decisions : in out Strategies.Decision_Set) is
   begin
      if not Replay.Available (Batch, 1) then
         return;
      end if;
      SMA.Update (Self.Average, Replay.Observation (Batch, 1));
      if Replay.Information (Batch).Stage = Replay.Evaluation and then SMA.Is_Ready (Self.Average) then
         Strategies.Set_Target
           (Decisions, 1, Replay.Key_At (Batch, 1),
            (if Market.Indicators.Value (Bars.Close_Price (Replay.Observation (Batch, 1)))
               > SMA.Current (Self.Average).Amount
             then 100.0 else 0.0));
      end if;
   end On_Release;

   procedure Decide is
      Rule      : Trend := (Strategies.Strategy with Window => 5, Average => <>);
      Session   : Replay.Session := Replay.Initialize (Input'Access);
      Published : Natural := 0;

      procedure Consume (Batch : Strategies.Runner.Decision_Batch) is
      begin
         Published := Published + 1;
         if Published = 1 then
            Put_Line ("6. first decision at " & Strategies.Runner.Information (Batch).Available_At
                      & ", targets" & Strategies.Runner.Intention_Count (Batch)'Image);
         end if;
      end Consume;
   begin
      Strategies.Runner.Run (Rule, Session, Ceiling => 100.0, Consume => Consume'Access);
      Put_Line ("6. decision batches" & Published'Image & ", none during warm-up");
   end Decide;

   ------------------------------------------------------------------
   --  Steps 7 and 8: portfolio, performance and benchmark
   ------------------------------------------------------------------

   --  $10,000; $1 per fill; fills five basis points worse than the open.
   Finance : constant Portfolios.Configuration :=
     (Starting_Capital => Money.Parse ("10000"),
      Ceiling          => 100.0,
      Commission       => (Fixed => Money.Parse ("1"), Rate => 0),
      Slippage         => 5,
      Model            => Portfolios.Cash_Constrained_Next_Open,
      Periods          => 252);
   Hold : constant Benchmarks.Definition := (Benchmarks.Fixed_Shares, Key ("DEMOA"), 100.0);

   procedure Simulate is
      Rule   : Trend := (Strategies.Strategy with Window => 5, Average => <>);
      Ledger : constant Portfolios.Result := Portfolios.Run (Input'Access, Rule, Openings, Finance);
      Report : constant Portfolios.Report := Portfolios.Summary (Ledger);
      Pair   : constant Performance.Relative.Report := Performance.Relative.Summary_Of
        (Benchmarks.Analytics (Benchmarks.Compare
           (Ledger, Input'Access, Openings, Hold, Finance, Limits => (Sessions, 2 * Sessions, Sessions))));
   begin
      --  Openings that could not fill are events too, such as DEMOB's missing one.
      for Index in 1 .. Portfolios.Event_Count (Ledger) loop
         declare
            Event : constant Portfolios.Opening_Event := Portfolios.Event_At (Ledger, Index);
         begin
            if Event.Outcome = Portfolios.Filled then
               Put_Line ("7. first fill: decided " & Event.Intent.Origin.Available_At
                         & ", filled at the open of " & Openings (Event.Sequence).Opens_At);
               exit;
            end if;
         end;
      end loop;
      Put_Line ("   buys" & Report.Buys'Image & ", sells" & Report.Sells'Image
                & ", commissions " & Money.Image (Report.Final.Commissions)
                & ", slippage " & Money.Image (Report.Final.Slippage));
      Put_Line ("   final equity " & Money.Image (Report.Final.Equity));
      Put_Line ("8. return " & Percent (Report.Metrics.Total_Return)
                & ", maximum drawdown " & Percent (Report.Metrics.Maximum_Drawdown.Magnitude));
      Put_Line ("   buy and hold " & Percent (Pair.Benchmark.Total_Return)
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
     (Window <= Warm_Up);
   package Sweep is new Optimization.Sweeps (Positive, Window_Axis, Shape, Axis_Field, Build, Canonical, Admit);

   --  Every candidate gets a fresh strategy and a fresh account.
   function Create
     (Window : Positive; Settings : Portfolios.Configuration with Unreferenced) return Strategies.Strategy'Class is
   begin
      return Trend'(Strategies.Strategy with Window => Window, Average => <>);
   end Create;

   Values     : constant Window_Axis := [2, 3, 5, 8, 10];
   Source     : constant Sweep.Provenance :=
     (Strategy => To_Unbounded_String ("tutorial-trend"),
      Version  => To_Unbounded_String ("1"),
      Policy   => To_Unbounded_String ("window<=warm-up"));
   No_Filter  : constant Analysis.Filters := [others => <>];
   Objectives : constant Analysis.Objectives :=
     [(Analysis.Net_Profit, Analysis.Maximize), (Analysis.Maximum_Drawdown, Analysis.Minimize)];

   procedure Explore is
      Tried : constant Sweep.Experiment := Sweep.Run_Fixed
        (Values, Source, (Candidates => 5, Slot_Releases => 1_000), Input'Access, Openings, Finance, Create'Access);
   begin
      for Ordinal in 1 .. Sweep.Count (Tried) loop
         declare
            Item : constant Sweep.Candidate := Sweep.Candidate_At (Tried, Ordinal);
         begin
            Put_Line ("9. window" & Item.Settings'Image & ": net profit "
                      & Money.Image (Item.Result.Report.Metrics.Net_Profit)
                      & ", fills" & Natural'Image (Item.Result.Report.Buys + Item.Result.Report.Sells));
         end;
      end loop;
   end Explore;

   ------------------------------------------------------------------
   --  Step 10: validation on sessions the selection has not seen
   ------------------------------------------------------------------

   package Walk is new Market.Validation.Walk_Forward (Sweep);
   package Live is new Market.Validation.Continuous (Sweep);

   --  Train on 30 sessions, test on the next 15, then move on by 15. The
   --  indicators of each test warm up on the ten sessions before it.
   Split : constant Windows.Configuration :=
     (Kind => Windows.Rolling, First => 1, Last => Sessions, Training => 30, Testing => 15, Step => 15,
      Gap => 0, Warm_Up => Warm_Up, Incomplete => Windows.Reject);

   procedure Walk_Forward is
      use type Walk.Fold_Status;
      Item : constant Walk.Result := Walk.Run_Fixed
        (Input, Openings, Split, Values, Source, Finance, No_Filter, Objectives,
         (Folds => 4, Evaluations => 100, Slot_Releases => 10_000, Retained_Rows => 100), Create'Access);
   begin
      for Ordinal in 1 .. Walk.Count (Item) loop
         declare
            Fold : constant Walk.Fold_Report := Walk.Fold_At (Item, Ordinal);
         begin
            pragma Assert (Fold.Status = Walk.Evaluated);
            Put_Line ("10. fold" & Ordinal'Image & " tests " & Fold.Window.Testing.First.Session.Day
                      & " to " & Fold.Window.Testing.Last.Session.Day
                      & ": window" & Fold.Runs.Selected.Settings'Image
                      & ", training " & Money.Image (Fold.Runs.Selected.Result.Report.Metrics.Net_Profit)
                      & ", held out " & Money.Image (Fold.Runs.Testing.Report.Metrics.Net_Profit));
         end;
      end loop;
   end Walk_Forward;

   ------------------------------------------------------------------
   --  Steps 10 and 11 on one continuously funded account
   ------------------------------------------------------------------

   package Paired is new Market.Validation.Benchmarks (Live);
   package Sources is new Statistics.Continuous (Live, Paired);
   package Stability is new Market.Validation.Stability (Sweep, Walk, Live);

   procedure Continuous is
      Item : constant Live.Result := Live.Run_Fixed
        (Input, Openings, Split, Values, Source, Finance, No_Filter, Objectives,
         (Folds => 4, Training_Candidates => 20, Evaluations => 100, Training_And_Warm_Up => 10_000,
          Evaluation_Work => 1_000, Ranking_Rows => 100, Financial_Records => 1_000, Valuations => 100),
         Create'Access);
      Before : constant Money.Amount := Live.Fold_At (Item, 1).Entry_State.Account.Equity;
      After  : constant Money.Amount := Live.Fold_At (Item, Live.Count (Item)).Exit_State.Account.Equity;

      --  The held-out sessions alone, after their warm-up is over.
      First    : constant Positive := Live.Fold_At (Item, 1).Window.Testing.First.Sequence;
      Held_Out : aliased constant Replay.Snapshot := Replay.Slice (Input, First, First, Sessions);
      Passive  : constant Paired.Result := Paired.Compare
        (Item, Held_Out'Access, Openings (First .. Sessions), Hold, Finance, (Sessions, 2 * Sessions, Sessions));

      Chosen : constant Stability.Report := Stability.Describe
        (Item, (K => 2, Target => (Analysis.Net_Profit, Analysis.Maximize),
                Threshold => (Analysis.Monetary, 0), Axis => 1, Second => 0),
         (Folds => 4, Candidates => 20, Queries => 8, Evaluation => 0, Transitions => 3));

      Design : constant Bootstrap.Configuration :=
        (Confidence_Count => 0, Percentile_Count => 2, Query_Count => 1,
         Method => Bootstrap.Circular_Block, Replicates => 500, Horizon => 60, Block_Length => 5,
         Seed => 20_240_101, Periods => 252, Stale => Statistics.Allow_Stale, Minimum_Coverage => 0,
         Retain_Replicates => False, Confidence => [], Percentiles => [500, 9_500],
         Events => [(Bootstrap.Negative_Excess, 0)]);
      Sample : constant Bootstrap.Result := Bootstrap.Run
        (Sources.Capture (Passive, Statistics.Allow_Stale, Max_Source => 60), Design,
         (Source_Count => 60, Replicates => 500, Horizon => 60, Samples => 30_000,
          Levels => 2, Queries => 1, Retained => 0, Distribution_Cells => 20_000));
      Behind : constant Bootstrap.Frequency := Bootstrap.Frequency_At (Sample, 1);
   begin
      Put_Line ("10. one account through all folds: " & Money.Image (Before) & " to " & Money.Image (After));
      Put_Line ("11. winners:" & Chosen.Distinct'Image & " distinct," & Chosen.Changes'Image & " changes in"
                & Natural'Image (Chosen.Rows.Last_Index - 1) & " transitions");
      Put_Line ("    excess over buy and hold " & Percent (Bootstrap.Historical (Sample) (Bootstrap.Excess_Return))
                & ", resampled 5% to 95%: "
                & Percent (Bootstrap.Percentile (Sample, Bootstrap.Excess_Return, 1)) & " to "
                & Percent (Bootstrap.Percentile (Sample, Bootstrap.Excess_Return, 2)));
      Put_Line ("    behind buy and hold in" & Behind.Occurrences'Image & " of" & Behind.Valid'Image & " paths");
   end Continuous;

   Rows : constant Market.Fixtures.Bar_Vectors.Vector := Validated_Rows;
begin
   Put_Line ("2. bars accepted" & Rows.Length'Image);
   Store (Rows);
   Capture;
   Average_Closes;
   Decide;
   Simulate;
   Explore;
   Walk_Forward;
   Continuous;
end Example_Daily_Research;
```

## Run it

From the repository root:

```sh
alr exec -- make test-examples-storage
dir=$(mktemp -d)
./build/bin/example_daily_research "$dir/daily.sqlite" examples/data/tutorial_daily.csv
```

## Output

```text
2. close 10.20 accepted: TRUE
2. close 11.00, above the high, accepted: FALSE
2. bars accepted 179
3. import 1: IMPORTED, new bars 179
3. import 2: ALREADY_IMPORTED, new bars 0
   DEMOB bars stored for the week of 2024-01-08: 4
4. releases 90, first evaluated release 11
5. release 8 has no DEMOB bar
5. ten-bar average of DEMOB first ready at release 11
6. first decision at 2024-01-15T21:00:00Z, targets 1
6. decision batches 80, none during warm-up
7. first fill: decided 2024-01-15T21:00:00Z, filled at the open of 2024-01-16T14:30:00Z
   buys 6, sells 5, commissions 11.00000000, slippage 24.39850000
   final equity 10437.60150000
8. return 4.38%, maximum drawdown 1.54%
   buy and hold -2.19%, excess 6.57%
9. window 2: net profit 265.05500000, fills 32
9. window 3: net profit 272.52000000, fills 26
9. window 5: net profit 437.60150000, fills 11
9. window 8: net profit 338.36800000, fills 8
9. window 10: net profit 286.39400000, fills 8
10. fold 1 tests 2024-02-12 to 2024-03-01: window 5, training 449.49700000, held out -30.05350000
10. fold 2 tests 2024-03-04 to 2024-03-22: window 8, training 185.57000000, held out 179.76700000
10. fold 3 tests 2024-03-25 to 2024-04-12: window 8, training 179.76700000, held out -72.67200000
10. fold 4 tests 2024-04-15 to 2024-05-03: window 5, training 129.36900000, held out 72.55600000
10. one account through all folds: 10000.00000000 to 10114.00250000
11. winners: 2 distinct, 2 changes in 3 transitions
    excess over buy and hold 3.70%, resampled 5% to 95%: -1.99% to 9.17%
    behind buy and hold in 91 of 500 paths
```

## What it shows

- The calendar is independent of the data, so the missing DEMOB bar is noticed. It is
  reported and never filled in.
- Every number after step 4 comes from one immutable replay. The database is closed by then.
- The sweep, the walk-forward test and the continuous account use the same factory,
  `Create`. Each run gets a new strategy, so no state passes from one to another.
- The limits passed to each validation are checked before the work starts. Raise them on
  purpose when you raise the grid or the history.
- The result is not evidence of a profitable strategy: the data is invented and the
  bootstrap range includes a loss against buy and hold.
