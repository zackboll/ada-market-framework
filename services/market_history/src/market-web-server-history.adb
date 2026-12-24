--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Task_Identification; use Ada.Task_Identification;
with Market.Analysis;
with Market.Bars;
with Market.Indicators;
with Market.Storage; use Market.Storage;
with Market.Storage.SQLite;
with Market.Web.Server.Local_Auth;
with Market.Web.API; use Market.Web.API;
with Market.Web.Queries; use Market.Web.Queries;
with Sparrow.Http; use Sparrow.Http;
with Sparrow.Http.Requests; use Sparrow.Http.Requests;
with Sparrow.Http.Requests.Market_Local;
with Sparrow.Http.Responses; use Sparrow.Http.Responses;
with Sparrow.Json.Builders; use Sparrow.Json.Builders;

package body Market.Web.Server.History is
   Token : Token_Text := (others => ASCII.NUL);
   DB_Path : Unbounded_String;
   --  Startup snapshot, like Token: written before the worker exists.
   Minute_Enabled : Boolean := False;

   --  Written only by the sole worker, in its own startup/shutdown hooks.
   --  No reactor or caller accesses the connection; the main task does not
   --  update the startup snapshot until Servers.Run has joined the worker.
   DB : Storage.SQLite.Connection;
   Owner : Task_Id := Null_Task_Id;
   Max_Observations : constant := 1_000;

   function Read_Token (Path : String) return Token_Text renames Local_Auth.Read_Token;
   function Authorized (Req : Request; Key : Token_Text) return Boolean renames Local_Auth.Authorized;

   procedure Open_Worker (Worker : Worker_Id) is
   begin
      if Worker /= 1 then
         raise Program_Error;
      end if;
      DB.Open (To_String (DB_Path), Read_Only);
      Owner := Current_Task;
   end Open_Worker;

   procedure Close_Worker (Worker : Worker_Id) is
   begin
      pragma Assert (Worker = 1 and then Current_Task = Owner);
      DB.Close;
      Owner := Null_Task_Id;
   end Close_Worker;

   type Field is (Provider_F, Symbol_F, Feed_F, Adjustment_F, Timeframe_F, Currency_F, Asof_F,
                  Start_F, End_F, Limit_F, After_F, Studies_F, From_F, Before_F);
   subtype Key_Field is Field range Provider_F .. Asof_F;
   type Fields is array (Field) of Unbounded_String;
   Max_Length : constant array (Field) of Positive := [9, 32, 9, 8, 16, 3, 10, 20, 20, 4, 93, 64, 10, 20];
   Cursor_Separator : constant Character := '~';  --  Unreserved URI character, not present in keys.

   --  `from` is a date for the daily analysis and a minute label otherwise.
   function Longest (Route : History_Route; F : Field) return Positive is
     (if Route = Minute_Analyze and then F = From_F then 20 else Max_Length (F));

   function Name (F : Field) return String is
     (case F is when Provider_F => "provider", when Symbol_F => "symbol", when Feed_F => "feed",
        when Adjustment_F => "adjustment", when Timeframe_F => "timeframe", when Currency_F => "currency",
        when Asof_F => "asof", when Start_F => "start", when End_F => "end", when Limit_F => "limit",
        when After_F => "after", when Studies_F => "indicators", when From_F => "from",
        when Before_F => "before");

   function Key_Value (Key : Storage.Series; F : Key_Field) return String is
     (case F is when Provider_F => Bars.Image (Key.Provider), when Symbol_F => To_String (Key.Symbol),
        when Feed_F => Bars.Image (Key.Feed), when Adjustment_F => Bars.Image (Key.Adjustment),
        when Timeframe_F => To_String (Key.Timeframe), when Currency_F => To_String (Key.Currency),
        when Asof_F => To_String (Key.Asof));

   function Parse_Key (Values : Fields) return Storage.Series is
      Key : constant Storage.Series :=
        (Bars.Parse_Source (To_String (Values (Provider_F))), Values (Symbol_F),
         Bars.Parse_Feed (To_String (Values (Feed_F))), Bars.Parse_Adjustment (To_String (Values (Adjustment_F))),
         Values (Timeframe_F), Values (Currency_F), Values (Asof_F));
   begin
      Validate (Key);
      return Key;
   end Parse_Key;

   function Parse_Cursor (Value, Symbol : String) return Storage.Series is
      use Ada.Strings.Fixed;
      Values : Fields;
      First : Positive := Value'First;
      Next : Natural;
   begin
      for F in Key_Field loop
         Next := Index (Value (First .. Value'Last), String'(1 => Cursor_Separator));
         if F = Key_Field'Last and then Next = 0 then
            Next := Value'Last + 1;
         elsif Next = 0 or else F = Key_Field'Last then
            raise Invalid_Query;
         end if;
         if Next - First not in 1 .. Max_Length (F) then
            raise Invalid_Query;
         end if;
         Values (F) := To_Unbounded_String (Value (First .. Next - 1));
         First := Next + 1;
      end loop;
      if To_String (Values (Symbol_F)) /= Symbol then
         raise Invalid_Query;
      end if;
      return Parse_Key (Values);
   end Parse_Cursor;

   function Cursor (Key : Storage.Series) return String is
      Value : Unbounded_String;
   begin
      for F in Key_Field loop
         if F /= Key_Field'First then
            Append (Value, Cursor_Separator);
         end if;
         Append (Value, Key_Value (Key, F));
      end loop;
      return To_String (Value);
   end Cursor;

   procedure Write_Key (Json : in out Builder; Key : Storage.Series) is
   begin
      Json.Begin_Object;
      for F in Key_Field loop
         Json.Member (Sparrow.UTF8_String (Name (F)), Sparrow.UTF8_String (Key_Value (Key, F)));
      end loop;
      Json.End_Object;
   end Write_Key;

   type Filter is record
      Limit : Positive;
      Symbol, After, Start_At, End_At : Unbounded_String;
      Studies, Calculate_From : Unbounded_String;
      Position : Window_Position := Latest_Bars;
      Anchor : Unbounded_String;  --  Exclusive minute label; empty for Latest_Bars.
      Key, After_Key : Storage.Series := (Bars.Synthetic, Null_Unbounded_String, Bars.Synthetic_Feed,
                                           Bars.Raw, others => <>);
   end record;

   subtype Minute_Route is History_Route range Minute_Observations .. Minute_Analyze;
   subtype Analysis_Route is History_Route
     with Static_Predicate => Analysis_Route in Analyze | Minute_Analyze;

   --  One-minute bars: label rule and the minute routes without indicators.
   package Minute is
      function Valid_Label (Stamp : String) return Boolean renames Analysis.Valid_Minute_Label;

      procedure Serve_Availability
        (Reader : Window_Reader'Class; Selection : Filter; Response : in out Responses.Response);
      procedure Serve_Bars
        (Reader : Bounded_Reader'Class; Selection : Filter; Response : in out Responses.Response);
   end Minute;

   function Parse (Route : History_Route; Query : String; Has_Query : Boolean) return Filter is
      Maximum : constant Positive :=
        (case Route is when Symbols => 256, when Series => 128, when others => Max_Observations);
      Values : Fields;
      Result : Filter :=
        (Limit => (case Route is when Symbols | Series => 100, when Observations => 252,
                                when Availability | Analyze | Minute_Route => Max_Observations), others => <>);

      procedure Read_Field (Key, Value : String) is
      begin
         for F in Field loop
            if Key = Name (F) then
               if Length (Values (F)) /= 0 or else Value'Length > Longest (Route, F) or else
                 not (case Route is
                         when Symbols => F in Limit_F | After_F,
                         when Series => F in Symbol_F | Limit_F | After_F,
                         when Observations => F in Provider_F .. Limit_F,
                         when Analysis_Route => F in Provider_F .. End_F | Studies_F | From_F,
                         when Availability => F in Key_Field,
                         when Minute_Observations => F in Provider_F .. End_F,
                         when Minute_Availability => F in Key_Field | Before_F | After_F)
               then
                  raise Invalid_Query;
               end if;
               Values (F) := To_Unbounded_String (Value);
               return;
            end if;
         end loop;
         raise Invalid_Query;
      end Read_Field;
   begin
      if Has_Query then
         Read (Query, Read_Field'Access);
      end if;
      if Length (Values (Limit_F)) /= 0 then
         Result.Limit := Limit_Value (To_String (Values (Limit_F)), Maximum);
      end if;
      Result.Symbol := Values (Symbol_F);
      Result.After := Values (After_F);
      case Route is
         when Symbols =>
            if Length (Result.After) /= 0 then
               Market.Bars.Validate_Symbol (To_String (Result.After));
            end if;
         when Series =>
            Market.Bars.Validate_Symbol (To_String (Result.Symbol));
            if Length (Result.After) /= 0 then
               Result.After_Key := Parse_Cursor (To_String (Result.After), To_String (Result.Symbol));
            end if;
         when Observations | Availability | Analyze =>
            Result.Key := Parse_Key (Values);
            if Route /= Availability then
               Result.Start_At := Values (Start_F);
               Result.End_At := Values (End_F);
               Validate_Range (To_String (Result.Start_At), To_String (Result.End_At));
            end if;
            if Route = Analyze then
               Result.Studies := Values (Studies_F);
               if Length (Values (From_F)) /= 0 then
                  Result.Calculate_From := Values (From_F) & "T00:00:00Z";
                  Validate_Range (To_String (Result.Calculate_From), To_String (Result.Start_At));
               end if;
            end if;
         when Minute_Observations | Minute_Analyze =>
            Result.Key := Parse_Key (Values);
            Result.Start_At := Values (Start_F);
            Result.End_At := Values (End_F);
            Validate_Range (To_String (Result.Start_At), To_String (Result.End_At));
            if not (Minute.Valid_Label (To_String (Result.Start_At))
                    and then Minute.Valid_Label (To_String (Result.End_At)))
            then
               raise Invalid_Query;
            end if;
            Result.Studies := Values (Studies_F);
            if Length (Values (From_F)) /= 0 then
               Result.Calculate_From := Values (From_F);
               Validate_Range (To_String (Result.Calculate_From), To_String (Result.Start_At));
               if not Minute.Valid_Label (To_String (Result.Calculate_From)) then
                  raise Invalid_Query;
               end if;
            end if;
         when Minute_Availability =>
            Result.Key := Parse_Key (Values);
            if Length (Values (Before_F)) /= 0 and then Length (Values (After_F)) /= 0 then
               raise Invalid_Query;
            elsif Length (Values (Before_F)) /= 0 then
               Result.Position := Bars_Before;
               Result.Anchor := Values (Before_F);
            elsif Length (Values (After_F)) /= 0 then
               Result.Position := Bars_After;
               Result.Anchor := Values (After_F);
            end if;
            if Result.Position /= Latest_Bars then
               Market.Bars.Validate_Timestamp (To_String (Result.Anchor));
               if not Minute.Valid_Label (To_String (Result.Anchor)) then
                  raise Invalid_Query;
               end if;
            end if;
      end case;
      return Result;
   exception
      when Market.Bars.Invalid_Bar | Invalid_Input => raise Invalid_Query;
   end Parse;

   procedure Serve_Availability
     (Reader : Bounded_Reader'Class; Selection : Filter; Response : in out Responses.Response)
   is
      Info : constant Series_Availability := Reader.Availability (Selection.Key, Selection.Limit);
      Json : Builder (Response.Content'Access);
      procedure Timestamp_Member (Name : Sparrow.UTF8_String; Label : Unbounded_String) is
      begin
         if Length (Label) = 0 then
            Json.Null_Member (Name);
         else
            Json.Member (Name, Sparrow.UTF8_String (To_String (Label)));
         end if;
      end Timestamp_Member;
   begin
      Begin_Content (Response, OK, Application_Json);
      Json.Begin_Object;
      Json.Member ("schema_version", Long_Long_Integer'(1));
      Json.Key ("series");
      Write_Key (Json, Selection.Key);
      Json.Member ("observation_count", Sparrow.UTF8_String
        (Ada.Strings.Fixed.Trim (Storage.Count'Image (Info.Stored.Rows), Ada.Strings.Left)));
      Timestamp_Member ("first_timestamp", Info.Stored.First_Timestamp);
      Timestamp_Member ("last_timestamp", Info.Stored.Last_Timestamp);
      if Length (Info.Suggested_Start) = 0 then
         Json.Null_Member ("suggested_range");
      else
         Json.Key ("suggested_range");
         Json.Begin_Object;
         Timestamp_Member ("start", Info.Suggested_Start);
         Timestamp_Member ("end", Info.Suggested_End);
         Json.End_Object;
      end if;
      Json.End_Object;
      Finish (Json);
   end Serve_Availability;

   subtype Page_Route is History_Route range Symbols .. Observations;

   procedure Serve
     (Reader : Bounded_Reader'Class; Route : Page_Route; Selection : Filter; Response : in out Responses.Response)
   is
      Json : Builder (Response.Content'Access);
      Seen : Natural := 0;
      Last : Unbounded_String;
      Page_End : aliased constant Storage.Series := Selection.After_Key;

      procedure Symbol_Row (Item : String) is
      begin
         Seen := Seen + 1;
         if Seen <= Selection.Limit then
            Json.Value (Sparrow.UTF8_String (Item));
            Last := To_Unbounded_String (Item);
         end if;
      end Symbol_Row;

      procedure Series_Row (Item : Storage.Series) is
      begin
         Seen := Seen + 1;
         if Seen <= Selection.Limit then
            Write_Key (Json, Item);
            Last := To_Unbounded_String (Cursor (Item));
         end if;
      end Series_Row;

      procedure Bar_Row (Item : Market.Bars.Bar) is
      begin
         Seen := Seen + 1;
         if Seen <= Selection.Limit then
            Write_Bar (Json, Item);
         end if;
      end Bar_Row;
   begin
      Begin_Content (Response, OK, Application_Json);
      Json.Begin_Object;
      Json.Member ("schema_version", Long_Long_Integer'(1));
      if Route = Observations then
         Json.Key ("series");
         Write_Key (Json, Selection.Key);
      end if;
      Json.Key (case Route is when Symbols => "symbols", when Series => "series", when Observations => "bars");
      Json.Begin_Array;
      case Route is
         when Symbols =>
            Reader.List_Symbols (To_String (Selection.After), Selection.Limit + 1, Symbol_Row'Access);
         when Series =>
            Reader.List_Series (To_String (Selection.Symbol),
              (if Length (Selection.After) = 0 then null else Page_End'Access), Selection.Limit + 1,
              Series_Row'Access);
         when Observations =>
            Reader.Query (Selection.Key, To_String (Selection.Start_At), To_String (Selection.End_At),
                          Selection.Limit + 1, Bar_Row'Access);
      end case;
      Json.End_Array;
      if Route /= Observations then
         if Seen > Selection.Limit then
            Json.Member ("next_after", Sparrow.UTF8_String (To_String (Last)));
         else
            Json.Null_Member ("next_after");
         end if;
      elsif Seen > Selection.Limit then
         Error_Response (Response, Bad_Request, "result_limit", "Choose a narrower historical range.");
         return;
      end if;
      Json.End_Object;
      Finish (Json);
      if Route = Symbols and then Minute_Enabled then
         --  A header keeps the v1 body unchanged and needs no extra request.
         Set_Header (Response, "Market-History-Capabilities", "minute-bars-v1");
         --  Clients of the first header compare its whole value, so a second
         --  capability needs a header of its own.
         Set_Header (Response, "Market-History-Analysis-Capabilities", "minute-analysis-v1");
      end if;
   end Serve;

   package body Minute is separate;

   --  Whether Route serves the timeframe of Key; if not, Response is the
   --  error. Discovery routes have no timeframe of their own.
   function Supported
     (Route : History_Route; Key : Storage.Series; Response : in out Responses.Response) return Boolean
   is
      Minutes : constant Boolean := Route in Minute_Route;
   begin
      if Route in Symbols | Series or else Key.Timeframe = (if Minutes then "1Min" else "1Day") then
         return True;
      end if;
      Error_Response (Response, Unprocessable_Content, "unsupported_series",
                      (if Minutes then "Only 1Min bars are supported." else "Only 1Day bars are supported."));
      return False;
   end Supported;

   procedure Serve_Analysis
     (Reader : Bounded_Reader'Class; Route : Analysis_Route; Selection : Filter;
      Response : in out Responses.Response) is separate;

   procedure Handle (Route : History_Route; Req : Request; Response : in out Responses.Response) is
   begin
      if not Authorized (Req, Token) then
         Error_Response (Response, Unauthorized, "unauthorized", "A valid bearer token is required.");
         Set_Header (Response, "WWW-Authenticate", "Bearer");
      elsif Route in Minute_Route and then not Minute_Enabled then
         Error_Response (Response, Forbidden, "minute_history_disabled", "Minute history is not enabled.");
      elsif Worker (Req) /= 1 or else Current_Task /= Owner then
         Error_Response (Response, Service_Unavailable, "worker_unavailable", "Historical worker unavailable.");
      else
         declare
            Selection : constant Filter := Parse (Route, Query (Req), Requests.Market_Local.Has_Query_Delimiter (Req));
         begin
            if Route in Analysis_Route then
               --  Checks the indicators before the timeframe.
               Serve_Analysis (DB, Route, Selection, Response);
            elsif not Supported (Route, Selection.Key, Response) then
               null;
            elsif Route = Minute_Availability then
               Minute.Serve_Availability (DB, Selection, Response);
            elsif Route = Minute_Observations then
               Minute.Serve_Bars (DB, Selection, Response);
            elsif Route = Availability then
               Serve_Availability (DB, Selection, Response);
            else
               Serve (DB, Route, Selection, Response);
            end if;
         end;
      end if;
   exception
      when Analysis.History_Limit =>
         Error_Response (Response, Bad_Request, "history_limit", "Over 16384 observations. Select a calculation start.");
      when Analysis.Display_Limit =>
         Error_Response (Response, Bad_Request, "result_limit", "Choose a narrower historical range.");
      when Indicators.Numerical_Error =>
         Error_Response (Response, Internal_Server_Error, "numerical_error", "Indicator calculation failed.");
      when Invalid_Query | Indicators.Invalid_Parameter =>
         Error_Response (Response, Bad_Request, "invalid_query", "Invalid historical query.");
      when Busy =>
         Error_Response (Response, Service_Unavailable, "database_busy", "Historical database is busy.");
      when Invalid_Database | Database_Failure | Invalid_Input | Market.Bars.Invalid_Bar =>
         Error_Response (Response, Internal_Server_Error, "database_failure", "Historical database read failed.");
   end Handle;

   function Program_Name return String is (History_Program_Name);

   procedure Run (Database_Path, Token_Path : String; Port : Listening_Port := Default_Port;
                  Minute_History : Boolean := False) is
   begin
      if Database_Path = "" or else Database_Path (Database_Path'First) /= '/'
        or else Token_Path = "" or else Token_Path (Token_Path'First) /= '/'
      then
         raise Startup_Failure;
      end if;
      Run_With_Operations (Database_Path, Read_Token (Token_Path), Port, null, Minute_History);
   end Run;

   procedure Run_With_Operations
     (Database_Path : String; Key : Token_Text; Port : Listening_Port; Operations : Operation_Handler;
      Minute_History : Boolean := False) is
   begin
      if Database_Path = "" or else Database_Path (Database_Path'First) /= '/' then
         raise Startup_Failure;
      end if;
      Token := Key;
      Minute_Enabled := Minute_History;
      DB_Path := To_Unbounded_String (Database_Path);
      Run_Server (Port, Handle'Access, (Open_Worker'Access, Close_Worker'Access), Operations);
   end Run_With_Operations;
end Market.Web.Server.History;