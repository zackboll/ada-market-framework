# Chronological intraday holdout

Import `market_validation.gpr`. Instantiate [`Market.Validation.Intraday.Holdouts`](api:Market.Validation.Intraday.Holdouts)
with an existing [minute sweep](intraday-optimization.md). Use `Run_Fixed`
for share targets or `Run_Account` for a strategy that also reads the
[account](intraday-account-feedback.md). Both return the same report shape.
There is no collector, CLI, HTTP endpoint or order submission here.

## Specify the split before looking at results

`Plan` counts consecutive distinct session days from the first scheduled
release. A break within a day does not add a session; an empty scheduled
day still counts. Sessions mean the portion admitted, not an assurance of
complete exchange coverage. A Friday and the next Monday can be adjacent.
The returned coordinates are inclusive, one-based source release numbers:

- Copy releases 1 through `Training_Last`. Use the source phase up to
  `Training_First`, the first evaluation. At least one evaluation must fit.
- Skip the gap from `Training_Last + 1` through `Holdout_First - 1`.
  No performance from these releases enters either evaluation.
- Optionally rebuild strategy state on the requested whole sessions ending
  just before `Holdout_First`. This suffix starts at `Replay_First` and can
  include gap and training days. Set warm-up to zero for a strict embargo.
  Do not publish targets during warm-up.
- Evaluate `Holdout_First` through `Holdout_Last`. Later data is not run.
  A missing session boundary, insufficient warm-up, or training availability
  after the first held-out opening raises `Market.Validation.Invalid_Plan`.

A session crossing UTC midnight retains its opening day. Availability
exactly at the first held-out opening is admissible, one second later is not.
All times are UTC. An opening tied with publication precedes the decision.
A historical snapshot cannot establish when a vendor revised its prices.
Do not give callbacks outside data, shared mutable state or access to the
full snapshot. Use self-contained parameter values with ordinary copy
semantics, stable canonical encodings and deterministic thread-safe factories.
Both entry points copy the financial terms, provenance, execution policy,
budgets, filters and ordered objectives before the first grid callback.
Keep the axes and replay stable throughout. The API isolates replay data,
not arbitrary Ada code.

## Selection, costs and evidence

The training slice alone goes to the sweep. Workers join before
[analysis](intraday-optimization-analysis.md) filters and lexicographically
ranks the detached summaries, with ordinal as the last tie-break. Read
`Ranking` for every metric and rejection, including absent required values.
If `Result.Eligible` is false there is no winner and no holdout factory call.
Otherwise `Winner.Settings` is the original typed row, not a reconstruction.
One new strategy and portfolio start with the same cash and terms, no
positions, pending targets or accrued fees. `Testing` retains the financial
summary, both performance clocks and trace digest, not the ledger. Reports
outlive the source. Callback or accounting failure returns no partial report.

Reserve raw grid size plus one for each of `Evaluations` and `Retained_Rows`.
The latter counts one fold plus all training rows, not caller-defined bytes.
Charge at least one training slice even for an empty grid. Otherwise charge each raw row for the
training releases times instruments and add one holdout replay including
warm-up, even if no row wins. Compare by division before multiplying.
Exceeding any ceiling raises `Market.Validation.Limit_Exceeded` before
factory dispatch. Parallel capacity limits simultaneous training workspace
separately. The caller runs the single holdout. Changing spare capacity or
worker count does not change the selection.

IDs use length-framed SHA-256. `Selection_ID` uses the
`market-validation-minute-selection-v2` domain. It binds the training
replay, definition, result (including exact training charge), annualization
frequency, effective filters and ordered objectives. After the raw count,
each row contributes its ordinal, its execution flag and, for all 30 metrics in
declaration order, rejection, missing-filter and missing-objective flags
and a tagged value. Absence is explicit. Money and counts retain exact
integers. Ratios use sign, radix, exponent and every machine significand
digit, normalizing signed zero. The ranked count and eligible ordinals
finish the evidence. A changed diagnostic can therefore change this ID
even if the winner and financial trace are identical. This also changes
`Validation_ID` relative to selection v1. The unchanged test ID binds
configuration, test slice and financial trace. `Validation_ID` binds selection,
full source digest (including unused suffix), all five boundaries and test ID
or explicit absence. Keep the returned evidence unedited. Different slice
and admission encodings are intentional. Do not reuse a holdout to tune
parameters. For repeated splits use [intraday walk-forward](intraday-walk-forward.md).

## Compare the independent runs

`Compare (R)` reads only the detached report. It returns raw, completed,
excluded and eligible counts and both slice digests, including the planned
holdout when nobody qualifies. Completed includes executed rows that failed
filters. When `Available` is false the financial fields are absent. A test
that completes without trading is available; a callback failure propagates
without trying another row.

Use `Training_Profit`, `Testing_Profit` and `Profit_Difference` in exact
10^-8 USD units. The difference widens before subtraction. `Returns`,
`Release_Drawdown` and `Session_Drawdown` each give training and testing
fractions and their difference (training minus testing). A positive return
difference means degradation; a positive drawdown difference means a
smaller loss in testing. Each path starts at its own initial capital.
Never concatenate the curves.

## Compiled example

Run `make test-examples` or `make test-external-validation-minute`. On
invented prices the two ten-share candidates tie at $139 in training.
One rather than two cash deferrals selects ordinal 6. Starting again with
$100, buying ten at $9 and paying $1 leaves $9 cash. A final $8 mark
means $89 equity. The $39 training profit versus a loss of $11 gives a
$50 difference and 0.50 return degradation. At $12 the test earns $29,
so the differences are $10 and 0.10. At $8 three shares would have left
$96, but that hindsight calculation never influences the frozen choice.

```ada
--  SPDX-License-Identifier: Apache-2.0

--  Run example_minute_validation without arguments. Synthetic training and
--  one fresh holdout (docs/intraday-validation.md). Exit 0 on success;
--  errors propagate. No market data, network or storage required.
with Market.Validation.Intraday.Holdouts;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Bars;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Collection.Intraday;
with Market.Optimization.Intraday_Analysis;
with Market.Optimization.Intraday_Sweeps;
with Market.Replay.Intraday;
with Market.Storage;
with Market.Strategies.Intraday;

procedure Example_Minute_Validation is
   Day : constant String := "2024-01-02";
   function Stamp (Minute : Positive) return Market.Collection.Timestamp is
     (Day & "T14:" & Minute'Image (2 .. 3) & ":00Z");
   Later : constant String := "2024-01-04";
   function Future (Minute : Positive) return Market.Collection.Timestamp is
     (Later & Stamp (Minute) (11 .. 20));
   function Key (Name : String) return Market.Storage.Series is
     (Market.Bars.Synthetic, To_Unbounded_String (Name), Market.Bars.Synthetic_Feed,
      Market.Bars.Raw, To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"),
      To_Unbounded_String (Day));

   procedure Read
     (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar))
   is
      --  Zero marks a gap in this fixture only; never send it as a bar.
      type Prices is array (29 .. 35) of Market.Bars.Price;
      Opens : constant Prices := [10.0, 10.0, 1.0, 11.0, 0.0, 10.0, 9.0];
      Closes : constant Prices := [10.0, 10.0, 10.0, 11.0, 0.0, 12.0, 13.0];
      use Market.Bars;
      Sent : Natural := 0;
   begin
      if First (1 .. 10) = Later then
         for I in 29 .. 35 loop
            if Future (I) >= First and then Future (I) <= Last then
               Visit (Series, Market.Bars.Create ("A", Future (I), 9.0, 9.0, 8.0, 8.0,
                      1.0, Series.Provider, Series.Feed, Series.Adjustment));
               Sent := Sent + 1;
               exit when Sent = Limit;
            end if;
         end loop;
         return;
      end if;
      for I in Opens'Range loop
         if Opens (I) /= 0.0 and then Stamp (I) >= First and then Stamp (I) <= Last then
            declare
               P : constant Market.Bars.Price := Opens (I);
            begin
               Visit (Series, Market.Bars.Create (To_String (Series.Symbol), Stamp (I),
                      P, Price'Max (P, Closes (I)), Price'Min (P, Closes (I)), Closes (I),
                      1.0, Series.Provider, Series.Feed, Series.Adjustment));
               Sent := Sent + 1;
               exit when Sent = Limit;
            end;
         end if;
      end loop;
   end Read;

   type Choice is record
      Shares, Signal : Positive;
   end record;
   type Sizes is array (Integer range <>) of Positive;
   function Shape (Values : Sizes) return Market.Optimization.Extents is ([Values'Length, 2]);
   function Field (Values : Sizes; Axis : Positive; Index : Natural) return String is
     (if Index = 0 then (if Axis = 1 then "shares" else "signal")
      elsif Axis = 1 then Values (Values'First + Index - 1)'Image else Index'Image);
   function Build (Values : Sizes; Indices : Market.Optimization.Coordinates) return Choice is
     (Values (Values'First + Indices (1) - 1), Indices (2));
   function Encode (Item : Choice) return String is (Item.Shares'Image & Item.Signal'Image);
   function Admit (Item : Choice; Settings : Market.Backtest.Intraday.Portfolios.Configuration)
                   return Boolean is (Item /= (3, 2));
   package Sweep is new Market.Optimization.Intraday_Sweeps
     (Choice, Sizes, Shape, Field, Build, Encode, Admit);
   package Validation is new Market.Validation.Intraday.Holdouts (Sweep);

   type Rule is limited new Market.Strategies.Intraday.Strategy with record
      Pick : Choice;
   end record;
   overriding procedure Start (Self : in out Rule) is null;
   overriding procedure On_Release
     (Self : in out Rule; Batch : Market.Replay.Intraday.Batch;
      Decisions : in out Market.Strategies.Intraday.Decision_Set);
   overriding procedure Finish (Self : in out Rule; Outcome : Market.Strategies.Run_Outcome) is null;
   overriding procedure On_Release
     (Self : in out Rule; Batch : Market.Replay.Intraday.Batch;
      Decisions : in out Market.Strategies.Intraday.Decision_Set) is
   begin
      if Market.Replay.Intraday.Information (Batch).Sequence = Self.Pick.Signal + 1 then
         Market.Strategies.Intraday.Set_Target
           (Decisions, 1, Market.Replay.Intraday.Key_At (Batch, 1), Market.Strategies.Quantity (Self.Pick.Shares));
      end if;
   end On_Release;

   package A renames Market.Optimization.Intraday_Analysis;
   package P renames Market.Backtest.Intraday.Portfolios;
   package Money renames Market.Backtest.Money;
   package C renames Market.Collection.Intraday;
   function Create (Item : Choice; Finance : P.Configuration) return Market.Strategies.Intraday.Strategy'Class is
   begin
      return R : Rule do
         R.Pick := Item;
      end return;
   end Create;
   Spans : C.Interval_Lists.Vector;
   Input : Market.Replay.Intraday.Snapshot;
begin
   Spans.Append (C.Interval'(Day, Stamp (29), Stamp (36)));
   Spans.Append (C.Interval'(Later, Future (29), Future (36)));
   Market.Replay.Intraday.Admit
     (Input, (Stamp (29), Stamp (30), Future (35), 0, Future (36), Market.Replay.Allow_Missing),
      C.Create ("demo", "UTC", Day, Later, Spans), [Key ("A")], Read'Access);
   declare
      R : constant Validation.Report := Validation.Run_Fixed
        (Input, (Training => 1, Gap => 0, Warm_Up => 0, Holdout => 1), [3, 6, 10],
         (To_Unbounded_String ("once"), To_Unbounded_String ("1"), To_Unbounded_String ("omit-3-2")),
         (Money.Parse ("100"), 10.0, (Money.Parse ("1"), 0), 0, P.Cash_Constrained_Next_Eligible_Minute_Open),
         250, [others => <>], [(A.Final_Equity, A.Maximize), (A.Cash_Deferrals, A.Minimize)],
         Create'Access, (7, 7, 49), Market.Optimization.Parallel (2));
      Pair : constant Validation.Comparison := Validation.Compare (R);
   begin
      if Pair.Available then
         Put_Line ("Training ordinal" & R.Result.Winner.Ordinal'Image);
         Put_Line ("Eligible candidates" & Pair.Eligible'Image);
         Put_Line ("Holdout equity " & Money.Image (R.Result.Testing.Report.Final.Equity));
      else
         Put_Line ("No eligible training row");
      end if;
   end;
end Example_Minute_Validation;
```

```text
Training ordinal 6
Eligible candidates 5
Holdout equity 89.00000000
```
