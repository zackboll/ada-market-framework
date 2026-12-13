# Storage example

`Market.Storage` is the backend-independent storage contract and
`Market.Storage.SQLite` its SQLite backend. Neither is published on this
site yet; see the [storage guide](https://github.com/zackboll/ada-market-framework/blob/main/docs/storage.md) and the
[specification](https://github.com/zackboll/ada-market-framework/blob/main/storage/interface/market-storage.ads). The program
imports the synthetic fixture into a new database twice, then reads it
back.

This is the complete program [`examples/ada/example_storage.adb`](https://github.com/zackboll/ada-market-framework/blob/main/examples/ada/example_storage.adb).

```ada
--  SPDX-License-Identifier: Apache-2.0

--  Imports a synthetic CSV dataset into a new SQLite store, imports it
--  again to show that a dataset is stored once, and reads one series back.
--  Usage: example_storage DATABASE DATASET
--  DATABASE must be a new file in an existing owner-only directory
--  outside any Git checkout (see docs/storage.md); DATASET is a file such
--  as tests/fixtures/synthetic_bars.csv.

with Ada.Command_Line;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Bars;
with Market.Fixtures;
with Market.Storage.SQLite;

procedure Example_Storage is
   package B renames Market.Bars;
   package K renames Market.Storage;

   Path : constant String := Ada.Command_Line.Argument (1);
   Rows : constant Market.Fixtures.Bar_Vectors.Vector :=
     Market.Fixtures.Load (Ada.Command_Line.Argument (2));

   --  The dataset's identity is the SHA-256 of Manifest. A real adapter
   --  passes the exact provenance document of the acquisition.
   Metadata : constant K.Dataset_Metadata :=
     (Provider       => B.Synthetic,
      Run_ID         => To_Unbounded_String ("example-run-1"),
      Parser         => To_Unbounded_String ("example-csv"),
      Build          => To_Unbounded_String ("example"),
      Schema_Version => 1,
      Started_At     => To_Unbounded_String ("2026-01-05T21:00:00Z"),
      Retrieved_At   => To_Unbounded_String ("2026-01-05T21:00:01Z"),
      Pages          => 1,
      Rows           => Positive (Rows.Length),
      Manifest       => To_Unbounded_String ("{""example"":""synthetic_bars""}"));

   --  Every component of the key selects the series.
   Key : constant K.Series :=
     (Provider   => B.Synthetic,
      Symbol     => To_Unbounded_String ("TESTA"),
      Feed       => B.Synthetic_Feed,
      Adjustment => B.Raw,
      Timeframe  => To_Unbounded_String ("1Min"),
      Currency   => To_Unbounded_String ("USD"),
      Asof       => To_Unbounded_String ("2026-01-05"));

   DB : K.SQLite.Connection;

   procedure Import (Label : String) is
      Result : constant K.Import_Result :=
        DB.Import_Dataset (Metadata, B.Synthetic_Feed, B.Raw, "1Min", "USD", "2026-01-05", Rows);
   begin
      Put_Line (Label & ": " & Result.Disposition'Image & ", new bars:" & Result.New_Bars'Image);
   end Import;

   procedure Show_Bar (Item : B.Bar) is
   begin
      Put_Line ("  " & B.Timestamp (Item) & " close" & B.Price'Image (B.Close_Price (Item)));
   end Show_Bar;

   procedure Show_Dataset (Item : K.Dataset_Provenance) is
   begin
      Put_Line ("  dataset " & Item.SHA256 (1 .. 12) & "... from run "
                & To_String (Item.Metadata.Run_ID));
   end Show_Dataset;
begin
   --  Initialize creates the file and its schema; the import is atomic.
   DB.Open (Path, K.Initialize);
   Import ("first import");
   Import ("second import");
   DB.Close;

   DB.Open (Path, K.Read_Only);
   declare
      Totals : constant K.Database_Summary := DB.Summary;
   begin
      Put_Line ("datasets:" & Totals.Datasets'Image & ", bars:" & Totals.Rows'Image
                & ", series:" & Totals.Series_Count'Image & ", symbols:" & Totals.Symbols'Image);
   end;
   Put_Line ("TESTA bars on 2026-01-05:");
   DB.Query (Key, "2026-01-05T00:00:00Z", "2026-01-05T23:59:59Z", Show_Bar'Access);
   Put_Line ("provenance of the 14:31 bar:");
   DB.Provenance (Key, "2026-01-05T14:31:00Z", Show_Dataset'Access);
   DB.Close;
end Example_Storage;
```

## Run it

From the repository root:

```sh
alr exec -- make test-examples-storage
dir=$(mktemp -d)
./build/bin/example_storage "$dir/example.sqlite" tests/fixtures/synthetic_bars.csv
```

## Output

```text
first import: IMPORTED, new bars: 4
second import: ALREADY_IMPORTED, new bars: 0
datasets: 1, bars: 4, series: 2, symbols: 2
TESTA bars on 2026-01-05:
  2026-01-05T14:30:00Z close 100.50000001
  2026-01-05T14:31:00Z close 101.50000000
provenance of the 14:31 bar:
  dataset a80ab13c5d02... from run example-run-1
```

## What it shows

- The SQLite binding comes from Alire, so this example builds only under
  `alr exec`. The other examples need only GNAT.
- `Open` in `Initialize` mode creates a new database file and its schema;
  given an existing database, it validates it instead. The file must be in
  an existing directory that the user owns with mode `0700`, outside every
  Git checkout; otherwise `Open` raises `Unsafe_Path`. `mktemp -d` creates
  such a directory.
- A dataset's identity is the SHA-256 of its `Manifest`. The second import
  of the same manifest writes nothing and reports `ALREADY_IMPORTED`. An
  import is atomic: all of it is stored or none of it.
- A series is selected by all seven fields of its key. `Query` visits the
  bars in an inclusive time range, and `Provenance` lists the datasets that
  contain one stored bar.
