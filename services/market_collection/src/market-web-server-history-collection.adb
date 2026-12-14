--  SPDX-License-Identifier: Apache-2.0

with Ada.Characters.Handling;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Collection.Calendars;
with Market.Data_Access.Coordinator;
with Market.Data_Access.Protocol;
with Market.Web.API;
with Sparrow;
with Sparrow.Http; use Sparrow.Http;
with Sparrow.Http.Requests;
with Sparrow.Http.Responses; use Sparrow.Http.Responses;
with Sparrow.Http.Servers;

package body Market.Web.Server.History.Collection is
   package Jobs renames Market.Data_Access.Coordinator;
   use Market.Data_Access.Protocol;
   use Market.Web.API;
   use type Jobs.Decision, Jobs.Phase, Jobs.Sync_Phase;

   Coordinator : Jobs.Coordinator;
   Collection_Key : Token_Text;
   package Planner renames Market.Collection;
   Calendar : Planner.Calendars.Snapshot;
   Calendar_Error : Boolean := False;

   function Label (Value : String) return String is (Quote (Ada.Characters.Handling.To_Lower (Value)));

   function Bool (Value : Boolean) return String is (if Value then "true" else "false");

   function Counts (Item : Planner.Coverage; Windows : Natural) return String is
     ("""expected"":" & Image (Item.Expected) & ",""existing"":" & Image (Item.Existing) &
      ",""missing"":" & Image (Item.Missing) & ",""deferred"":" & Image (Item.Deferred) &
      ",""windows"":" & Image (Windows) & ",""coverage_percent"":" &
      (if Item.Expected = 0 then "null" else Image (100 * Item.Existing / Item.Expected)));

   function Plan_JSON (View : Jobs.Sync_View) return String is
      Details, Symbols : Unbounded_String;
   begin
      for Name of View.Scope.Symbols loop
         if Length (Symbols) /= 0 then Append (Symbols, ','); end if;
         Append (Symbols, Quote (Name));
      end loop;
      for Detail of View.By_Series loop
         if Length (Details) /= 0 then Append (Details, ','); end if;
         Append (Details, "{""symbol"":" & Quote (To_String (Detail.Key.Symbol)) & ',' &
                 Counts (Detail.Counts, Detail.Windows) & '}');
      end loop;
      return "{""submission_id"":" & Quote (To_String (View.ID)) & ",""operation"":" & Image (View.Operation) &
        ",""state"":" & Label (View.State'Image) & ",""category"":" & Quote (To_String (View.Category)) &
        ",""active"":" & Bool (Jobs.Active (View.State)) & ",""stop_requested"":" & Bool (View.Stop_Requested) &
        ",""can_import"":" & Bool (View.Can_Import) & ",""snapshot_utc"":" & Quote (View.Snapshot_UTC) &
        ",""start"":" & Quote (To_String (View.Scope.First)) & ",""end"":" & Quote (To_String (View.Scope.Last)) &
        ",""asof"":" & Quote (To_String (View.Scope.Asof)) & ",""symbols"":[" & To_String (Symbols) &
        "],""totals"":{" & Counts (View.Totals, View.Windows) & "},""by_symbol"":[" & To_String (Details) &
        "],""batch_first"":" & Image (View.Batch_First) & ",""batch_last"":" & Image (View.Batch_Last) &
        ",""current_window"":" & Image (View.Current_Window) & ",""batch_attempt_limit"":" &
        Image (Coordinator.Attempt_Budget (if View.Batch_First = 0 then 0 else View.Batch_Last - View.Batch_First + 1)) &
        ",""elapsed_ms"":" & Image (View.Elapsed_MS) & ",""attempts"":" & Image (View.Attempts) &
        ",""batch_attempts"":" & Image (View.Batch_Attempts) & ",""new_bars"":" & Image (View.New_Bars) &
        ",""completed"":" & Image (View.Completed_Windows) & ",""skipped"":" & Image (View.Skipped) &
        ",""remaining_gaps"":" & (if View.Gaps_Known then Image (View.Remaining_Gaps) else "null") & '}';
   end Plan_JSON;

   procedure Sync_Response (Response : in out Responses.Response; Code : Status_Code) is
      View : constant Jobs.Sync_View := Coordinator.Synchronization;
   begin
      Send_Bytes (Response, Code, "{""schema_version"":1,""destination"":""Development database""," &
        """profile"":""Alpaca / SIP / Raw / 1Day / USD"",""max_days"":" & Image (Jobs.Max_Days) &
        ",""max_bars"":" & Image (Market.Data_Access.Max_Bars) &
        ",""max_symbols"":" & Image (Market.Data_Access.Max_Symbols) &
        ",""max_windows"":" & Image (Planner.Max_Windows) & ",""max_batch_windows"":" & Image (Jobs.Batch_Windows) &
        ",""max_sessions"":" & Image (Planner.Max_Sessions) &
        ",""batch_seconds"":" & Image (Coordinator.Time_Budget) & ",""collection_seconds"":" & Image (Jobs.Deadline_Seconds) &
        ",""max_attempts"":" & Image (Jobs.Max_Attempts) & ",""calendar_error"":" & Bool (Calendar_Error) &
        ",""calendar"":" &
        (if Planner.Identity (Calendar.Calendar) = "" then "null" else
         "{""id"":" & Quote (Planner.Identity (Calendar.Calendar)) & ",""timezone"":" &
         Quote (Planner.Timezone (Calendar.Calendar)) & ",""sha256"":" & Quote (Calendar.SHA256) &
         ",""from_date"":" & Quote (Planner.First_Date (Calendar.Calendar)) &
         ",""through_date"":" & Quote (Planner.Last_Date (Calendar.Calendar)) & '}') &
        ",""plan"":" & (if View.State = Jobs.No_Plan then "null" else Plan_JSON (View)) & '}', Application_Json);
   end Sync_Response;

   procedure Send_Windows (Query : String; Response : in out Responses.Response) is
      Delimiter : constant Natural := Ada.Strings.Fixed.Index (Query, "&offset=");
      Items : Unbounded_String;
   begin
      --  A single canonical query form; no decoding, arbitrary selectors or page sizes.
      if Delimiter < Query'First + 4 or else Delimiter > Query'First + 67 or else
        Query (Query'First .. Query'First + 2) /= "id="
      then
         raise Market.Data_Access.Invalid_Message;
      end if;
      declare
         ID : constant String := Query (Query'First + 3 .. Delimiter - 1);
         Skip : constant String := Query (Delimiter + 8 .. Query'Last);
         Offset : Natural;
      begin
         if (for some Ch of ID => Ch not in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' | '_') or else
           Skip'Length not in 1 .. 4 or else (for some Ch of Skip => Ch not in '0' .. '9') or else
           (Skip'Length > 1 and then Skip (Skip'First) = '0')
         then
            raise Market.Data_Access.Invalid_Message;
         end if;
         Offset := Natural'Value (Skip);
         if Offset > Planner.Max_Windows then raise Market.Data_Access.Invalid_Message; end if;
         declare
            Page : constant Jobs.Window_Page := Coordinator.Windows (ID, Offset);
         begin
            if Length (Page.ID) = 0 then
               Error_Response (Response, Conflict, "wrong_plan", "Refresh synchronization status.");
               return;
            end if;
            for I in Page.Items.First_Index .. Page.Items.Last_Index loop
               declare
                  Item : constant Planner.Window := Page.Items (I);
               begin
                  if I > 1 then Append (Items, ','); end if;
                  Append (Items, "{""index"":" & Image (Offset + I) & ",""symbol"":" &
                    Quote (To_String (Item.Key.Symbol)) & ",""start"":" &
                    Quote (Planner.Session_At (Calendar.Calendar, Item.First).Day) & ",""end"":" &
                    Quote (Planner.Session_At (Calendar.Calendar, Item.Last).Day) & ",""expected"":" &
                    Image (Item.Last - Item.First + 1) & '}');
               end;
            end loop;
            Send_Bytes (Response, OK, "{""schema_version"":1,""submission_id"":" & Quote (ID) &
              ",""offset"":" & Image (Offset) & ",""total"":" & Image (Page.Total) &
              ",""windows"":[" & To_String (Items) & "]}", Application_Json);
         end;
      end;
   end Send_Windows;

   function Job_JSON (Item : Jobs.Job) return String is
     ("{""submission_id"":" & Quote (To_String (Item.ID)) &
      ",""state"":" & Label (Item.State'Image) & ",""category"":" & Quote (To_String (Item.Category)) &
      ",""elapsed_ms"":" & Image (Item.Elapsed_MS) & ",""requested_symbols"":" & Image (Item.Requested) &
      ",""received_symbols"":" & Image (Item.Received) & ",""missing_symbols"":" & Image (Item.Missing) &
      ",""observations"":" & Image (Item.Observations) & ",""http_attempts"":" & Image (Item.Attempts) &
      ",""new_bars"":" & Image (Item.New_Bars) &
      ",""already_imported"":" & (if Item.Already_Imported then "true" else "false") & "}");

   procedure Handle (Route : Operation_Route; Req : Requests.Request; Response : in out Responses.Response) is
      Decision : Jobs.Decision;
      Content : constant String := Requests.Content (Req);
      Text : constant String (1 .. Content'Length) := Content;
      procedure Send_State (Code : Status_Code) is
         View : constant Jobs.Snapshot := Coordinator.View;
      begin
         Send_Bytes (Response, Code,
           "{""schema_version"":1,""service"":" & Label (View.Service'Image) &
           ",""export_policy"":" & Label (View.Export_Policy'Image) &
           ",""checking_service"":" & (if View.Probing then "true" else "false") &
           ",""synchronization_configured"":" & Bool (Planner.Identity (Calendar.Calendar) /= "") &
           ",""calendar_error"":" & Bool (Calendar_Error) &
           ",""destination"":""Development database"",""job"":" &
           (if View.Current.State = Jobs.Idle then "null" else Job_JSON (View.Current)) & "}", Application_Json);
      end Send_State;
   begin
      if not Authorized (Req, Collection_Key) then
         Error_Response (Response, Unauthorized, "unauthorized", "Collection authorization required.");
         Set_Header (Response, "WWW-Authenticate", "Bearer");
         return;
      end if;
      case Route is
         when Status | Job =>
            Send_State (OK);
            return;
         when Submit => Coordinator.Submit (Jobs.Decode_Submission (Text), Decision);
         when Import_Data => Coordinator.Import_Current (Jobs.Decode_Job_Reference (Text), Decision);
         when Acknowledge => Coordinator.Acknowledge (Jobs.Decode_Job_Reference (Text), Decision);
         when Check_Service =>
            declare
               Doc : J.Document (4, Max_Operation_Body);
               Valid : Boolean;
            begin
               J.Parse (Doc, Text, Valid);
               Check_Object (Doc);
               if Natural (J.Child_Count (Doc, J.Root)) /= 1 or else Integer_Field (Doc, "schema_version") /= 1 then
                  raise Market.Data_Access.Invalid_Message;
               end if;
            end;
            Coordinator.Check_Service (Decision);
         when Sync_Status => Sync_Response (Response, OK); return;
         when Sync_Windows => Send_Windows (Requests.Query (Req), Response); return;
         when Sync_Plan =>
            if Planner.Identity (Calendar.Calendar) = "" then
               Error_Response (Response, Service_Unavailable, "calendar_unavailable", "A valid startup calendar is required.");
               return;
            end if;
            Coordinator.Plan (Jobs.Decode_Plan_Request (Text), Planner.First_Date (Calendar.Calendar),
                              Planner.Last_Date (Calendar.Calendar), Decision);
         when Sync_Execute => Coordinator.Execute (Jobs.Decode_Batch (Text), Decision);
         when Sync_Stop => Coordinator.Stop_Batch (Jobs.Decode_Reference (Text), Decision);
         when Sync_Retry => Coordinator.Retry_Import (Jobs.Decode_Reference (Text), Decision);
         when Sync_Ack => Coordinator.Retire_Plan (Jobs.Decode_Reference (Text), Decision);
      end case;
      if Route in Sync_Plan .. Sync_Ack and then Decision in Jobs.Admitted | Jobs.Duplicate then
         Sync_Response (Response, (if Decision = Jobs.Duplicate or else Route = Sync_Ack then OK else Accepted));
         return;
      end if;
      case Decision is
         when Jobs.Admitted => Send_State (if Route = Acknowledge then OK else Accepted);
         when Jobs.Duplicate => Send_State (OK);
         when Jobs.Stopping => Error_Response (Response, Service_Unavailable, "stopping", "Terminal is stopping.");
         when Jobs.Outside_Calendar =>
            Error_Response (Response, Bad_Request, "outside_calendar", "The request must lie within calendar coverage.");
         when others =>
            Error_Response (Response, Conflict, Sparrow.UTF8_String (Ada.Characters.Handling.To_Lower (Decision'Image)),
              (case Decision is
                 when Jobs.Retired => "This submission was already retired. No collection was started.",
                 when Jobs.Identifier_Conflict => "This submission identifier is already bound to another request.",
                 when Jobs.Occupied => "Finish the current operation and acknowledge the job before starting another.",
                 when Jobs.Capacity => "This terminal has reached its process-local admission limit.",
                 when others => "This action is not available for the current job."));
      end case;
   exception
      when Market.Data_Access.Invalid_Message =>
         Error_Response (Response, Bad_Request, "invalid_request", "Invalid collection request.");
   end Handle;

   procedure Run (Database_Path, Token_Path, Collection_Token_Path, Socket_Path : String;
                  Port : Listening_Port := Default_Port; Calendar_Path : String := "";
                  Batch_Seconds : Positive := 3_600; Batch_Attempts : Positive := 640) is
      History_Key : constant Token_Text := Read_Token (Token_Path);
   begin
      Collection_Key := Read_Token (Collection_Token_Path);
      if Batch_Seconds not in Jobs.Seconds_Limit or else Batch_Attempts not in Jobs.Attempt_Limit or else
        Collection_Key = History_Key or else Socket_Path = "" or else Socket_Path (Socket_Path'First) /= '/'
        or else Socket_Path'Length > 107 or else (for some Ch of Socket_Path => Ch = ASCII.NUL)
      then
         raise Startup_Failure;
      end if;
      Coordinator.Configure (Batch_Seconds, Batch_Attempts);
      if Calendar_Path /= "" then
         begin
            Calendar := Planner.Calendars.Read_Private (Calendar_Path);
         exception
            when Planner.Calendars.Invalid_Calendar => Calendar_Error := True;
         end;
      end if;
      --  Leaving this block waits for Worker, a task it declares, and Work
      --  exits only after Shutdown. Shutdown is therefore called on both the
      --  normal and the exceptional path; Worker first finishes its current
      --  step and any collection or import already admitted.
      declare
         task Worker with Storage_Size => 8 * 1_024 * 1_024;
         task body Worker is
         begin
            Jobs.Work (Coordinator, Socket_Path, Database_Path, Calendar, Sparrow.Http.Servers.Is_Stopping'Access);
         end Worker;
      begin
         Run_With_Operations (Database_Path, History_Key, Port, Handle'Access);
         Coordinator.Shutdown;
      exception
         when others =>
            Coordinator.Shutdown;
            raise;
      end;
   end Run;
end Market.Web.Server.History.Collection;