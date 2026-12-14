# Continuous-capital validation example

Run `make demo-validation-continuous` from the repository root. This invented
example shows a $100 account retaining its ten shares across two evaluation
folds. A rise from $10 to $11 followed by a rise to $12.10 values those shares
at $121, without a redeposit or a repurchase. The new strategy sizes from
marked equity; an old sell is canceled, and a missing bar carries the mark.
The second path changes training-selected parameters and shows costs and a
cross-fold drawdown. See the [continuous-capital guide](https://github.com/zackboll/ada-market-framework/blob/main/docs/validation-continuous.md).

```ada
--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Continuous_Data;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Backtest.Sizing;
with Market.Bars;
with Market.Optimization.Analysis;
with Market.Replay;
with Market.Strategies;
with Market.Validation.Continuous.Analysis;
with Market.Validation.Walk_Forward;
with Market.Validation.Windows;
with Sensitivity_Data;

procedure Example_Continuous is
   package BT renames Market.Backtest;
   package P renames BT.Portfolios;
   package M renames BT.Money;
   package B renames Market.Bars;
   package O renames Market.Optimization;
   package A renames O.Analysis;
   package R renames Market.Replay;
   package S renames Market.Strategies;
   package W renames Market.Validation.Windows;
   package D renames Sensitivity_Data;
   package Runs is new Market.Validation.Continuous (D.Sweep);
   package Analytics is new Runs.Analysis;
   package Reset is new Market.Validation.Walk_Forward (D.Sweep);
   use type M.Amount, R.Phase;

   Finance : constant P.Configuration := (M.Parse ("100"), 20.0, (0, 0), 0, P.Cash_Constrained_Next_Open, 252);
   By : constant A.Objectives := [(A.Net_Profit, A.Maximize)];
   Source : constant D.Sweep.Provenance :=
     (To_Unbounded_String ("example-continuous-synthetic"), To_Unbounded_String ("1"), To_Unbounded_String ("all"));

   type Rule is limited new P.Account_Strategy with record
      Parameter : Positive;
      Seen : Natural := 0;
   end record;
   overriding procedure Start (Self : in out Rule) is null;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Account_Release
     (Self : in out Rule; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set);

   overriding procedure On_Account_Release
     (Self : in out Rule; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set) is
   begin
      if R.Information (Batch).Stage = R.Evaluation then
         Self.Seen := Self.Seen + 1;
         if Self.Parameter /= 2 and then R.Available (Batch, 1) then
            case Self.Seen is
               when 1 =>
                  S.Set_Target (Decisions, 1, R.Key_At (Batch, 1), BT.Sizing.Cash_Budget
                    (P.Balances_Of (Account).Equity, B.Close_Price (R.Observation (Batch, 1)),
                     (0, 0), P.Target_Ceiling (Account)));
               when 4 => S.Set_Target (Decisions, 1, R.Key_At (Batch, 1), 0.0);
               when others => null;
            end case;
         end if;
      end if;
   end On_Account_Release;

   function Create (Item : Positive; Settings : P.Configuration) return P.Account_Strategy'Class is
      pragma Unreferenced (Settings);
   begin
      return Self : Rule do
         Self.Parameter := Item;
      end return;
   end Create;

   procedure Compounding is
      --  Ten shares at $10 appreciate to $110, then those same shares
      --  appreciate from $11 to $12.10. The outgoing sell must never fill.
      Data : constant Continuous_Data.Quotes :=
        [[(10.0, 10.0)], [(10.0, 11.0)], [(11.0, 11.0)], [(11.0, 11.0)],
         [(10.0, 10.0)], [(10.0, 11.0)], [(11.0, 11.0)], [(11.0, 11.0)],
         [(11.0, 11.0)], [(11.0, 12.1)], [(0.0, 0.0)], [(12.1, 12.1)]];
      Input : R.Snapshot;
      Schedule : BT.Execution_Schedule (1 .. 12);
      procedure Display (Ledger : P.Result) is
         Totals : constant P.Report := P.Summary (Ledger);
      begin
         pragma Assert (Totals.Final.Equity = M.Parse ("121"));
         Put_Line ("  final USD " & M.Image (Totals.Final.Equity) & "; buy fills" & Totals.Buys'Image);
      end Display;
   begin
      Continuous_Data.Generate (Input, Schedule, Data);
      for Mode in W.Rolling .. W.Expanding loop
         declare
            Plan : constant W.Configuration := (Mode, 1, 12, 4, 4, 4, 0, 1, W.Reject);
            Item : constant Runs.Result := Runs.Run_Account
              (Input, Schedule, Plan, 2, Source, Finance, [others => <>], By,
               (2, 4, 6, 30, 8, 6, 12, 8), Create'Access);
            Independent : constant Reset.Result := Reset.Run_Account
              (Input, Schedule, Plan, 2, Source, Finance, [others => <>], By, (2, 6, 34, 6), Create'Access);
            First : constant Runs.Fold_Report := Runs.Fold_At (Item, 1);
            Second : constant Runs.Fold_Report := Runs.Fold_At (Item, 2);
         begin
            Put_Line (Mode'Image & ": continuous 100 -> " & M.Image (First.Exit_State.Account.Equity) &
              " -> " & M.Image (Second.Exit_State.Account.Equity));
            Put_Line ("  carried shares" & Second.Entry_State.Holdings (1).Shares'Image &
                      "; canceled outgoing sell" & Runs.Cancellations (Item)'Image);
            Runs.Visit_Portfolio (Item, Display'Access);
            Put_Line ("  independent fold-two USD " &
              M.Image (Reset.Fold_At (Independent, 2).Runs.Testing.Report.Final.Equity));
         end;
      end loop;
   end Compounding;

   procedure Rotation is
      --  One profitable training window followed by a losing one. The
      --  incoming cash-only rule issues no trade against the carried holding.
      Data : constant Continuous_Data.Quotes :=
        [[(10.0, 10.0)], [(10.0, 11.0)], [(11.0, 11.0)], [(11.0, 11.0)],
         [(10.0, 10.0)], [(10.0, 12.0)], [(12.0, 8.0)], [(8.0, 9.0)],
         [(0.0, 0.0)], [(8.0, 7.0)], [(7.0, 6.0)], [(6.0, 7.0)]];
      Input : R.Snapshot;
      Schedule : BT.Execution_Schedule (1 .. 12);
      Costs : constant P.Configuration := (M.Parse ("100"), 20.0, (M.Parse ("1"), 0), 0,
                                           P.Cash_Constrained_Next_Open, 252);
      procedure Display (Ledger : P.Result) is
         Totals : constant P.Report := P.Summary (Ledger);
      begin
         Put_Line ("  fee USD " & M.Image (Totals.Final.Commissions) & "; stale valuations" &
                   Totals.Metrics.Stale_Valuations'Image);
         Put_Line ("  drawdown peak " & Totals.Metrics.Maximum_Drawdown.Peak_At &
                   "; trough " & Totals.Metrics.Maximum_Drawdown.Trough_At);
      end Display;
      Finance_With_Cost : P.Configuration := Costs;
   begin
      --  Leave enough cash for the separate example's fixed fee.
      Finance_With_Cost.Ceiling := 9.0;
      Continuous_Data.Generate (Input, Schedule, Data);
      declare
         Item : constant Runs.Result := Runs.Run_Account
           (Input, Schedule, (W.Rolling, 1, 12, 4, 4, 4, 0, 1, W.Reject), 2, Source, Finance_With_Cost,
            [others => <>], By, (2, 4, 6, 30, 8, 6, 12, 8), Create'Access);
      begin
         Put_Line ("Rotation: training candidates" & Runs.Fold_At (Item, 1).Selected.Ordinal'Image &
                   " ->" & Runs.Fold_At (Item, 2).Selected.Ordinal'Image);
         Runs.Visit_Portfolio (Item, Display'Access);
      end;
   end Rotation;

   procedure Benchmark (Parallel : Boolean) is
      Sessions : constant := 300;
      Slots : constant := 6;
      Candidates : constant := 16;
      Data : Continuous_Data.Quotes (1 .. Sessions, 1 .. Slots);
      Input : R.Snapshot;
      Opens : BT.Execution_Schedule (1 .. Sessions);
      Bytes : Natural := 0;
      procedure Size (Chunk : String) is
      begin
         Bytes := Bytes + Chunk'Length;
      end Size;
   begin
      for Index in Data'Range (1) loop
         for Slot in Data'Range (2) loop
            declare
               Price : constant B.Price := B.Price (8 + Slot + (Index mod 17));
            begin
               Data (Index, Slot) := (Price, Price);
            end;
         end loop;
      end loop;
      Continuous_Data.Generate (Input, Opens, Data);
      declare
         Started : constant Time := Clock;
         Item : constant Runs.Result := Runs.Run_Account
           (Input, Opens, (W.Rolling, 1, Sessions, 60, 20, 20, 0, 8, W.Reject), Candidates, Source, Finance,
            [others => <>], By, (12, 192, 204, 70_000, 1_440, 204, 1_584, 240), Create'Access,
            (if Parallel then O.Parallel (4) else O.Sequential), Measure => True);
         Elapsed : constant Duration := To_Duration (Clock - Started);
         Summary : constant Analytics.Summary := Analytics.Describe (Item);
      begin
         Runs.Write_Trace (Item, Size'Access);
         Put_Line ("sessions=" & Sessions'Image & " instruments=" & Slots'Image &
                   " evaluation=" & Summary.Valuations'Image & " folds=" & Summary.Folds'Image);
         Put_Line ("training=" & Summary.Training_Runs'Image & " warm_up=" & Summary.Warm_Up_Releases'Image &
                   " exact_trace_bytes=" & Bytes'Image);
         Put_Line ("training_s=" & Runs.Training_Seconds (Item)'Image & " evaluation_s=" &
                   Runs.Evaluation_Seconds (Item)'Image & " total_s=" & Elapsed'Image);
         Put_Line ("training_candidates_per_s=" &
                   Long_Float'Image (Long_Float (Summary.Training_Runs) / Long_Float (Runs.Training_Seconds (Item))));
         Put_Line ("trace=" & Runs.Trace_ID (Item));
         Put_Line ("identity=" & Runs.Identity (Item));
      end;
   end Benchmark;
begin
   if Ada.Command_Line.Argument_Count = 1 then
      Benchmark (Ada.Command_Line.Argument (1) = "--parallel");
   else
      Put_Line ("Synthetic sessions and prices; no profitability inference.");
      Compounding;
      Rotation;
   end if;
end Example_Continuous;
```

Expected output:

```text
Synthetic sessions and prices; no profitability inference.
ROLLING: continuous 100 -> 110.00000000 -> 121.00000000
  carried shares 10.00000000; canceled outgoing sell 1
  final USD 121.00000000; buy fills 1
  independent fold-two USD 110.00000000
EXPANDING: continuous 100 -> 110.00000000 -> 121.00000000
  carried shares 10.00000000; canceled outgoing sell 1
  final USD 121.00000000; buy fills 1
  independent fold-two USD 110.00000000
Rotation: training candidates 1 -> 2
  fee USD 1.00000000; stale valuations 1
  drawdown peak 2024-01-08T21:00:00Z; trough 2024-01-14T21:00:00Z
```
