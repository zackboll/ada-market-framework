--  SPDX-License-Identifier: Apache-2.0

with Ada.Directories;
with Ada.Streams.Stream_IO;
with Alpaca.JSON;
with GNAT.OS_Lib;
with Market.Collection.Calendars;
with Market.Collection.Intraday.Calendars;

separate (Alpaca.Sync)
function Load (Path : String) return Settings is
   use Alpaca.JSON;
   use type J.Kind;
   use type Node;
   package IO renames Ada.Streams.Stream_IO;
   package D renames Ada.Directories;

   function Safe_Path (Name : String) return Boolean is
     (Name'Length in 1 .. 4_095 and then (for all C of Name => C >= ' ' and then C /= ASCII.DEL));

   --  For new configurations reject ambiguous components before planning;
   --  filesystem ownership and Git exclusion remain publication checks.
   function Clean (Name : String) return Boolean is
      Start : Positive := Name'First + Boolean'Pos (Name (Name'First) = '/');
   begin
      for I in Start .. Name'Last + 1 loop
         if I > Name'Last or else Name (I) = '/' then
            if I - Start not in 1 .. 255 or else Name (Start .. I - 1) in "." | ".." then
               return False;
            end if;
            Start := I + 1;
         end if;
      end loop;
      return True;
   end Clean;

   function Read (Name : String; Cap : Positive) return String is
      use Ada.Streams;
      use type IO.Count;
      File : IO.File_Type;
      Chunk : Stream_Element_Array (1 .. 8_192);
      Last : Stream_Element_Offset;
   begin
      Require_Config (Safe_Path (Name) and then GNAT.OS_Lib.Is_Regular_File (Name));
      IO.Open (File, IO.In_File, Name);
      declare
         Bytes : constant IO.Count := IO.Size (File);
         Used : Natural := 0;
      begin
         Require_Config (Bytes in 1 .. IO.Count (Cap));
         return Text : String (1 .. Natural (Bytes)) do
            while Used < Text'Length loop
               IO.Read (File, Chunk (1 .. Stream_Element_Offset'Min
                 (Chunk'Length, Stream_Element_Offset (Text'Length - Used))), Last);
               Require_Config (Last > 0);
               for I in 1 .. Last loop
                  Text (Used + Integer (I)) := Character'Val (Chunk (I));
               end loop;
               Used := Used + Natural (Last);
            end loop;
            Require_Config (IO.End_Of_File (File) and then IO.Size (File) = Bytes);
            IO.Close (File);
         end return;
      end;
   exception
      when others =>
         if IO.Is_Open (File) then
            IO.Close (File);
         end if;
         raise;
   end Read;

   procedure Object_Size (Doc : Document; Item : Node; Fields : Positive) is
   begin
      Require_Config (Kind (Doc, Item) = J.Object_Kind and then Size (Doc, Item) = Fields);
   end Object_Size;

   function Field_Text (Doc : Document; Item : Node; Key : String) return String is
     (Text (Doc, Field (Doc, Item, Key)));

   function Bounded (Doc : Document; Item : Node; Key : String; Low, High : Natural) return Natural is
      Value : constant Long_Long_Integer := Integer_64 (Doc, Field (Doc, Item, Key));
   begin
      Require_Config (Value in Long_Long_Integer (Low) .. Long_Long_Integer (High));
      return Natural (Value);
   end Bounded;

   Data : constant String := Read (Path, 16_384);
   Doc : Document (Nodes_For (Data'Length), Data'Length);
   Result : Settings;
   Series, Caps, List, Item : Node;
   Session_Limit, Interval_Limit : Positive := 1;
   Intraday : Boolean;
begin
   Parse (Doc, Data);
   Intraday := Bounded (Doc, J.Root, "schema_version", 1, 2) = 2;
   Object_Size (Doc, J.Root, (if Intraday then 10 else 9));
   if Intraday then
      Result.Profile := Requests.One_Minute;
      Result.Lag := Bounded (Doc, J.Root, "eligibility_delay_seconds", 0, Minutes.Delay_Seconds'Last);
   end if;
   Result.From_Date := Field_Text (Doc, J.Root, "from_date");
   Result.Through_Date := Field_Text (Doc, J.Root, "through_date");
   Result.Archive := To_Unbounded_String (Field_Text (Doc, J.Root, "archive_directory"));
   Require_Config (Safe_Path (To_String (Result.Archive)) and then
                   GNAT.OS_Lib.Is_Absolute_Path (To_String (Result.Archive)) and then
                   (not Intraday or else Clean (To_String (Result.Archive))));
   Result.Page_Limit := Bounded (Doc, J.Root, "page_limit", 1, 10_000);
   Series := Field (Doc, J.Root, "series");
   Object_Size (Doc, Series, 7);
   Require_Config (Field_Text (Doc, Series, "provider") = "alpaca" and then
                   Field_Text (Doc, Series, "feed") = "sip" and then
                   Field_Text (Doc, Series, "adjustment") = "raw" and then
                   Field_Text (Doc, Series, "sort") = "asc");
   Caps := Field (Doc, J.Root, "bounds");
   Object_Size (Doc, Caps, (if Intraday then 16 else 13));
   Session_Limit := Bounded (Doc, Caps, "max_calendar_sessions", 1, Planning.Max_Sessions);
   if Intraday then
      Interval_Limit := Bounded (Doc, Caps, "max_calendar_intervals", 1, Minutes.Max_Intervals);
      Result.Minute_Bounds :=
        (Bounded (Doc, Caps, "max_symbols", 1, Planning.Max_Series),
         Bounded (Doc, Caps, "max_planned_minutes", 1, Minutes.Max_Minutes),
         Bounded (Doc, Caps, "max_windows", 1, Minutes.Max_Gaps),
         Bounded (Doc, Caps, "max_minutes_per_window", 1, Minutes.Max_Length),
         Bounded (Doc, Caps, "max_query_rows", 1, Planning.Max_Query_Rows));
   else
      Result.Plan_Bounds :=
        (Bounded (Doc, Caps, "max_symbols", 1, Planning.Max_Series),
         Bounded (Doc, Caps, "max_windows", 1, Planning.Max_Windows),
         Bounded (Doc, Caps, "max_sessions_per_window", 1, Planning.Max_Sessions));
   end if;
   Result.Total_Attempts := Bounded (Doc, Caps, "max_http_attempts", 1, Max_HTTP_Attempts);
   Result.Total_Seconds := Bounded (Doc, Caps, "sync_timeout_seconds", 1, Max_Seconds);
   --  All collector bounds are checked by Requests.Parse in Validate.
   Result.Request_Bounds :=
     (Pages => Bounded (Doc, Caps, "max_pages", 1, Natural'Last),
      Bars => Bounded (Doc, Caps, "max_bars", 1, Natural'Last),
      Response_Bytes => Bounded (Doc, Caps, "max_response_bytes_per_page", 1, Natural'Last),
      Attempts => Bounded (Doc, Caps, "max_attempts_per_page", 1, Natural'Last),
      Timeout_Seconds => Bounded (Doc, Caps, "request_timeout_seconds", 1, Natural'Last),
      Run_Seconds => Bounded (Doc, Caps, "run_timeout_seconds", 1, Natural'Last),
      Interval_MS => Bounded (Doc, Caps, "min_request_interval_milliseconds", 0, Natural'Last));

   List := Field (Doc, J.Root, "symbols");
   Require_Config (Kind (Doc, List) = J.Array_Kind and then Size (Doc, List) in 1 ..
                   (if Intraday then Result.Minute_Bounds.Series_Limit else Result.Plan_Bounds.Series_Limit));
   Item := First (Doc, List);
   while Item /= J.No_Node loop
      declare
         Key : constant Storage.Series :=
           (Provider => Market.Bars.Alpaca, Symbol => To_Unbounded_String (Text (Doc, Item)),
            Feed => SIP, Adjustment => Raw, Timeframe => To_Unbounded_String (Field_Text (Doc, Series, "timeframe")),
            Currency => To_Unbounded_String (Field_Text (Doc, Series, "currency")),
            Asof => To_Unbounded_String (Field_Text (Doc, Series, "asof")));
      begin
         Require_Config (not Result.Targets.Contains (Key));
         Result.Targets.Append (Key);
      end;
      Item := Next (Doc, Item);
   end loop;
   Validate (Result);
   declare
      Ref : constant String := Field_Text (Doc, J.Root, "session_calendar");
   begin
      Require_Config (Safe_Path (Ref) and then (not Intraday or else Clean (Ref)));
      declare
         Name : constant String := (if GNAT.OS_Lib.Is_Absolute_Path (Ref) then Ref
                                    else D.Containing_Directory (D.Full_Name (Path)) & '/' & Ref);
      begin
         if Intraday then
            Result.Schedule := Minutes.Calendars.Decode
              (Read (Name, Minutes.Calendars.Max_Bytes), Session_Limit, Interval_Limit);
            Require_Config (Minutes.Covers (Result.Schedule, Result.From_Date, Result.Through_Date));
         else
            Result.Calendar := Market.Collection.Calendars.Decode
              (Read (Name, Market.Collection.Calendars.Max_Bytes), Session_Limit).Calendar;
            Require_Config (Result.From_Date >= Planning.First_Date (Result.Calendar) and then
                            Result.Through_Date <= Planning.Last_Date (Result.Calendar));
         end if;
      end;
   end;
   return Result;
exception
   when Error | Planning.Invalid_Input | Market.Collection.Calendars.Invalid_Calendar |
        Constraint_Error | IO.Name_Error | IO.Use_Error | IO.Device_Error |
        IO.End_Error =>
      raise Invalid_Configuration;
end Load;