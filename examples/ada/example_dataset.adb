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
   package B renames Market.Bars;
   package F renames Market.Fixtures;
   use Ada.Strings.Unbounded;
   use Ada.Text_IO;

   Path : constant String := Ada.Command_Line.Argument (1);

   --  Inspect checks the whole file without keeping its bars; Load applies
   --  the same checks and returns every bar in file order.
   Facts : constant F.Summary := F.Inspect (Path);
   Rows  : constant F.Bar_Vectors.Vector := F.Load (Path);
begin
   Put_Line ("rows:" & Facts.Count'Image & ", symbols:" & Facts.Symbol_Count'Image);
   Put_Line ("first: " & To_String (Facts.First_Timestamp)
             & ", last: " & To_String (Facts.Last_Timestamp));
   Put_Line ("provenance: " & B.Image (Facts.Source) & ", " & B.Image (Facts.Feed)
             & ", " & B.Image (Facts.Adjustment));
   for Item of Rows loop
      Put_Line (B.Symbol (Item) & " " & B.Timestamp (Item)
                & " close" & B.Price'Image (B.Close_Price (Item)));
   end loop;

   --  Parse checks text in memory against explicit row and symbol limits.
   --  The second row repeats the first row's symbol and timestamp, so the
   --  timestamps of TESTA do not strictly increase.
   declare
      Row : constant String :=
        "TESTA,2026-01-05T14:30:00Z,1.00000000,1.00000000,1.00000000,"
        & "1.00000000,0.00000000,synthetic,synthetic,raw";
      Text : constant String :=
        B.CSV_Header & ASCII.LF & Row & ASCII.LF & Row & ASCII.LF;
      Parsed : F.Bar_Vectors.Vector;
      Result : F.Summary;
   begin
      F.Parse (Text, Max_Rows => 10, Max_Symbols => 2, Rows => Parsed, Result => Result);
      Put_Line ("unexpected: accepted");
   exception
      when Error : F.Invalid_Fixture =>
         Put_Line ("rejected: " & Ada.Exceptions.Exception_Message (Error));
   end;
end Example_Dataset;
