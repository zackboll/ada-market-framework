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
