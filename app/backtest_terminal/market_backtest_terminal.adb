--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Web.Server.Research; use Market.Web.Server;

--  `market-backtest-terminal` (`gpr/market_backtest_terminal.gpr`): the
--  local browser research terminal for one approved configuration, served
--  by `Market.Web.Server.Research`. See `docs/research-terminal.md` and
--  `docs/research-api.md`.
--
--  Usage: `market-backtest-terminal --config ABSOLUTE_PATH --token-file
--  ABSOLUTE_PATH [--port PORT]`. Paths are absolute and at most 4,096
--  bytes; each option appears at most once. Listens on 127.0.0.1, port
--  8081 by default, until SIGINT or SIGTERM.
--
--  Exit status: 0 after a clean stop; 1 startup or service failure;
--  2 invalid arguments.
procedure Market_Backtest_Terminal is
   Config, Token : Unbounded_String;
   Port : Listening_Port := 8081;
   Seen_Port : Boolean := False;
   Invalid_Arguments : exception;

   procedure Set_Path (Target : in out Unbounded_String; Value : String) is
   begin
      if Length (Target) /= 0 or else Value'Length not in 1 .. 4_096 or else Value (Value'First) /= '/' then
         raise Invalid_Arguments;
      end if;
      Target := To_Unbounded_String (Value);
   end Set_Path;
begin
   if Argument_Count = 1 and then Argument (1) = "--help" then
      Put_Line ("Usage: market-backtest-terminal --config ABSOLUTE_PATH --token-file ABSOLUTE_PATH [--port PORT]");
      return;
   elsif Argument_Count not in 4 | 6 then
      raise Invalid_Arguments;
   end if;
   for I in 1 .. Argument_Count / 2 loop
      declare
         Name : constant String := Argument (2 * I - 1);
         Value : constant String := Argument (2 * I);
      begin
         if Name = "--config" then
            Set_Path (Config, Value);
         elsif Name = "--token-file" then
            Set_Path (Token, Value);
         elsif Name = "--port" and then not Seen_Port and then Value'Length in 1 .. 5
           and then (for all Ch of Value => Ch in '0' .. '9')
         then
            Port := Listening_Port'Value (Value);
            Seen_Port := True;
         else
            raise Invalid_Arguments;
         end if;
      end;
   end loop;
   if Config = Null_Unbounded_String or else Token = Null_Unbounded_String then
      raise Invalid_Arguments;
   end if;
   Research.Run (To_String (Config), To_String (Token), Port);
   Put_Line ("market-backtest-terminal: stopped");
exception
   when Invalid_Arguments | Constraint_Error =>
      Put_Line (Standard_Error, "market-backtest-terminal: invalid arguments (see --help)");
      Set_Exit_Status (2);
   when others =>
      Put_Line (Standard_Error, "market-backtest-terminal: startup or service failure");
      Set_Exit_Status (Failure);
end Market_Backtest_Terminal;