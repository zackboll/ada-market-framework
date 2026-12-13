# Account-aware allocation sweep

Run 192 independent portfolio simulations over one invented replay. The display samples four rows; `make demo-optimization` prints all 192. The comparisons are descriptive only. The local `Optimization_Allocation` helper owns this invented strategy; it is not a framework or investment strategy API.

Pass `4` as an argument (or use `make demo-optimization-parallel`) to run
with four workers, verify sequential identity and print wall-clock performance.
The checked output below is the stable portion.

Complete main program [`examples/ada/example_optimization_account.adb`](https://github.com/zackboll/ada-market-framework/blob/main/examples/ada/example_optimization_account.adb). See the [experiment guide](https://github.com/zackboll/ada-market-framework/blob/main/docs/optimization.md).

```ada
--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest.Money;
with Market.Backtest.Performance;
with Market.Optimization;
with Market.Replay;
with Optimization_Allocation;
with Optimization_Data;

procedure Example_Optimization_Account is
   package BT renames Market.Backtest;
   package F renames BT.Performance;
   package M renames BT.Money;
   package O renames Market.Optimization;
   package Demo renames Optimization_Allocation;
   package Sweep renames Demo.Sweep;
   use type M.Amount, F.Ratio;

   Values : constant Demo.Axes := (4, 4, 4, 3,
     [2, 3, 4, 5], [6, 8, 10, 12], [500, 1_000, 2_000, 2_500], [0, 3_500, 6_500], 3_000, 7_000);
   Input : aliased Market.Replay.Snapshot;
   Openings : BT.Execution_Schedule (1 .. 45);
   Reads : Natural;
   Show_All : constant Boolean := Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--all";
   Is_Parallel : constant Boolean := Ada.Command_Line.Argument_Count /= 0 and then not Show_All;
   Policy : constant O.Execution_Policy :=
     (if Is_Parallel then O.Parallel (Integer'Value (Ada.Command_Line.Argument (1))) else O.Sequential);
   Source : constant Sweep.Provenance :=
     (To_Unbounded_String ("synthetic-account-sma"), To_Unbounded_String ("1"), To_Unbounded_String ("fast<slow-v1"));
   Limits : constant O.Budget := (192, 34_560);

   --  Rounded display only; the typed performance values remain unchanged.
   type Display_Ratio is delta 0.001 digits 12;
   function Image (Item : F.Metric) return String is
     (if Item.Available then Display_Ratio (Item.Value)'Image else " unavailable");
begin
   Optimization_Data.Generate (Input, Openings, 4, Reads, Missing => True);
   declare
      Experiment : constant Sweep.Experiment := Demo.Run
         (Values, Source, Limits, Input'Access, Openings, Optimization_Data.Finance,
          Measure => Is_Parallel, Execution => Policy);
      Highest, Shallowest : Positive := 1;
   begin
      Put_Line ("Invented prices only; no profitability inference.");
      for Ordinal in 1 .. Sweep.Count (Experiment) loop
         declare
            Row : constant Sweep.Candidate := Sweep.Candidate_At (Experiment, Ordinal);
            Totals renames Row.Result.Report;
            Metrics renames Totals.Metrics;
         begin
            if Totals.Final.Equity > Sweep.Candidate_At (Experiment, Highest).Result.Report.Final.Equity then
               Highest := Ordinal;
            end if;
            if Metrics.Maximum_Drawdown.Magnitude <
              Sweep.Candidate_At (Experiment, Shallowest).Result.Report.Metrics.Maximum_Drawdown.Magnitude
            then
               Shallowest := Ordinal;
            end if;
            if Show_All or else Ordinal in 10 .. 12 or else Ordinal = Sweep.Count (Experiment) then
               Put_Line (Ordinal'Image & " " & Demo.Canonical (Row.Settings) &
                      " equity=" & M.Image (Totals.Final.Equity) & " net=" & M.Image (Metrics.Net_Profit) &
                      " drawdown=" & Display_Ratio (Metrics.Maximum_Drawdown.Magnitude)'Image &
                      " CAGR=" & Image (Metrics.CAGR) & " vol=" & Image (Metrics.Annualized_Volatility) &
                      " Sharpe=" & Image (Metrics.Sharpe) & " intents=" & Totals.Intentions'Image &
                      " buys=" & Totals.Buys'Image & " sells=" & Totals.Sells'Image &
                      " deferred=" & Totals.Cash_Deferrals'Image & " missing=" & Totals.Missing_Openings'Image &
                      " unresolved=" & Totals.Unresolved_Targets'Image);
            end if;
         end;
      end loop;
      Put_Line ("Completed" & Sweep.Completed (Experiment)'Image & " candidates; source reads" & Reads'Image);
      Put_Line ("Highest final equity: ordinal" & Highest'Image & "; shallowest drawdown: ordinal" & Shallowest'Image);
      Put_Line ("Experiment " & Sweep.Result_ID (Experiment));
      if Is_Parallel then
         declare
            Baseline : constant Sweep.Experiment := Demo.Run
              (Values, Source, Limits, Input'Access, Openings, Optimization_Data.Finance);
            Stats : constant Sweep.Wall_Timings := Sweep.Execution_Statistics (Experiment);
         begin
            if Sweep.Result_ID (Experiment) /= Sweep.Result_ID (Baseline) then
               raise Program_Error with "parallel identity mismatch";
            end if;
            Put_Line ("Sequential identity matches; effective workers=" & Stats.Effective_Workers'Image &
                      " wall_s=" & Stats.Total'Image & " candidates_per_s=" & Stats.Candidates_Per_Second'Image);
         end;
      end if;
   end;
end Example_Optimization_Account;
```

```text
Invented prices only; no profitability inference.
 10 fast 2; slow 6; allocation-bps 2500; reserve-bps 0; individual-bps 3000; aggregate-bps 7000 equity=9363.19615156 net=-636.80384844 drawdown= 0.137 CAGR=-0.420 vol= 0.298 Sharpe=-1.087 intents= 134 buys= 25 sells= 33 deferred= 0 missing= 4 unresolved= 2
 11 fast 2; slow 6; allocation-bps 2500; reserve-bps 3500; individual-bps 3000; aggregate-bps 7000 equity=9484.20427110 net=-515.79572890 drawdown= 0.130 CAGR=-0.355 vol= 0.278 Sharpe=-0.928 intents= 135 buys= 26 sells= 33 deferred= 0 missing= 4 unresolved= 2
 12 fast 2; slow 6; allocation-bps 2500; reserve-bps 6500; individual-bps 3000; aggregate-bps 7000 equity=9823.62441746 net=-176.37558254 drawdown= 0.093 CAGR=-0.137 vol= 0.166 Sharpe=-0.517 intents= 117 buys= 19 sells= 21 deferred= 0 missing= 4 unresolved= 1
 192 fast 5; slow 12; allocation-bps 2500; reserve-bps 6500; individual-bps 3000; aggregate-bps 7000 equity=7997.88813058 net=-2002.11186942 drawdown= 0.218 CAGR=-0.843 vol= 0.128 Sharpe=-9.630 intents= 102 buys= 24 sells= 11 deferred= 0 missing= 4 unresolved= 1
Completed 192 candidates; source reads 4
Highest final equity: ordinal 13; shallowest drawdown: ordinal 1
Experiment 8db9682508607b669f525a30bd8319fa289e2a515418ee138023c6baaeb05edd
```
