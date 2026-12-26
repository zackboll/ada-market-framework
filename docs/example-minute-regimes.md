# Intraday regime attribution example

Run `make demo-validation-minute-regimes` for this complete synthetic
example. With two held-out days and just one earlier reference close,
neither session has the three prior closes needed for two returns.
[Intraday regime attribution](intraday-market-regimes.md) keeps both in
Unknown. The second fold starts at $110 rather than receiving another
$100. Together the two contributions are $21, or 2,100,000,000 quanta.

```ada
--  SPDX-License-Identifier: Apache-2.0
--  Run without arguments for the synthetic intraday regime example.
--  Success prints reconciled contributions; an exception means failure.
--  See the intraday market regimes guide for cutoffs and limitations.
with Market.Validation.Intraday.Regimes.Analysis;
with Market.Validation.Regimes;
with Market.Validation.Intraday.Holdouts.Continuous.Attribution;
with Ada.Numerics.Big_Numbers.Big_Integers;
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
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

procedure Example_Minute_Regimes is
   package M renames Market.Replay.Intraday;
   package C renames Market.Collection.Intraday;
   package O renames Market.Optimization;
   package P renames Market.Backtest.Intraday.Portfolios;
   package Money renames Market.Backtest.Money;
   package S renames Market.Strategies;
   package V renames Market.Validation.Intraday;
   use Market.Validation.Windows, O.Intraday_Analysis;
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
      if Self.Active and Market.Replay."=" (Clock.Stage, Market.Replay.Evaluation) and Minute in "30" | "34" then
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
     (Market.Backtest.Money."*" (100, Money.Scale), 10.0, (0, 0), 0, P.Cash_Constrained_Next_Eligible_Minute_Open);
   Goals : constant Objectives := [(Final_Equity, Maximize)];
   Split : constant Configuration := (Rolling, 1, 15, 1, 1, 1, 0, 0, Reject);
   package Attribution is new Live.Attribution;
   Input : aliased constant M.Snapshot := Fixture (1, 1);
   Run : constant Live.Result := Live.Run_Fixed
     (Input, Split, 2, Source, Config, 250, [others => <>], Goals, Create'Access);
   --  The two held-out sessions have only one and two prior closes.
   --  Both are Unknown: a two-return volatility needs three closes.
   Clock : constant Market.Validation.Intraday.Regimes.Timeline :=
     Market.Validation.Intraday.Regimes.Classify
       (Input'Access, Slot => 1, First => 6, Last => 15,
        Endpoints => Market.Validation.Intraday.Regimes.Last_Represented,
        Rules => (Trend => 1, Trend_Bps => 100, Window => 2, Volatility_Bps => 500, Periods => 1),
        Limits => (Source => 15, Sessions => 3, Lookback => 3, Rows => 2, Transitions => 49));
   Result : constant Market.Validation.Intraday.Regimes.Analysis.Report :=
     Attribution.Attribute (Run, Clock, (Source => 15, Evaluation => 2, Buckets => 7, Episodes => 2));
begin
   for Row of Result.Periods loop
      Put_Line (Row.Clock.Opening.Day & " " & Row.Clock.Label'Image & " " &
                Money.Image (Row.Strategy.Before) & " -> " & Money.Image (Row.Strategy.After));
   end loop;
   Put_Line ("Unknown profit in USD quanta:" & Ada.Numerics.Big_Numbers.Big_Integers.To_String
             (Result.By_Label (Market.Validation.Regimes.Unknown).Profit));
end Example_Minute_Regimes;
```

Expected output:

```text
2024-01-02 UNKNOWN 100.00000000 -> 110.00000000
2024-01-03 UNKNOWN 110.00000000 -> 121.00000000
Unknown profit in USD quanta: 2100000000
```
