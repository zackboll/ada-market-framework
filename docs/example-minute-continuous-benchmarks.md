# Continuous intraday passive benchmark example

Run `make demo-validation-minute-benchmarks` from the repository root. It
compiles this example outside the repository through `market_validation.gpr`
and compares the printed lines with the checked expected output. This invented
two-fold minute replay first runs a continuous validation: the winner requests
ten shares of A at the first minute-30 release, buys them at $10 at the
minute-32 opening (the first one after that request is published) and ends at
$121. A closes at $11 on days 1 and 2 and at $12.10 on day 3. The example then compares that completed
validation, without rerunning it, with two passive investments chosen in
advance: cash, which stays at $100, and buy-and-hold of five shares, which
ends at $110.50. The passive replay evaluates the same held-out minutes after
one day of warm-up, and its one passive portfolio is funded once across both
folds. Fold rows show carried passive exits ($105, then $110.50) and exact
excess profit per fold.

The last comparison borrows the completed $0.10 fixed-fee scenario of a cost
sensitivity experiment. The passive investment pays that same $0.10
commission, ending at $110.40. That scenario's strategy cannot afford its
ten-share purchase, so it stays at $100 and trails the passive investment by
$10.40. See the
[continuous intraday passive benchmark guide](intraday-continuous-benchmarks.md).

```ada
--  SPDX-License-Identifier: Apache-2.0
--  Continuous intraday validation compared with cash, buy-and-hold and a
--  cost scenario's matching passive investment. Synthetic data only.
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Validation.Sensitivity.Scenarios;
with Market.Validation.Intraday.Holdouts.Continuous.Sensitivity;
with Market.Validation.Intraday.Holdouts.Continuous.Benchmarks;
with Market.Validation.Windows;
with Market.Replay.Intraday;
with Market.Collection.Intraday;
with Market.Optimization.Intraday_Sweeps;
with Market.Optimization.Intraday_Analysis;
with Market.Backtest.Intraday.Benchmarks;
with Market.Backtest.Intraday.Performance.Relative;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Strategies.Intraday;
with Market.Storage;
with Market.Bars;

procedure Example_Minute_Continuous_Benchmarks is
   package M renames Market.Replay.Intraday;
   package C renames Market.Collection.Intraday;
   package O renames Market.Optimization;
   package P renames Market.Backtest.Intraday.Portfolios;
   package B renames Market.Backtest.Intraday.Benchmarks;
   package R renames Market.Backtest.Intraday.Performance.Relative;
   package Money renames Market.Backtest.Money;
   package S renames Market.Strategies;
   package V renames Market.Validation.Intraday;
   package SC renames Market.Validation.Sensitivity.Scenarios;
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

   procedure Show (Name : String; X : Bench.Comparison) is
      W : constant R.Comparison := Bench.Summary_Of (X);
   begin
      Put_Line (Name & ": active " & Money.Image (W.Strategy.Ending_Equity) & ", passive " &
                Money.Image (W.Benchmark.Ending_Equity) & ", excess " & Money.Image (W.Excess_Profit) &
                ", passive buys" & Bench.Execution (X).Account.Buys'Image);
      for F in 1 .. Bench.Count (X) loop
         declare
            Row : constant Bench.Fold_Report := Bench.Fold_At (X, F);
         begin
            Put_Line ("  fold" & F'Image & " evaluations" & Row.First_Evaluation'Image & " .." &
                      Row.Last_Evaluation'Image & ", passive exit " & Money.Image (Row.Passive.Exit_Equity) &
                      ", excess profit " & Money.Image (Money.Amount (Row.Excess_Profit)));
         end;
      end loop;
   end Show;
begin
   Show ("Cash", Bench.Compare (Run, Passive_Input'Access, (Mode => B.Cash), Config, 250));
   Show ("Buy and hold 5 A", Bench.Compare (Run, Passive_Input'Access, (B.Fixed_Shares, Key ("A"), 5.0), Config, 250));
   --  A cost scenario's own settings price both sides; nothing is rerun.
   declare
      Costs : constant SC.Scenario_Set := SC.Create_Set
        ([SC.Create (((0, 0), 0), Label => "zero"), SC.Create (((Money.Scale / 10, 0), 0), Label => "fixed $0.10")],
         Baseline => 1, Limit => 2);
      E : constant Cost.Experiment := Cost.Run_Fixed
        (Input, Split, 2, Source, Config, 250, [others => <>], Goals, Costs, Create'Access);
      Settings : constant P.Configuration := Cost.At_Ordinal (E, 2).Settings;
      procedure Compare (Scenario : Live.Result) is
      begin
         Show ("Fixed $0.10 vs buy and hold 5 A",
               Bench.Compare (Scenario, Passive_Input'Access, (B.Fixed_Shares, Key ("A"), 5.0), Settings, 250));
      end Compare;
   begin
      Cost.Visit (E, 2, Compare'Access);
   end;
end Example_Minute_Continuous_Benchmarks;
```

Expected output:

```text
Cash: active 121.00000000, passive 100.00000000, excess 21.00000000, passive buys 0
  fold 1 evaluations 1 .. 5, passive exit 100.00000000, excess profit 10.00000000
  fold 2 evaluations 6 .. 10, passive exit 100.00000000, excess profit 11.00000000
Buy and hold 5 A: active 121.00000000, passive 110.50000000, excess 10.50000000, passive buys 1
  fold 1 evaluations 1 .. 5, passive exit 105.00000000, excess profit 5.00000000
  fold 2 evaluations 6 .. 10, passive exit 110.50000000, excess profit 5.50000000
Fixed $0.10 vs buy and hold 5 A: active 100.00000000, passive 110.40000000, excess -10.40000000, passive buys 1
  fold 1 evaluations 1 .. 5, passive exit 104.90000000, excess profit -4.90000000
  fold 2 evaluations 6 .. 10, passive exit 110.40000000, excess profit -5.50000000
```
