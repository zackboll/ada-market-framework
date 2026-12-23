# Continuous intraday session statistics example

This complete program runs one two-fold minute validation of a synthetic
ten-share strategy. It captures the held-out trading sessions, first alone and
then paired with a five-share passive investment, and resamples 16 two-session
paths. The strategy earns exactly 10% in each session, so every resampled path
compounds to the same 21%. The passive sessions differ (5% and 11/210), so the
excess return varies.

The last part captures a completed cost scenario inside its `Visit` call. With $200
of capital, ten shares cost $101 at 1% slippage. Nothing is trained or simulated
again by a capture or a bootstrap. Two sessions are enough to show the calls, not
to support a conclusion. See the
[session statistics guide](intraday-statistical-robustness.md).

```ada
--  SPDX-License-Identifier: Apache-2.0
--  Session bootstrap of a completed continuous intraday validation, of its
--  passive comparison and of a cost scenario. Synthetic data only.
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Validation.Sensitivity.Scenarios;
with Market.Validation.Intraday.Holdouts.Continuous.Sensitivity;
with Market.Validation.Intraday.Holdouts.Continuous.Benchmarks.Sources;
with Market.Validation.Intraday.Holdouts.Continuous.Sources;
with Market.Validation.Statistics.Bootstrap;
with Market.Validation.Windows;
with Market.Replay.Intraday;
with Market.Collection.Intraday;
with Market.Optimization.Intraday_Sweeps;
with Market.Optimization.Intraday_Analysis;
with Market.Backtest.Intraday.Benchmarks;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Strategies.Intraday;
with Market.Storage;
with Market.Bars;

procedure Example_Minute_Statistics is
   package M renames Market.Replay.Intraday;
   package C renames Market.Collection.Intraday;
   package O renames Market.Optimization;
   package P renames Market.Backtest.Intraday.Portfolios;
   package B renames Market.Backtest.Intraday.Benchmarks;
   package Money renames Market.Backtest.Money;
   package S renames Market.Strategies;
   package V renames Market.Validation.Intraday;
   package SC renames Market.Validation.Sensitivity.Scenarios;
   package Stat renames Market.Validation.Statistics;
   package Boot renames Market.Validation.Statistics.Bootstrap;
   use Market.Validation.Windows, O.Intraday_Analysis;
   use type Market.Replay.Phase, Money.Amount;
   function Date (D : Positive) return String is ("2024-01-0" & D'Image (2 .. 2));
   function Stamp (D, I : Positive) return Market.Collection.Timestamp is
     (Date (D) & "T14:" & I'Image (2 .. 3) & ":00Z");
   function Key (Name : String) return Market.Storage.Series is
     (Market.Bars.Synthetic, To_Unbounded_String (Name), Market.Bars.Synthetic_Feed,
      Market.Bars.Raw, To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"),
      To_Unbounded_String (Date (1)));

   --  A opens at $10 and closes at $11 at minute 34. On day 3 it opens at
   --  $11 and closes at $12.10. Every other close equals its opening.
   procedure Read
     (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar))
   is
      D : constant Positive := Positive'Value (First (9 .. 10));
      Sent : Natural := 0;
   begin
      for I in 30 .. 34 loop
         if Stamp (D, I) >= First and then Stamp (D, I) <= Last then
            declare
               Opening : constant Market.Bars.Price := (if D = 3 then 11.0 else 10.0);
               Closing : constant Market.Bars.Price :=
                 (if I /= 34 then Opening elsif D = 3 then 12.10 else 11.0);
            begin
               Visit (Series, Market.Bars.Create ("A", Stamp (D, I), Opening, Closing, Opening, Closing,
                      1.0, Series.Provider, Series.Feed, Series.Adjustment));
               Sent := Sent + 1;
               exit when Sent = Limit;
            end;
         end if;
      end loop;
   end Read;

   --  First = first delivered day; Evaluation = first evaluated day.
   function Fixture (First, Evaluation : Positive) return M.Snapshot is
      Spans : C.Interval_Lists.Vector;
   begin
      for D in 1 .. 3 loop
         Spans.Append (C.Interval'(Date (D), Stamp (D, 30), Stamp (D, 35)));
      end loop;
      return Input : M.Snapshot do
         M.Admit (Input, (Stamp (First, 30), Stamp (Evaluation, 30), Stamp (3, 34), 0, Stamp (3, 35),
                          Market.Replay.Allow_Missing),
                  C.Create ("continuous", "UTC", Date (1), Date (3), Spans), [Key ("A")], Read'Access);
      end return;
   end Fixture;

   function Shape (Size : Natural) return O.Extents is ([Size]);
   function Field (Size : Natural; Axis : Positive; Index : Natural) return String is
     (if Index = 0 then "rule" else Index'Image);
   function Build (Size : Natural; Indices : O.Coordinates) return Positive is (Indices (1));
   function Encode (Item : Positive) return String is (Item'Image);
   function Admit (Item : Positive; Settings : P.Configuration) return Boolean is (True);
   package Sweep is new O.Intraday_Sweeps (Positive, Natural, Shape, Field, Build, Encode, Admit);
   package Validation is new V.Holdouts (Sweep);
   package Live is new Validation.Continuous;
   package Cost is new Live.Sensitivity;
   package Bench is new Live.Benchmarks;
   package Active_Sources is new Live.Sources;
   package Paired_Sources is new Bench.Sources;

   --  Candidate 1 requests ten shares at the minute-30 release and zero at
   --  the minute-34 release. That first request publishes at minute 31, whose
   --  opening settles first, so the purchase fills at the minute-32 opening.
   type Rule is limited new S.Intraday.Strategy with record
      Active : Boolean;
   end record;
   overriding procedure Start (Self : in out Rule) is null;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Release
     (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set) is
      Clock : constant M.Release := M.Information (Batch);
      Minute : constant String := Clock.Label (15 .. 16);
   begin
      if Self.Active and Clock.Stage = Market.Replay.Evaluation and Minute in "30" | "34" then
         S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), (if Minute = "30" then 10.0 else 0.0));
      end if;
   end On_Release;
   function Create (Item : Positive; Finance : P.Configuration) return S.Intraday.Strategy'Class is
   begin
      return R : Rule do
         R.Active := Item = 1;
      end return;
   end Create;
   Source : constant Sweep.Provenance :=
     (To_Unbounded_String ("ownership"), To_Unbounded_String ("1"), To_Unbounded_String ("all"));
   Config : constant P.Configuration :=
     (100 * Money.Scale, 10.0, (0, 0), 0, P.Cash_Constrained_Next_Eligible_Minute_Open);
   Goals : constant Objectives := [(Final_Equity, Maximize)];
   Split : constant Configuration := (Rolling, 1, 15, 1, 1, 1, 0, 0, Reject);
   Input : constant M.Snapshot := Fixture (1, 1);
   --  Benchmarks are chosen before evaluation; this replay evaluates the
   --  same held-out minutes (days 2 and 3) after one day of warm-up.
   Passive_Input : aliased constant M.Snapshot := Fixture (1, 2);
   Run : constant Live.Result := Live.Run_Fixed (Input, Split, 2, Source, Config, 250, [others => <>], Goals,
                                                 Create'Access);

   --  Percentages with two decimals, or "unavailable".
   function Percent (Value : Stat.Performance.Metric) return String is
      use type Stat.Performance.Ratio;
   begin
      if not Value.Available then
         return "unavailable";
      end if;
      declare
         Hundredths : constant Integer := Integer (Value.Value * 10_000.0);
         Whole : constant String := Integer'Image (abs Hundredths / 100);
         Part : constant String := Integer'Image (100 + abs Hundredths mod 100);
      begin
         return (if Hundredths < 0 then "-" else "") & Whole (2 .. Whole'Last) & "." & Part (3 .. 4) & "%";
      end;
   end Percent;

   --  Two sessions support only an illustration: 16 resampled paths of the
   --  original length. Limits are explicit and checked before any sampling.
   procedure Show (Name : String; Item : Stat.Source) is
      Evidence : constant Stat.Evidence := Stat.Source_Evidence (Item);
      Design : constant Boot.Configuration :=
        (Confidence_Count => 0, Percentile_Count => 2, Query_Count => 1, Method => Boot.Independent,
         Replicates => 16, Horizon => Evidence.Count, Block_Length => 1, Seed => 140_014,
         Periods => Evidence.Periods, Stale => Evidence.Stale, Minimum_Coverage => 0, Retain_Replicates => False,
         Confidence => [1 .. 0 => 1], Percentiles => [500, 9_500], Events => [(Boot.Negative_Excess, 0)]);
      Limits : constant Boot.Budget := (10, 16, 10, 160, 2, 1, 0, 1_000);
      Result : constant Boot.Result := Boot.Run (Item, Design, Limits);
      Kind : constant Boot.Statistic := (if Evidence.Paired then Boot.Excess_Return else Boot.Total_Return);
      Loss : constant Boot.Frequency := Boot.Frequency_At (Result, 1);
   begin
      Put_Line (Name & ":" & Evidence.Count'Image & " sessions");
      for I in 1 .. Evidence.Count loop
         declare
            Row : constant Stat.Observation := Stat.At_Ordinal (Item, I);
         begin
            Put_Line ("  " & Row.Day & " evaluation" & Row.Sequence'Image & ", " & Money.Image (Row.Strategy.Before) &
                      " -> " & Money.Image (Row.Strategy.After) & ", " & Percent (Row.Strategy.Change) &
                      (if Row.Paired then ", passive " & Percent (Row.Benchmark.Change) else ""));
         end;
      end loop;
      Put_Line ("  " & (if Evidence.Paired then "excess" else "total") & " return " &
                Percent (Boot.Historical (Result) (Kind)) & ", resampled 5% to 95% " &
                Percent (Boot.Percentile (Result, Kind, 1)) & " to " & Percent (Boot.Percentile (Result, Kind, 2)));
      if Evidence.Paired then
         Put_Line ("  behind the benchmark in" & Loss.Occurrences'Image & " of" & Loss.Valid'Image & " paths");
      end if;
   end Show;
begin
   Show ("Strategy", Active_Sources.Capture (Run, Stat.Reject_Stale, Max_Source => 10));
   Show ("Strategy vs buy and hold 5 A", Paired_Sources.Capture
     (Bench.Compare (Run, Passive_Input'Access, (B.Fixed_Shares, Key ("A"), 5.0), Config, 250),
      Stat.Reject_Stale, Max_Source => 10));
   --  A completed cost scenario is captured inside its visitor. The source
   --  owns its rows, so it could also be kept after the experiment is gone.
   declare
      Costs : constant SC.Scenario_Set := SC.Create_Set
        ([SC.Create (((0, 0), 0), Label => "zero"), SC.Create (((0, 0), 100), Label => "1% slippage")],
         Baseline => 1, Limit => 2);
      Funded : constant P.Configuration := (Config with delta Starting_Capital => 200 * Money.Scale);
      E : constant Cost.Experiment := Cost.Run_Fixed
        (Input, Split, 2, Source, Funded, 250, [others => <>], Goals, Costs, Create'Access);
      procedure Capture (Scenario : Live.Result) is
      begin
         Show ("1% slippage, $200", Active_Sources.Capture (Scenario, Stat.Reject_Stale, Max_Source => 10));
      end Capture;
   begin
      Cost.Visit (E, 2, Capture'Access);
   end;
end Example_Minute_Statistics;
```

Expected output:

```text
Strategy: 2 sessions
  2024-01-02 evaluation 5, 100.00000000 -> 110.00000000, 10.00%
  2024-01-03 evaluation 10, 110.00000000 -> 121.00000000, 10.00%
  total return 21.00%, resampled 5% to 95% 21.00% to 21.00%
Strategy vs buy and hold 5 A: 2 sessions
  2024-01-02 evaluation 5, 100.00000000 -> 110.00000000, 10.00%, passive 5.00%
  2024-01-03 evaluation 10, 110.00000000 -> 121.00000000, 10.00%, passive 5.24%
  excess return 10.50%, resampled 5% to 95% 10.25% to 10.75%
  behind the benchmark in 0 of 16 paths
1% slippage, $200: 2 sessions
  2024-01-02 evaluation 5, 200.00000000 -> 209.00000000, 4.50%
  2024-01-03 evaluation 10, 209.00000000 -> 220.00000000, 5.26%
  total return 10.00%, resampled 5% to 95% 9.20% to 10.80%
```
