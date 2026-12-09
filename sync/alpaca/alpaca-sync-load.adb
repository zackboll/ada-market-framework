--  SPDX-License-Identifier: Apache-2.0

with Ada.Directories;
with Ada.Streams.Stream_IO;
with Alpaca.JSON;
with GNAT.OS_Lib;

separate (Alpaca.Sync)
function Load (Path : String) return Settings is
   use Alpaca.JSON;
   use type J.Kind;
   use type Node;
   package IO renames Ada.Streams.Stream_IO;
   package D renames Ada.Directories;

   function Safe_Path (Name : String) return Boolean is
     (Name'Length in 1 .. 4_095 and then (for all C of Name => C >= ' ' and then C /= ASCII.DEL));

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

   function Calendar_From (Name : String; Session_Limit : Positive;
                           From_Date, Through_Date : Planning.Date) return Planning.Session_Calendar is
      Data : constant String := Read (Name, 524_288);
      --  Root + six fields, plus one object and three fields per session.
      Doc : Document (J.Node_Index (7 + 4 * Session_Limit), Data'Length);
      Sessions : Planning.Session_Lists.Vector;
      First_Date, Last_Date : Planning.Date;
      List, Item : Node;
   begin
      Parse (Doc, Data);
      Object_Size (Doc, J.Root, 6);
      Require_Config (Bounded (Doc, J.Root, "schema_version", 1, 1) = 1);
      First_Date := Field_Text (Doc, J.Root, "from_date");
      Last_Date := Field_Text (Doc, J.Root, "through_date");
      Require_Config (From_Date >= First_Date and then Through_Date <= Last_Date);
      List := Field (Doc, J.Root, "sessions");
      Require_Config (Kind (Doc, List) = J.Array_Kind and then Size (Doc, List) <= Session_Limit);
      Item := First (Doc, List);
      while Item /= J.No_Node loop
         Object_Size (Doc, Item, 3);
         Sessions.Append (Planning.Session'(Field_Text (Doc, Item, "date"),
                                           Field_Text (Doc, Item, "label_utc"),
                                           Field_Text (Doc, Item, "eligible_utc")));
         Item := Next (Doc, Item);
      end loop;
      return Planning.Create_Calendar (Field_Text (Doc, J.Root, "calendar_id"),
                Field_Text (Doc, J.Root, "timezone"), First_Date, Last_Date, Sessions, Session_Limit);
   end Calendar_From;

   Data : constant String := Read (Path, 16_384);
   Doc : Document (Nodes_For (Data'Length), Data'Length);
   Result : Settings;
   Series, Caps, List, Item : Node;
   Session_Limit : Positive;
begin
   Parse (Doc, Data);
   Object_Size (Doc, J.Root, 9);
   Require_Config (Bounded (Doc, J.Root, "schema_version", 1, 1) = 1);
   Result.From_Date := Field_Text (Doc, J.Root, "from_date");
   Result.Through_Date := Field_Text (Doc, J.Root, "through_date");
   Result.Archive := To_Unbounded_String (Field_Text (Doc, J.Root, "archive_directory"));
   Require_Config (Safe_Path (To_String (Result.Archive)) and then
                   GNAT.OS_Lib.Is_Absolute_Path (To_String (Result.Archive)));
   Result.Page_Limit := Bounded (Doc, J.Root, "page_limit", 1, 10_000);
   Series := Field (Doc, J.Root, "series");
   Object_Size (Doc, Series, 7);
   Require_Config (Field_Text (Doc, Series, "provider") = "alpaca" and then
                   Field_Text (Doc, Series, "feed") = "sip" and then
                   Field_Text (Doc, Series, "adjustment") = "raw" and then
                   Field_Text (Doc, Series, "sort") = "asc");
   Caps := Field (Doc, J.Root, "bounds");
   Object_Size (Doc, Caps, 13);
   Session_Limit := Bounded (Doc, Caps, "max_calendar_sessions", 1, Planning.Max_Sessions);
   Result.Plan_Bounds :=
     (Bounded (Doc, Caps, "max_symbols", 1, Planning.Max_Series),
      Bounded (Doc, Caps, "max_windows", 1, Planning.Max_Windows),
      Bounded (Doc, Caps, "max_sessions_per_window", 1, Planning.Max_Sessions));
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
   Require_Config (Kind (Doc, List) = J.Array_Kind and then Size (Doc, List) in 1 .. Result.Plan_Bounds.Series_Limit);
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
      Require_Config (Safe_Path (Ref));
      Result.Calendar := Calendar_From
        ((if GNAT.OS_Lib.Is_Absolute_Path (Ref) then Ref else D.Containing_Directory (D.Full_Name (Path)) & '/' & Ref),
         Session_Limit, Result.From_Date, Result.Through_Date);
   end;
   return Result;
exception
   when Error | Planning.Invalid_Input | Constraint_Error | IO.Name_Error | IO.Use_Error | IO.Device_Error |
        IO.End_Error =>
      raise Invalid_Configuration;
end Load;