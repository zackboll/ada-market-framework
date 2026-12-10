--  SPDX-License-Identifier: Apache-2.0

with Ada.Real_Time;
with Ada.Streams.Stream_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Alpaca.HTTPS_Destination;
with GNAT.OS_Lib;
with Interfaces.C;
with System;

package body Alpaca.HTTPS is
   package C renames Interfaces.C;
   package Policy renames HTTPS_Credentials;
   use Ada.Real_Time;
   use type C.int;
   use type C.long;

   function Initialize_Curl return C.int
     with Import, Convention => C, External_Name => "market_alpaca_curl_init";

   --  Lazy, serialized initialization follows credential and TLS-environment
   --  checks. Never hold the lock during a transfer.
   protected Curl_Runtime is
      procedure Ensure_Ready (Ready : out Boolean);
   private
      Tried, Available : Boolean := False;
   end Curl_Runtime;

   protected body Curl_Runtime is
      procedure Ensure_Ready (Ready : out Boolean) is
      begin
         if not Tried then
            Available := Initialize_Curl = 1;
            Tried := True;
         end if;
         Ready := Available;
      end Ensure_Ready;
   end Curl_Runtime;

   function Fetch
     (URL, Trust_File, Key_Header, Secret_Header : System.Address;
      Timeout_MS : C.long; Body_Buffer : System.Address;
      Capacity : C.size_t; Length : access C.size_t; Status : access C.long;
      Retry_After, Rate_Reset : System.Address) return C.int
     with Import, Convention => C, External_Name => "market_alpaca_get";

   procedure Check_Environment (Provenance, Output_Path : String) is
      Connection : Client;
   begin
      Check_Environment (Connection, Provenance, Output_Path);
   end Check_Environment;

   procedure Check_Environment (Connection : in out Client; Provenance, Output_Path : String) is
   begin
      Policy.Load (Connection.Credentials);
      Require (not Policy.Contains (Connection.Credentials, Provenance) and then
               not Policy.Contains (Connection.Credentials, Output_Path) and then
               not Policy.Contains (Connection.Credentials, GNAT.OS_Lib.Normalize_Pathname (Output_Path)),
               "credential material in request or output path");
   end Check_Environment;

   procedure Load_Files (Connection : in out Client; Key_Path, Secret_Path : String) is
      use Ada.Streams;
      package IO renames Stream_IO;
      use type IO.Count;
      function Read (Path : String) return String is
         File : IO.File_Type;
         Bytes : Stream_Element_Array (1 .. 256);
         Last : Stream_Element_Offset;
      begin
         IO.Open (File, IO.In_File, Path);
         Require (IO.Size (File) in 1 .. 255, "invalid credential file");
         IO.Read (File, Bytes, Last);
         Require (Last in 1 .. 255 and then IO.End_Of_File (File), "invalid credential file");
         IO.Close (File);
         return Value : String (1 .. Natural (Last)) do
            for I in Value'Range loop
               Value (I) := Character'Val (Bytes (Stream_Element_Offset (I)));
            end loop;
         end return;
      exception
         when IO.Name_Error | IO.Use_Error | IO.Device_Error | IO.End_Error =>
            raise Error with "credential file unavailable";
      end Read;
   begin
      Policy.Check_Key_Logging;
      Policy.Bind_Values (Connection.Credentials, Read (Key_Path), Read (Secret_Path));
   end Load_Files;

   overriding procedure Get
     (Connection : in out Client; Query : String; Timeout : Duration;
      Max_Bytes : Positive; Reply : out Collector.Response)
   is
      Started : constant Time := Clock;
      Ready : Boolean;
   begin
      Reply := (others => <>);
      if Timeout < 0.001 then
         Reply.Result := Collector.Transient;
         return;
      end if;
      Policy.Load (Connection.Credentials);
      declare
         URL : constant String := HTTPS_Destination.URL (Query);
      begin
         if not Policy.Safe_Query (Connection.Credentials, Query) or else
           Policy.Contains (Connection.Credentials, URL)
         then
            Reply.Result := Collector.Unsafe_Response;
            return;
         end if;
         Curl_Runtime.Ensure_Ready (Ready);
         if not Ready then
            return;
         end if;
         declare
            Target : constant C.char_array := C.To_C (URL);
            Trust : constant C.char_array := C.To_C (HTTPS_Destination.Trust_File);
            Key : constant C.char_array := C.To_C (Policy.Key_Header (Connection.Credentials));
            Secret : constant C.char_array := C.To_C (Policy.Secret_Header (Connection.Credentials));
            Content : String (1 .. Max_Bytes);
            --  The binding always NUL-terminates these two hint buffers.
            Retry_After, Rate_Reset : C.char_array (0 .. 127);
            Bytes : aliased C.size_t;
            Status : aliased C.long;
            Remaining : constant Duration := Timeout - To_Duration (Clock - Started);
            Timeout_MS : C.long;
            Code : C.int;

            function Safe_Hint (Value : String) return Unbounded_String is
              (if Policy.Contains (Connection.Credentials, Value) then Null_Unbounded_String
               else To_Unbounded_String (Value));
         begin
            if Remaining < 0.001 then
               Reply.Result := Collector.Transient;
               return;
            end if;
            --  Avoid overflow on 32-bit long, and never round the deadline up.
            Timeout_MS := C.long (Long_Long_Float'Floor
              (Long_Long_Float'Min (Long_Long_Float (Remaining) * 1000.0, Long_Long_Float (C.long'Last))));
            if Duration (Timeout_MS) * 0.001 > Remaining then
               Timeout_MS := Timeout_MS - 1;
            end if;
            if Timeout_MS < 1 then
               Reply.Result := Collector.Transient;
               return;
            end if;
            Code := Fetch (Target'Address, Trust'Address, Key'Address, Secret'Address,
                           Timeout_MS, Content'Address, Content'Length, Bytes'Access, Status'Access,
                           Retry_After'Address, Rate_Reset'Address);
            Reply.Result :=
              (case Code is
                 when 0 => Collector.Received,
                 when 1 => Collector.Transient,
                 when 3 => Collector.Too_Large,
                 when others => Collector.Permanent);
            if Code = 0 then
               if Status = 200 and then Policy.Contains (Connection.Credentials, Content (1 .. Natural (Bytes))) then
                  Reply.Result := Collector.Unsafe_Response;
                  return;
               end if;
               Reply.Status := Natural (Status);
               Reply.Retry_After := Safe_Hint (C.To_Ada (Retry_After));
               Reply.Rate_Reset := Safe_Hint (C.To_Ada (Rate_Reset));
               if Status = 200 then
                  Reply.Content := To_Unbounded_String (Content (1 .. Natural (Bytes)));
               end if;
            end if;
         end;
      end;
   exception
      when Error => Reply := (others => <>); --  Rejected credential/TLS environment.
   end Get;
end Alpaca.HTTPS;