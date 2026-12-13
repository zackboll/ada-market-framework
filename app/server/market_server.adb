--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Strings.Fixed;
with Ada.Text_IO;
with Market.Web.Server;

--  Local HTTP server for the synthetic chart demo (`gpr/market_server.gpr`),
--  served by `Market.Web.Server.Run`. The `MARKET_WEB_PROFILE` build
--  profile names the executable: `market-server` (`demo`),
--  `market-terminal` (`terminal`, with the terminal assets),
--  `market-server-no-dashboard` or `market-server-research-assets`. See
--  `docs/web-architecture.md` and `docs/frontend.md`.
--
--  Usage: `NAME [--port PORT | --help | --version]`. Listens on 127.0.0.1,
--  port 8080 by default, until SIGINT or SIGTERM. Serves synthetic data
--  only and needs no token or database.
--
--  Exit status: 0 after a clean stop; 1 startup or service failure;
--  2 invalid arguments.
procedure Market_Server is
   use Ada.Command_Line;
   use Ada.Text_IO;
   use Market.Web.Server;

   Port : Listening_Port := Default_Port;
   Invalid_Arguments : exception;

   function Port_Image return String is
     (Ada.Strings.Fixed.Trim (Port'Image, Ada.Strings.Both));

   function Parse_Port (Text : String) return Listening_Port is
   begin
      if Text'Length not in 1 .. 5
        or else (for some C of Text => C not in '0' .. '9')
      then
         raise Invalid_Arguments;
      end if;
      return Listening_Port'Value (Text);
   exception
      when Constraint_Error => raise Invalid_Arguments;
   end Parse_Port;
begin
   if Argument_Count = 1 and then Argument (1) = "--help" then
      Put_Line ("Usage: market-server [--port PORT | --help | --version]");
      Put_Line ("Serve the synthetic demo on 127.0.0.1 (default port 8080).");
      return;
   elsif Argument_Count = 1 and then Argument (1) = "--version" then
      Put_Line ("market-server 0.1.0-dev (API v1)");
      return;
   elsif Argument_Count = 2 and then Argument (1) = "--port" then
      Port := Parse_Port (Argument (2));
   elsif Argument_Count /= 0 then
      raise Invalid_Arguments;
   end if;

   Put_Line ("market-server: starting http://127.0.0.1:" & Port_Image & "/");
   Flush;
   Run (Port);
   Put_Line ("market-server: stopped");
exception
   when Invalid_Arguments =>
      Put_Line (Standard_Error, "market-server: invalid arguments (see --help)");
      Set_Exit_Status (2);
   when Startup_Failure =>
      Put_Line (Standard_Error, "market-server: cannot start on 127.0.0.1:" &
                Port_Image & " (port unavailable or listener initialization failed)");
      Set_Exit_Status (Failure);
   when others =>
      Put_Line (Standard_Error, "market-server: unexpected service failure");
      Set_Exit_Status (Failure);
end Market_Server;