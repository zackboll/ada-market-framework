# Bar example

[`Market.Bars`](api:Market.Bars) represents one OHLCV bar. A
[`Bar`](api:Market.Bars.Bar) is obtained from
[`Create`](api:Market.Bars.Create) or
[`Parse_CSV_Row`](api:Market.Bars.Parse_CSV_Row), which check it, so code
that receives a bar does not need to check it again. (The stream attributes
`Bar'Read` and `Bar'Input` do not check and must not be used to construct
bars.)

This is the complete program [`examples/ada/example_bar.adb`](https://github.com/zackboll/ada-market-framework/blob/main/examples/ada/example_bar.adb).

```ada
--  SPDX-License-Identifier: Apache-2.0

--  Creates one validated bar, writes it as a CSV row, reads the row back,
--  and shows that an inconsistent bar is rejected. Invented values.

with Ada.Exceptions;
with Ada.Text_IO;
with Market.Bars;

procedure Example_Bar is
   --  Create checks the values and raises Invalid_Bar if one is invalid.
   Item : constant Market.Bars.Bar :=
     Market.Bars.Create
       (Symbol       => "EXAMPLE",
        Timestamp    => "2024-01-02T14:30:00Z",
        Opening      => 100.25,
        High         => 101.50,
        Low          => 99.75,
        Closing      => 101.00,
        Trade_Volume => 1_500.0,
        Source       => Market.Bars.Synthetic,
        Feed         => Market.Bars.Synthetic_Feed,
        Adjustment   => Market.Bars.Raw);
   Row  : constant String := Market.Bars.To_CSV (Item);
begin
   Ada.Text_IO.Put_Line (Market.Bars.CSV_Header);
   Ada.Text_IO.Put_Line (Row);
   Ada.Text_IO.Put_Line
     ("close:" & Market.Bars.Price'Image (Market.Bars.Close_Price (Item)));

   --  Parse_CSV_Row checks the row as Create checks values; writing the bar
   --  it returns gives back the same row.
   Ada.Text_IO.Put_Line
     ("row reads back to the same row: "
      & Boolean'Image (Market.Bars.To_CSV (Market.Bars.Parse_CSV_Row (Row)) = Row));

   --  A high below the low is rejected: Create raises Invalid_Bar and no
   --  bar is created.
   begin
      Ada.Text_IO.Put_Line
        (Market.Bars.To_CSV
           (Market.Bars.Create
              ("EXAMPLE", "2024-01-03T14:30:00Z", 100.00, 99.00, 101.00, 100.00,
               0.0, Market.Bars.Synthetic, Market.Bars.Synthetic_Feed, Market.Bars.Raw)));
   exception
      when Error : Market.Bars.Invalid_Bar =>
         Ada.Text_IO.Put_Line ("rejected: " & Ada.Exceptions.Exception_Message (Error));
   end;
end Example_Bar;
```

## Run it

From the repository root:

```sh
make test-examples
./build/bin/example_bar
```

## Output

```text
symbol,timestamp,open,high,low,close,volume,source,feed,adjustment
EXAMPLE,2024-01-02T14:30:00Z,100.25000000,101.50000000,99.75000000,101.00000000,1500.00000000,synthetic,synthetic,raw
close: 101.00000000
row reads back to the same row: TRUE
rejected: OHLC prices are outside the low/high range
```

## What it shows

- `Create` checks, in order, the symbol, the canonical UTC timestamp,
  positive prices, `Low <= High` with the open and close inside that range,
  a non-negative volume, and the source and feed pair. The first failed
  check raises `Invalid_Bar` (declared in [`Market.Bars`](api:Market.Bars))
  with a message; no value is rounded or adjusted.
- [`To_CSV`](api:Market.Bars.To_CSV) writes the columns of
  [`CSV_Header`](api:Market.Bars.CSV_Header) with eight fractional digits.
  `Parse_CSV_Row` passes the fields it reads to `Create`, so a row is checked
  exactly as values are, and writing the bar it returns gives back the same
  row: no value is rounded in either direction.
- [`Price`](api:Market.Bars.Price) is a decimal fixed-point type with eight
  decimal places, so `'Image` prints all eight.
