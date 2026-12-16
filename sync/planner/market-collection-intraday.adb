--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar.Formatting;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Bars;

package body Market.Collection.Intraday is
   use Ada.Calendar;
   use type Storage.Series;

   function UTC (Label : Timestamp) return Time is
   begin
      Bars.Validate_Timestamp (Label);
      return Formatting.Value (Label (1 .. 10) & ' ' & Label (12 .. 19), Time_Zone => 0);
   exception
      when Bars.Invalid_Bar | Constraint_Error | Time_Error => raise Invalid_Input;
   end UTC;

   function Image (Value : Time) return Timestamp is
      S : constant String := Formatting.Image (Value, Time_Zone => 0);
   begin
      return S (1 .. 10) & 'T' & S (12 .. 19) & 'Z';
   end Image;

   function Identity (Calendar : Schedule) return String is (Identity (Calendar.Header));
   function Timezone (Calendar : Schedule) return String is (Timezone (Calendar.Header));
   function Exact_Byte_Digest (Calendar : Schedule) return String is (Exact_Byte_Digest (Calendar.Header));
   function Covers (Calendar : Schedule; From_Date, Through_Date : Date) return Boolean is
   begin
      Bars.Validate_Timestamp (From_Date & "T00:00:00Z");
      Bars.Validate_Timestamp (Through_Date & "T00:00:00Z");
      return Length (Calendar.Header.ID) > 0 and then Calendar.Header.First <= From_Date and then
        From_Date <= Through_Date and then Through_Date <= Calendar.Header.Last;
   exception
      when Bars.Invalid_Bar => return False;
   end Covers;

   function First_Date (Calendar : Schedule) return Date is (First_Date (Calendar.Header));
   function Last_Date (Calendar : Schedule) return Date is (Last_Date (Calendar.Header));
   function Interval_Count (Calendar : Schedule) return Natural is (Calendar.Spans.Last_Index);
   function Interval_At (Calendar : Schedule; Index : Positive) return Interval is
     (Calendar.Spans.Element (Index));

   --  GNAT's internal time range can exceed its printable year range.
   Latest : constant Time := UTC ("2399-12-31T23:59:59Z");

   function Release_Time (Start : Time; Lag : Delay_Seconds) return Time is
   begin
      Check (Start <= Latest - Duration (60 + Lag));
      return Start + Duration (60 + Lag);
   exception
      when Time_Error => raise Invalid_Input;
   end Release_Time;

   function Release_At (Label : Timestamp; Lag : Delay_Seconds) return Timestamp is
   begin
      Check (Label (18 .. 19) = "00");
      return Image (Release_Time (UTC (Label), Lag));
   end Release_At;

   function Create (Identity, Timezone : String; From_Date, Through_Date : Date;
                    Intervals : Interval_Lists.Vector) return Schedule
   is
      Header : constant Session_Calendar := Create_Calendar
        (Identity, Timezone, From_Date, Through_Date, Session_Lists.Empty_Vector, Max_Sessions);
      Prior : Date := (others => ' ');
      Stop : Timestamp := (others => ' ');
      Sessions : Natural := 0;
   begin
      Check (Intervals.Last_Index <= Max_Intervals and then
             UTC (From_Date & "T00:00:00Z") <= UTC (Through_Date & "T00:00:00Z"));
      for Span of Intervals loop
         Check (Span.Day >= From_Date and then Span.Day <= Through_Date and then Span.Day >= Prior and then
                Span.Day = Span.Open_UTC (1 .. 10) and then Span.Open_UTC >= Stop and then
                Span.Open_UTC < Span.Close_UTC and then Span.Open_UTC (18 .. 19) = "00" and then
                Span.Close_UTC (18 .. 19) = "00" and then UTC (Span.Close_UTC) - UTC (Span.Open_UTC) <= 86_400.0);
         if Span.Day /= Prior then
            Sessions := Sessions + 1;
            Check (Sessions <= Max_Sessions);
         end if;
         Prior := Span.Day;
         Stop := Span.Close_UTC;
      end loop;
      return (Header, Intervals);
   exception
      when Time_Error | Constraint_Error => raise Invalid_Input;
   end Create;

   --  Merge a stream of present labels with an implicit contiguous range.
   --  Cursor is the first not yet accounted-for minute. Non-minute rows
   --  consume query capacity but cannot cover a label. Resume the scan at
   --  the next whole minute after the last row, not at a query-sized gap.
   procedure Scan
     (DB : Storage.Timestamp_Reader'Class; Key : Storage.Series; Start : Time;
      Minutes, Query_Rows : Positive; Queries, Rows, Existing : in out Natural;
      Checkpoint : access procedure; Missing : access procedure (Offset, Count : Natural))
   is
      Last : constant Timestamp := Image (Start + Duration ((Minutes - 1) * 60));
      Cursor, Resume, Seen : Natural := 0;
      procedure Visit (Stamp : String) is
         Index : constant Natural := Natural (UTC (Stamp) - Start) / 60;
      begin
         Seen := Seen + 1;
         Rows := Rows + 1;
         Resume := Index + 1;
         if Stamp (Stamp'Last - 2 .. Stamp'Last - 1) = "00" then
            if Missing /= null and then Index > Cursor then
               Missing (Cursor, Index - Cursor);
            end if;
            Cursor := Index + 1;
            Existing := Existing + 1;
         end if;
      end Visit;
   begin
      while Resume < Minutes loop
         if Checkpoint /= null then
            Checkpoint.all;
         end if;
         Seen := 0;
         Queries := Queries + 1;
         DB.Query_Timestamps (Key, Image (Start + Duration (Resume * 60)), Last, Query_Rows, Visit'Access);
         exit when Seen < Query_Rows;
      end loop;
      if Missing /= null and then Cursor < Minutes then
         Missing (Cursor, Minutes - Cursor);
      end if;
   end Scan;

   function Count_Missing
     (DB : Storage.Timestamp_Reader'Class; Item : Gap; Query_Rows : Positive;
      Checkpoint : access procedure := null) return Natural
   is
      Queries, Rows, Existing : Natural := 0;
      Start : constant Time := UTC (Item.First);
   begin
      Check (Query_Rows <= Max_Query_Rows and then Item.Minutes <= Max_Length and then
             Item.First (18 .. 19) = "00" and then UTC (Item.Last) - Start = Duration ((Item.Minutes - 1) * 60));
      Scan (DB, Item.Key, Start, Item.Minutes, Query_Rows, Queries, Rows, Existing, Checkpoint, null);
      return Item.Minutes - Existing;
   exception
      when Time_Error => raise Invalid_Input;
   end Count_Missing;

   function Build
     (DB : Storage.Timestamp_Reader'Class; Calendar : Schedule; Targets : Series_Lists.Vector;
      From_Date, Through_Date : Date; Now_UTC : Timestamp; Lag : Delay_Seconds; Limits : Bounds;
      Checkpoint : access procedure := null) return Minute_Plan
   is
      Snapshot : constant Time := UTC (Now_UTC);
      Result : Minute_Plan;
      Scheduled : Natural := 0;

      procedure Process (Detail : in out Series_Coverage; Span : Interval) is
         Start : constant Time := UTC (Span.Open_UTC);
         Stop : constant Time := UTC (Span.Close_UTC);
         Length : constant Positive := Integer (Stop - Start) / 60;
         Final_Release : constant Time := Release_Time (Stop - 60.0, Lag);
         --  Clamp before subtraction: no conversion of multi-year spans to
         --  Integer. Whole seconds divided by 60 admit only completed bars.
         Ready : constant Natural :=
           (if Snapshot >= Final_Release then Length
            elsif Snapshot < Start + Duration (Lag) then 0
            else Integer (Snapshot - (Start + Duration (Lag))) / 60);
         Counts : Coverage renames Detail.Counts;

         procedure Emit (Offset, Count : Natural) is
            First : Natural := Offset;
         begin
            while First < Offset + Count loop
               if Result.Windows.Last_Index >= Limits.Window_Limit then
                  raise Limit_Exceeded;
               end if;
               declare
                  Size : constant Positive := Natural'Min (Limits.Minutes_Per_Window, Offset + Count - First);
                  Finish : constant Time := Start + Duration ((First + Size) * 60);
               begin
                  Result.Windows.Append (Gap'(Detail.Key, Image (Start + Duration (First * 60)),
                                             Image (Finish - 60.0), Image (Release_Time (Finish - 60.0, Lag)), Size));
                  Detail.Windows := Detail.Windows + 1;
                  First := First + Size;
               end;
            end loop;
         end Emit;
      begin
         if Checkpoint /= null then
            Checkpoint.all;
         end if;
         Scheduled := Scheduled + Length;
         if Scheduled > Limits.Minute_Limit then
            raise Limit_Exceeded;
         end if;
         Counts.Expected := Counts.Expected + Ready;
         Counts.Deferred := Counts.Deferred + Length - Ready;
         if Ready > 0 then
            Scan (DB, Detail.Key, Start, Ready, Limits.Query_Rows, Result.Queries, Result.Rows,
                  Counts.Existing, Checkpoint, Emit'Access);
         end if;
      exception
         when Time_Error => raise Invalid_Input;
      end Process;
   begin
      Check (Covers (Calendar, From_Date, Through_Date) and then
             UTC (From_Date & "T00:00:00Z") <= UTC (Through_Date & "T00:00:00Z") and then
             Limits.Series_Limit <= Max_Series and then Targets.Last_Index in 1 .. Limits.Series_Limit and then
             Limits.Minute_Limit <= Max_Minutes and then Limits.Window_Limit <= Max_Gaps and then
             Limits.Minutes_Per_Window <= Max_Length and then Limits.Query_Rows <= Max_Query_Rows);
      declare
         Ordered : Series_Lists.Vector := Targets;
      begin
         Sorting.Sort (Ordered);
         for I in 1 .. Ordered.Last_Index loop
            begin
               Storage.Validate (Ordered (I));
            exception
               when Storage.Invalid_Input => raise Invalid_Input;
            end;
            Check (Ordered (I).Timeframe = "1Min" and then (I = 1 or else Ordered (I - 1) /= Ordered (I)));
         end loop;
         for Key of Ordered loop
            declare
               Detail : Series_Coverage := (Key, others => <>);
               Counts : Coverage renames Detail.Counts;
               Total : Coverage renames Result.Totals;
            begin
               for Span of Calendar.Spans loop
                  if Span.Day >= From_Date and then Span.Day <= Through_Date then
                     Process (Detail, Span);
                  end if;
               end loop;
               Counts.Missing := Counts.Expected - Counts.Existing;
               Total.Expected := Total.Expected + Counts.Expected;
               Total.Deferred := Total.Deferred + Counts.Deferred;
               Total.Existing := Total.Existing + Counts.Existing;
               Total.Missing := Total.Missing + Counts.Missing;
               Result.By_Series.Append (Detail);
            end;
         end loop;
      end;
      return Result;
   exception
      when Time_Error => raise Invalid_Input;
   end Build;
end Market.Collection.Intraday;
