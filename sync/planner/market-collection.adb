--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Bars;

package body Market.Collection is
   use type Bars.Data_Source;
   use type Bars.Data_Feed;
   use type Bars.Price_Adjustment;
   use type Storage.Series;

   procedure Check (Test : Boolean) is
   begin
      if not Test then
         raise Invalid_Input;
      end if;
   end Check;

   procedure Validate (Day : Date) is
   begin
      Bars.Validate_Timestamp (Day & "T00:00:00Z");
   end Validate;

   function Create_Calendar
     (Identity, Timezone : String; From_Date, Through_Date : Date;
      Sessions : Session_Lists.Vector; Session_Limit : Positive) return Session_Calendar
   is
      function Safe_Label (Text : String) return Boolean is
        (Text'Length in 1 .. 64 and then
         (for all C of Text => C in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '/' | '_' | '-' | '.' | '+'));
   begin
      Validate (From_Date);
      Validate (Through_Date);
      Check (From_Date <= Through_Date and then Safe_Label (Identity) and then Safe_Label (Timezone));
      Check (Session_Limit <= Max_Sessions and then Natural (Sessions.Length) <= Session_Limit);
      for I in Sessions.First_Index .. Sessions.Last_Index loop
         declare
            Item : constant Session := Sessions (I);
         begin
            Bars.Validate_Timestamp (Item.Label_UTC);
            Bars.Validate_Timestamp (Item.Eligible_UTC);
            Check (Item.Day >= From_Date and then Item.Day <= Through_Date and then Item.Day = Item.Label_UTC (1 .. 10)
                   and then Item.Eligible_UTC > Item.Label_UTC);
            if I > Sessions.First_Index then
               declare
                  Prior : constant Session := Sessions (I - 1);
               begin
                  Check (Prior.Day < Item.Day and then Prior.Eligible_UTC < Item.Eligible_UTC);
               end;
            end if;
         end;
      end loop;
      return (To_Unbounded_String (Identity), To_Unbounded_String (Timezone), From_Date, Through_Date, Sessions,
              Byte_Digest => <>);
   exception
      when Bars.Invalid_Bar => raise Invalid_Input;
   end Create_Calendar;

   function Identity (Calendar : Session_Calendar) return String is (To_String (Calendar.ID));
   function Timezone (Calendar : Session_Calendar) return String is (To_String (Calendar.Zone));
   function First_Date (Calendar : Session_Calendar) return Date is (Calendar.First);
   function Last_Date (Calendar : Session_Calendar) return Date is (Calendar.Last);
   function Session_Count (Calendar : Session_Calendar) return Natural is (Natural (Calendar.Sessions.Length));
   function Session_At (Calendar : Session_Calendar; Index : Positive) return Session is
     (Calendar.Sessions.Element (Index));
   function Exact_Byte_Digest (Calendar : Session_Calendar) return String is
     (if Calendar.Byte_Digest (1) = ' ' then "" else Calendar.Byte_Digest);

   --  Binary search between two session numbers. It relies on the order
   --  `Create_Calendar` enforces: days, and so label timestamps, strictly
   --  increase. Returns 0 when no session has exactly this label.
   function Locate
     (Calendar : Session_Calendar; First, Last : Positive; Label_UTC : Timestamp) return Natural
   is
      Low : Natural := First;
      High : Natural := Last;
   begin
      while Low <= High loop
         declare
            Mid : constant Positive := Low + (High - Low) / 2;
            Stamp : constant Timestamp := Calendar.Sessions (Mid).Label_UTC;
         begin
            if Stamp < Label_UTC then
               Low := Mid + 1;
            elsif Stamp > Label_UTC then
               High := Mid - 1;
            else
               return Mid;
            end if;
         end;
      end loop;
      return 0;
   end Locate;

   procedure Check_Window (Calendar : Session_Calendar; Item : Window) is
   begin
      Check (Item.First <= Item.Last and then Item.Last <= Calendar.Sessions.Last_Index);
   end Check_Window;

   function Includes
     (Calendar : Session_Calendar; Item : Window; Label_UTC : Timestamp) return Boolean is
   begin
      Check_Window (Calendar, Item);
      return Locate (Calendar, Item.First, Item.Last, Label_UTC) /= 0;
   end Includes;

   function Includes
     (Calendar : Session_Calendar; Item : Window; Label_UTC, Now_UTC : Timestamp) return Boolean
   is
      Index : Natural;
   begin
      Check_Window (Calendar, Item);
      Index := Locate (Calendar, Item.First, Item.Last, Label_UTC);
      return Index /= 0 and then Calendar.Sessions (Index).Eligible_UTC <= Now_UTC;
   end Includes;

   --  Ordinal in the proleptic Gregorian calendar (valid Day required).
   function Ordinal (Day : Date) return Natural is
      Y : constant Natural := Natural'Value (Day (1 .. 4)) - 1;
      M : constant Positive := Positive'Value (Day (6 .. 7));
      Prior : constant array (1 .. 12) of Natural := (0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334);
      Leap : constant Boolean := (Y + 1) mod 4 = 0 and then ((Y + 1) mod 100 /= 0 or else (Y + 1) mod 400 = 0);
   begin
      return 365 * Y + Y / 4 - Y / 100 + Y / 400 + Prior (M) + Natural'Value (Day (9 .. 10)) +
        (if M > 2 and then Leap then 1 else 0);
   end Ordinal;

   type Presence is array (Positive range <>) of Boolean;

   --  One query per call (per series when planning, per window when
   --  rechecking), limited to `Max_Query_Rows`; a bounded reader is asked
   --  for one more row, so an overflow raises `Limit_Exceeded` instead of
   --  being truncated. Bars whose timestamp is not a session label of the
   --  window do not count as present.
   function Observed
     (DB : Storage.Database'Class; Calendar : Session_Calendar; Item : Window;
      Checkpoint : access procedure) return Presence
   is
      First : constant Timestamp := Calendar.Sessions (Item.First).Label_UTC;
      Last : constant Timestamp := Calendar.Sessions (Item.Last).Label_UTC;
      Seen : Presence (Item.First .. Item.Last) := (others => False);
      Rows : Natural := 0;
      procedure Mark (Bar : Bars.Bar) is
         Index : constant Natural := Locate (Calendar, Item.First, Item.Last, Bars.Timestamp (Bar));
      begin
         Rows := Rows + 1;
         if Rows > Max_Query_Rows then
            raise Limit_Exceeded;
         end if;
         if Checkpoint /= null then
            Checkpoint.all;
         end if;
         if Index /= 0 then
            Seen (Index) := True;
         end if;
      end Mark;
   begin
      if Checkpoint /= null then
         Checkpoint.all;
      end if;
      if DB in Storage.Bounded_Reader'Class then
         Storage.Bounded_Reader'Class (DB).Query (Item.Key, First, Last, Max_Query_Rows + 1, Mark'Access);
      else
         DB.Query (Item.Key, First, Last, Mark'Access);
      end if;
      return Seen;
   end Observed;

   function Count_Missing
     (DB : Storage.Database'Class; Calendar : Session_Calendar; Item : Window;
      Checkpoint : access procedure := null) return Natural
   is
      Count : Natural := 0;
   begin
      Check_Window (Calendar, Item);
      for Present of Observed (DB, Calendar, Item, Checkpoint) loop
         if not Present then
            Count := Count + 1;
         end if;
      end loop;
      return Count;
   end Count_Missing;

   function Earlier (Left, Right : Storage.Series) return Boolean is
     (if Left.Symbol /= Right.Symbol then Left.Symbol < Right.Symbol
      elsif Left.Provider /= Right.Provider then Left.Provider < Right.Provider
      elsif Left.Feed /= Right.Feed then Left.Feed < Right.Feed
      elsif Left.Adjustment /= Right.Adjustment then Left.Adjustment < Right.Adjustment
      elsif Left.Timeframe /= Right.Timeframe then Left.Timeframe < Right.Timeframe
      elsif Left.Currency /= Right.Currency then Left.Currency < Right.Currency
      else Left.Asof < Right.Asof);
   package Sorting is new Series_Lists.Generic_Sorting (Earlier);

   --  Planning, in order:
   --  1. Sessions in the date range whose bars are not yet released
   --     (`Eligible_UTC` after Now_UTC) are deferred. Eligible times
   --     strictly increase, so the released ones form one contiguous run.
   --  2. Series are sorted, so the plan does not depend on the order of
   --     Targets, and duplicates are rejected.
   --  3. Each series' stored bars are read once over that run, and the
   --     missing sessions are grouped into windows: maximal runs of
   --     consecutive missing sessions, split after `Sessions_Per_Window`
   --     sessions or before a session `Days_Per_Window` or more calendar
   --     days after the window's first day, so each window fits one
   --     collection request.
   --  Any limit violation fails the whole plan; no partial plan is
   --  returned.
   function Build
     (DB : Storage.Database'Class; Calendar : Session_Calendar; Targets : Series_Lists.Vector;
      From_Date, Through_Date : Date; Now_UTC : Timestamp; Limits : Bounds;
      Checkpoint : access procedure := null; Days_Per_Window : Positive := Positive'Last) return Plan
   is
      First, Last : Natural := 0;
      Deferred : Natural := 0;
      Result : Plan;
   begin
      Validate (From_Date);
      Validate (Through_Date);
      Bars.Validate_Timestamp (Now_UTC);
      Check (Length (Calendar.ID) > 0 and then Calendar.First <= From_Date and then
             From_Date <= Through_Date and then Through_Date <= Calendar.Last);
      Check (Limits.Series_Limit <= Max_Series and then Limits.Window_Limit <= Max_Windows and then
             Limits.Sessions_Per_Window <= Max_Sessions);
      Check (Natural (Targets.Length) in 1 .. Limits.Series_Limit);

      for I in Calendar.Sessions.First_Index .. Calendar.Sessions.Last_Index loop
         declare
            Item : constant Session := Calendar.Sessions (I);
         begin
            if Item.Day >= From_Date and then Item.Day <= Through_Date then
               if Item.Eligible_UTC <= Now_UTC then
                  if First = 0 then
                     First := I;
                  end if;
                  Last := I;
               else
                  Deferred := Deferred + 1;
               end if;
            end if;
         end;
      end loop;
      Result.Totals.Deferred := Deferred * Natural (Targets.Length);

      declare
         Ordered : Series_Lists.Vector := Targets;
      begin
         Sorting.Sort (Ordered);
         for I in Ordered.First_Index .. Ordered.Last_Index loop
            Check (I = Ordered.First_Index or else Ordered (I - 1) /= Ordered (I));
            Bars.Validate_Symbol (To_String (Ordered (I).Symbol));
         end loop;
         for Key of Ordered loop
            declare
               Have : constant Presence := (if First = 0 then (1 .. 0 => False)
                                            else Observed (DB, Calendar, (Key, First, Last), Checkpoint));
               Detail : Series_Coverage := (Key, (Deferred => Deferred, others => 0), 0);
               Start : Natural := 0;
               Start_Day : Natural := 0;
               procedure Close_Window (Stop : Positive) is
               begin
                  if Natural (Result.Windows.Length) >= Limits.Window_Limit then
                     raise Limit_Exceeded;
                  end if;
                  Result.Windows.Append (Window'(Key, Start, Stop));
                  Detail.Windows := Detail.Windows + 1;
                  Start := 0;
               end Close_Window;
            begin
               for I in Have'Range loop
                  Detail.Counts.Expected := Detail.Counts.Expected + 1;
                  if Have (I) then
                     Detail.Counts.Existing := Detail.Counts.Existing + 1;
                     if Start /= 0 then
                        Close_Window (I - 1);
                     end if;
                  else
                     Detail.Counts.Missing := Detail.Counts.Missing + 1;
                     declare
                        Day : constant Natural := Ordinal (Calendar.Sessions (I).Day);
                     begin
                        if Start /= 0 and then Day - Start_Day >= Days_Per_Window then
                           Close_Window (I - 1);
                        end if;
                        if Start = 0 then
                           Start := I;
                           Start_Day := Day;
                        end if;
                     end;
                     if I - Start + 1 = Limits.Sessions_Per_Window then
                        Close_Window (I);
                     end if;
                  end if;
               end loop;
               if Start /= 0 then
                  Close_Window (Last);
               end if;
               Result.By_Series.Append (Detail);
               Result.Totals.Expected := Result.Totals.Expected + Detail.Counts.Expected;
               Result.Totals.Existing := Result.Totals.Existing + Detail.Counts.Existing;
               Result.Totals.Missing := Result.Totals.Missing + Detail.Counts.Missing;
            end;
         end loop;
      end;
      return Result;
   exception
      when Bars.Invalid_Bar => raise Invalid_Input;
   end Build;
end Market.Collection;