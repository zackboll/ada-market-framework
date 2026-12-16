--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar.Formatting;
with Ada.Containers;
with Ada.Strings.Fixed;
with Alpaca.Times;
with Market.Bars;
with Market.Data_Access.Files;
with Sparrow;

package body Market.Data_Access.Policy is
   use Protocol;
   use type J.Kind;
   use type J.Node_Count;

   function Load (Path : String) return Configuration is
      Cap : constant := 4_096;
      Doc : J.Document (128, Cap);
      Valid : Boolean;
      Result : Configuration := (To_Unbounded_String (Default_Socket),
                                  To_Unbounded_String ("/var/lib/marketdata"), others => <>);
      Item : J.Node_Count;
      function Bound (Name : String; Ceiling : Positive) return Positive is
         N : constant Long_Long_Integer := Integer_Field (Doc, Name);
      begin
         if N not in 1 .. Long_Long_Integer (Ceiling) then
            raise Invalid_Message;
         end if;
         return Positive (N);
      end Bound;
      function Absolute (Limit : Positive) return Unbounded_String is
         S : constant String := String (J.Value (Doc, Item));
      begin
         if J.Kind_Of (Doc, Item) /= J.String_Kind or else S'Length not in 2 .. Limit or else S (S'First) /= '/' or else
           S (S'Last) = '/' or else (for some Ch of S => Ch < ' ' or else Ch >= ASCII.DEL) or else
           Ada.Strings.Fixed.Index (S & "/", "/../") /= 0 or else
           Ada.Strings.Fixed.Index (S & "/", "/./") /= 0 or else Ada.Strings.Fixed.Index (S, "//") /= 0
         then
            raise Invalid_Message;
         end if;
         return To_Unbounded_String (S);
      end Absolute;
   begin
      J.Parse (Doc, Files.Read (Path, Cap), Valid);
      Check_Object (Doc);
      if Integer_Field (Doc, "v") /= 1 then
         raise Invalid_Message;
      end if;
      Item := J.First_Child (Doc, J.Root);
      while Item /= J.No_Node loop
         declare
            Name : constant String := String (J.Name (Doc, Item));
         begin
            if Name = "socket" then Result.Socket := Absolute (107);
            elsif Name = "state" then Result.State := Absolute (1_024);
            elsif Name = "export" then
               if J.Kind_Of (Doc, Item) not in J.True_Kind | J.False_Kind then
                  raise Invalid_Message;
               end if;
               Result.Export_Enabled := J.Boolean_Value (Doc, Item);
            elsif Name = "max_symbols" then Result.Caps.Symbols := Bound (Name, Result.Caps.Symbols);
            elsif Name = "max_days" then Result.Caps.Days := Bound (Name, Result.Caps.Days);
            elsif Name = "max_bars" then Result.Caps.Bars := Bound (Name, Result.Caps.Bars);
            elsif Name = "max_attempts" then Result.Caps.Attempts := Bound (Name, Result.Caps.Attempts);
            elsif Name = "attempts_per_minute" then Result.Caps.Per_Minute := Bound (Name, Result.Caps.Per_Minute);
            elsif Name = "max_page_bytes" then Result.Caps.Page_Bytes := Bound (Name, Result.Caps.Page_Bytes);
            elsif Name = "request_seconds" then
               Result.Caps.Request_Seconds := Bound (Name, Result.Caps.Request_Seconds);
            elsif Name = "collection_seconds" then
               Result.Caps.Collection_Seconds := Bound (Name, Result.Caps.Collection_Seconds);
            elsif Name = "archive_bytes" then Result.Caps.Archive_Bytes := Bound (Name, Result.Caps.Archive_Bytes);
            elsif Name /= "v" then raise Invalid_Message;
            end if;
         end;
         Item := J.Next_Sibling (Doc, Item);
      end loop;
      return Result;
   end Load;

   function Provider_Request (Item : Protocol.Request; Caps : Limits) return Alpaca.Requests.Request is
      use type Ada.Calendar.Time;
      function Midnight (Date : String) return String is
         Stamp : constant String := Date & "T00:00:00Z";
      begin
         if Date'Length /= 10 or else Alpaca.Times.Normalize (Stamp) /= Stamp then
            raise Invalid_Message;
         end if;
         return Stamp;
      exception
         when Alpaca.Error => raise Invalid_Message;
      end Midnight;
      First : constant String := Midnight (To_String (Item.First));
      Last : constant String := Midnight (To_String (Item.Last));
      Asof : constant String := Midnight (To_String (Item.Asof));
      function Day (Stamp : Alpaca.Times.Timestamp) return Ada.Calendar.Time is
        (Ada.Calendar.Formatting.Value (Stamp (1 .. 10) & " 00:00:00", Time_Zone => 0));
      List : Unbounded_String;
   begin
      if Item.Symbols.Length not in 1 .. Ada.Containers.Count_Type (Caps.Symbols) or else
        Last < First or else Day (Last) - Day (First) >= Duration (Caps.Days) * 86_400
      then
         raise Invalid_Message;
      end if;
      for Symbol of Item.Symbols loop
         Market.Bars.Validate_Symbol (Symbol);
         if Length (List) /= 0 then
            Append (List, ',');
         end if;
         Append (List, Quote (Symbol));
      end loop;
      --  The service wire request has calendar dates and no timeframe.
      --  Keep authorization a fixed daily profile, not caller-supplied JSON.
      return Alpaca.Requests.Parse
        ("{""schema_version"":1,""provider"":""alpaca"",""endpoint"":" & Quote (Alpaca.Endpoint) &
         ",""request"":{""symbols"":[" & To_String (List) & "],""start"":" & Quote (First) &
         ",""end"":" & Quote (Last (1 .. 10) & "T23:59:59Z") & ",""asof"":" & Quote (Asof (1 .. 10)) &
         ",""timeframe"":""1Day"",""feed"":""sip"",""adjustment"":""raw"",""currency"":""USD""," &
         """sort"":""asc"",""limit"":" & Image (Caps.Bars) & "},""bounds"":{" &
         """max_pages"":" & Image (Caps.Attempts) & ",""max_bars"":" & Image (Caps.Bars) &
         ",""max_response_bytes_per_page"":" & Image (Caps.Page_Bytes) &
         ",""max_attempts_per_page"":" & Image (Positive'Min (3, Caps.Attempts)) &
         ",""request_timeout_seconds"":" & Image (Caps.Request_Seconds) &
         ",""run_timeout_seconds"":" & Image (Caps.Collection_Seconds) &
         ",""min_request_interval_milliseconds"":0}}");
   exception
      when Alpaca.Error | Market.Bars.Invalid_Bar | Constraint_Error => raise Invalid_Message;
   end Provider_Request;

   function Collection_Reserve (Caps : Limits) return Natural is
     (Caps.Attempts * (Caps.Page_Bytes + 4_096) + Caps.Bars * 256 + 16 * 4_096 + 48 * 1_024);
end Market.Data_Access.Policy;