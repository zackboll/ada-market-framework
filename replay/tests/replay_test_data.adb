--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar.Arithmetic;
with Ada.Calendar.Formatting;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;

package body Replay_Test_Data is
   function Keys (Count : Positive) return R.Series_List is
      Result : R.Series_List (1 .. Count);
   begin
      for I in Result'Range loop
         Result (I) := (B.Synthetic,
           To_Unbounded_String ("TEST" & Character'Val (Character'Pos ('A') + (I - 1) / 10) &
                                 Character'Val (Character'Pos ('0') + (I - 1) mod 10)),
           B.Synthetic_Feed, B.Raw, To_Unbounded_String ("1Day"),
           To_Unbounded_String ("USD"), To_Unbounded_String ("2024-01-01"));
      end loop;
      return Result;
   end Keys;

   function Schedule (Count : Natural) return C.Session_Calendar is
      use Ada.Calendar.Arithmetic;
      Start : constant Ada.Calendar.Time := Ada.Calendar.Formatting.Time_Of (2000, 1, 1);
      Rows : C.Session_Lists.Vector;
      Last : C.Date := "2000-01-01";
   begin
      for I in 1 .. Count loop
         Last := Ada.Calendar.Formatting.Image (Start + Day_Count (I - 1)) (1 .. 10);
         Rows.Append (C.Session'(Last, Last & "T05:00:00Z", Last & "T21:10:00Z"));
      end loop;
      return C.Create_Calendar ("invented-v1", "UTC", "2000-01-01", Last, Rows, C.Max_Sessions);
   end Schedule;

   function Settings (Calendar : C.Session_Calendar) return R.Scope is
     (C.First_Date (Calendar), C.First_Date (Calendar), C.Last_Date (Calendar),
      C.Last_Date (Calendar) & "T23:59:59Z", R.Require_Complete);

   function Bar (Key : S.Series; Label : C.Timestamp; Index : Positive) return B.Bar is
      use type B.Price;
      Close : constant B.Price := B.Price (20 + (Index * 31) mod 47) + 0.12345678;
   begin
      return B.Create (To_String (Key.Symbol), Label, Close, Close + 1.00000001,
                       Close - 0.00000001, Close, 0.00000001,
                       Key.Provider, Key.Feed, Key.Adjustment);
   end Bar;

   procedure Generate
     (Target : in out R.Snapshot; Request : R.Scope; Calendar : C.Session_Calendar;
      Targets : R.Series_List; Limits : R.Bounds := (others => <>))
   is
      procedure Read
        (Key : S.Series; First, Last : C.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : S.Series; Item : B.Bar))
      is
         Remaining : Natural := Limit;
      begin
         for I in 1 .. C.Session_Count (Calendar) loop
            declare
               Label : constant C.Timestamp := C.Session_At (Calendar, I).Label_UTC;
            begin
               if Label >= First and then Label <= Last then
                  Visit (Key, Bar (Key, Label, I));
                  Remaining := Remaining - 1;
                  exit when Remaining = 0;
               end if;
            end;
         end loop;
      end Read;
   begin
      R.Admit (Target, Request, Calendar, Targets, Read'Access, Limits);
   end Generate;
end Replay_Test_Data;