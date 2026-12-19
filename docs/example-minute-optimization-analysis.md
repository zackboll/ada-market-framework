# Minute optimization analysis example

Run `make demo-optimization-minute-analysis`. This program runs the
[intraday sweep](intraday-optimization.md) fixture of invented prices on
four native workers. It captures the completed summaries and then, as in the
[analysis guide](intraday-optimization-analysis.md), applies two inclusive
filters, ranks the eligible rows, calculates a Pareto frontier and inspects
the best row's grid neighbors. No strategy runs again after the sweep.

The filters allow at most one cash deferral and at most 10% loss on the
**release** clock. Row 5 fails the first filter. Release drawdown (every
evaluation) and session drawdown (day endpoints) are printed side by side:
row 3 loses 7% within the day but has zero session drawdown. The first
ranked row, 6, dominates the frontier against release drawdown. Its two
in-bounds neighbors are row 5, which fails a filter, and row 4, which is
$22 lower. The numbers describe this historical replay only.

```ada
--  SPDX-License-Identifier: Apache-2.0

--  Run example_minute_optimization_analysis without arguments
--  (docs/intraday-optimization-analysis.md). Invented prices only. Runs a
--  parallel minute sweep, then filters, ranks, builds a Pareto frontier and
--  inspects neighbors from the completed summaries without rerunning any
--  strategy. In-sample description only. Exit 0 on success; errors propagate.
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Bars;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Collection.Intraday;
with Market.Optimization.Intraday_Analysis.From_Sweeps;
with Market.Optimization.Intraday_Sweeps;
with Market.Replay.Intraday;
with Market.Storage;
with Market.Strategies.Intraday;

procedure Example_Minute_Optimization_Analysis is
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
   --  Analysis reads Outcome_At and metadata only; no callback above runs again.
   package Summaries is new Market.Optimization.Intraday_Analysis.From_Sweeps (Sweep);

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

   --  The experiment, replay and axes finalize when Captured returns; the
   --  owned summaries remain valid for analysis.
   function Captured return Market.Optimization.Intraday_Analysis.Summary_Set is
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
      declare
         Result : constant Sweep.Experiment := Sweep.Run_Fixed
           (Values, (To_Unbounded_String ("once"), To_Unbounded_String ("1"), To_Unbounded_String ("omit-3-2")),
            (6, 42), Input'Access,
            (Market.Backtest.Money.Parse ("100"), 10.0, (Market.Backtest.Money.Parse ("1"), 0), 0,
             Market.Backtest.Intraday.Portfolios.Cash_Constrained_Next_Eligible_Minute_Open),
            250, Create'Access, Execution => Market.Optimization.Parallel (4));
      begin
         return Summaries.Capture (Result);
      end;
   end Captured;

   package A renames Market.Optimization.Intraday_Analysis;
   use type A.Value_Kind, A.Ratio;
   Data : constant A.Summary_Set := Captured;

   function Dollars (Value : A.Metric_Value) return String is
     (Market.Backtest.Money.Image (Market.Backtest.Money.Amount (Value.Amount)));
   function Percent (Value : A.Metric_Value) return String is
     (if Value.Kind = A.Absent then "n/a"
      else Integer'Image (Integer (Value.Value * 100.0)) & "%");

   --  Inclusive rules: at most one cash deferral and at most 10% release drawdown.
   Rules : constant A.Filters :=
     [A.Cash_Deferrals => (A.Minimize, (A.Counter, 1)),
      A.Release_Maximum_Drawdown => (A.Minimize, (A.Approximate, 0.10)), others => <>];
   Item : constant A.Assessment := A.Evaluate (Data, Rules);
   Best : constant A.Selection :=
     A.Rank (Item, [(A.Final_Equity, A.Maximize), (A.Cash_Deferrals, A.Minimize)]);
   Front : constant A.Selection :=
     A.Pareto (Item, [(A.Final_Equity, A.Maximize), (A.Release_Maximum_Drawdown, A.Minimize)]);
begin
   Put_Line ("Experiment " & A.Origin (Item));
   for N in 1 .. Market.Optimization.Count (A.Grid_Of (Item)) loop
      declare
         Status : constant A.Decision := A.Status_At (Item, N);
         At_N : constant Market.Optimization.Coordinates := Market.Optimization.At_Ordinal (A.Grid_Of (Item), N);
      begin
         Put (N'Image & " shares" & A.Axis_Field (Item, 1, At_N (1)) & " signal" & A.Axis_Field (Item, 2, At_N (2)));
         if not Status.Executed then
            Put_Line (" excluded");
         else
            Put_Line (" equity " & Dollars (A.Value_At (Item, N, A.Final_Equity))
                      & " deferrals" & A.Value_At (Item, N, A.Cash_Deferrals).Number'Image
                      & " release drawdown" & Percent (A.Value_At (Item, N, A.Release_Maximum_Drawdown))
                      & " session drawdown" & Percent (A.Value_At (Item, N, A.Session_Maximum_Drawdown))
                      & (if A.Eligible (Status) then "" else " filtered"));
         end if;
      end;
   end loop;
   Put ("Top 2 by equity then deferrals:");
   for Position in 1 .. Natural'Min (2, A.Count (Best)) loop
      Put (A.Ordinal_At (Best, Position)'Image);
   end loop;
   New_Line;
   Put ("Frontier (equity vs release drawdown):");
   for Position in 1 .. A.Count (Front) loop
      Put (A.Ordinal_At (Front, Position)'Image);
   end loop;
   New_Line;
   declare
      Center : constant Positive := A.Ordinal_At (Best, 1);
      --  Threshold: the center's own equity, so Meeting counts neighbors at least as good.
      Local : constant A.Local_Statistics := A.Neighborhood
        (Item, Center, (A.Final_Equity, A.Maximize), A.Value_At (Item, Center, A.Final_Equity));
      Drop : constant Market.Backtest.Money.Amount := Market.Backtest.Money.Amount (Local.Maximum_Adverse.Amount);
   begin
      Put_Line ("Neighbors of" & Center'Image & ": potential" & Local.Potential'Image & " usable"
                & Local.Usable'Image & " worst drop " & Market.Backtest.Money.Image (Drop)
                & " at least as good" & Local.Meeting'Image);
   end;
   Put_Line ("Historical in-sample description; not evidence of future results.");
end Example_Minute_Optimization_Analysis;
```

```text
Experiment 1750b733ff733b48fb05991c1aeaa7180bdcbe0a86a0f9d2d7e6e880bf9c8f03
 1 shares 3 signal 1 equity 105.00000000 deferrals 0 release drawdown 4% session drawdown 0%
 2 shares 3 signal 2 excluded
 3 shares 6 signal 1 equity 111.00000000 deferrals 0 release drawdown 7% session drawdown 0%
 4 shares 6 signal 2 equity 117.00000000 deferrals 0 release drawdown 0% session drawdown 0%
 5 shares 10 signal 1 equity 139.00000000 deferrals 2 release drawdown 0% session drawdown 0% filtered
 6 shares 10 signal 2 equity 139.00000000 deferrals 1 release drawdown 0% session drawdown 0%
Top 2 by equity then deferrals: 6 4
Frontier (equity vs release drawdown): 6
Neighbors of 6: potential 2 usable 1 worst drop 22.00000000 at least as good 0
Historical in-sample description; not evidence of future results.
```
