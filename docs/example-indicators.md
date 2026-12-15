# Indicator example

The indicator packages under [`Market.Indicators`](api:Market.Indicators)
are streaming: the caller declares a state, initializes it with a period,
and passes completed bars one at a time. This program feeds the same six
invented closes to
[`SMA`](api:Market.Indicators.SMA), [`EMA`](api:Market.Indicators.EMA) and
[`RSI`](api:Market.Indicators.RSI) with period 3.

This is the complete program [`examples/ada/example_indicators.adb`](https://github.com/zackboll/ada-market-framework/blob/main/examples/ada/example_indicators.adb).

```ada
--  SPDX-License-Identifier: Apache-2.0

--  Feeds six invented daily bars to a 3-bar simple moving average, a 3-bar
--  exponential moving average and a 3-period RSI, and prints each reading
--  once its indicator is ready. Then shows a rejected update and a reset.

with Ada.Text_IO;
with Market.Bars;
with Market.Indicators.EMA;
with Market.Indicators.RSI;
with Market.Indicators.SMA;

procedure Example_Indicators is
   package Value_IO is new Ada.Text_IO.Float_IO (Market.Indicators.Value);

   Times : constant array (1 .. 6) of Market.Indicators.Timestamp :=
     ["2024-01-02T21:00:00Z", "2024-01-03T21:00:00Z", "2024-01-04T21:00:00Z",
      "2024-01-05T21:00:00Z", "2024-01-08T21:00:00Z", "2024-01-09T21:00:00Z"];
   Closes : constant array (Times'Range) of Market.Bars.Price :=
     [100.0, 102.0, 101.0, 104.0, 103.0, 106.0];

   Average  : Market.Indicators.SMA.State;
   Smoothed : Market.Indicators.EMA.State;
   Strength : Market.Indicators.RSI.State;

   function Daily_Bar (Day : Positive) return Market.Bars.Bar is
     (Market.Bars.Create
        ("EXAMPLE", Times (Day), Closes (Day), Closes (Day), Closes (Day), Closes (Day),
         1_000.0, Market.Bars.Synthetic, Market.Bars.Synthetic_Feed, Market.Bars.Raw));

   procedure Show (Name : String; Reading : Market.Indicators.Sample) is
   begin
      Ada.Text_IO.Put ("  " & Name & ": ");
      if Reading.Ready then
         Value_IO.Put (Reading.Amount, Fore => 1, Aft => 4, Exp => 0);
         Ada.Text_IO.New_Line;
      else
         Ada.Text_IO.Put_Line ("not ready");
      end if;
   end Show;
begin
   Market.Indicators.SMA.Initialize (Average, Period => 3);
   Market.Indicators.EMA.Initialize (Smoothed, Period => 3);
   Market.Indicators.RSI.Initialize (Strength, Period => 3);
   for Day in Times'Range loop
      Market.Indicators.SMA.Update (Average, Daily_Bar (Day));
      Market.Indicators.EMA.Update (Smoothed, Daily_Bar (Day));
      Market.Indicators.RSI.Update (Strength, Daily_Bar (Day));
      Ada.Text_IO.Put_Line
        (Times (Day) & " close" & Market.Bars.Price'Image (Closes (Day)));
      Show ("SMA(3)", Market.Indicators.SMA.Current (Average));
      Show ("EMA(3)", Market.Indicators.EMA.Current (Smoothed));
      Show ("RSI(3)", Market.Indicators.RSI.Current (Strength));
   end loop;

   --  A stream accepts only strictly later bars; a rejected bar leaves the
   --  state unchanged.
   begin
      Market.Indicators.SMA.Update (Average, Daily_Bar (1));
      Ada.Text_IO.Put_Line ("unexpected: older bar accepted");
   exception
      when Market.Indicators.Invalid_Stream =>
         Ada.Text_IO.Put_Line ("older bar rejected with Invalid_Stream");
   end;
   Show ("SMA(3) after the rejection", Market.Indicators.SMA.Current (Average));

   --  Reset keeps the period and starts a new warm-up.
   Market.Indicators.SMA.Reset (Average);
   Show ("SMA(3) after Reset", Market.Indicators.SMA.Current (Average));
end Example_Indicators;
```

## Run it

From the repository root:

```sh
make test-examples
./build/bin/example_indicators
```

## Output

```text
2024-01-02T21:00:00Z close 100.00000000
  SMA(3): not ready
  EMA(3): not ready
  RSI(3): not ready
2024-01-03T21:00:00Z close 102.00000000
  SMA(3): not ready
  EMA(3): not ready
  RSI(3): not ready
2024-01-04T21:00:00Z close 101.00000000
  SMA(3): 101.0000
  EMA(3): 101.0000
  RSI(3): not ready
2024-01-05T21:00:00Z close 104.00000000
  SMA(3): 102.3333
  EMA(3): 102.5000
  RSI(3): 83.3333
2024-01-08T21:00:00Z close 103.00000000
  SMA(3): 102.6667
  EMA(3): 102.7500
  RSI(3): 66.6667
2024-01-09T21:00:00Z close 106.00000000
  SMA(3): 104.3333
  EMA(3): 104.3750
  RSI(3): 82.4561
older bar rejected with Invalid_Stream
  SMA(3) after the rejection: 104.3333
  SMA(3) after Reset: not ready
```

## What it shows

- `Current` returns a [`Sample`](api:Market.Indicators.Sample): `Ready`,
  and only when ready, `At_Time` and `Amount`. A period has no default.
- SMA and EMA are first ready at bar `N` (the EMA is seeded with the mean of
  the first `N` closes, then uses `a = 2/(N+1)`, here 0.5); Wilder's RSI
  needs `N` changes, so it is first ready at bar `N + 1`. The values above
  can be checked by hand: for example the first RSI is
  `100 * (5/3) / (5/3 + 1/3) = 83.3333`.
- A bar that is not later than the previous one raises
  `Invalid_Stream` (declared in [`Market.Indicators`](api:Market.Indicators))
  and leaves the state unchanged. [`Reset`](api:Market.Indicators.SMA.Reset) keeps the
  period and starts a new warm-up.
- [`Value`](api:Market.Indicators.Value) is a binary floating-point type;
  the program rounds it to four decimals for display. The
  [indicator guide](indicators.md) gives the formulas and the
  precision.
