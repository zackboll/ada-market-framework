--  SPDX-License-Identifier: Apache-2.0

with Ada.Environment_Variables;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Interfaces.C;
with System;

package body Alpaca.HTTPS is
   package C renames Interfaces.C;
   use type C.int;
   use type C.long;
   use type C.size_t;

   function Credentials_Available return C.int
     with Import, Convention => C, External_Name => "market_alpaca_credentials_available";
   function Contains_Credential (Text : System.Address; Bytes : C.size_t) return C.int
     with Import, Convention => C, External_Name => "market_alpaca_contains_credential";

   function Fetch
     (Query : System.Address; Timeout_MS : C.long; Body_Buffer : System.Address;
      Capacity : C.size_t; Length : access C.size_t; Status : access C.long;
      Retry_After, Rate_Reset : System.Address) return C.int
     with Import, Convention => C, External_Name => "market_alpaca_get";

   procedure Check_Environment (Provenance, Output_Path : String) is
      function Safe (Text : String) return Boolean is
         Bytes : constant C.char_array := C.To_C (Text, Append_Nul => False);
      begin
         return Contains_Credential (Bytes'Address, Bytes'Length) = 0;
      end Safe;
   begin
      Require (Credentials_Available = 1,
               "configure valid APCA_API_KEY_ID and APCA_API_SECRET_KEY environment variables");
      Require (not Ada.Environment_Variables.Exists ("SSLKEYLOGFILE"), "unset SSLKEYLOGFILE before collecting");
      Require (Safe (Provenance) and then Safe (Output_Path), "credential material in request or output path");
   end Check_Environment;

   overriding procedure Get
     (Connection : in out Client; Query : String; Timeout : Duration;
      Max_Bytes : Positive; Reply : out Collector.Response)
   is
      pragma Unreferenced (Connection);
      Encoded : constant C.char_array := C.To_C (Query);
      Content : C.char_array (0 .. C.size_t (Max_Bytes - 1));
      --  The binding always NUL-terminates these two hint buffers.
      Retry_After, Rate_Reset : C.char_array (0 .. 127);
      Bytes : aliased C.size_t;
      Status : aliased C.long;
      Timeout_MS : C.long := C.long (Timeout * 1000);
      Code : C.int;
   begin
      --  Round down, so the native timeout never exceeds the remaining budget.
      if Duration (Timeout_MS) > Timeout * 1000 then
         Timeout_MS := Timeout_MS - 1;
      end if;
      Reply := (others => <>);
      if Timeout_MS < 1 then
         Reply.Result := Collector.Transient;
         return;
      end if;
      Code := Fetch (Encoded'Address, Timeout_MS, Content'Address, Content'Length,
                     Bytes'Access, Status'Access, Retry_After'Address, Rate_Reset'Address);
      Reply.Result :=
        (case Code is
           when 0 => Collector.Received,
           when 1 => Collector.Transient,
           when 3 => Collector.Too_Large,
           when 4 => Collector.Unsafe_Response,
           when others => Collector.Permanent);
      if Code = 0 then
         Reply.Status := Natural (Status);
         Reply.Retry_After := To_Unbounded_String (C.To_Ada (Retry_After));
         Reply.Rate_Reset := To_Unbounded_String (C.To_Ada (Rate_Reset));
         if Status = 200 and then Bytes > 0 then
            Reply.Content := To_Unbounded_String (C.To_Ada (Content (0 .. Bytes - 1), Trim_Nul => False));
         end if;
      end if;
   end Get;
end Alpaca.HTTPS;