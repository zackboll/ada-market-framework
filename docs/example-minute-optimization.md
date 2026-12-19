# Minute optimization example

Run `make demo-optimization-minute`. This [sweep](intraday-optimization.md)
uses synthetic [`Market.Bars.Bar`](api:Market.Bars.Bar) values. Columns are
ordinal, shares, signal, cash deferrals and ending USD. The four-worker
run must match the sequential identity before the final digest is printed.

```ada
--  SPDX-License-Identifier: Apache-2.0

--  Run example_minute_optimization without arguments (docs/intraday-optimization.md).
--  Invented prices only. Exit 0 on success; errors propagate.
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Bars;
with Market.Optimization.Intraday_Sweeps;
with Market.Backtest.Intraday.Performance.Relative;
with Market.Collection.Intraday;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Replay.Intraday;
with Market.Storage;
with Market.Strategies.Intraday;

procedure Example_Minute_Optimization is
   Day : constant String := "2024-01-02";
   function Stamp (Minute : Positive) return Market.Collection.Timestamp is
     (Day & "T14:" & Minute'Image (2 .. 3) & ":00Z");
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
   function Shape (Values : Sizes) return Market.Optimization.Extents is
     ([4 => Values'Length, 5 => 2]);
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

   package O renames Market.Optimization;
   type Rule is limited new Market.Strategies.Intraday.Strategy with record
      Pick : Choice;
   end record;
   overriding procedure Start (Self : in out Rule);
   overriding procedure On_Release
     (Self : in out Rule; Batch : Market.Replay.Intraday.Batch;
      Decisions : in out Market.Strategies.Intraday.Decision_Set);
   overriding procedure Finish (Self : in out Rule; Outcome : Market.Strategies.Run_Outcome);
   overriding procedure Start (Self : in out Rule) is
   begin
      null;
   end Start;
   overriding procedure On_Release
     (Self : in out Rule; Batch : Market.Replay.Intraday.Batch;
      Decisions : in out Market.Strategies.Intraday.Decision_Set) is
   begin
      if Market.Replay.Intraday.Information (Batch).Sequence = Self.Pick.Signal + 1 then
         Market.Strategies.Intraday.Set_Target
           (Decisions, 1, Market.Replay.Intraday.Key_At (Batch, 1), Market.Strategies.Quantity (Self.Pick.Shares));
      end if;
   end On_Release;
   overriding procedure Finish (Self : in out Rule; Outcome : Market.Strategies.Run_Outcome) is
      use Market.Strategies;
   begin
      pragma Assert (Outcome = Completed);
   end Finish;

   function Run (Policy : O.Execution_Policy) return Sweep.Experiment is
      Spans : Market.Collection.Intraday.Interval_Lists.Vector;
      Input : aliased Market.Replay.Intraday.Snapshot;
      Values : constant Sizes (-2 .. 0) := [3, 6, 10];
      function Create (Item : Choice; Finance : Market.Backtest.Intraday.Portfolios.Configuration)
                       return Market.Strategies.Intraday.Strategy'Class is
      begin
         return R : Rule do
            R.Pick := Item;
         end return;
      end Create;
   begin
      Spans.Append (Market.Collection.Intraday.Interval'(Day, Stamp (29), Stamp (36)));
      Market.Replay.Intraday.Admit
        (Input, (Stamp (29), Stamp (30), Stamp (35), 0, Stamp (36), Market.Replay.Allow_Missing),
         Market.Collection.Intraday.Create ("demo", "UTC", Day, Day, Spans), [Key ("A")], Read'Access);
      return Sweep.Run_Fixed
        (Values, (To_Unbounded_String ("once"), To_Unbounded_String ("1"), To_Unbounded_String ("omit-3-2")),
         (6, 42), Input'Access,
         (Market.Backtest.Money.Parse ("100"), 10.0, (Market.Backtest.Money.Parse ("1"), 0), 0,
          Market.Backtest.Intraday.Portfolios.Cash_Constrained_Next_Eligible_Minute_Open),
         250, Create'Access, Execution => Policy, Capture => (True, 35));
   end Run;

   Reference : constant Sweep.Experiment := Run (O.Sequential);
   Result : constant Sweep.Experiment := Run (O.Parallel (4, 28));
   Pool : constant Sweep.Worker_Timings := Sweep.Worker_Statistics (Result);
   --  These two fixed six-point arrays are small. Use heap buffers for long histories.
   Left, Right : Market.Backtest.Intraday.Performance.Observations (1 .. 6);
begin
   --  Measurement defaults to off, but the native worker count is available.
   pragma Assert (Sweep.Worker_Statistics (Reference).Effective_Workers = 0);
   pragma Assert (Pool.Effective_Workers = 4 and Pool.Worker_Startup = 0.0 and Pool.Worker_Shutdown = 0.0);
   for N in 1 .. Sweep.Count (Result) loop
      declare
         Row : constant Sweep.Candidate := Sweep.Candidate_At (Result, N);
      begin
         Ada.Text_IO.Put (N'Image & Encode (Row.Settings));
         if Row.Result.Executed then
            Ada.Text_IO.Put_Line (Row.Result.Report.Cash_Deferrals'Image & " " &
              Market.Backtest.Money.Image (Row.Result.Report.Final.Equity));
         else
            Ada.Text_IO.Put_Line (" excluded");
         end if;
      end;
   end loop;
   for J in Left'Range loop
      Left (J) := Sweep.Mark_At (Result, 4, J);
      Right (J) := Sweep.Mark_At (Result, 3, J);
   end loop;
   declare
      Cash : constant Market.Backtest.Money.Amount := Sweep.Finance_Of (Result).Starting_Capital;
      Pair : constant Market.Backtest.Intraday.Performance.Relative.Result :=
        Market.Backtest.Intraday.Performance.Relative.Analyze (Cash, Cash, Left, Right, 250, 250, (6, 1, 7));
      Stats : constant Market.Backtest.Intraday.Performance.Relative.Comparison :=
        Market.Backtest.Intraday.Performance.Relative.Summary_Of (Pair);
      use Market.Backtest.Intraday.Performance;
      use type Ratio;
   begin
      pragma Assert (abs (Stats.Excess_Return - 0.06) < 1.0E-15);
      pragma Assert (abs (Stats.Terminal_Wealth.Value - 39.0 / 37.0) < 1.0E-15);
      pragma Assert (abs (Stats.Cumulative_Return.Value - 2.0 / 37.0) < 1.0E-15);
      Ada.Text_IO.Put_Line ("Excess profit " & Market.Backtest.Money.Image (Stats.Excess_Profit));
   end;
   pragma Assert (Sweep.Result_ID (Result) = Sweep.Result_ID (Reference));
   Ada.Text_IO.Put_Line (Sweep.Result_ID (Result));
end Example_Minute_Optimization;
```

```text
 1 3 1 0 105.00000000
 2 3 2 excluded
 3 6 1 0 111.00000000
 4 6 2 0 117.00000000
 5 10 1 2 139.00000000
 6 10 2 1 139.00000000
Excess profit 6.00000000
1750b733ff733b48fb05991c1aeaa7180bdcbe0a86a0f9d2d7e6e880bf9c8f03
```
