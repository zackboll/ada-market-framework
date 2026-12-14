# Benchmark-relative comparison example

Run `make demo-validation-benchmarks` from the repository root. This synthetic

program compares completed portfolios with cash and an executable price-return

benchmark, then reads cross-fold results after the continuous ledger is finalized.

See the [benchmark guide](https://github.com/zackboll/ada-market-framework/blob/main/docs/benchmark-analytics.md).

```ada
--  SPDX-License-Identifier: Apache-2.0
--  Synthetic passive comparisons: no arguments runs the demo and assertions;
--  --measure profiles a bounded multi-year run. Success exits zero.
--  See docs/guides/example-benchmarks.md.

with Ada.Command_Line;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Continuous_Data;
with Market.Backtest.Benchmarks;
with Market.Backtest.Money;
with Market.Backtest.Performance.Relative;
with Market.Backtest.Portfolios;
with Market.Bars;
with Market.Optimization.Analysis;
with Market.Replay;
with Market.Validation.Benchmarks;
with Market.Validation.Continuous;
with Market.Validation.Statistics.Bootstrap;
with Market.Validation.Statistics.Continuous;
with Market.Validation.Windows;
with Market.Strategies;
with Market.Storage;
with Sensitivity_Data;

procedure Example_Benchmarks is
   package BT renames Market.Backtest;
   package B renames BT.Benchmarks;
   package M renames BT.Money;
   package P renames BT.Portfolios;
   package F renames BT.Performance;
   package R renames F.Relative;
   package Replay renames Market.Replay;
   package S renames Market.Strategies;
   package O renames Market.Optimization;
   package A renames O.Analysis;
   package W renames Market.Validation.Windows;
   package Run is new Market.Validation.Continuous (Sensitivity_Data.Sweep);
   package Compare is new Market.Validation.Benchmarks (Run);
   package Sample renames Market.Validation.Statistics;
   package Boot renames Sample.Bootstrap;
   package Capture is new Sample.Continuous (Run, Compare);
   use type M.Amount, Replay.Phase, F.Ratio;
   use type Market.Bars.Price;

   Finance : constant P.Configuration :=
     (M.Parse ("100"), 10.0, (M.Parse ("1"), 0), 100, P.Cash_Constrained_Next_Open, 252);
   Calls, Factories : Natural := 0;
   type Hold is new S.Strategy with record
      Chosen : Boolean := False;
   end record;
   overriding procedure Start (Self : in out Hold) is null;
   overriding procedure Finish (Self : in out Hold; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Release (Self : in out Hold; Batch : Replay.Batch; Decisions : in out S.Decision_Set);

   overriding procedure On_Release (Self : in out Hold; Batch : Replay.Batch; Decisions : in out S.Decision_Set) is
   begin
      Calls := Calls + 1;
      if not Self.Chosen and then Replay.Information (Batch).Stage = Replay.Evaluation
        and then Replay.Available (Batch, 1)
      then
         S.Set_Target (Decisions, 1, Replay.Key_At (Batch, 1), 4.0);
         Self.Chosen := True;
      end if;
   end On_Release;

   function Create (Item : Positive; Settings : P.Configuration) return S.Strategy'Class is
      pragma Unreferenced (Item, Settings);
   begin
      Factories := Factories + 1;
      return Self : Hold;
   end Create;

   procedure Whole_And_Folds is
      Data : constant Continuous_Data.Quotes :=
        [[(10.0, 10.0), (10.0, 10.0)], [(10.0, 10.0), (10.0, 10.0)],
         [(10.0, 10.0), (10.0, 10.0)], [(10.0, 10.0), (10.0, 10.0)],
         [(10.0, 10.0), (10.0, 10.0)], [(10.0, 15.0), (10.0, 10.0)],
         [(15.0, 14.0), (10.0, 11.0)], [(14.0, 13.0), (11.0, 11.0)],
         [(0.0, 0.0),   (11.0, 11.0)], [(13.0, 7.0),  (11.0, 11.0)],
         [(7.0, 4.0),   (11.0, 12.0)], [(4.0, 6.0),   (12.0, 12.0)]];

      function Compare_Owned return Compare.Result is
         Input : Replay.Snapshot;
         Schedule : BT.Execution_Schedule (1 .. 12);
      begin
         Continuous_Data.Generate (Input, Schedule, Data);
         declare
            Active : constant Run.Result := Run.Run_Fixed
              (Input, Schedule, (W.Rolling, 1, 12, 4, 4, 4, 0, 1, W.Reject), 1,
               (To_Unbounded_String ("synthetic-hold"), To_Unbounded_String ("1"), To_Unbounded_String ("all")),
               Finance, [others => <>], [(A.Net_Profit, A.Maximize)], (2, 2, 4, 24, 16, 4, 24, 8), Create'Access);
            Held_Out : aliased constant Replay.Snapshot := Replay.Slice (Input, 5, 5, 12);
            Choice : constant B.Definition := (B.Fixed_Shares, Replay.Key_At (Held_Out, 2), 2.0);
            Before : constant Natural := Calls;
            Builds : constant Natural := Factories;
            Item : constant Compare.Result := Compare.Compare
              (Active, Held_Out'Access, Schedule (5 .. 12), Choice, Finance, (8, 16, 10));
            Again : constant Compare.Result := Compare.Compare
              (Active, Held_Out'Access, Schedule (5 .. 12), Choice, Finance, (8, 16, 10));
            --  A full 10-share target defers through fold one; the cheaper
            --  opening at the start of fold two must still see that target.
            Pending_Data : Continuous_Data.Quotes := Data;
            Pending_History : Replay.Snapshot;
            Pending_Opens : BT.Execution_Schedule (1 .. 12);
         begin
            pragma Assert (Calls = Before and Factories = Builds, "no active replay or sweep");
            pragma Assert (Compare.Identity (Item) = Compare.Identity (Again)
                           and Compare.Strategy_Identity (Item) = Run.Identity (Active));
            declare
               Actual : constant Sample.Source := Capture.Capture (Active, Sample.Allow_Stale, 8);
            begin
               pragma Assert (Sample.Source_Evidence (Actual).Origin = Run.Identity (Active) and then
                 Sample.At_Ordinal (Actual, 5).Strategy.Before = Run.Fold_At (Active, 1).Exit_State.Account.Equity
                 and then Calls = Before and then Factories = Builds);
            end;
            Pending_Data (9, 2) := (8.0, 8.0);
            Continuous_Data.Generate (Pending_History, Pending_Opens, Pending_Data);
            declare
               Scope : aliased constant Replay.Snapshot := Replay.Slice (Pending_History, 5, 5, 12);
               Pending : constant Compare.Result := Compare.Compare
                 (Active, Scope'Access, Pending_Opens (5 .. 12),
                  (B.Fixed_Shares, Replay.Key_At (Scope, 2), 10.0), Finance, (8, 16, 10));
               E : constant B.Evidence := B.Execution (Compare.Whole (Pending));
            begin
               pragma Assert (Compare.Fold_At (Pending, 1).Benchmark_Fills = 0
                              and Compare.Fold_At (Pending, 2).Benchmark_Fills = 1
                              and E.Benchmark_Report.Cash_Deferrals = 3 and E.Desired.Origin.Sequence = 1
                              and E.Benchmark_Report.Final.Equity = M.Parse ("138.2")
                              and Calls = Before and Factories = Builds, "passive pending target survives boundary");
            end;
            return Item;
         end;
      end Compare_Owned;

      Item : constant Compare.Result := Compare_Owned;
      Whole : constant B.Result := Compare.Whole (Item);
      Stats : constant R.Report := R.Summary_Of (B.Analytics (Whole));
      First : constant Compare.Fold_Report := Compare.Fold_At (Item, 1);
      Second : constant Compare.Fold_Report := Compare.Fold_At (Item, 2);
      function Bootstrap_Owned return Boot.Result is
         Source : constant Sample.Source := Capture.Capture (Item, Sample.Allow_Stale, 8);
      begin
         pragma Assert (Sample.At_Ordinal (Source, 5).Strategy.Before = First.Strategy_Exit and then
           Sample.At_Ordinal (Source, 5).Benchmark.Before = First.Benchmark_Exit);
         return Boot.Run (Source,
           (0, 0, 0, Boot.Circular_Block, 4, 8, 2, 271_828, 252, Sample.Allow_Stale, 0, False, [], [], []),
           (8, 4, 8, 32, 0, 0, 0, 84));
      end Bootstrap_Owned;
      Robustness : constant Boot.Result := Bootstrap_Owned;
   begin
      pragma Assert (Boot.Source_Of (Robustness).Origin = Compare.Identity (Item) and then
        abs (Boot.Historical (Robustness) (Boot.Total_Return).Value - Stats.Strategy.Total_Return) < 2.0E-15);
      pragma Assert (First.Strategy_Exit = M.Parse ("110.6") and Second.Strategy_Entry = First.Strategy_Exit
                     and Second.Strategy_Exit = M.Parse ("82.6") and Second.Strategy_Stale = 1
                     and First.Strategy_Change + Second.Strategy_Change = Stats.Strategy.Net_Profit);
      pragma Assert (First.Benchmark_Exit = M.Parse ("100.8") and Second.Benchmark_Entry = First.Benchmark_Exit
                     and Second.Benchmark_Exit = M.Parse ("102.8") and First.Benchmark_Fills = 1
                     and Second.Benchmark_Fills = 0 and First.Benchmark_Commissions = M.Parse ("1")
                     and First.Benchmark_Slippage = M.Parse ("0.2") and Second.Benchmark_Commissions = 0
                     and First.Benchmark_Change + Second.Benchmark_Change = Stats.Benchmark.Net_Profit,
                     "exact continuous benchmark funding and costs");
      pragma Assert (Stats.Drawdown.Peak.Session = 2 and Stats.Drawdown.Trough.Session = 7);
      --  Exact rational drawdown oracle from independently reconciled balances.
      pragma Assert (abs (Stats.Drawdown.Maximum - (1.0 - (74.6 * 98.8) / (102.8 * 118.6))) < 2.0E-15);
      Put_Line ("Synthetic continuous strategy USD 100 -> " & M.Image (First.Strategy_Exit) &
                " -> " & M.Image (Second.Strategy_Exit));
      Put_Line ("Synthetic passive benchmark USD 100 -> " & M.Image (First.Benchmark_Exit) &
                " -> " & M.Image (Second.Benchmark_Exit));
      Put_Line ("Relative drawdown peak in fold 1, trough in fold 2");
   end Whole_And_Folds;

   procedure Equity_Only is
      function Analyze (X, Y : F.Observations) return R.Report is
        (R.Summary_Of (R.Analyze (100, 100, "2024-01-02T14:30:00Z", X, Y, 252, 252)));

      Active : constant F.Observations :=
        [("2024-01-02", "2024-01-02T21:00:00Z", 106, False), ("2024-01-03", "2024-01-03T21:00:00Z", 104, False),
         ("2024-01-04", "2024-01-04T21:00:00Z", 112, False), ("2024-01-05", "2024-01-05T21:00:00Z", 111, False),
         ("2024-01-08", "2024-01-08T21:00:00Z", 113, False)];
      Passive : constant F.Observations :=
        [("2024-01-02", "2024-01-02T21:00:00Z", 110, False), ("2024-01-03", "2024-01-03T21:00:00Z", 99, False),
         ("2024-01-04", "2024-01-04T21:00:00Z", 121, False), ("2024-01-05", "2024-01-05T21:00:00Z", 114, False),
         ("2024-01-08", "2024-01-08T21:00:00Z", 120, False)];
      Stats : constant R.Report := Analyze (Active, Passive);
      Equal : constant R.Report := Analyze (Active, Active);
      Down : constant R.Report := Analyze
        ([("2024-01-02", "2024-01-02T21:00:00Z", 93, False)],
         [("2024-01-02", "2024-01-02T21:00:00Z", 80, False)]);
   begin
      pragma Assert (Stats.Strategy.Net_Profit > 0 and Stats.Excess_PnL.Value < 0 and Stats.Alpha.Value > 0.0
                     and Stats.Beta.Value < 1.0 and Stats.Downside_Capture.Value in 0.0 .. 0.99
                     and Stats.Tracking_Error.Value > 0.0 and Stats.Information_Ratio.Value < 0.0);
      pragma Assert (Equal.Ties = Active'Length and Equal.Tracking_Error.Value = 0.0 and
                     not Equal.Information_Ratio.Available);
      pragma Assert (Down.Strategy.Net_Profit < 0 and Down.Excess_Return > 0.0);
      Put_Line ("Synthetic positive profit can lag a rising benchmark; positive alpha, beta below one");
      Put_Line ("Reduced arithmetic downside capture; nonzero tracking error and information ratio");
      Put_Line ("Identical returns give zero tracking error and unavailable information ratio");
      Put_Line ("Synthetic absolute loss can beat a falling benchmark");
   end Equity_Only;

   procedure Comparisons (Measure : Boolean) is
      N : constant Positive := (if Measure then 2_016 else 5);
      Slots : constant Positive := (if Measure then 8 else 2);
      Data : Continuous_Data.Quotes (1 .. N, 1 .. Slots);
      Input : aliased Replay.Snapshot;
      Schedule : BT.Execution_Schedule (1 .. N);
      Rule : Hold;
      Times : aliased B.Timings;
   begin
      for I in 1 .. N loop
         for Slot in 1 .. Slots loop
            Data (I, Slot) := (10.0, 10.0 + Market.Bars.Price (I mod 7) / 10);
         end loop;
      end loop;
      if not Measure then
         Data (3, 1) := (10.0, 8.0);
         Data (5, 1) := (10.0, 13.0);
         Data (5, 2) := (10.0, 9.0);
      end if;
      Continuous_Data.Generate (Input, Schedule, Data);
      declare
         Active : constant P.Result := P.Run (Input'Access, Rule, Schedule, Finance);
         Key : constant Market.Storage.Series := Replay.Key_At (Input, 2);
         Choice : constant B.Definition := (B.Fixed_Shares, Key, 4.0);
         Limits : constant B.Budget := (N, N * Slots, N);
         Start : constant Time := Clock;
         Passive : constant B.Result := B.Compare (Active, Input'Access, Schedule, Choice, Finance, Limits,
                                                  Profile => Times'Access);
         Elapsed : constant Duration := To_Duration (Clock - Start);
         Curve : constant R.Result := B.Analytics (Passive);
         Stats : constant R.Report := R.Summary_Of (Curve);
         Evidence : constant B.Evidence := B.Execution (Passive);
      begin
         pragma Assert (Calls = N and Factories = 0);
         if Measure then
            declare
               Again : constant B.Evidence := B.Execution (B.Compare (Active, Input'Access, Schedule, Choice,
                                                                       Finance, Limits));
            begin
               pragma Assert (Evidence.Comparison_ID = Again.Comparison_ID and Evidence.Benchmark_Trace =
                              Again.Benchmark_Trace and Calls = N);
            end;
            Put_Line ("sessions" & N'Image & "; instruments" & Slots'Image & "; retained paired rows" &
                      Stats.Scheduled'Image & "; payload bytes/row" & Natural'Image (R.Pair'Object_Size / 8));
            Put_Line ("simulation s" & Times.Simulation'Image & "; capture s" & Times.Capture'Image &
                      "; alignment s" & Times.Alignment'Image & "; analytics s" & Times.Analytics'Image &
                      "; total comparison s" & Elapsed'Image);
            Put_Line ("comparison " & Evidence.Comparison_ID & "; financial trace " & Evidence.Benchmark_Trace);
         else
            declare
               Cash : constant R.Report := R.Summary_Of (B.Analytics
                 (B.Compare (Active, Input'Access, Schedule, (Mode => B.Cash), Finance, Limits)));
            begin
               pragma Assert (Stats.Excess_PnL.Value > 0 and Stats.Strategy.Maximum_Drawdown.Magnitude >
                              Stats.Benchmark.Maximum_Drawdown.Magnitude and not Cash.Beta.Available);
               Put_Line ("Synthetic cash comparison: excess USD " & M.Image (Cash.Excess_PnL.Value));
               Put_Line ("Synthetic price-return buy-and-hold: excess USD " & M.Image (Stats.Excess_PnL.Value));
               Put_Line ("Active outperformance can accompany higher absolute drawdown");
               Put_Line ("Constant cash benchmark: beta unavailable");
            end;
         end if;
      end;
   end Comparisons;
begin
   if Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--measure" then
      Comparisons (True);
   else
      Put_Line ("Synthetic fee USD 1.00 per fill; adverse slippage 100 bps");
      Comparisons (False);
      Equity_Only;
      Whole_And_Folds;
   end if;
end Example_Benchmarks;
```

Expected output:

```text
Synthetic fee USD 1.00 per fill; adverse slippage 100 bps
Synthetic cash comparison: excess USD 10.60000000
Synthetic price-return buy-and-hold: excess USD 16.00000000
Active outperformance can accompany higher absolute drawdown
Constant cash benchmark: beta unavailable
Synthetic positive profit can lag a rising benchmark; positive alpha, beta below one
Reduced arithmetic downside capture; nonzero tracking error and information ratio
Identical returns give zero tracking error and unavailable information ratio
Synthetic absolute loss can beat a falling benchmark
Synthetic continuous strategy USD 100 -> 110.60000000 -> 82.60000000
Synthetic passive benchmark USD 100 -> 100.80000000 -> 102.80000000
Relative drawdown peak in fold 1, trough in fold 2
```
