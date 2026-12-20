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
