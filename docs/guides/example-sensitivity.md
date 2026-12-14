# Synthetic transaction-cost sensitivity example

Run `make demo-validation-sensitivity` from the repository root. The example
uses only invented sessions and prices. It shows both a loss of profitability
and a reversal caused by a cash deferral, plus rolling held-out tests with
frozen training winners. See the [cost sensitivity guide](https://github.com/zackboll/ada-market-framework/blob/main/docs/cost-sensitivity.md).
```ada
--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Optimization.Analysis;
with Market.Replay;
with Market.Validation.Sensitivity.Runs;
with Market.Validation.Sensitivity.Scenarios;
with Market.Validation.Windows;
with Sensitivity_Data;

procedure Example_Sensitivity is
   package BT renames Market.Backtest;
   package P renames BT.Portfolios;
   package M renames BT.Money;
   package O renames Market.Optimization;
   package W renames Market.Validation.Windows;
   package S renames Market.Validation.Sensitivity;
   package C renames S.Scenarios;
   package D renames Sensitivity_Data;
   package Runs is new S.Runs (D.Sweep);
   Grid : constant C.Scenario_Set := C.Grid ([0, M.Parse ("0.25"), M.Parse ("1")], [0, 1, 5], [0, 5, 10, 25], 1, 36);
   Baseline_Only : constant C.Scenario_Set := C.Grid ([0], [0], [0], 1, 1);
   Settings : constant P.Configuration := (M.Parse ("20"), 1.0, (0, 0), 0, P.Cash_Constrained_Next_Open, 252);
   By : constant O.Analysis.Objectives := [(O.Analysis.Net_Profit, O.Analysis.Maximize)];
   Limits : constant S.Budget := (36, 30, 2_000, 100_000, 2_500);

   procedure Benchmark (Mode : String) is
      Input : Market.Replay.Snapshot;
      Opens : BT.Execution_Schedule (1 .. 124);
      Plan : constant W.Configuration := (W.Rolling, 1, 124, 28, 4, 4, 0, 2, W.Reject);
   begin
      D.Generate (Input, Opens, Losing_Cycle => 9);
      declare
         Started : constant Time := Clock;
         Item : constant Runs.Walk_Result := Runs.Walk_Fixed (Input, Opens, Plan, 24, D.Source,
           Settings, (if Mode = "--baseline" then Baseline_Only else Grid), [others => <>], By, Limits, D.Fixed'Access,
           (if Mode = "--parallel" then O.Parallel (4) else O.Sequential), Measure => True);
         Work : constant Runs.Statistics := Runs.Profile (Item);
      begin
         Put_Line ("scenarios=" & S.Work_Count'Image (1 + Work.Stress_Tests / Work.Baseline_Tests));
         Put_Line ("folds=" & Positive'Image (Runs.Fold_Count (Item)));
         Put_Line ("training=" & S.Work_Count'Image (Work.Training_Evaluations));
         Put_Line ("stress=" & S.Work_Count'Image (Work.Stress_Tests));
         Put_Line ("slots=" & S.Work_Count'Image (Work.Slot_Releases));
         Put_Line ("training_seconds=" & Duration'Image (Work.Training_Seconds));
         Put_Line ("stress_seconds=" & Duration'Image (Work.Stress_Seconds));
         Put_Line ("total_seconds=" & Duration'Image (To_Duration (Clock - Started)));
         Put_Line ("baseline=" & Runs.Baseline_ID (Item));
         Put_Line ("result=" & Runs.Identity (Item));
      end;
   end Benchmark;

   procedure Show (Name : String; Row : Runs.Outcome) is
   begin
      Put_Line (Name & ": fee=" & M.Image (Row.Settings.Commission.Fixed) &
                " rate(bp)=" & Row.Settings.Commission.Rate'Image & " slip(bp)=" & Row.Settings.Slippage'Image &
                " P&L=" & M.Image (Row.Report.Metrics.Net_Profit) & " buys=" & Row.Report.Buys'Image);
   end Show;

   procedure Demonstrate is
      Input, Losing : aliased Market.Replay.Snapshot;
      Opens : BT.Execution_Schedule (1 .. 4);
      History : Market.Replay.Snapshot;
      Calendar : BT.Execution_Schedule (1 .. 16);
      Cash : constant P.Configuration := (Settings with delta Starting_Capital => M.Parse ("10.40000001"));
      Plan : constant W.Configuration := (W.Rolling, 1, 16, 4, 4, 4, 0, 1, W.Reject);
   begin
      Put_Line ("Synthetic cost assumptions and results; not broker quotes or forecasts.");
      Put_Line ("Grid: fixed USD 0, 0.25, 1; proportional bp 0, 1, 5; slippage bp 0, 5, 10, 25.");
      D.Generate (Input, Opens);
      declare
         Item : constant Runs.Result := Runs.Run_Fixed (Input'Access, Opens, 1, D.Source, Settings,
           Grid, Limits, D.Fixed'Access);
         Rows : constant Runs.Outcomes := Runs.Rows_Of (Item);
      begin
         Show ("fixed baseline", Rows (1));
         Show ("fixed stressed", Rows (22));
      end;
      D.Generate (Losing, Opens, Losing_Cycle => 1);
      declare
         Fixed_Runs : constant Runs.Result := Runs.Run_Fixed (Losing'Access, Opens, 1, D.Source,
           Cash, Grid, Limits, D.Fixed'Access);
         Account_Runs : constant Runs.Result := Runs.Run_Account (Losing'Access, Opens, 1, D.Source,
           Cash, Grid, Limits, D.Account'Access);
         F : constant Runs.Outcomes := Runs.Rows_Of (Fixed_Runs);
      begin
         Show ("losing fixed baseline", F (1));
         Show ("losing fixed modest fee", F (13));
         Show ("larger fee defers fixed buy", F (25));
         Show ("account-aware smaller purchase", Runs.Rows_Of (Account_Runs) (25));
      end;
      D.Generate (History, Calendar, Losing_Cycle => 2);
      declare
         Item : constant Runs.Walk_Result := Runs.Walk_Fixed (History, Calendar, Plan, 2, D.Source,
           Settings, Grid, [others => <>], By, Limits, D.Fixed'Access);
      begin
         for Fold in 1 .. Runs.Fold_Count (Item) loop
            declare
               Evidence : constant Runs.Baseline.Fold_Report := Runs.Baseline_Fold (Item, Fold);
               Rows : constant Runs.Outcomes := Runs.Rows_Of (Item, Fold);
            begin
               Put_Line ("rolling fold" & Fold'Image & ": frozen parameter" & Evidence.Runs.Selected.Settings'Image);
               Show ("  baseline", Rows (1));
               Show ("  stress", Rows (22));
            end;
         end loop;
      end;
   end Demonstrate;
begin
   if Ada.Command_Line.Argument_Count = 1 then
      Benchmark (Ada.Command_Line.Argument (1));
   else
      Demonstrate;
   end if;
end Example_Sensitivity;
```

Expected output:

```text
Synthetic cost assumptions and results; not broker quotes or forecasts.
Grid: fixed USD 0, 0.25, 1; proportional bp 0, 1, 5; slippage bp 0, 5, 10, 25.
fixed baseline: fee=0.00000000 rate(bp)= 0 slip(bp)= 0 P&L=0.40000000 buys= 1
fixed stressed: fee=0.25000000 rate(bp)= 5 slip(bp)= 5 P&L=-0.12039992 buys= 1
losing fixed baseline: fee=0.00000000 rate(bp)= 0 slip(bp)= 0 P&L=-0.60000000 buys= 1
losing fixed modest fee: fee=0.25000000 rate(bp)= 0 slip(bp)= 0 P&L=-1.10000000 buys= 1
larger fee defers fixed buy: fee=1.00000000 rate(bp)= 0 slip(bp)= 0 P&L=0.00000000 buys= 0
account-aware smaller purchase: fee=1.00000000 rate(bp)= 0 slip(bp)= 0 P&L=-2.56400000 buys= 1
rolling fold 1: frozen parameter 1
  baseline: fee=0.00000000 rate(bp)= 0 slip(bp)= 0 P&L=-0.60000000 buys= 1
  stress: fee=0.25000000 rate(bp)= 5 slip(bp)= 5 P&L=-1.11940017 buys= 1
rolling fold 2: frozen parameter 2
  baseline: fee=0.00000000 rate(bp)= 0 slip(bp)= 0 P&L=0.00000000 buys= 0
  stress: fee=0.25000000 rate(bp)= 5 slip(bp)= 5 P&L=0.00000000 buys= 0
rolling fold 3: frozen parameter 1
  baseline: fee=0.00000000 rate(bp)= 0 slip(bp)= 0 P&L=0.40000000 buys= 1
  stress: fee=0.25000000 rate(bp)= 5 slip(bp)= 5 P&L=-0.12039992 buys= 1
```
