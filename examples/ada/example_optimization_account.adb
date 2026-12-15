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
