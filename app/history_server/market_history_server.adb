--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Web.Server.History; use Market.Web.Server;

--  Read-only local history server (`gpr/market_history_server.gpr`),
--  served by `Market.Web.Server.History`. The `MARKET_WEB_PROFILE` build
--  profile names the executable: `market-history-server` (`demo` or
--  `terminal`), `market-history-terminal` (`history_terminal`, with the
--  historical terminal assets), `market-history-collection-assets` or
--  `market-history-research-assets`. See `docs/historical-api.md` and
--  `docs/historical-terminal.md`.
--
--  Usage: `NAME --db ABSOLUTE_PATH --token-file ABSOLUTE_PATH [--port PORT]
--  [--minute-history]`; each option appears at most once. Listens on
--  127.0.0.1, port 8080 by default, until SIGINT or SIGTERM.
--  `--minute-history` also discloses stored one-minute series to holders of
--  the token; without it only daily observations are served.
--
--  Exit status: 0 after a clean stop; 1 startup failure (configuration,
--  database or listener) or service failure; 2 invalid arguments.
procedure Market_History_Server is
   Name_Of_Program : constant String := History.Program_Name;
   Database_Path, Token_Path : Unbounded_String;
   Port : Listening_Port := Default_Port;
   Seen_Port : Boolean := False;
   Minute_History : Boolean := False;
   Next : Positive := 1;
   Invalid_Arguments : exception;

   procedure Set_Port (Value : String) is
   begin
      if Seen_Port or else Value'Length not in 1 .. 5
        or else (for some Ch of Value => Ch not in '0' .. '9')
      then
         raise Invalid_Arguments;
      end if;
      Port := Listening_Port'Value (Value);
      Seen_Port := True;
   exception
      when Constraint_Error => raise Invalid_Arguments;
   end Set_Port;

   procedure Set_Path (Target : in out Unbounded_String; Value : String) is
   begin
      if Length (Target) /= 0 or else Value = "" or else Value (Value'First) /= '/' then
         raise Invalid_Arguments;
      end if;
      Target := To_Unbounded_String (Value);
   end Set_Path;
begin
   if Argument_Count = 1 and then Argument (1) = "--help" then
      Put_Line ("Usage: " & Name_Of_Program & " --db ABSOLUTE_PATH --token-file ABSOLUTE_PATH [--port PORT]" &
                " [--minute-history]");
      return;
   elsif Argument_Count not in 4 .. 7 then
      raise Invalid_Arguments;
   end if;

   while Next <= Argument_Count loop
      if Argument (Next) = "--minute-history" then
         if Minute_History then
            raise Invalid_Arguments;
         end if;
         Minute_History := True;
         Next := Next + 1;
      elsif Next = Argument_Count then
         raise Invalid_Arguments;
      else
         declare
            Name : constant String := Argument (Next);
            Value : constant String := Argument (Next + 1);
         begin
            if Name = "--db" then
               Set_Path (Database_Path, Value);
            elsif Name = "--token-file" then
               Set_Path (Token_Path, Value);
            elsif Name = "--port" then
               Set_Port (Value);
            else
               raise Invalid_Arguments;
            end if;
         end;
         Next := Next + 2;
      end if;
   end loop;

   if Length (Database_Path) = 0 or else Length (Token_Path) = 0 then
      raise Invalid_Arguments;
   end if;
   History.Run (To_String (Database_Path), To_String (Token_Path), Port, Minute_History);
   Put_Line (Name_Of_Program & ": stopped");
exception
   when Invalid_Arguments =>
      Put_Line (Standard_Error, Name_Of_Program & ": invalid arguments (see --help)");
      Set_Exit_Status (2);
   when Startup_Failure =>
      Put_Line (Standard_Error, Name_Of_Program & ": startup failed (configuration, database, or listener)");
      Set_Exit_Status (Failure);
   when others =>
      Put_Line (Standard_Error, Name_Of_Program & ": unexpected service failure");
      Set_Exit_Status (Failure);
end Market_History_Server;