--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar; use Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Bars;
with Market.Collection;
with Market.Storage;

package body Validation_Data is
   package B renames Market.Bars;
   package C renames Market.Collection;
   package K renames Market.Storage;
   package R renames Market.Replay;
   use type B.Price;

   procedure Generate (Input : in out R.Snapshot; Openings : out Market.Backtest.Execution_Schedule) is
      Epoch : constant Time := Ada.Calendar.Formatting.Time_Of (2018, 1, 1);
      Sessions : C.Session_Lists.Vector;
      Key : constant K.Series := (B.Synthetic, To_Unbounded_String ("REGIME"), B.Synthetic_Feed, B.Raw,
                                   To_Unbounded_String ("1Day"), To_Unbounded_String ("USD"),
                                   To_Unbounded_String ("2018-01-01"));

      procedure Read
        (Series : K.Series; First, Last : C.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : K.Series; Item : B.Bar))
      is
         pragma Unreferenced (First, Last, Limit);
      begin
         for Index in 1 .. Openings'Length loop
            declare
               Phase : constant Natural := (Index - 1) mod 60;
               Price : constant B.Price := B.Price
                 (30 + (if Phase < 20 then Phase elsif Phase < 40 then 39 - Phase else Phase mod 2));
               Open : constant B.Price := (if Phase < 40 then Price else 61.0 - Price);
            begin
               Visit (Series, B.Create ("REGIME", Sessions (Index).Label_UTC, Open, B.Price'Max (Open, Price),
                                        B.Price'Min (Open, Price), Price, 50.0,
                                        Series.Provider, Series.Feed, Series.Adjustment));
            end;
         end loop;
      end Read;
   begin
      for Index in Openings'Range loop
         declare
            Day : constant C.Date := Ada.Calendar.Formatting.Image
              (Epoch + Duration ((Index - Openings'First) * 86_400)) (1 .. 10);
         begin
            Sessions.Append (C.Session'(Day, Day & "T00:00:00Z", Day & "T21:00:00Z"));
            Openings (Index) := (Day, Day & "T14:30:00Z");
         end;
      end loop;
      declare
         First : constant C.Date := Sessions.First_Element.Day;
         Last : constant C.Date := Sessions.Last_Element.Day;
      begin
         R.Admit (Input, (First, First, Last, Sessions.Last_Element.Eligible_UTC, R.Require_Complete),
                  C.Create_Calendar ("validation-invented-v1", "UTC", First, Last, Sessions, R.Max_Sessions),
                  [Key], Read'Access);
      end;
   end Generate;
end Validation_Data;
