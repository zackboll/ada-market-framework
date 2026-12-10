--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar.Arithmetic;
with Ada.Calendar.Formatting;
with Market.Bars;

package body Market.Web.Chart_Data is
   function Rows return Market.Fixtures.Bar_Vectors.Vector is
      use Ada.Calendar;
      use Ada.Calendar.Arithmetic;
      use Market.Bars;
      First : constant Time := Formatting.Time_Of (2024, 1, 2, Seconds => 0.0, Time_Zone => 0);
      Result : Market.Fixtures.Bar_Vectors.Vector;
   begin
      for I in 0 .. Max_Rows - 1 loop
         declare
            --  Five labels followed by two skipped dates; not exchange sessions.
            Label : constant String := Formatting.Image (First + Day_Count (I + 2 * (I / 5)), Time_Zone => 0);
            Month : constant String := Label (6 .. 7);
            Stamp : constant String := Label (1 .. 10) &
              (if Month >= "04" and then Month <= "10" then "T04:00:00Z" else "T05:00:00Z");
            Opening : constant Price := 96.12345678 + Price (I / 7 + (I * 3 mod 34) / 3);
            Closing : constant Price := Opening + Price ((I mod 11) - 5) * 0.625;
            High : constant Price := Price'Max (Opening, Closing) + 0.40 + Price (I mod 5) * 0.25;
            Low : constant Price := Price'Min (Opening, Closing) - 0.35 - Price (I mod 7) * 0.20;
            Quantity : constant Volume :=
              (case I is
                 when 0 => 0.00000001,
                 when Max_Rows - 1 => Volume'Last,
                 when others => Volume (930_000_000 + (Long_Long_Integer (I) * 71_841_037 mod 3_000_000_000))
                                  + 0.12345678);
         begin
            Result.Append (Create (Symbol, Stamp, Opening, High, Low, Closing, Quantity,
                                   Synthetic, Synthetic_Feed, Raw));
         end;
      end loop;
      return Result;
   end Rows;
end Market.Web.Chart_Data;