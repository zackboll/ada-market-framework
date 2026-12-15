# Synthetic stability and regime attribution

Run `make demo-validation-regimes` from the repository root. This invented
example uses a separate synthetic reference in slot two. The first training
window is flat: three tied choices and a qualifying neighbor. The next
winner has no qualifying neighbor. The last selection moves two positions;
its fourth neighbor position is deliberately excluded. These are local
[training diagnostics](parameter-stability.md), not strategy recommendations.

The reference gap leaves three [Unknown sessions](market-regimes.md) before
readiness recovers. The first six-dollar drawdown crosses labels. The final
columns reconcile actual baseline, passive and higher-fee ledgers, including
Unknown. No market data is downloaded.

```ada
--  SPDX-License-Identifier: Apache-2.0
--  Synthetic stability and attribution example (docs/example-regimes.md).
--  No arguments. Success exits zero; any failed check raises an exception.

with Ada.Numerics.Big_Numbers.Big_Integers;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Continuous_Data;
with Market.Backtest.Benchmarks;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Bars;
with Market.Optimization.Analysis;
with Market.Optimization.Sweeps;
with Market.Replay;
with Market.Strategies;
with Market.Validation.Continuous.Sensitivity;
with Market.Validation.Regimes.Analysis;
with Market.Validation.Stability;
with Market.Validation.Walk_Forward;
with Market.Validation.Windows;

procedure Example_Regimes is
   package Big renames Ada.Numerics.Big_Numbers.Big_Integers;
   package BT renames Market.Backtest;
   package P renames BT.Portfolios;
   package M renames BT.Money;
   package O renames Market.Optimization;
   package A renames O.Analysis;
   package R renames Market.Replay;
   package S renames Market.Strategies;
   package V renames Market.Validation;
   package W renames V.Windows;
   package G renames V.Regimes;
   package Finance renames G.Analysis;
   use Big, M, G, G.Perf;

   procedure Check (OK : Boolean; Message : String) is
   begin
      if not OK then
         raise Program_Error with Message;
      end if;
   end Check;

   function Shape (N : Positive) return O.Extents is ([N]);
   function Field (N, Axis : Positive; Index : Natural) return String is
     (if Index = 0 then "synthetic shares" else Index'Image);
   function Decode (N : Positive; Index : O.Coordinates) return Positive is (Index (1));
   function Encode (Item : Positive) return String is (Item'Image);
   function Admit (Item : Positive; Settings : P.Configuration) return Boolean is (Item /= 4);
   package Sweep is new O.Sweeps (Positive, Positive, Shape, Field, Decode, Encode, Admit);
   package Reset is new V.Walk_Forward (Sweep);
   package Continuous is new V.Continuous (Sweep);
   package Stability is new V.Stability (Sweep, Reset, Continuous);
   package Costs is new Continuous.Sensitivity;

   type Rule is limited new S.Strategy with record
      Shares : Positive;
   end record;
   overriding procedure Start (Self : in out Rule) is null;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Release (Self : in out Rule; Batch : R.Batch; Decisions : in out S.Decision_Set);
   overriding procedure On_Release (Self : in out Rule; Batch : R.Batch; Decisions : in out S.Decision_Set) is
   begin
      if R.Available (Batch, 1) then
         S.Set_Target (Decisions, 1, R.Key_At (Batch, 1), S.Target_Quantity (Self.Shares));
      end if;
   end On_Release;

   Calls : Natural := 0;
   function Create (Item : Positive; Settings : P.Configuration) return S.Strategy'Class is
   begin
      Calls := Calls + 1;
      return Rule'(S.Strategy with Shares => Item);
   end Create;

   Active : constant array (1 .. 16) of Natural := [10, 10, 10, 10, 10, 10, 8, 5, 4, 0, 12, 14, 12, 9, 8, 13];
   Proxy : constant array (1 .. 16) of Natural := [100, 100, 100, 110, 121, 121, 110, 0, 100, 100, 100, 90, 81, 100, 120, 120];
   Data : Continuous_Data.Quotes (1 .. 16, 1 .. 2);
   History : R.Snapshot;
   Opens : BT.Execution_Schedule (1 .. 16);
   Settings : constant P.Configuration := (M.Parse ("100"), 4.0, (0, 0), 0, P.Cash_Constrained_Next_Open, 252);
   Source : constant Sweep.Provenance :=
     (To_Unbounded_String ("synthetic"), To_Unbounded_String ("1"), To_Unbounded_String ("except four"));
   Policy : constant Stability.Policy := (2, (A.Net_Profit, A.Maximize), (A.Monetary, 0), 1, 0);
   Limits : constant Finance.Limits := (12, 12, 7, 6);
   function USD (Value : Finance.Sum) return String is (M.Image (M.Amount'Value (Big.To_String (Value))));
begin
   for I in Active'Range loop
      Data (I, 1) := ((if Active (I) = 0 then 0.0 else 10.0), Market.Bars.Price (Active (I)));
      Data (I, 2) := (Market.Bars.Price (Proxy (I)), Market.Bars.Price (Proxy (I)));
   end loop;
   Continuous_Data.Generate (History, Opens, Data);
   declare
      Clock : aliased constant G.Timeline := G.Classify (History, 2, Opens, 5, (1, 1_000, 2, 500, 1), (16, 12, 12, 7, 49));
      Evaluation : aliased constant R.Snapshot := R.Slice (History, 5, 5, 16);
      Experiment : constant Costs.Experiment := Costs.Run_Fixed
        (History, Opens, (W.Rolling, 1, 16, 4, 4, 4, 0, 0, W.Reject), 4, Source, Settings,
         Costs.Scenarios.Grid ([0, M.Parse ("1")], [0], [0], 1, 2), [others => <>], [(A.Net_Profit, A.Maximize)],
         (2, 12, 6, (3, 12, 18, 96, 48, 15, 72, 24)), Create'Access);
      Before : constant Natural := Calls;
      Baseline, Stress, Pair : Finance.Report;

      procedure Inspect (Run : Continuous.Result) is
         Picks : constant Stability.Report := Stability.Describe (Run, Policy, (3, 12, 6, 12, 2), Clock'Access);
         procedure Read (Ledger : P.Result) is
            Match : constant BT.Benchmarks.Result := BT.Benchmarks.Compare
              (Ledger, Evaluation'Access, Opens (5 .. 16), (BT.Benchmarks.Fixed_Shares, R.Key_At (Evaluation, 1), 2.0),
               Settings, (12, 24, 12));
         begin
            Baseline := Finance.Attribute (Ledger, Clock, Limits);
            Pair := Finance.Attribute (Match, Clock, Limits);
            Check (Pair.ID = Finance.Attribute (Match, Clock, Limits).ID, "repeat comparison");
         end Read;
      begin
         Check (Picks.Rows (1).Winner.Ordinal = 1 and Picks.Rows (2).Winner.Ordinal = 1 and
                  Picks.Rows (3).Winner.Ordinal = 3, "training only winners");
         Check (Picks.Longest = 2 and Picks.Changes = 1 and Picks.Edges (2).Manhattan = 2 and
                  Picks.Edges (2).Overlap = 1 and Picks.Edges (2).Rank = 3, "coordinate persistence");
         Check (Picks.Rows (1).Tied = 3 and Picks.Rows (1).Local.Meeting = 1 and
                  Picks.Rows (2).Local.Meeting = 0, "broad and isolated training optima");
         Check (Picks.Rows (3).Local.Potential = 2 and Picks.Rows (3).Local.Usable = 1 and
                  Picks.Rows (3).Local.Meeting = 1, "excluded neighbor");
         Check (Picks.Rows (2).Composition (G.Unknown) = 3, "fold composition");
         Put_Line ("Synthetic training: 1 1 3; ties 3; neighbors meeting 1 0 1; last overlap 1, movement 2");
         Continuous.Visit_Portfolio (Run, Read'Access);
      end Inspect;
      procedure Inspect_Stress (Run : Continuous.Result) is
         procedure Read (Ledger : P.Result) is
         begin
            Stress := Finance.Attribute (Ledger, Clock, Limits);
         end Read;
      begin
         Continuous.Visit_Portfolio (Run, Read'Access);
      end Inspect_Stress;
   begin
      Check (G.Row (Clock, 1).Label = G.Rising_High and G.Row (Clock, 2).Label = G.Rising_Low,
             "strictly prior close");
      Check (abs (G.Row (Clock, 1).Sigma.Value - 0.07071067811865475) < 1.0E-14, "sample volatility");
      Check (G.Row (Clock, 5).Change.Status = G.Missing_Bar, "missing prior");
      Check (G.Row (Clock, 7).Label = G.Unknown and G.Row (Clock, 8).Label = G.Sideways_Low, "unknown and recovery");
      Costs.Visit (Experiment, 1, Inspect'Access);
      Costs.Visit (Experiment, 2, Inspect_Stress'Access);
      Check (Calls = Before, "analysis reran synthetic factories");
      Check (Baseline.Drawdowns (1).Decline (G.Unknown) = 1 and Baseline.Drawdowns (1).Loss = M.Parse ("6"),
             "uninterrupted drawdown");
      Check (Baseline.By_Label (G.Unknown).Stale = 1 and Pair.By_Label (G.Unknown).Benchmark_Stale = 1, "stale marks");
      Check (USD (Stress.By_Label (G.Rising_Low).Commissions) = "1.00000000" and
               USD (Stress.By_Label (G.Falling_Low).Commissions) = "1.00000000", "scenario fees");
      declare
         D : Finance.Distribution renames Pair.By_Label (G.Unknown).Active;
         Expected : constant G.Perf.Ratio := (-1.0 / 95.0 + 2.0 / 90.0 + 8.0 / 94.0 - 16.0 / 88.0) / 3.0;
      begin
         Check (D.Defined = 3 and D.Positive_Count = 1 and D.Negative_Count = 1 and D.Flat = 1 and
                  abs (D.Mean.Value - Expected) < 1.0E-14, "paired unknown active returns");
      end;
      Check (Pair.Net = Baseline.Net and USD (Baseline.Net) = "9.00000000" and USD (Stress.Net) = "7.00000000",
             "synthetic reconciliation");
      Put_Line ("Synthetic USD contributions: baseline / passive / stressed");
      for L in G.Regime loop
         Put_Line (L'Image & " " & USD (Baseline.By_Label (L).Profit) & " / " & USD (Pair.By_Label (L).Benchmark) &
                   " / " & USD (Stress.By_Label (L).Profit));
      end loop;
      Put_Line ("Synthetic reconciled: " & USD (Baseline.Net) & " / " & USD (Pair.Passive) & " / " & USD (Stress.Net));
   end;
end Example_Regimes;
```

```text
Synthetic training: 1 1 3; ties 3; neighbors meeting 1 0 1; last overlap 1, movement 2
Synthetic USD contributions: baseline / passive / stressed
UNKNOWN 7.00000000 / 14.00000000 / 7.00000000
RISING_LOW 15.00000000 / 10.00000000 / 14.00000000
RISING_HIGH -3.00000000 / -2.00000000 / -3.00000000
SIDEWAYS_LOW 2.00000000 / 4.00000000 / 2.00000000
SIDEWAYS_HIGH -5.00000000 / -10.00000000 / -5.00000000
FALLING_LOW -5.00000000 / -6.00000000 / -6.00000000
FALLING_HIGH -2.00000000 / -4.00000000 / -2.00000000
Synthetic reconciled: 9.00000000 / 6.00000000 / 7.00000000
```
