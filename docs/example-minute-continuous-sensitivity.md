# Continuous intraday cost sensitivity example

Run `make demo-validation-minute-continuous-sensitivity` from the repository
root. It compiles this example outside the repository through
`market_validation.gpr` and compares the printed lines with the checked expected
output. This invented two-fold minute replay trains once at the zero-cost
baseline, the second scenario. The frozen winner then trades under a $1 fixed
fee and under 100 bps adverse slippage. Both expensive scenarios find the first
$10 purchase of ten shares unaffordable at $101. They record six cash deferrals,
no fills and no boundary cancellations, and end with the original $100. The
baseline ends at $121. Ten factory calls cover four training candidates, two
baseline lifecycles and four stressed lifecycles. See the
[continuous intraday cost sensitivity guide](intraday-continuous-cost-sensitivity.md).

```ada
--  SPDX-License-Identifier: Apache-2.0
--  Continuous intraday cost sensitivity with frozen training selections. Synthetic data only.
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Validation.Sensitivity.Scenarios;
with Market.Validation.Intraday.Holdouts.Continuous.Sensitivity.Analysis;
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

procedure Example_Minute_Continuous_Sensitivity is
   package M renames Market.Replay.Intraday;
   package C renames Market.Collection.Intraday;
   package O renames Market.Optimization;
   package P renames Market.Backtest.Intraday.Portfolios;
   package Money renames Market.Backtest.Money;
   package S renames Market.Strategies;
   package V renames Market.Validation.Intraday;
   use Market.Validation.Windows, O.Intraday_Analysis;
   use type Market.Replay.Phase, Money.Amount;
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

   function Fixture return M.Snapshot is
      Spans : C.Interval_Lists.Vector;
   begin
      for D in 1 .. 3 loop
         Spans.Append (C.Interval'(Date (D), Stamp (D, 30), Stamp (D, 35)));
      end loop;
      return Input : M.Snapshot do
         M.Admit (Input, (Stamp (1, 30), Stamp (1, 30), Stamp (3, 34), 0, Stamp (3, 35), Market.Replay.Allow_Missing),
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
   package Study is new Cost.Analysis;
   package SC renames Market.Validation.Sensitivity.Scenarios;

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
   --  Finance carries the costs of the scenario actually being executed.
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
   Input : constant M.Snapshot := Fixture;
   Split : constant Configuration := (Rolling, 1, 15, 1, 1, 1, 0, 0, Reject);
   --  Explicit order; the zero-cost baseline is second.
   Costs : constant SC.Scenario_Set := SC.Create_Set
     ([SC.Create (((Money.Scale, 0), 0), Label => "fixed $1"),
       SC.Create (((0, 0), 0), Label => "zero (baseline)"),
       SC.Create (((0, 0), 100), Label => "100 bps slippage")], Baseline => 2, Limit => 3);
   E : constant Cost.Experiment := Cost.Run_Fixed
     (Input, Split, 2, Source, Config, 250, [others => <>], Goals, Costs, Create'Access);
   D : constant Study.Description := Study.Describe (E);
begin
   for I in 1 .. Cost.Count (E) loop
      declare
         X : constant Cost.Outcome := Cost.At_Ordinal (E, I);
      begin
         Put_Line (SC.Label_Of (X.Definition) & ": equity " & Money.Image (X.Observed.Final_Equity) &
                   ", buys" & X.Observed.Buys'Image & ", deferrals" & X.Observed.Cash_Deferrals'Image &
                   ", cancelled" & X.Observed.Cancellations'Image & ", change " &
                   Money.Image (Money.Amount (X.Change.Final_Equity)));
      end;
   end loop;
   for F in 1 .. Cost.Folds (E) loop
      declare
         C : constant Cost.Fold_Comparison := Cost.Compare_Fold (E, 1, F);
      begin
         Put_Line ("Fold" & F'Image & " frozen winner" & C.Candidate'Image & ", fixed-fee profit change " &
                   Money.Image (Money.Amount (C.Profit)));
      end;
   end loop;
   Put_Line ("Best" & D.Best'Image & ", worst" & D.Worst'Image & ", factory calls" & Cost.Factory_Calls (E)'Image);
end Example_Minute_Continuous_Sensitivity;
```

Expected output:

```text
fixed $1: equity 100.00000000, buys 0, deferrals 6, cancelled 0, change -21.00000000
zero (baseline): equity 121.00000000, buys 1, deferrals 0, cancelled 1, change 0.00000000
100 bps slippage: equity 100.00000000, buys 0, deferrals 6, cancelled 0, change -21.00000000
Fold 1 frozen winner 1, fixed-fee profit change -10.00000000
Fold 2 frozen winner 1, fixed-fee profit change -11.00000000
Best 2, worst 1, factory calls 10
```
