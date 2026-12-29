--  SPDX-License-Identifier: Apache-2.0

with Ada.Streams.Stream_IO;
with Ada.Real_Time;
with Ada.Strings.Fixed;
with Ada.Strings.Maps.Constants;
with Market.Replay;
with Market.Storage;
with Market.Storage.SQLite;
with Market.Web.API; use Market.Web.API;
with Market.Web.Queries;
with Market.Web.Server.Local_Auth;
with Market.Web.Server.Research_Json; use Market.Web.Server.Research_Json;
with Research_Config.Minute; use Research_Config;
with Research_Jobs.Slots;
with Sparrow.Http; use Sparrow.Http;
with Sparrow.Http.Requests; use Sparrow.Http.Requests;
with Sparrow.Http.Responses; use Sparrow.Http.Responses;
with Sparrow.Http.Servers;
with Sparrow.Json;
with Sparrow.Json.Builders; use Sparrow.Json.Builders;

package body Market.Web.Server.Research_Host is
   package Jobs renames Research_Jobs;
   package Slots is new Research_Jobs.Slots (Settings, Result, Result_Access);
   package J renames Sparrow.Json;
   use type Jobs.State, Jobs.Phase, Jobs.Revision, Slots.Settings_Access, J.Kind, J.Node_Count;

   Key : Local_Auth.Token_Text;
   Instance : String (1 .. 32);
   Coordinator : Slots.Slot;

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

   function Run_ID (Number : Jobs.Revision) return String is (Instance & "-" & Trim (Number'Image));

   procedure Write_Status (Json : in out Builder; Item : Slots.Status) is
      use Ada.Strings;
   begin
      Json.Begin_Object;
      Count (Json, "schema_version", Version);
      Text (Json, "instance", Instance);
      Text (Json, "revision", Trim (Item.Number'Image));
      Text (Json, "state", Fixed.Translate (Item.Current'Image, Maps.Constants.Lower_Case_Map));
      if Item.Current /= Jobs.Idle then
         Text (Json, "run_id", Run_ID (Item.Number));
      else
         Json.Null_Member ("run_id");
      end if;
      if Item.Current = Jobs.Completed then
         Text (Json, "run_sha256", Identity (Item.Data.all));
         Json.Key ("elapsed_ms");
         Json.Begin_Object;
         for Stage in Jobs.Phase loop
            --  Write_Times reports a comparison, in more detail.
            if Stage /= Jobs.Phase'(Jobs.Comparing) then
               Json.Member (Sparrow.UTF8_String (Fixed.Translate (Stage'Image, Maps.Constants.Lower_Case_Map)),
                            Long_Long_Integer (Ada.Real_Time.To_Duration (Item.Elapsed (Stage)) * 1_000));
            end if;
         end loop;
         Write_Times (Json, Item.Data.all);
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

   function Ack_Ref (Body_Text : String) return Jobs.Revision is
      Doc : J.Document (4, Max_Operation_Body);
      Valid : Boolean;
      Found : Long_Long_Integer;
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
      J.Get_Integer (Doc, J.Member (Doc, J.Root, "schema_version"), Found, Valid);
      if not Valid or else Found /= Long_Long_Integer (Version) then
         raise Invalid_Config;
      end if;
      return Revision_Of (String (J.Value (Doc, ID)));
   end Ack_Ref;

   procedure Handle
     (Route : Research_Route; Req : Sparrow.Http.Requests.Request;
      Reply : in out Sparrow.Http.Responses.Response)
   is
      Json : Builder (Reply.Content'Access);
      Retired : Result_Access;
      Selected : Slots.Settings_Access;
      Accepted : Boolean;
      Query_Text : constant String := Query (Req);
   begin
      if not Local_Auth.Authorized (Req, Key) then
         Error_Response (Reply, Unauthorized, "unauthorized", "A valid research bearer token is required.");
         Set_Header (Reply, "WWW-Authenticate", "Bearer");
         return;
      end if;
      if Route in Result_Summary .. Research_Route'Last then
         declare
            Item : constant Slots.Status := Coordinator.Inspect;
            procedure Check (ID : String) is
            begin
               if Revision_Of (ID) /= Item.Number or else Item.Current /= Jobs.Completed then
                  raise Invalid_Reference;
               end if;
            end Check;
         begin
            Serve_Result (Route, Query_Text, Item.Data, Check'Access, Reply);
         end;
         return;
      end if;
      Begin_Content (Reply, (if Route = Runs then 202 else OK), Application_Json);
      case Route is
         when Configuration => Write_Configuration (Json, Instance);
         when Run_Status => Write_Status (Json, Coordinator.Inspect);
         when Apply => Write_Applied (Json, Select_Scope (Content (Req)));
         when Runs =>
            if Query_Text'Length < 5 or else Query_Text (Query_Text'First .. Query_Text'First + 4) /= "idle=" then
               raise Invalid_Config;
            end if;
            declare
               Expected : constant Jobs.Revision := Revision_Of (Query_Text (Query_Text'First + 5 .. Query_Text'Last));
            begin
               Selected := new Settings'(Select_Scope (Content (Req)));
               Coordinator.Admit (Expected, Selected, Accepted);
            end;
            Slots.Free_Settings (Selected);
            if not Accepted then
               raise Invalid_Reference;
            end if;
            Write_Status (Json, Coordinator.Inspect);
         when Acknowledge_Run =>
            Coordinator.Acknowledge (Ack_Ref (Content (Req)), Retired, Accepted);
            if not Accepted then
               raise Invalid_Reference;
            end if;
            Free (Retired);
            Write_Status (Json, Coordinator.Inspect);
         when others => raise Program_Error;
      end case;
      Finish (Json);
   exception
      when Invalid_Config | Queries.Invalid_Query =>
         Error_Response (Reply, Bad_Request, "invalid_selection", "Invalid research settings or page selection.");
      when Research_Config.Minute.Too_Large =>
         Error_Response (Reply, 422, "run_too_large", "The selection exceeds the release or slot limit of one run.");
      when Invalid_Reference =>
         Error_Response (Reply, 409, "run_conflict", "Run or idle revision is no longer available. Refresh status.");
   end Handle;

   procedure Run (Token_Path, Database : String; Port : Listening_Port; Minute : Boolean) is
      procedure Release_Result is
         Data : Result_Access;
         Retired : Boolean;
      begin
         Coordinator.Acknowledge (Coordinator.Inspect.Number, Data, Retired);
         if Retired then
            Free (Data);
         end if;
      end Release_Result;
   begin
      Key := Local_Auth.Read_Token (Token_Path);
      Instance := New_Instance;
      --  Fail startup, before the port is bound, if the database cannot be
      --  opened; each run opens its own connection later.
      declare
         DB : Storage.SQLite.Connection;
      begin
         DB.Open (Database, Storage.Read_Only);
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
            Taken : Slots.Settings_Access;
            Data : Result_Access;
            Diagnostic : Jobs.Failure;
            Elapsed : Jobs.Timings;
            Stage : Jobs.Phase := Jobs.Phase'(Jobs.Capturing);
            Started : Time;

            procedure Progress (Current : Jobs.Phase) is
               Now : constant Time := Clock;
            begin
               Elapsed (Stage) := Now - Started;
               Stage := Current;
               Started := Now;
               Coordinator.Advance (Current);
            end Progress;
         begin
            loop
               Coordinator.Take (Taken);
               exit when Taken = null;
               Diagnostic := Jobs.None;
               Data := null;
               Elapsed := (others => Time_Span_Zero);
               Stage := Jobs.Phase'(Jobs.Capturing);
               Started := Clock;
               begin
                  Data := Execute (Taken.all, Progress'Access);
               exception
                  when Market.Replay.Incomplete_Coverage => Diagnostic := Jobs.Incomplete_Replay;
                  when others =>
                     Diagnostic := (case Coordinator.Inspect.Current is
                                       when Jobs.Accepted | Jobs.Capturing => Jobs.Capture_Failed,
                                       when Jobs.Simulating => Jobs.Simulation_Failed,
                                       when Jobs.Comparing => Jobs.Benchmark_Failed,
                                       when others => Jobs.Finalization_Failed);
               end;
               Elapsed (Stage) := Clock - Started;
               Slots.Free_Settings (Taken);
               Coordinator.Publish (Data, Diagnostic, Elapsed);
            end loop;
         end Worker;
      begin
         Run_Server (Port, null, Sparrow.Http.Servers.No_Hooks, Research => Handler, Minute => Minute);
         Coordinator.Close;
      exception
         when others =>
            Coordinator.Close;
            raise;
      end;
      Release_Result;
   exception
      when others =>
         Release_Result;
         raise;
   end Run;
end Market.Web.Server.Research_Host;
