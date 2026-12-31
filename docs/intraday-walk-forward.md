# Intraday walk-forward validation

This guide tests minute parameters on later sessions, with new capital for each test. See step 10 of the
[minute tutorial](tutorial-minute.md) for a complete run.

For one ledger across folds use [continuous intraday validation](intraday-continuous.md).
The independent mode below still permits equality at every training cutoff.

Import `market_validation.gpr` and instantiate the [holdout](intraday-validation.md)
generic once with a typed minute sweep. Instantiate its generic child `Walk_Forward` for
`Run_Fixed`, `Run_Account`, `Visit`, `Geometry`, `Workload`, `Identity` and
`Describe`. The runner has no storage or network interface. It borrows a stable
admitted snapshot. Keep axes and parameter values independently owned and
deterministic, factories fresh and parallel-safe, and callback data confined
to the supplied history. The runner snapshots common financial and ranking
inputs before invoking caller code. No API can prevent a strategy reading
future information from its own global variables.

## Plan before training

Call [`Market.Validation.Intraday.Windows.Generate`](api:Market.Validation.Intraday.Windows.Generate) with the configuration
from [`Market.Validation.Windows`](api:Market.Validation.Windows) and a fold ceiling. First and Last are
inclusive **release numbers**. Adjacent releases with the same `Day` form
one represented session even across a break or UTC midnight. Count clipped
first and last groups as sessions, including scheduled days without bars.
A date absent from the schedule does not count. No exchange calendar is inferred.

Training starts at `First` of each fold and evaluates from `Bounds.Training_First`
through `Training_Last`, respecting the original source warm-up inside the
training range. Never import earlier observations into a rolling window.
After Gap groups, evaluate `Holdout_First` through `Holdout_Last`. Only
explicit warm-up from `Replay_First` may use the preceding groups (including
gap or training history). No orders or financial returns during warm-up.
Reject insufficient history, no training evaluation, and a last training
publication after the first testing label; equality is legal.

Fixed holdout stops after one split. Otherwise advance Step groups, at least
Testing, leaving any skipped tests unscored. Rolling moves both training
edges. Expanding keeps the initial edge. Reject a short final test, Drop it,
or Include its nonempty remainder. An empty plan is invalid. All chronology,
per-fold limits, cumulative charges and potential worker capacity are checked
before dispatch. Planning scans the selected clock once and uses a session
index: O(releases + folds) time and O(sessions + folds) space.

## Independent accounts and evidence

Each chronological fold trains a fresh grid, ranks eligible candidates on
training alone, then executes the winner once with reset cash, positions,
marks, pending targets, costs, strategy and metrics. An empty ranking skips
testing, not later folds. Exceptions abort the result. A past test can enter
later training only through the new chronology. Repeatedly tuning on these
results turns the tests into research data, not independent confirmation.

Use `Visit` with the one-based ordinal to borrow a report. `Compare` gives
counts and paired differences. `Geometry` avoids a ranking copy. `Describe`
uses only completed summaries. Each evaluated fold has equal weight; profit
means positive exact net profit. Ratios are fractions. Degradation subtracts
testing return from selected training return without normalizing durations.
Drawdowns are maxima of individual tests on each clock. No coverage means
absent metrics. Frequencies sort by canonical parameter digest. Count changes
only between adjacent evaluated folds. Changes may reflect noisy selection,
not a market regime. Never compound these separately funded returns or
interpret them as a single portfolio Sharpe ratio or CAGR.
To see how far winners move between folds and how their neighbors performed, use
[intraday parameter stability](intraday-parameter-stability.md).

Length-framed SHA-256 domains `market-validation-minute-plan-v1` (geometry,
policy and resolved coordinates), `market-validation-minute-fold-v1` (ordinal,
coordinates, selection v2, local replay IDs and test execution ID or absence)
and `market-validation-minute-walk-v1` (full admitted digest, plan and ordered
fold IDs) separate schedule, local and complete evidence. Only the complete
identity includes unused source data. Fold `Validation_ID` differs from the
single holdout ID. Timing, workers and spare capacity are not financial inputs.

For N raw rows charge N+1 evaluations and retained records per fold, even
for exclusions or no winner. Charge series count times the sum of max(1,N)
times training releases and one testing replay including warm-up. Missing
slots count. `Per_Fold` and parallel workspace are independent ceilings.
Only one fold has temporary sweep and portfolio state; retained rankings
scale with folds times raw rows, not trace length. Large grids may exhaust
memory well before the workload ceiling. Expanding retrains on increasing
history, potentially quadratic in folds. Analysis sorts in O(folds log folds).

## Compiled example

Run `make test-external-minute-walk`. A share bought at the third opening
and sold at the fifth earns the session change. Rolling drops early gains
and switches to cash twice; expanding retains those gains and keeps buying.
Both start each test with $100. Neither outcome predicts future profitability.

```ada
--  SPDX-License-Identifier: Apache-2.0
--  Synthetic intraday walk-forward validation. No external data required.
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Validation.Intraday.Holdouts.Walk_Forward;
with Market.Validation.Intraday.Windows;
with Market.Validation.Windows;
with Market.Replay.Intraday;
with Market.Collection.Intraday;
with Market.Optimization.Intraday_Sweeps;
with Market.Optimization.Intraday_Analysis;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Strategies.Intraday;
with Market.Storage;
with Market.Bars;

procedure Example_Minute_Walk is
   package M renames Market.Replay.Intraday;
   package C renames Market.Collection.Intraday;
   package O renames Market.Optimization;
   package P renames Market.Backtest.Intraday.Portfolios;
   package Money renames Market.Backtest.Money;
   package S renames Market.Strategies;
   package V renames Market.Validation.Intraday;
   use Market.Validation.Windows, O.Intraday_Analysis;
   use type Market.Replay.Phase, Money.Amount;
   Changes : array (1 .. 6) of Integer := [6, 2, -5, 1, 3, -2];
   function Date (D : Positive) return String is ("2024-01-0" & D'Image (2 .. 2));
   function Stamp (D, I : Positive) return Market.Collection.Timestamp is
     (Date (D) & "T14:" & I'Image (2 .. 3) & ":00Z");
   function Key (Name : String) return Market.Storage.Series is
     (Market.Bars.Synthetic, To_Unbounded_String (Name), Market.Bars.Synthetic_Feed,
      Market.Bars.Raw, To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"),
      To_Unbounded_String (Date (1)));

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
               Price : constant Market.Bars.Price := Market.Bars.Price (10 + (if I = 34 then Changes (D) else 0));
            begin
               Visit (Series, Market.Bars.Create ("A", Stamp (D, I), Price, Price, Price, Price,
                      1.0, Series.Provider, Series.Feed, Series.Adjustment));
               Sent := Sent + 1;
               exit when Sent = Limit;
            end;
         end if;
      end loop;
   end Read;

   function Fixture return M.Snapshot is
      Spans : C.Interval_Lists.Vector;
   begin
      for D in Changes'Range loop
         Spans.Append (C.Interval'(Date (D), Stamp (D, 30), Stamp (D, 35)));
      end loop;
      return Input : M.Snapshot do
         M.Admit (Input, (Stamp (1, 30), Stamp (1, 30), Stamp (6, 34), 0, Stamp (6, 35), Market.Replay.Allow_Missing),
                  C.Create ("walk", "UTC", Date (1), Date (6), Spans), [Key ("A")], Read'Access);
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
   package Walk is new Validation.Walk_Forward;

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
      if Self.Active and Clock.Stage = Market.Replay.Evaluation and Minute in "30" | "32" then
         S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), (if Minute = "30" then 1.0 else 0.0));
      end if;
   end On_Release;
   function Create (Item : Positive; Finance : P.Configuration) return S.Intraday.Strategy'Class is
   begin
      return R : Rule do
         R.Active := Item = 1;
      end return;
   end Create;
   Source : constant Sweep.Provenance :=
     (To_Unbounded_String ("round-trip"), To_Unbounded_String ("1"), To_Unbounded_String ("all"));
   Config : constant P.Configuration :=
     (100 * Money.Scale, 10.0, (0, 0), 0, P.Cash_Constrained_Next_Eligible_Minute_Open);
   Goals : constant Objectives := [(Final_Equity, Maximize)];
   Input : constant M.Snapshot := Fixture;
   procedure Print (Evidence : Validation.Report) is
   begin
      if Evidence.Result.Eligible then
         Put_Line (Evidence.Result.Winner.Ordinal'Image & " " & Money.Image (Evidence.Result.Testing.Report.Final.Equity));
      else
         Put_Line ("No eligible candidate");
      end if;
   end Print;
begin
   for Kind in Rolling .. Expanding loop
      declare
         R : constant Walk.Result := Walk.Run_Fixed
           (Input, (Kind, 1, 30, 2, 1, 1, 0, 0, Reject), 2, Source, Config, 250,
            [others => <>], Goals, Create'Access);
         Stats : constant Walk.Summary := Walk.Describe (R);
      begin
         Put_Line (Kind'Image & " evaluated" & Stats.Evaluated'Image);
         for I in 1 .. Walk.Count (R) loop
            Walk.Visit (R, I, Print'Access);
         end loop;
      end;
   end loop;
end Example_Minute_Walk;
```

```text
ROLLING evaluated 4
 1 95.00000000
 2 100.00000000
 2 100.00000000
 1 98.00000000
EXPANDING evaluated 4
 1 95.00000000
 1 101.00000000
 1 103.00000000
 1 98.00000000
```
