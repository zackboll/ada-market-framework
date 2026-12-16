--  SPDX-License-Identifier: Apache-2.0

with Ada.Streams.Stream_IO;
with Alpaca.JSON;

package body Alpaca.Requests is
   use Alpaca.JSON;
   use type J.Kind;
   use type Node;

   function Timeframe_Image (Profile : Bar_Timeframe) return String is
     (case Profile is when One_Day => "1Day", when One_Minute => "1Min");

   function Schema_Version (Profile : Bar_Timeframe) return Positive is
     (case Profile is when One_Day => 1, when One_Minute => 2);

   function Normalize_Label (Profile : Bar_Timeframe; Text : String) return Times.Timestamp is
   begin
      case Profile is
         when One_Day => return Times.Normalize (Text);
         when One_Minute =>
            declare
               Label : constant Times.Timestamp := Times.Normalize (Text);
               Last : constant Times.Timestamp := Times.Minute_End (Label);
               pragma Unreferenced (Last);
            begin
               return Label;
            end;
      end case;
   end Normalize_Label;

   procedure Check_Completed (Config : Request; Started : Times.Timestamp) is
   begin
      case Timeframe (Config) is
         when One_Day => null;
         when One_Minute =>
            Require (Times.Minute_End (End_At (Config)) <= Started,
                     "last requested minute has not ended");
      end case;
   end Check_Completed;

   function Encoded (Text : String) return String is
      Hex : constant String := "0123456789ABCDEF";
      Result : Unbounded_String;
   begin
      for C of Text loop
         if C in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '-' | '_' | '.' | '~' then
            Append (Result, C);
         else
            Append (Result, '%' & Hex (Character'Pos (C) / 16 + 1) &
                    Hex (Character'Pos (C) mod 16 + 1));
         end if;
      end loop;
      return To_String (Result);
   end Encoded;

   function Parse (Text : String) return Request is
      function Checked_Length return Positive is
      begin
         Require (Text'Length in 1 .. Max_Request_Bytes, "invalid request file size");
         return Text'Length;
      end Checked_Length;
      Bytes : constant Positive := Checked_Length;
      Doc : Document (Nodes_For (Bytes), Bytes);
      Root : constant Node := J.Root;
      Params, Caps, List, Item : Node;
      Count : Natural := 0;
      Joined : Unbounded_String;
      Config : Request;

      function Setting (Key : String) return String is
        (JSON.Text (Doc, Field (Doc, Params, Key)));

      function Bounded (Parent : Node; Key : String; Low, High : Natural) return Natural is
         N : constant Long_Long_Integer := Integer_64 (Doc, Field (Doc, Parent, Key));
      begin
         Require (N in Long_Long_Integer (Low) .. Long_Long_Integer (High),
                  "request value out of range: " & Key);
         return Natural (N);
      end Bounded;
   begin
      JSON.Parse (Doc, Text);
      Require (Kind (Doc, Root) = J.Object_Kind and then Size (Doc, Root) = 5 and then
               JSON.Text (Doc, Field (Doc, Root, "provider")) = "alpaca" and then
               JSON.Text (Doc, Field (Doc, Root, "endpoint")) = Endpoint,
               "unsupported request schema, provider, or endpoint");
      Params := Field (Doc, Root, "request");
      Caps := Field (Doc, Root, "bounds");
      Require (Kind (Doc, Params) = J.Object_Kind and then Size (Doc, Params) = 10 and then
               Kind (Doc, Caps) = J.Object_Kind and then Size (Doc, Caps) = 7,
               "invalid request or bounds fields");
      case Integer_64 (Doc, Field (Doc, Root, "schema_version")) is
         when 1 => Config.Profile := One_Day;
         when 2 => Config.Profile := One_Minute;
         when others => raise Error with "unsupported request schema";
      end case;
      Require (Setting ("timeframe") = Timeframe_Image (Config.Profile), "timeframe does not match request schema");
      Require (Setting ("feed") = "sip" and then
               Setting ("adjustment") = "raw" and then Setting ("currency") = "USD" and then
               Setting ("sort") = "asc", "only raw/SIP/USD/ascending is supported");
      Config.Caps :=
        (Pages           => Bounded (Caps, "max_pages", 1, Max_Pages),
         Bars            => Bounded (Caps, "max_bars", 1, 10_000),
         Response_Bytes  => Bounded (Caps, "max_response_bytes_per_page", 1, Max_Page_Bytes),
         Attempts        => Bounded (Caps, "max_attempts_per_page", 1, 3),
         Timeout_Seconds => Bounded (Caps, "request_timeout_seconds", 1, 10),
         Run_Seconds     => Bounded (Caps, "run_timeout_seconds", 1, 120),
         Interval_MS     => Bounded (Caps, "min_request_interval_milliseconds", 0, 120_000));
      Config.Limit := Bounded (Params, "limit", 1, 10_000);
      Config.First := Normalize_Label (Config.Profile, Setting ("start"));
      Config.Last := Normalize_Label (Config.Profile, Setting ("end"));
      Require (Config.First <= Config.Last, "start is later than end");
      declare
         Asof : constant String := Setting ("asof");
      begin
         Require (Asof'Length = 10 and then Times.Normalize (Asof & "T00:00:00Z") =
                  Asof & "T00:00:00Z", "asof needs a fixed calendar date");
         Config.Mapping := Asof;
      end;

      List := Field (Doc, Params, "symbols");
      Require (Kind (Doc, List) = J.Array_Kind, "symbols must be an array");
      Item := First (Doc, List);
      while Item /= J.No_Node loop
         declare
            Symbol : constant String := JSON.Text (Doc, Item);
         begin
            Count := Count + 1;
            Require (Count <= Max_Symbols and then Symbol'Length in 1 .. Max_Symbol_Length and then
                     Symbol (Symbol'First) in 'A' .. 'Z' and then
                     (for all C of Symbol => C in 'A' .. 'Z' | '0' .. '9' | '.' | '-') and then
                     not Config.Selected.Contains (Symbol), "invalid or repeated request symbol");
            Config.Selected.Append (Symbol);
            if Count > 1 then
               Append (Joined, ',');
            end if;
            Append (Joined, Symbol);
         end;
         Item := Next (Doc, Item);
      end loop;
      Require (Count > 0, "at least one request symbol is required");
      Config.Parameters := To_Unbounded_String
        ("symbols=" & Encoded (To_String (Joined)) & "&timeframe=" & Timeframe_Image (Config.Profile) &
         "&start=" & Encoded (if Config.Profile = One_Day then Setting ("start") else Config.First) &
         "&end=" & Encoded (if Config.Profile = One_Day then Setting ("end") else Config.Last) &
         "&feed=sip&adjustment=raw&asof=" & Setting ("asof") &
         "&currency=USD&sort=asc&limit=" & Image (Config.Limit));
      Config.Original := To_Unbounded_String (Text);
      return Config;
   end Parse;

   function Load (Path : String) return Request is
      use Ada.Streams;
      package IO renames Stream_IO;
      use type IO.Count;
      File : IO.File_Type;
      Bytes : Stream_Element_Array (1 .. Max_Request_Bytes + 1);
      Last : Stream_Element_Offset;
   begin
      IO.Open (File, IO.In_File, Path);
      Require (IO.Size (File) in 1 .. Max_Request_Bytes, "invalid request file size");
      IO.Read (File, Bytes, Last);
      IO.Close (File);
      declare
         Text : String (1 .. Natural (Last));
      begin
         for I in Text'Range loop
            Text (I) := Character'Val (Bytes (Stream_Element_Offset (I)));
         end loop;
         return Parse (Text);
      end;
   exception
      when Error => raise;
      when IO.Name_Error | IO.Use_Error | IO.Device_Error | IO.End_Error =>
         raise Error with "cannot read request file";
   end Load;

   function Bounds (Config : Request) return Limits is (Config.Caps);
   function Timeframe (Config : Request) return Bar_Timeframe is (Config.Profile);
   function Symbols (Config : Request) return Strings.Vector is (Config.Selected);
   function Start_At (Config : Request) return Times.Timestamp is (Config.First);
   function End_At (Config : Request) return Times.Timestamp is (Config.Last);
   function Mapping_Date (Config : Request) return String is (Config.Mapping);
   function Page_Limit (Config : Request) return Positive is (Config.Limit);
   function Provenance (Config : Request) return String is (To_String (Config.Original));
   function Query (Config : Request; Token : String) return String is
     (To_String (Config.Parameters) & (if Token = "" then "" else "&page_token=" & Encoded (Token)));
end Alpaca.Requests;