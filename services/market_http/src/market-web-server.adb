--  SPDX-License-Identifier: Apache-2.0

with Ada.Exceptions;
with Ada.Strings.Fixed;
with Ada.Text_IO;
with Market.Web.API;
with Market.Web.Assets;
with Market.Web.Terminal_Assets;
with Sparrow.Http;
with Sparrow.Http.Requests.Market_Local;
with Sparrow.Http.Responses;
with Sparrow.Http.Routers;
with Sparrow.Http.Servers;
with Sparrow.IO.Sockets;
with Sparrow.Logs;

package body Market.Web.Server is
   use Sparrow.Http;
   use type Ada.Exceptions.Exception_Id;
   use type Terminal_Assets.Profile;

   Max_Target : constant := 512;
   Max_Content : constant := 4_096;
   Address : constant String := "127.0.0.1";

   type Endpoint is (Health, Demo_Bars, Chart_Bars, Home, CSS, JavaScript,
                     Terminal, Terminal_CSS, Terminal_JS, Terminal_Notices,
                     History_Symbols, History_Series, History_Bars, History_Analysis, History_Availability,
                     History_Minute_Bars, History_Minute_Availability, History_Minute_Analysis,
                     Collection_Status, Collection_Job, Collection_Submit, Collection_Import,
                     Collection_Acknowledge, Collection_Check, Synchronization_Status, Synchronization_Windows,
                     Synchronization_Plan, Synchronization_Execute, Synchronization_Stop,
                     Synchronization_Retry, Synchronization_Ack,
                     Research_Config, Research_Status, Research_Apply, Research_Run, Research_Ack,
                     Research_Summary, Research_Equity, Research_Bars, Research_Events, Research_Decisions, Research_Sessions,
                     Research_Comparison, Research_Paired_Releases, Research_Paired_Sessions, Unknown);
   subtype Known_Endpoint is Endpoint range Health .. Research_Paired_Sessions;
   subtype Terminal_Endpoint is Endpoint range Terminal .. Terminal_Notices;
   subtype History_Endpoint is Endpoint range History_Symbols .. History_Minute_Analysis;
   subtype Operation_Endpoint is Endpoint range Collection_Status .. Synchronization_Ack;
   subtype Research_Endpoint is Endpoint range Research_Config .. Research_Paired_Sessions;
   --  Registered only for the minute research mode.
   subtype Minute_Endpoint is Endpoint range Research_Sessions .. Research_Paired_Sessions;
   function Is_Mutation (Item : Endpoint) return Boolean is
     (Item in Collection_Submit .. Collection_Check | Synchronization_Plan .. Synchronization_Ack |
              Research_Apply .. Research_Ack);
   function Route_Path (Destination : Known_Endpoint) return String is
     (case Destination is
         when Health     => "/api/v1/health",
         when Demo_Bars  => "/api/v1/demo/bars",
         when Chart_Bars => "/api/v1/demo/chart-bars",
         when Home       => "/",
         when CSS        => "/assets/demo.css",
         when JavaScript => "/assets/demo.js",
         when Terminal   => (if Terminal_Assets.Embedded_Profile in Terminal_Assets.Historical | Terminal_Assets.Collection
                              then "/history" elsif Terminal_Assets.Embedded_Profile = Terminal_Assets.Research
                              then "/research" else "/charts"),
         when Terminal_CSS => "/charts-assets/terminal.css",
         when Terminal_JS => "/charts-assets/terminal.js",
         when Terminal_Notices => "/charts-assets/notices.txt",
         when History_Symbols => "/api/v1/history/symbols",
         when History_Series  => "/api/v1/history/series",
         when History_Bars    => "/api/v1/history/bars",
         when History_Analysis => "/api/v1/history/analysis",
         when History_Availability => "/api/v1/history/availability",
         when History_Minute_Bars => "/api/v1/history/minute-bars",
         when History_Minute_Availability => "/api/v1/history/minute-availability",
         when History_Minute_Analysis => "/api/v1/history/minute-analysis",
         when Collection_Status => "/api/v1/collection/status",
         when Collection_Job => "/api/v1/collection/job",
         when Collection_Submit => "/api/v1/collection/jobs",
         when Collection_Import => "/api/v1/collection/import",
         when Collection_Acknowledge => "/api/v1/collection/acknowledge",
         when Collection_Check => "/api/v1/collection/check-service",
         when Synchronization_Status => "/api/v1/sync/status",
         when Synchronization_Windows => "/api/v1/sync/windows",
         when Synchronization_Plan => "/api/v1/sync/plan",
         when Synchronization_Execute => "/api/v1/sync/execute",
         when Synchronization_Stop => "/api/v1/sync/stop",
         when Synchronization_Retry => "/api/v1/sync/retry-import",
         when Synchronization_Ack => "/api/v1/sync/acknowledge",
         when Research_Config => "/api/v1/research/configuration",
         when Research_Status => "/api/v1/research/status",
         when Research_Apply => "/api/v1/research/apply",
         when Research_Run => "/api/v1/research/runs",
         when Research_Ack => "/api/v1/research/acknowledge",
         when Research_Summary => "/api/v1/research/result/summary",
         when Research_Equity => "/api/v1/research/result/equity",
         when Research_Bars => "/api/v1/research/result/bars",
         when Research_Events => "/api/v1/research/result/events",
         when Research_Decisions => "/api/v1/research/result/decisions",
         when Research_Sessions => "/api/v1/research/result/sessions",
         when Research_Comparison => "/api/v1/research/result/comparison",
         when Research_Paired_Releases => "/api/v1/research/result/comparison-releases",
         when Research_Paired_Sessions => "/api/v1/research/result/comparison-sessions");

   procedure Send_Terminal (Destination : Terminal_Endpoint; Response : in out Responses.Response) is
      use Terminal_Assets;
      Item : constant Asset :=
        (case Destination is
           when Terminal         => HTML,
           when Terminal_CSS     => CSS,
           when Terminal_JS      => JavaScript,
           when Terminal_Notices => Notices);
      Body_Text : constant String := Content (Item);
      Media_Type : constant String :=
        (case Item is
           when HTML       => Text_Html,
           when CSS        => "text/css; charset=utf-8",
           when JavaScript => "text/javascript; charset=utf-8",
           when Notices    => "text/plain; charset=utf-8");
   begin
      if Body_Text'Length not in 1 .. Max_Asset then
         raise Program_Error with "terminal asset budget exceeded";
      end if;
      Responses.Send_Bytes (Response, OK, Body_Text, Media_Type);
   end Send_Terminal;

   type Local_Route is new Routers.Route_Handler with record
      Port : Listening_Port;
      Destination : Endpoint;
      Historical : History_Handler;
      Operations : Operation_Handler;
      Research : Research_Handler;
   end record;

   overriding procedure Handle
     (This : Local_Route; Request : Requests.Request; Response : in out Responses.Response);

   procedure Secure (Response : in out Responses.Response; Terminal_HTML : Boolean := False) is
      use Responses;
   begin
      Response.Close := True;
      Set_Header (Response, "X-Content-Type-Options", "nosniff");
      Set_Header (Response, "X-Frame-Options", "DENY");
      Set_Header (Response, "Content-Security-Policy",
                  "default-src 'none'; script-src 'self'; style-src 'self'; " &
                  (if Terminal_HTML then "img-src data:; " else "") &
                  "connect-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'");
      Set_Header (Response, "Cache-Control", "no-store");
   end Secure;

   --  Only the loopback address and this port, written exactly, form a
   --  valid Host, so a request naming the server by any DNS name,
   --  including one a web page has rebound to 127.0.0.1, is refused.
   --  Browsers send Origin with POST requests, so requiring one same-origin
   --  Origin for mutations refuses cross-site submissions; a GET may omit
   --  it. Header_Count refuses duplicates that the first-value accessor
   --  would hide.
   function Valid_Authority (Request : Requests.Request; Port : Listening_Port;
                             Require_Origin : Boolean) return Boolean is
      use Requests;
      use Requests.Market_Local;
      Explicit : constant String := Address & ":" & Ada.Strings.Fixed.Trim (Port'Image, Ada.Strings.Both);
      Host : constant String := Header (Request, "Host");
      Origin : constant String := Header (Request, "Origin");
   begin
      return Header_Count (Request, "Host") = 1
        and then (Host = Explicit or else (Port = 80 and then Host = Address))
        and then (case Header_Count (Request, "Origin") is
                    when 0 => not Require_Origin,
                    when 1 => (if Require_Origin then Origin = "http://" & Host
                               else Origin = "http://" & Explicit
                                 or else (Port = 80 and then Origin = "http://" & Address)),
                    when others => False);
   end Valid_Authority;

   --  A handler sees only a complete body with one unambiguous framing.
   --  Chunked transfer, Expect and streamed bodies (read as they arrive,
   --  not held in Content) are refused.
   --  A POST needs one Content-Length written exactly as the decimal length
   --  of the body received (no sign, leading zero or space). A GET has no
   --  body and at most one `Content-Length: 0`.
   function Valid_Body (Request : Requests.Request; Mutation : Boolean) return Boolean is
      use Requests, Requests.Market_Local;
      Content : constant String := Requests.Content (Request);
      Length : constant String := Header (Request, "Content-Length");
      Image : constant String := Content'Length'Image;
   begin
      return not Has_Header (Request, "Transfer-Encoding") and then not Has_Header (Request, "Expect")
        and then not Body_Streamed (Request)
        and then (if Mutation then
                     Content'Length in 1 .. Max_Operation_Body
                       and then Header_Count (Request, "Content-Length") = 1
                       and then Length = Image (Image'First + 1 .. Image'Last)
                  else Content = "" and then Header_Count (Request, "Content-Length") <= 1
                    and then (not Has_Header (Request, "Content-Length") or else Length = "0"));
   end Valid_Body;

   overriding procedure Handle
     (This : Local_Route; Request : Requests.Request; Response : in out Responses.Response)
   is
      use Requests;
      use Requests.Market_Local;
      use Responses;
      use Market.Web.API;
      Path : constant String := Requests.Path (Request);
      Query : constant String := Requests.Query (Request);
      Has_Query : constant Boolean := Has_Query_Delimiter (Request);
      Mutation : constant Boolean := Is_Mutation (This.Destination);
      Limit : Natural := Max_Content;
   begin
      if not Valid_Authority (Request, This.Port, Mutation) then
         Error_Response (Response, Bad_Request, "invalid_authority", "Unexpected Host or Origin.");
      elsif Path'Length + Query'Length + Boolean'Pos (Has_Query) > Max_Target then
         Error_Response (Response, 414, "target_too_long", "Request target exceeds 512 bytes.");
      elsif not Valid_Body (Request, Mutation) then
         Error_Response (Response, Bad_Request, "unexpected_body", "Unexpected request body or framing.");
      elsif Verb (Request) /= (if Mutation then Post else Get) then
          Error_Response (Response, Method_Not_Allowed, "method_not_allowed",
                          (if Mutation then "Only POST is supported." else "Only GET is supported."));
          Set_Header (Response, "Allow", (if Mutation then "POST" else "GET"));
      elsif This.Destination = Unknown or else Path /= Route_Path (This.Destination) then
         --  Exact raw paths only, even if upstream matches another spelling.
         Error_Response (Response, Not_Found, "not_found", "No such route.");
      elsif Has_Query and then This.Destination not in Demo_Bars | Chart_Bars | History_Endpoint |
                                                         Synchronization_Windows | Research_Run |
                                                         Research_Summary .. Research_Paired_Sessions then
         Error_Response (Response, Bad_Request, "invalid_query", "This route does not accept query parameters.");
      elsif Mutation and then (Header_Count (Request, "Content-Type") /= 1
        or else Header (Request, "Content-Type") /= "application/json"
        or else Has_Header (Request, "Content-Encoding"))
      then
         Error_Response (Response, Unsupported_Media_Type, "invalid_content_type", "Expected application/json.");
      else
         case This.Destination is
            when Health     => Health (Response);
            when Demo_Bars  => Demo_Bars (Query, Response);
            when Chart_Bars =>
               Limit := Max_Chart_Content;
               Chart_Bars (Query, Response);
            when Home       => Send_Bytes (Response, OK, Assets.HTML, Text_Html);
            when CSS        => Send_Bytes (Response, OK, Assets.CSS, "text/css; charset=utf-8");
            when JavaScript => Send_Bytes (Response, OK, Assets.JS, "text/javascript; charset=utf-8");
            when Terminal_Endpoint =>
               Limit := Terminal_Assets.Max_Asset;
               Send_Terminal (This.Destination, Response);
            when History_Endpoint =>
               Limit := (if This.Destination in History_Availability | History_Minute_Availability then Max_Content
                         elsif This.Destination in History_Analysis | History_Minute_Analysis then 1_024 * 1_024
                         else 256 * 1_024);
               This.Historical
                  ((case History_Endpoint (This.Destination) is
                       when History_Symbols => Symbols, when History_Series => Series,
                       when History_Analysis => Analyze,
                       when History_Bars => Observations, when History_Availability => Availability,
                       when History_Minute_Bars => Minute_Observations,
                       when History_Minute_Availability => Minute_Availability,
                       when History_Minute_Analysis => Minute_Analyze), Request, Response);
            when Operation_Endpoint =>
               This.Operations
                 ((case Operation_Endpoint (This.Destination) is
                    when Collection_Status => Status, when Collection_Job => Job,
                    when Collection_Submit => Submit, when Collection_Import => Import_Data,
                    when Collection_Acknowledge => Acknowledge, when Collection_Check => Check_Service,
                    when Synchronization_Status => Sync_Status, when Synchronization_Windows => Sync_Windows,
                    when Synchronization_Plan => Sync_Plan, when Synchronization_Execute => Sync_Execute,
                    when Synchronization_Stop => Sync_Stop, when Synchronization_Retry => Sync_Retry,
                    when Synchronization_Ack => Sync_Ack),
                  Request, Response);
            when Research_Endpoint =>
               Limit := (if This.Destination in Research_Bars | Research_Equity | Research_Sessions |
                           Research_Paired_Releases | Research_Paired_Sessions then 131_072 else 65_536);
               This.Research
                 ((case Research_Endpoint (This.Destination) is
                      when Research_Config => Configuration, when Research_Status => Run_Status,
                      when Research_Apply => Apply, when Research_Run => Runs, when Research_Ack => Acknowledge_Run,
                      when Research_Summary => Result_Summary, when Research_Equity => Result_Equity,
                      when Research_Bars => Result_Bars, when Research_Events => Result_Events,
                      when Research_Decisions => Result_Decisions,
                      when Research_Sessions => Result_Sessions,
                       when Research_Comparison => Result_Comparison,
                       when Research_Paired_Releases => Result_Paired_Releases,
                       when Research_Paired_Sessions => Result_Paired_Sessions), Request, Response);
            when Unknown    => raise Program_Error;
         end case;
      end if;
      --  An oversized response is a server defect, not a client error. The
      --  handler below turns Program_Error into a 500 error; Error_Response
      --  clears the body and headers, so the oversized content is not sent.
      if Response.Content.Length > (if Response.Status = OK then Limit else Max_Content)
        or else Response.Content.Overflowed
      then
         raise Program_Error with "web response budget exceeded";
      end if;
      Secure (Response, Terminal_HTML => This.Destination = Terminal and then Response.Status = OK);
   exception
      when others =>
         Error_Response (Response, Internal_Server_Error, "internal_error", "Internal service error.");
         Secure (Response);
   end Handle;

   procedure Log_Readiness (Line, Service : String) is
   begin
      --  Sparrow emits this on the main task after bind/listen and worker startup.
      --  Do not forward library diagnostics: they can carry request/exception text.
      if Ada.Strings.Fixed.Index (Line, "INFO    server started address=" & Address & " port=") /= 0 then
         Ada.Text_IO.Put_Line (Service & ": ready");
         Ada.Text_IO.Flush;
      end if;
   end Log_Readiness;

   procedure Log_Demo (Line : String) is
   begin
      Log_Readiness (Line, "market-server");
   end Log_Demo;

   function History_Program_Name return String is
     (if Terminal_Assets.Embedded_Profile = Terminal_Assets.Historical
      then "market-history-terminal" else "market-history-server");

   procedure Log_History (Line : String) is
   begin
      Log_Readiness (Line, History_Program_Name);
   end Log_History;

   procedure Log_Collection (Line : String) is
   begin
      Log_Readiness (Line, "market-collection-terminal");
   end Log_Collection;

   procedure Log_Research (Line : String) is
   begin
      Log_Readiness (Line, "market-backtest-terminal");
   end Log_Research;

   procedure Run_Server
     (Port : Listening_Port; History : History_Handler; Hooks : Servers.Worker_Hooks;
       Operations : Operation_Handler := null; Research : Research_Handler := null;
       Minute : Boolean := False)
   is
      Routes : Routers.Router (Known_Endpoint'Pos (Known_Endpoint'Last) + 1);
   begin
      if Operations /= null and then
        (History = null or else Terminal_Assets.Embedded_Profile /= Terminal_Assets.Collection)
      then
         raise Startup_Failure;
      end if;
      if Research /= null and then
        (History /= null or else Operations /= null or else Terminal_Assets.Embedded_Profile /= Terminal_Assets.Research)
      then
         raise Startup_Failure;
      end if;
      for Destination in Known_Endpoint loop
         if Destination = Health or else
           (if Destination in Terminal_Endpoint then
              Terminal_Assets.Embedded_Profile =
                (if Operations /= null then Terminal_Assets.Collection
                  elsif Research /= null then Terminal_Assets.Research
                 elsif History = null then Terminal_Assets.Synthetic else Terminal_Assets.Historical)
            elsif Destination in History_Endpoint then History /= null
            elsif Destination in Operation_Endpoint then Operations /= null
             elsif Destination in Minute_Endpoint then Research /= null and then Minute
             elsif Destination in Research_Endpoint then Research /= null
             else History = null and then Research = null)
         then
            Routers.Add (Routes, (if Is_Mutation (Destination) then Post else Get), Route_Path (Destination),
                          Local_Route'(Port, Destination, History, Operations, Research),
                         Run => (if Destination in History_Endpoint then Routers.On_Worker else Routers.On_Reactor));
         end if;
      end loop;
       Routers.Set_Fallback (Routes, Local_Route'(Port, Unknown, null, null, null));
      Sparrow.Logs.Configure (Sparrow.Logs.Info, Sparrow.Logs.Text);
      Sparrow.Logs.Set_Sink (if Operations /= null then Log_Collection'Access
                             elsif Research /= null then Log_Research'Access
                            elsif History = null then Log_Demo'Access else Log_History'Access);
      Servers.Run
        ((Address => Sparrow.IO.Sockets.Loopback,
          Port => Sparrow.IO.Sockets.Port_Number (Port),
          Reactors => 1, Workers => 1, Max_Connections => 16, Idle_Timeout => 2_000,
           Queue_Limit => (if History = null then 16 else 4),
           Catch_Signals => True, Access_Log => False, Trust_Trace => False,
          Behind_Proxy => False, Http_2 => False, Compression => False,
          Limits => (Max_Head_Length => 4_096,
                      Max_Body_Length => (if Operations = null and Research = null then 0 else Max_Operation_Body),
                     Max_Streamed_Length => 0),
          others => <>),
          Routes, Hooks);
      Routers.Free (Routes);
      Sparrow.Logs.Set_Sink (null);
   exception
      when E : others =>
         Routers.Free (Routes);
         Sparrow.Logs.Set_Sink (null);
         if Ada.Exceptions.Exception_Identity (E) = Servers.Start_Error'Identity then
            raise Startup_Failure;
         end if;
         raise;
   end Run_Server;

   procedure Run (Port : Listening_Port := Default_Port) is
   begin
      Run_Server (Port, null, Servers.No_Hooks);
   end Run;
end Market.Web.Server;