--  SPDX-License-Identifier: Apache-2.0

with Ada.Characters.Handling;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Data_Access.Coordinator;
with Market.Data_Access.Protocol;
with Market.Web.API;
with Sparrow;
with Sparrow.Http; use Sparrow.Http;
with Sparrow.Http.Requests;
with Sparrow.Http.Responses; use Sparrow.Http.Responses;

package body Market.Web.Server.History.Collection is
   package Jobs renames Market.Data_Access.Coordinator;
   use Market.Data_Access.Protocol;
   use Market.Web.API;
   use type Jobs.Decision, Jobs.Phase;

   Coordinator : Jobs.Coordinator;
   Collection_Key : Token_Text;

   function Label (Value : String) return String is (Quote (Ada.Characters.Handling.To_Lower (Value)));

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
      end case;
      case Decision is
         when Jobs.Admitted => Send_State (if Route = Acknowledge then OK else Accepted);
         when Jobs.Duplicate => Send_State (OK);
         when Jobs.Stopping => Error_Response (Response, Service_Unavailable, "stopping", "Terminal is stopping.");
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
                  Port : Listening_Port := Default_Port) is
      History_Key : constant Token_Text := Read_Token (Token_Path);
   begin
      Collection_Key := Read_Token (Collection_Token_Path);
      if Collection_Key = History_Key or else Socket_Path = "" or else Socket_Path (Socket_Path'First) /= '/'
        or else Socket_Path'Length > 107 or else (for some Ch of Socket_Path => Ch = ASCII.NUL)
      then
         raise Startup_Failure;
      end if;
      declare
         task Worker with Storage_Size => 8 * 1_024 * 1_024;
         task body Worker is
         begin
            Jobs.Work (Coordinator, Socket_Path, Database_Path);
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