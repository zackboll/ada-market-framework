--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar.Arithmetic;
with Ada.Calendar.Formatting;
with Ada.Strings.Fixed;

package body Alpaca.Times is
   use Ada.Calendar;
   use Ada.Calendar.Formatting;

   function Digits_Value (Text : String) return Natural is
   begin
      Require (Text'Length > 0 and then (for all C of Text => C in '0' .. '9'),
               "invalid timestamp digits");
      return Natural'Value (Text);
   end Digits_Value;

   function UTC_Image (Value : Time) return Timestamp is
      S : constant String := Ada.Calendar.Formatting.Image (Value, Time_Zone => 0);
   begin
      return S (1 .. 10) & 'T' & S (12 .. 19) & 'Z';
   end UTC_Image;

   function Normalize (Text : String) return Timestamp is
      S : constant String (1 .. Text'Length) := Text;
      Pos : Positive := 20;
      Offset : Integer := 0;
      Local : Time;
   begin
      Require (S'Length >= 20 and then S (5) = '-' and then S (8) = '-' and then
               S (11) in 'T' | 't' and then S (14) = ':' and then S (17) = ':',
               "invalid RFC3339 timestamp");
      Local := Time_Of
        (Year_Number (Digits_Value (S (1 .. 4))),
         Month_Number (Digits_Value (S (6 .. 7))),
         Day_Number (Digits_Value (S (9 .. 10))),
         Hour_Number (Digits_Value (S (12 .. 13))),
         Minute_Number (Digits_Value (S (15 .. 16))),
         Second_Number (Digits_Value (S (18 .. 19))),
         Time_Zone => 0);
      Require (UTC_Image (Local) (1 .. 10) = S (1 .. 10), "invalid calendar date");

      if S (Pos) = '.' then
         Pos := Pos + 1;
         Require (Pos <= S'Last and then S (Pos) in '0' .. '9',
                  "invalid fractional timestamp");
         while Pos <= S'Last and then S (Pos) in '0' .. '9' loop
            Require (S (Pos) = '0', "nonzero fractional timestamp is unsupported");
            Pos := Pos + 1;
         end loop;
      end if;
      Require (Pos <= S'Last, "timestamp needs a UTC offset");
      if S (Pos) in 'Z' | 'z' then
         Require (Pos = S'Last, "invalid timestamp suffix");
      else
         Require (S (Pos) in '+' | '-' and then S'Last = Pos + 5 and then
                  S (Pos + 3) = ':', "invalid timestamp offset");
         declare
            Hours : constant Hour_Number := Digits_Value (S (Pos + 1 .. Pos + 2));
            Minutes : constant Minute_Number := Digits_Value (S (Pos + 4 .. Pos + 5));
         begin
            Offset := Hours * 3600 + Minutes * 60;
            if S (Pos) = '-' then
               Offset := -Offset;
            end if;
         end;
      end if;
      return UTC_Image (Local - Duration (Offset));
   exception
      when Constraint_Error | Time_Error =>
         raise Error with "invalid or unsupported RFC3339 timestamp";
   end Normalize;

   function Minute_End (Label_Text : Timestamp) return Timestamp is
   begin
      Require (Label_Text (18 .. 19) = "00" and then Normalize (Label_Text) = Label_Text,
               "one-minute label must align to a whole UTC minute");
      declare
         Start : constant Time := Value (Label_Text (1 .. 10) & ' ' & Label_Text (12 .. 19), Time_Zone => 0);
         Last : constant Timestamp := UTC_Image (Start + 60.0);
      begin
         --  Formatting and Calendar arithmetic may support different ranges
         --  on a given runtime. Require a forward, admissible UTC result.
         Require (Last > Label_Text and then Normalize (Last) = Last, "minute end outside calendar range");
         return Last;
      end;
   exception
      when Constraint_Error | Time_Error => raise Error with "minute end outside calendar range";
   end Minute_End;

   function Retry_Wait
     (Retry_After, Rate_Reset : String; Now : Time) return Duration
   is
      --  Unix epoch seconds fit well below this value throughout Calendar's
      --  range. Larger numbers are valid but cannot fit any run's budget.
      Large : constant Long_Long_Integer := 100_000_000_000;
      Too_Long : constant Duration := 121.0;
      Epoch : constant Time := Time_Of (1970, 1, 1, 0, 0, 0, Time_Zone => 0);

      function Unsigned (Text : String) return Long_Long_Integer is
         Result : Long_Long_Integer := 0;
      begin
         if Text = "" then
            return -1;
         end if;
         for C of Text loop
            if C not in '0' .. '9' then
               return -1;
            end if;
            if Result < Large then
               Result := Long_Long_Integer'Min
                 (Large, Result * 10 + Character'Pos (C) - Character'Pos ('0'));
            end if;
         end loop;
         return Result;
      end Unsigned;

      function HTTP_Date (Text : String) return Duration is
         use Ada.Strings.Fixed;
         S : constant String (1 .. Text'Length) := Text;
         Months : constant array (Positive range 1 .. 12) of String (1 .. 3) :=
           ("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec");
         Weekdays : constant array (Day_Name) of String (1 .. 3) :=
           ("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun");
         Full_Weekdays : constant array (Day_Name) of String (1 .. 9) :=
           ("Monday   ", "Tuesday  ", "Wednesday", "Thursday ", "Friday   ", "Saturday ", "Sunday   ");

         function UTC_Weekday (Stamp : Timestamp) return Day_Name is
            use Ada.Calendar.Arithmetic;
            Midnight : constant Time := Value (Stamp (1 .. 10) & " 00:00:00", Time_Zone => 0);
            Days : Day_Count;
            Remainder : Duration;
            Leaps : Leap_Seconds_Count;
         begin
            --  Formatting.Day_Of_Week interprets its argument in local time.
            --  HTTP dates are UTC; 1970-01-01 was a Thursday in UTC.
            Difference (Midnight, Epoch, Days, Remainder, Leaps);
            return Day_Name'Val ((Day_Name'Pos (Thursday) + Integer (Days)) mod 7);
         end UTC_Weekday;

         function Delay_For (Day, Month, Year, Hms, Weekday : String) return Duration is
         begin
            for M in Months'Range loop
               if Month = Months (M) then
                  declare
                     T : constant String := Normalize
                       (Year & '-' & (if M < 10 then "0" else "") &
                        Image (M) & '-' & Day & 'T' & Hms & 'Z');
                     Date : constant Time := Value
                       (T (1 .. 10) & ' ' & T (12 .. 19), Time_Zone => 0);
                  begin
                     if Weekdays (UTC_Weekday (T)) = Weekday then
                        return (if Date <= Now then 0.0 elsif Date >= Now + Too_Long then Too_Long
                                else Date - Now);
                     end if;
                  end;
               end if;
            end loop;
            return 0.0;
         end Delay_For;
      begin
         --  RFC 9110 IMF-fixdate, plus obsolete asctime and RFC 850 wire
         --  formats that HTTP recipients must also accept.
         if S'Length = 29 and then S (4 .. 5) = ", " and then S (8) = ' ' and then
           S (12) = ' ' and then S (17) = ' ' and then S (26 .. 29) = " GMT"
         then
            return Delay_For (S (6 .. 7), S (9 .. 11), S (13 .. 16), S (18 .. 25), S (1 .. 3));
         elsif S'Length = 24 and then S (4) = ' ' and then S (8) = ' ' and then
           S (11) = ' ' and then S (20) = ' '
         then
            return Delay_For ((if S (9) = ' ' then "0" & S (10) else S (9 .. 10)),
                              S (5 .. 7), S (21 .. 24), S (12 .. 19), S (1 .. 3));
         elsif S'Length in 30 .. 33 then
            declare
               Comma : constant Positive := S'Last - 23;
               Tail  : constant String (1 .. 23) := S (Comma + 1 .. S'Last);
            begin
               if S (Comma) = ',' and then Tail (1) = ' ' and then Tail (4) = '-' and then
                 Tail (8) = '-' and then Tail (11) = ' ' and then Tail (20 .. 23) = " GMT"
               then
                  for D in Day_Name loop
                     if Full_Weekdays (D) = S (1 .. Comma - 1) & (10 - Comma) * ' ' then
                        declare
                           Current : constant Natural := Digits_Value (UTC_Image (Now) (1 .. 4));
                           Y : Integer := (Current / 100) * 100 + Digits_Value (Tail (9 .. 10));
                        begin
                           if Y > Current + 50 then
                              Y := Y - 100;
                           elsif Y < Current - 49 then
                              Y := Y + 100;
                           end if;
                           return Delay_For (Tail (2 .. 3), Tail (5 .. 7), Image (Y),
                                             Tail (12 .. 19), Weekdays (D));
                        end;
                     end if;
                  end loop;
               end if;
            end;
         end if;
         return 0.0;
      exception
         when Error | Time_Error | Constraint_Error => return 0.0;
      end HTTP_Date;

      Seconds : constant Long_Long_Integer := Unsigned (Retry_After);
      Reset : constant Long_Long_Integer := Unsigned (Rate_Reset);
      Wait : Duration := (if Seconds < 0 then HTTP_Date (Retry_After)
                          elsif Seconds > 120 then Too_Long else Duration (Seconds));
   begin
      if Reset >= 0 then
         declare
            use Ada.Calendar.Arithmetic;
            Days : Day_Count;
            Remainder : Duration;
            Leaps : Leap_Seconds_Count;
            Whole : Long_Long_Integer;
         begin
            Difference (Now, Epoch, Days, Remainder, Leaps);
            Whole := Long_Long_Integer (Days) * 86_400;
            if Reset > Whole + Long_Long_Integer (Remainder) + 121 then
               return Too_Long;
            elsif Reset > Whole + Long_Long_Integer (Remainder) - 1 then
               Wait := Duration'Max (Wait, Duration (Reset - Whole) - Remainder);
            end if;
         end;
      end if;
      return Wait;
   end Retry_Wait;
end Alpaca.Times;