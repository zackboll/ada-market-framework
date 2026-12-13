--  SPDX-License-Identifier: Apache-2.0

--  Creates one validated bar, writes it as a CSV row, reads the row back,
--  and shows that an inconsistent bar is rejected. Invented values.

with Ada.Exceptions;
with Ada.Text_IO;
with Market.Bars;

procedure Example_Bar is
   package B renames Market.Bars;
   use type B.Bar;

   --  Create checks the values and raises Invalid_Bar if one is invalid.
   Item : constant B.Bar :=
     B.Create
       (Symbol       => "EXAMPLE",
        Timestamp    => "2024-01-02T14:30:00Z",
        Opening      => 100.25,
        High         => 101.50,
        Low          => 99.75,
        Closing      => 101.00,
        Trade_Volume => 1_500.0,
        Source       => B.Synthetic,
        Feed         => B.Synthetic_Feed,
        Adjustment   => B.Raw);
begin
   Ada.Text_IO.Put_Line (B.CSV_Header);
   Ada.Text_IO.Put_Line (B.To_CSV (Item));
   Ada.Text_IO.Put_Line ("close:" & B.Price'Image (B.Close_Price (Item)));
   Ada.Text_IO.Put_Line
     ("row reads back as the same bar: "
      & Boolean'Image (B.Parse_CSV_Row (B.To_CSV (Item)) = Item));

   --  A high below the low is rejected: Create raises Invalid_Bar and no
   --  bar is created.
   begin
      Ada.Text_IO.Put_Line
        (B.To_CSV
           (B.Create ("EXAMPLE", "2024-01-03T14:30:00Z", 100.00, 99.00, 101.00, 100.00,
                      0.0, B.Synthetic, B.Synthetic_Feed, B.Raw)));
   exception
      when Error : B.Invalid_Bar =>
         Ada.Text_IO.Put_Line ("rejected: " & Ada.Exceptions.Exception_Message (Error));
   end;
end Example_Bar;
