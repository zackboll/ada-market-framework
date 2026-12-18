# Minute benchmarks example

Run `make demo-benchmarks-minute` or `make test-external-benchmarks-minute`.
The [intraday comparison](intraday-benchmarks.md) reuses the synthetic
[`Market.Bars.Bar`](api:Market.Bars.Bar) observations from the
[performance example](example-minute-performance.md). Compare one share
with half a share after the strategy, snapshot and portfolios have gone away.

```ada
--  SPDX-License-Identifier: Apache-2.0
--  Run example_minute_benchmarks without arguments (docs/intraday-benchmarks.md).
--  Synthetic split sessions. Exit zero on success; errors propagate.
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Backtest.Intraday.Benchmarks;
with Market.Backtest.Intraday.Performance.Relative;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Bars;
with Market.Collection.Intraday;
with Market.Replay.Intraday;
with Market.Storage;
with Market.Strategies.Intraday;

procedure Example_Minute_Benchmarks is
   A : constant String := "2024-01-02";
   B : constant String := "2024-01-03";
   C : constant String := "2025-01-01";
   Labels : constant array (1 .. 7) of Market.Collection.Timestamp :=
     [A & "T14:30:00Z", A & "T14:31:00Z", A & "T23:59:00Z", B & "T00:00:00Z",
      B & "T00:02:00Z", B & "T00:03:00Z", C & "T14:30:00Z"];
   Closes : constant array (Labels'Range) of Market.Bars.Price :=
     [100.0, 100.0, 120.0, 110.0, 88.0, 99.0, 121.0];
   Key : constant Market.Storage.Series :=
     (Market.Bars.Synthetic, To_Unbounded_String ("A"), Market.Bars.Synthetic_Feed,
      Market.Bars.Raw, To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"),
      To_Unbounded_String (A));
   procedure Read
     (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar))
   is
      Sent : Natural := 0;
   begin
      for I in Labels'Range loop
         if Labels (I) >= First and then Labels (I) <= Last then
            Visit (Series, Market.Bars.Create
              ("A", Labels (I), (if I = 2 then 50.0 else 100.0), 125.0, 50.0,
               Closes (I), 1.0, Series.Provider, Series.Feed, Series.Adjustment));
            Sent := Sent + 1;
            exit when Sent = Limit;
         end if;
      end loop;
   end Read;

   type Rule is limited new Market.Strategies.Intraday.Strategy with null record;
   overriding procedure Start (Self : in out Rule) is null;
   overriding procedure Finish (Self : in out Rule; Outcome : Market.Strategies.Run_Outcome) is null;
   overriding procedure On_Release
     (Self : in out Rule; Batch : Market.Replay.Intraday.Batch;
      Decisions : in out Market.Strategies.Intraday.Decision_Set) is
   begin
      if Market.Replay.Intraday.Information (Batch).Sequence = 1 then
         Market.Strategies.Intraday.Set_Target (Decisions, 1, Key, 1.0);
      end if;
   end On_Release;

   function Run return Market.Backtest.Intraday.Benchmarks.Result is
      Spans : Market.Collection.Intraday.Interval_Lists.Vector;
      Input : aliased Market.Replay.Intraday.Snapshot;
      Instance : Rule;
   begin
      Spans.Append (Market.Collection.Intraday.Interval'(A, Labels (1), A & "T14:32:00Z"));
      Spans.Append (Market.Collection.Intraday.Interval'(A, Labels (3), B & "T00:01:00Z"));
      Spans.Append (Market.Collection.Intraday.Interval'(B, Labels (5), B & "T00:04:00Z"));
      Spans.Append (Market.Collection.Intraday.Interval'(C, Labels (7), C & "T14:31:00Z"));
      Market.Replay.Intraday.Admit
        (Input, (Labels (1), Labels (1), Labels (7), 0, C & "T14:31:00Z", Market.Replay.Require_Complete),
         Market.Collection.Intraday.Create ("demo", "UTC", A, C, Spans), [Key], Read'Access);
      declare
         Source : constant Market.Backtest.Intraday.Portfolios.Result :=
           Market.Backtest.Intraday.Portfolios.Run
             (Input'Access, Instance, (Market.Backtest.Money.Parse ("100"), 1.0, (0, 0), 0,
              Market.Backtest.Intraday.Portfolios.Cash_Constrained_Next_Eligible_Minute_Open));
      begin
         pragma Assert (Market.Backtest.Intraday.Portfolios.Event_At (Source, 1).Sequence = 3);
         return Market.Backtest.Intraday.Benchmarks.Compare
           (Source, Input'Access, (Market.Backtest.Intraday.Benchmarks.Fixed_Shares, Key, 0.5),
            Market.Backtest.Intraday.Portfolios.Settings_Of (Source), 250, 250, (7, 7, (7, 3, 10)));
      end;
   end Run;

   Report : constant Market.Backtest.Intraday.Benchmarks.Result := Run;
   Stats : constant Market.Backtest.Intraday.Performance.Relative.Comparison :=
     Market.Backtest.Intraday.Benchmarks.Summary_Of (Report);
begin
   for I in 1 .. Stats.Sessions.Count loop
      declare
         Row : constant Market.Backtest.Intraday.Performance.Relative.Pair :=
           Market.Backtest.Intraday.Benchmarks.Session_At (Report, I);
      begin
         Ada.Text_IO.Put_Line (Row.Strategy.Last.Timing.Day & " strategy " &
           Market.Backtest.Money.Image (Row.Strategy.Last.Equity) & " benchmark " &
           Market.Backtest.Money.Image (Row.Benchmark.Last.Equity));
      end;
   end loop;
   Ada.Text_IO.Put_Line ("Excess profit " & Market.Backtest.Money.Image (Stats.Excess_Profit));
   Ada.Text_IO.Put_Line ("Recovery at evaluation" & Stats.Releases.Maximum_Drawdown.Recovery'Image);
end Example_Minute_Benchmarks;
```

```text
2024-01-02 strategy 110.00000000 benchmark 105.00000000
2024-01-03 strategy 99.00000000 benchmark 99.50000000
2025-01-01 strategy 121.00000000 benchmark 110.50000000
Excess profit 10.50000000
Recovery at evaluation 7
```
