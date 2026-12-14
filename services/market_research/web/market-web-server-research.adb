--  SPDX-License-Identifier: Apache-2.0

with Ada.Streams.Stream_IO;
with Ada.Real_Time;
with Ada.Strings.Fixed;
with Ada.Strings.Maps.Constants;
with Market.Backtest.Money;
with Market.Bars;
with Market.Collection.Calendars;
with Market.Storage;
with Market.Storage.SQLite;
with Market.Web.API; use Market.Web.API;
with Market.Web.Queries;
with Market.Web.Server.Local_Auth;
with Research_Config; use Research_Config;
with Research_Jobs;
with Research_Report;
with Research_Results;
with Sparrow.Http; use Sparrow.Http;
with Sparrow.Http.Requests; use Sparrow.Http.Requests;
with Sparrow.Http.Responses; use Sparrow.Http.Responses;
with Sparrow.Http.Servers;
with Sparrow.Json;
with Sparrow.Json.Builders; use Sparrow.Json.Builders;

package body Market.Web.Server.Research is
   package Jobs renames Research_Jobs;
   package Results renames Research_Results;
   package C renames Market.Collection;
   package M renames BT.Money;
   package J renames Sparrow.Json;
   use type Jobs.State, Jobs.Revision, Jobs.Settings_Access, R.Missing_Policy, R.Phase, BT.Side;
   use type P.Disposition, J.Kind, J.Node_Count, Storage.Series;
   use U;

   Key : Local_Auth.Token_Text;
   Instance : String (1 .. 32);
   Approved : Jobs.Settings_Access;
   Calendar : C.Session_Calendar;
   Coordinator : Jobs.Slot;

   function New_Instance return String is
      use Ada.Streams;
      use Ada.Streams.Stream_IO;
      Source : File_Type;
      Bytes : Stream_Element_Array (1 .. 16);
      Last : Stream_Element_Offset;
      Hex : constant array (Stream_Element range 0 .. 15) of Character := "0123456789abcdef";
      Result : String (1 .. 32);
   begin
      Open (Source, In_File, "/dev/urandom");
      Read (Source, Bytes, Last);
      Close (Source);
      if Last /= Bytes'Last then
         raise Startup_Failure;
      end if;
      for Index in Bytes'Range loop
         Result (2 * Integer (Index) - 1) := Hex (Bytes (Index) / 16);
         Result (2 * Integer (Index)) := Hex (Bytes (Index) mod 16);
      end loop;
      return Result;
   exception
      when others =>
         if Is_Open (Source) then
            Close (Source);
         end if;
         raise Startup_Failure;
   end New_Instance;

   function Trim (Text : String) return String is (Ada.Strings.Fixed.Trim (Text, Ada.Strings.Both));
   function Run_ID (Number : Jobs.Revision) return String is (Instance & "-" & Trim (Number'Image));

   procedure Text (Json : in out Builder; Name : Sparrow.UTF8_String; Value : String) is
   begin
      Json.Member (Name, Sparrow.UTF8_String (Value));
   end Text;

   procedure Count (Json : in out Builder; Name : Sparrow.UTF8_String; Value : Natural) is
   begin
      Json.Member (Name, Long_Long_Integer (Value));
   end Count;

   procedure Write_Key (Json : in out Builder; Value : Storage.Series) is
   begin
      Json.Begin_Object;
      Text (Json, "provider", Market.Bars.Image (Value.Provider));
      Text (Json, "symbol", To_String (Value.Symbol));
      Text (Json, "feed", Market.Bars.Image (Value.Feed));
      Text (Json, "adjustment", Market.Bars.Image (Value.Adjustment));
      Text (Json, "timeframe", To_String (Value.Timeframe));
      Text (Json, "currency", To_String (Value.Currency));
      Text (Json, "asof", To_String (Value.Asof));
      Json.End_Object;
   end Write_Key;

   procedure Write_Settings (Json : in out Builder; Settings : Research_Config.Configuration) is
      procedure Parameter (Name, Value : String) is
      begin
         if Name in "target_shares" | "entry_threshold" | "exit_threshold" then
            Text (Json, Sparrow.UTF8_String (Name), Value);
         else
            Json.Key (Sparrow.UTF8_String (Name));
            Json.Raw_Value (Sparrow.UTF8_String (Value));
         end if;
      end Parameter;
   begin
      Json.Begin_Object;
      Count (Json, "schema_version", 1);
      Text (Json, "replay_start", Settings.Scope.Replay_Start);
      Text (Json, "evaluation_start", Settings.Scope.Evaluation_Start);
      Text (Json, "replay_end", Settings.Scope.Replay_End);
      Text (Json, "missing_policy", (if Settings.Scope.Missing = R.Allow_Missing then "allow-missing" else "complete"));
      Text (Json, "starting_capital", M.Image (Settings.Finance.Starting_Capital));
      Text (Json, "maximum_target_quantity", Research_Report.Shares (Settings.Finance.Ceiling));
      Text (Json, "fixed_commission", M.Image (Settings.Finance.Commission.Fixed));
      Count (Json, "commission_bps", Settings.Finance.Commission.Rate);
      Count (Json, "slippage_bps", Settings.Finance.Slippage);
      Count (Json, "periods_per_year", Settings.Finance.Periods);
      Json.Key ("strategy");
      Json.Begin_Object;
      Text (Json, "type", Name (Settings.Strategy.Kind));
      Json.Key ("parameters");
      Json.Begin_Object;
      Research_Report.Parameters (Settings.Strategy, Parameter'Access);
      Json.End_Object;
      Json.End_Object;
      Json.Key ("series");
      Json.Begin_Array;
      for ID in Approved.Keys'Range loop
         if (for some Value of Settings.Keys => Value = Approved.Keys (ID)) then
            Json.Value (Long_Long_Integer (ID));
         end if;
      end loop;
      Json.End_Array;
      Json.End_Object;
   end Write_Settings;

   procedure Write_Status (Json : in out Builder; Item : Jobs.Status) is
      use Ada.Strings;
   begin
      Json.Begin_Object;
      Count (Json, "schema_version", 1);
      Text (Json, "instance", Instance);
      Text (Json, "revision", Trim (Item.Number'Image));
      Text (Json, "state", Fixed.Translate (Item.Current'Image, Maps.Constants.Lower_Case_Map));
      if Item.Current /= Jobs.Idle then
         Text (Json, "run_id", Run_ID (Item.Number));
      else
         Json.Null_Member ("run_id");
      end if;
      if Item.Current = Jobs.Completed then
         Text (Json, "run_sha256", Item.Data.Identity);
         Json.Key ("elapsed_ms");
         Json.Begin_Object;
         for Stage in Results.Phase loop
            Json.Member (Sparrow.UTF8_String (Fixed.Translate (Stage'Image, Maps.Constants.Lower_Case_Map)),
                         Long_Long_Integer (Ada.Real_Time.To_Duration (Item.Elapsed (Stage)) * 1_000));
         end loop;
         Json.End_Object;
      else
         Json.Null_Member ("run_sha256");
         Json.Null_Member ("elapsed_ms");
      end if;
      if Item.Current = Jobs.Failed then
         Text (Json, "diagnostic", Fixed.Translate (Item.Diagnostic'Image, Maps.Constants.Lower_Case_Map));
      else
         Json.Null_Member ("diagnostic");
      end if;
      Json.End_Object;
   end Write_Status;

   Invalid_Reference : exception;
   function Revision_Of (Value : String) return Jobs.Revision is
      Start : constant Positive := Value'First + Instance'Length + 1;
   begin
      if Value'Length not in 34 .. 52 or else Value (Value'First .. Start - 1) /= Instance & "-" then
         raise Invalid_Reference;
      end if;
      declare
         Digits_Text : constant String := Value (Start .. Value'Last);
      begin
         if (Digits_Text'Length > 1 and then Digits_Text (Start) = '0') or else
           (for some Ch of Digits_Text => Ch not in '0' .. '9')
         then
            raise Invalid_Reference;
         end if;
         return Jobs.Revision'Value (Digits_Text);
      end;
   exception
      when Constraint_Error => raise Invalid_Reference;
   end Revision_Of;

   procedure Serve_Result (Route : Research_Route; Query : String; Item : Jobs.Status; Reply : in out Response)
   is separate;

   function Ack_Ref (Body_Text : String) return Jobs.Revision is
      Doc : J.Document (4, Max_Operation_Body);
      Valid : Boolean;
      Version : Long_Long_Integer;
      ID : J.Node_Count;
   begin
      J.Parse (Doc, Body_Text, Valid);
      if not Valid or else J.Kind_Of (Doc, J.Root) /= J.Object_Kind or else J.Child_Count (Doc, J.Root) /= 2 then
         raise Invalid_Config;
      end if;
      ID := J.Member (Doc, J.Root, "run_id");
      if ID = J.No_Node or else J.Kind_Of (Doc, ID) /= J.String_Kind or else
        J.Member (Doc, J.Root, "schema_version") = J.No_Node
      then
         raise Invalid_Config;
      end if;
      J.Get_Integer (Doc, J.Member (Doc, J.Root, "schema_version"), Version, Valid);
      if not Valid or else Version /= 1 then
         raise Invalid_Config;
      end if;
      return Revision_Of (String (J.Value (Doc, ID)));
   end Ack_Ref;

   procedure Handle (Route : Research_Route; Req : Request; Reply : in out Response) is
      Json : Builder (Reply.Content'Access);
      Retired : Results.Result_Access;
      Settings : Jobs.Settings_Access;
      Accepted : Boolean;
      Query_Text : constant String := Query (Req);
   begin
      if not Local_Auth.Authorized (Req, Key) then
         Error_Response (Reply, Unauthorized, "unauthorized", "A valid research bearer token is required.");
         Set_Header (Reply, "WWW-Authenticate", "Bearer");
         return;
      end if;
      if Route in Result_Summary .. Result_Decisions then
         Serve_Result (Route, Query_Text, Coordinator.Inspect, Reply);
         return;
      end if;
      Begin_Content (Reply, (if Route = Runs then 202 else OK), Application_Json);
      case Route is
         when Configuration =>
            Json.Begin_Object;
            Count (Json, "schema_version", 1);
            Text (Json, "availability_cutoff", Approved.Scope.Availability_Cutoff);
            Text (Json, "instance", Instance);
            Count (Json, "approved_sessions", Approved.Sessions);
            Json.Key ("approved_series");
            Json.Begin_Array;
            for Value of Approved.Keys loop
               Write_Key (Json, Value);
            end loop;
            Json.End_Array;
            Json.Key ("settings");
            Write_Settings (Json, Approved.all);
            Json.End_Object;
         when Run_Status => Write_Status (Json, Coordinator.Inspect);
         when Apply =>
            Write_Settings (Json, Select_Scope (Approved.all, Content (Req)));
         when Runs =>
            if Query_Text'Length < 5 or else Query_Text (Query_Text'First .. Query_Text'First + 4) /= "idle=" then
               raise Invalid_Config;
            end if;
            declare
               Expected : constant Jobs.Revision := Revision_Of (Query_Text (Query_Text'First + 5 .. Query_Text'Last));
            begin
               Settings := new Research_Config.Configuration'(Select_Scope (Approved.all, Content (Req)));
               Coordinator.Admit (Expected, Settings, Accepted);
            end;
            Jobs.Free_Settings (Settings);
            if not Accepted then
               raise Invalid_Reference;
            end if;
            Write_Status (Json, Coordinator.Inspect);
         when Acknowledge_Run =>
            Coordinator.Acknowledge (Ack_Ref (Content (Req)), Retired, Accepted);
            if not Accepted then
               raise Invalid_Reference;
            end if;
            Results.Free (Retired);
            Write_Status (Json, Coordinator.Inspect);
         when others => raise Program_Error;
      end case;
      Finish (Json);
   exception
      when Invalid_Config | Queries.Invalid_Query =>
         Error_Response (Reply, Bad_Request, "invalid_selection", "Invalid research settings or page selection.");
      when Invalid_Reference =>
         Error_Response (Reply, 409, "run_conflict", "Run or idle revision is no longer available. Refresh status.");
   end Handle;

   procedure Run (Config_Path, Token_Path : String; Port : Listening_Port := 8081) is
      procedure Release_Result is
         Data : Results.Result_Access;
         Retired : Boolean;
      begin
         Coordinator.Acknowledge (Coordinator.Inspect.Number, Data, Retired);
         if Retired then
            Results.Free (Data);
         end if;
      end Release_Result;
   begin
      Approved := new Research_Config.Configuration'(Read_Private (Config_Path));
      Calendar := C.Calendars.Read_Private (To_String (Approved.Calendar_Path)).Calendar;
      Validate_Schedule (Approved.Scope, Calendar, Approved.Schedule);
      Key := Local_Auth.Read_Token (Token_Path);
      Instance := New_Instance;
      --  Fail startup, before the port is bound, if the database cannot be
      --  opened; each run opens its own connection later.
      declare
         DB : Storage.SQLite.Connection;
      begin
         DB.Open (To_String (Approved.Database), Storage.Read_Only);
         DB.Close;
      end;
      --  Leaving this block waits for Worker, a task it declares, and Take
      --  returns null only after Close. Close is therefore called on both
      --  the normal and the exceptional path; a run in progress finishes
      --  first. Release_Result then frees a result never acknowledged.
      declare
         task Worker with Storage_Size => 8 * 1_024 * 1_024;
         task body Worker is
            use Ada.Real_Time;
            Settings : Jobs.Settings_Access;
            Data : Results.Result_Access;
            Diagnostic : Jobs.Failure;
            Elapsed : Jobs.Timings;
            Stage : Results.Phase := Results.Capturing;
            Started : Time;

            procedure Progress (Current : Results.Phase) is
               Now : constant Time := Clock;
            begin
               Elapsed (Stage) := Now - Started;
               Stage := Current;
               Started := Now;
               Coordinator.Advance (Current);
            end Progress;
         begin
            loop
               Coordinator.Take (Settings);
               exit when Settings = null;
               Diagnostic := Jobs.None;
               Data := null;
               Elapsed := (others => Time_Span_Zero);
               Stage := Results.Capturing;
               Started := Clock;
               begin
                  Data := Results.Execute (Settings.all, Calendar, Progress'Access);
               exception
                  when R.Incomplete_Coverage => Diagnostic := Jobs.Incomplete_Replay;
                  when others =>
                     Diagnostic := (case Coordinator.Inspect.Current is
                                       when Jobs.Accepted | Jobs.Capturing => Jobs.Capture_Failed,
                                       when Jobs.Simulating => Jobs.Simulation_Failed,
                                       when others => Jobs.Finalization_Failed);
               end;
               Elapsed (Stage) := Clock - Started;
               Jobs.Free_Settings (Settings);
               Coordinator.Publish (Data, Diagnostic, Elapsed);
            end loop;
         end Worker;
      begin
         Run_Server (Port, null, Sparrow.Http.Servers.No_Hooks, Research => Handle'Access);
         Coordinator.Close;
      exception
         when others =>
            Coordinator.Close;
            raise;
      end;
      Release_Result;
      Jobs.Free_Settings (Approved);
   exception
      when others =>
         Release_Result;
         Jobs.Free_Settings (Approved);
         raise Startup_Failure;
   end Run;
end Market.Web.Server.Research;