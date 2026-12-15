# Dataset example

[`Market.Fixtures`](api:Market.Fixtures) reads the repository's CSV dataset
format: a header equal to [`CSV_Header`](api:Market.Bars.CSV_Header), then
one bar per line. The program reads the synthetic fixture
[`tests/fixtures/synthetic_bars.csv`](https://github.com/zackboll/ada-market-framework/blob/main/tests/fixtures/synthetic_bars.csv)
and then parses a broken dataset held in memory.

This is the complete program [`examples/ada/example_dataset.adb`](https://github.com/zackboll/ada-market-framework/blob/main/examples/ada/example_dataset.adb).

```ada
--  SPDX-License-Identifier: Apache-2.0

--  Checks and loads a synthetic CSV dataset, such as
--  tests/fixtures/synthetic_bars.csv, then shows how parsing text that is
--  already in memory reports a broken row.
--  Usage: example_dataset PATH

with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Bars;
with Market.Fixtures;

procedure Example_Dataset is
   use Ada.Strings.Unbounded;
   use Ada.Text_IO;

   Path : constant String := Ada.Command_Line.Argument (1);

   --  Inspect checks the whole file without keeping its bars; Load applies
   --  the same checks and returns every bar in file order.
   Facts : constant Market.Fixtures.Summary := Market.Fixtures.Inspect (Path);
   Rows  : constant Market.Fixtures.Bar_Vectors.Vector := Market.Fixtures.Load (Path);
begin
   Put_Line ("rows:" & Facts.Count'Image & ", symbols:" & Facts.Symbol_Count'Image);
   Put_Line ("first: " & To_String (Facts.First_Timestamp)
             & ", last: " & To_String (Facts.Last_Timestamp));
   Put_Line ("provenance: " & Market.Bars.Image (Facts.Source)
             & ", " & Market.Bars.Image (Facts.Feed)
             & ", " & Market.Bars.Image (Facts.Adjustment));
   for Item of Rows loop
      Put_Line (Market.Bars.Symbol (Item) & " " & Market.Bars.Timestamp (Item)
                & " close" & Market.Bars.Price'Image (Market.Bars.Close_Price (Item)));
   end loop;

   --  Parse checks text in memory against explicit row and symbol limits.
   --  The second row repeats the first row's symbol and timestamp, so the
   --  timestamps of TESTA do not strictly increase.
   declare
      Row : constant String :=
        "TESTA,2026-01-05T14:30:00Z,1.00000000,1.00000000,1.00000000,"
        & "1.00000000,0.00000000,synthetic,synthetic,raw";
      Text : constant String :=
        Market.Bars.CSV_Header & ASCII.LF & Row & ASCII.LF & Row & ASCII.LF;
      Parsed : Market.Fixtures.Bar_Vectors.Vector;
      Result : Market.Fixtures.Summary;
   begin
      Market.Fixtures.Parse
        (Text, Max_Rows => 10, Max_Symbols => 2, Rows => Parsed, Result => Result);
      Put_Line ("unexpected: accepted");
   exception
      when Error : Market.Fixtures.Invalid_Fixture =>
         Put_Line ("rejected: " & Ada.Exceptions.Exception_Message (Error));
   end;
end Example_Dataset;
```

## Run it

From the repository root:

```sh
make test-examples
./build/bin/example_dataset tests/fixtures/synthetic_bars.csv
```

## Output

```text
rows: 4, symbols: 2
first: 2026-01-05T14:30:00Z, last: 2026-01-05T14:31:00Z
provenance: synthetic, synthetic, raw
TESTA 2026-01-05T14:30:00Z close 100.50000001
TESTB 2026-01-05T14:30:00Z close 20.10000000
TESTA 2026-01-05T14:31:00Z close 101.50000000
TESTB 2026-01-05T14:31:00Z close 20.00000000
rejected: CSV:3: duplicate or non-increasing timestamp
```

## What it shows

- [`Inspect`](api:Market.Fixtures.Inspect) and
  [`Load`](api:Market.Fixtures.Load) apply the same checks: a valid header
  and rows, one source, feed and adjustment for the whole file, and strictly
  increasing timestamps for each symbol. `Inspect` returns only the
  [`Summary`](api:Market.Fixtures.Summary); `Load` keeps every bar in memory,
  in file order.
- [`Parse`](api:Market.Fixtures.Parse) checks text that is already in
  memory against explicit row and symbol limits. Its messages have the form
  `CSV:line: reason` with a fixed reason; messages from `Load` and `Inspect`
  start with the path instead.
- Every failure raises `Invalid_Fixture`, declared in
  [`Market.Fixtures`](api:Market.Fixtures).
