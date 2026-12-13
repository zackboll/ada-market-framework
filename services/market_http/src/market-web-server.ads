--  SPDX-License-Identifier: Apache-2.0

private with Sparrow.Http.Requests;
private with Sparrow.Http.Responses;
private with Sparrow.Http.Servers;

package Market.Web.Server is
   type Listening_Port is range 1 .. 65_535;
   Default_Port : constant Listening_Port := 8080;
   Startup_Failure : exception;

   --  Owns the one process-wide HTTP server and its termination handlers.
   --  Binds only 127.0.0.1; blocks until shutdown and releases the listener.
   --  Invoke once, on the main task, in the standalone server process.
   procedure Run (Port : Listening_Port := Default_Port);

private
   type History_Route is (Symbols, Series, Observations, Availability, Analyze);
   type History_Handler is access procedure
     (Route : History_Route; Request : Sparrow.Http.Requests.Request;
      Response : in out Sparrow.Http.Responses.Response);
   type Operation_Route is (Status, Job, Submit, Import_Data, Acknowledge, Check_Service,
                            Sync_Status, Sync_Windows, Sync_Plan, Sync_Execute, Sync_Stop, Sync_Retry, Sync_Ack);
   type Operation_Handler is access procedure
     (Route : Operation_Route; Request : Sparrow.Http.Requests.Request;
      Response : in out Sparrow.Http.Responses.Response);
   type Research_Route is (Configuration, Run_Status, Apply, Runs, Acknowledge_Run,
                           Result_Summary, Result_Equity, Result_Bars, Result_Events, Result_Decisions);
   type Research_Handler is access procedure
     (Route : Research_Route; Request : Sparrow.Http.Requests.Request;
      Response : in out Sparrow.Http.Responses.Response);
   Max_Operation_Body : constant := 2_048;
   function History_Program_Name return String;
   procedure Run_Server
     (Port : Listening_Port; History : History_Handler;
      Hooks : Sparrow.Http.Servers.Worker_Hooks; Operations : Operation_Handler := null;
      Research : Research_Handler := null);
end Market.Web.Server;