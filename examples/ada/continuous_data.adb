--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar; use Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Collection;
with Market.Storage;

package body Continuous_Data is
   package B renames Market.Bars;
   package C renames Market.Collection;
   package K renames Market.Storage;
   package R renames Market.Replay;
   use type B.Price, K.Series;

   procedure Generate (Input : in out R.Snapshot; Openings : out Market.Backtest.Execution_Schedule; Data : Quotes) is
      Epoch : constant Time := Ada.Calendar.Formatting.Time_Of (2024, 1, 1);
      Sessions : C.Session_Lists.Vector;
      Keys : R.Series_List (Data'Range (2));
      procedure Read (Series : K.Series; First, Last : C.Timestamp; Limit : Positive;
                      Visit : not null access procedure (Actual : K.Series; Item : B.Bar)) is
         pragma Unreferenced (First, Last, Limit);
      begin
         for Slot in Keys'Range loop
            if Series = Keys (Slot) then
               for Index in Data'Range (1) loop
                  declare
                     Q : Quote renames Data (Index, Slot);
                  begin
                     if Q.Open /= 0.0 then
                        Visit (Series, B.Create (To_String (Series.Symbol), Sessions (Index).Label_UTC,
                          Q.Open, B.Price'Max (Q.Open, Q.Close), B.Price'Min (Q.Open, Q.Close), Q.Close, 10.0,
                          Series.Provider, Series.Feed, Series.Adjustment));
                     end if;
                  end;
               end loop;
            end if;
         end loop;
      end Read;
   begin
      pragma Assert (Data'First (1) = 1 and then Data'First (2) = 1 and then Data'Length (1) = Openings'Length);
      for Slot in Keys'Range loop
         Keys (Slot) := (B.Synthetic, To_Unbounded_String ("SYN" & Character'Val (Character'Pos ('0') + Slot)),
                        B.Synthetic_Feed, B.Raw, To_Unbounded_String ("1Day"), To_Unbounded_String ("USD"),
                        To_Unbounded_String ("2024-01-01"));
      end loop;
      for Index in Data'Range (1) loop
         declare
            Day : constant C.Date := Ada.Calendar.Formatting.Image
              (Epoch + Duration ((Index - 1 + Index / 3) * 86_400)) (1 .. 10);
         begin
            Sessions.Append (C.Session'(Day, Day & "T00:00:00Z", Day & (if Index mod 4 = 0 then "T18:00:00Z"
                                                                                       else "T21:00:00Z")));
            Openings (Openings'First + (Index - 1)) := (Day, Day & "T14:30:00Z");
         end;
      end loop;
      declare
         First : constant C.Date := Sessions.First_Element.Day;
         Last : constant C.Date := Sessions.Last_Element.Day;
      begin
         R.Admit (Input, (First, First, Last, Sessions.Last_Element.Eligible_UTC, R.Allow_Missing),
           C.Create_Calendar ("continuous-synthetic-v1", "UTC", First, Last, Sessions, R.Max_Sessions), Keys, Read'Access);
      end;
   end Generate;
end Continuous_Data;