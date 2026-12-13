--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar.Arithmetic; use Ada.Calendar.Arithmetic;
with Ada.Calendar.Formatting;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Bars;
with Market.Collection;
with Market.Storage;

package body Optimization_Data is
   package BT renames Market.Backtest;
   package R renames Market.Replay;
   package C renames Market.Collection;
   package B renames Market.Bars;
   package K renames Market.Storage;
   use type B.Price;

   procedure Generate
     (Input : in out R.Snapshot; Openings : out BT.Execution_Schedule; Series : Positive;
      Reads : out Natural; Missing : Boolean := False; Shift : Natural := 0)
   is
      Sessions : C.Session_Lists.Vector;
      Keys : R.Series_List (1 .. Series);
      First_Day : constant C.Date := "2024-01-01";
      Last_Day : C.Date := First_Day;
      Start : constant Ada.Calendar.Time := Ada.Calendar.Formatting.Time_Of (2024, 1, 1);
      Calls : Natural := 0;

      procedure Read
        (Key : K.Series; First, Last : C.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : K.Series; Item : B.Bar))
      is
         pragma Unreferenced (First, Last);
         Made : Natural := 0;
      begin
         Calls := Calls + 1;
         for I in 1 .. Openings'Length loop
            exit when Made = Limit;
            if not (Missing and then I = 9) then
               declare
                  Session : constant C.Session := Sessions.Element (I);
                  Step : constant Natural := (I + Calls - 2) mod 14;
                  Close : constant B.Price := B.Price (20 + Shift + Natural'Min (Step, 14 - Step) + I / 20);
                  Open : constant B.Price := Close + (if I mod 3 = 0 then 1.0 else -1.0);
               begin
                  Visit (Key, B.Create (To_String (Key.Symbol), Session.Label_UTC, Open,
                    B.Price'Max (Open, Close), B.Price'Min (Open, Close), Close, 100.0,
                    Key.Provider, Key.Feed, Key.Adjustment));
                  Made := Made + 1;
               end;
            end if;
         end loop;
      end Read;
   begin
      for J in Keys'Range loop
         Keys (J) := (B.Synthetic, To_Unbounded_String ("S" & Ada.Strings.Fixed.Trim (J'Image, Ada.Strings.Left)),
                      B.Synthetic_Feed, B.Raw, To_Unbounded_String ("1Day"), To_Unbounded_String ("USD"),
                      To_Unbounded_String (First_Day));
      end loop;
      for I in Openings'Range loop
         declare
            Stamp : constant String := Ada.Calendar.Formatting.Image (Start + Day_Count (I - Openings'First));
            Day : constant C.Date := Stamp (1 .. 10);
         begin
            Last_Day := Day;
            Sessions.Append (C.Session'(Day, Day & "T00:00:00Z", Day & "T21:00:00Z"));
            Openings (I) := (Day, Day & "T14:30:00Z");
         end;
      end loop;
      R.Admit (Input, (First_Day, First_Day, Last_Day, Last_Day & "T23:59:59Z",
               (if Missing then R.Allow_Missing else R.Require_Complete)),
               C.Create_Calendar ("optimization-synthetic", "UTC", First_Day, Last_Day, Sessions,
                                  Session_Limit => R.Max_Sessions), Keys, Read'Access);
      Reads := Calls;
   end Generate;
end Optimization_Data;