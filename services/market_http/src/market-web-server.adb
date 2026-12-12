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
                     History_Symbols, History_Series, History_Bars, History_Availability, Unknown);
   subtype Known_Endpoint is Endpoint range Health .. History_Availability;
   subtype Terminal_Endpoint is Endpoint range Terminal .. Terminal_Notices;
   subtype History_Endpoint is Endpoint range History_Symbols .. History_Availability;
   function Route_Path (Destination : Known_Endpoint) return String is
     (case Destination is
         when Health     => "/api/v1/health",
         when Demo_Bars  => "/api/v1/demo/bars",
         when Chart_Bars => "/api/v1/demo/chart-bars",
         when Home       => "/",
         when CSS        => "/assets/demo.css",
         when JavaScript => "/assets/demo.js",
         when Terminal   => (if Terminal_Assets.Embedded_Profile = Terminal_Assets.Historical
                             then "/history" else "/charts"),
         when Terminal_CSS => "/charts-assets/terminal.css",
         when Terminal_JS => "/charts-assets/terminal.js",
         when Terminal_Notices => "/charts-assets/notices.txt",
         when History_Symbols => "/api/v1/history/symbols",
         when History_Series  => "/api/v1/history/series",
         when History_Bars    => "/api/v1/history/bars",
         when History_Availability => "/api/v1/history/availability");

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

   function Valid_Authority (Request : Requests.Request; Port : Listening_Port) return Boolean is
      use Requests;
      use Requests.Market_Local;
      Explicit : constant String := Address & ":" & Ada.Strings.Fixed.Trim (Port'Image, Ada.Strings.Both);
      Host : constant String := Header (Request, "Host");
      Origin : constant String := Header (Request, "Origin");
   begin
      return Header_Count (Request, "Host") = 1
        and then (Host = Explicit or else (Port = 80 and then Host = Address))
        and then (case Header_Count (Request, "Origin") is
                    when 0 => True,
                    when 1 => Origin = "http://" & Explicit
                      or else (Port = 80 and then Origin = "http://" & Address),
                    when others => False);
   end Valid_Authority;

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
      Limit : Natural := Max_Content;
   begin
      if not Valid_Authority (Request, This.Port) then
         Error_Response (Response, Bad_Request, "invalid_authority", "Unexpected Host or Origin.");
      elsif Path'Length + Query'Length + Boolean'Pos (Has_Query) > Max_Target then
         Error_Response (Response, 414, "target_too_long", "Request target exceeds 512 bytes.");
      elsif Has_Header (Request, "Transfer-Encoding") or else Has_Header (Request, "Expect")
        or else Header_Count (Request, "Content-Length") > 1
        or else (Has_Header (Request, "Content-Length") and then Header (Request, "Content-Length") /= "0")
        or else Requests.Content (Request) /= ""
      then
         Error_Response (Response, Bad_Request, "unexpected_body", "Request bodies are not supported.");
      elsif Verb (Request) /= Get then
         Error_Response (Response, Method_Not_Allowed, "method_not_allowed", "Only GET is supported.");
         Set_Header (Response, "Allow", "GET");
      elsif This.Destination = Unknown or else Path /= Route_Path (This.Destination) then
         --  Exact raw paths only, even if upstream matches another spelling.
         Error_Response (Response, Not_Found, "not_found", "No such route.");
       elsif Has_Query and then This.Destination not in Demo_Bars | Chart_Bars | History_Endpoint then
         Error_Response (Response, Bad_Request, "invalid_query", "This route does not accept query parameters.");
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
               Limit := (if This.Destination = History_Availability then Max_Content else 256 * 1_024);
               This.Historical
                  ((case History_Endpoint (This.Destination) is
                       when History_Symbols => Symbols, when History_Series => Series,
                       when History_Bars => Observations, when History_Availability => Availability), Request, Response);
            when Unknown    => raise Program_Error;
         end case;
      end if;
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

   procedure Run_Server
     (Port : Listening_Port; History : History_Handler; Hooks : Servers.Worker_Hooks)
   is
      Routes : Routers.Router (Known_Endpoint'Pos (Known_Endpoint'Last) + 1);
   begin
      for Destination in Known_Endpoint loop
         if Destination = Health or else
           (if Destination in Terminal_Endpoint then
              Terminal_Assets.Embedded_Profile =
                (if History = null then Terminal_Assets.Synthetic else Terminal_Assets.Historical)
            elsif Destination in History_Endpoint then History /= null
            else History = null)
         then
            Routers.Add (Routes, Get, Route_Path (Destination),
                         Local_Route'(Port, Destination, History),
                         Run => (if Destination in History_Endpoint then Routers.On_Worker else Routers.On_Reactor));
         end if;
      end loop;
       Routers.Set_Fallback (Routes, Local_Route'(Port, Unknown, null));
      Sparrow.Logs.Configure (Sparrow.Logs.Info, Sparrow.Logs.Text);
       Sparrow.Logs.Set_Sink (if History = null then Log_Demo'Access else Log_History'Access);
      Servers.Run
        ((Address => Sparrow.IO.Sockets.Loopback,
          Port => Sparrow.IO.Sockets.Port_Number (Port),
          Reactors => 1, Workers => 1, Max_Connections => 16, Idle_Timeout => 2_000,
           Queue_Limit => (if History = null then 16 else 4),
           Catch_Signals => True, Access_Log => False, Trust_Trace => False,
          Behind_Proxy => False, Http_2 => False, Compression => False,
          Limits => (Max_Head_Length => 4_096, Max_Body_Length => 0, Max_Streamed_Length => 0),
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