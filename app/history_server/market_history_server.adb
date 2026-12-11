--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Web.Server.History; use Market.Web.Server;

procedure Market_History_Server is
   Database_Path, Token_Path : Unbounded_String;
   Port : Listening_Port := Default_Port;
   Seen_Port : Boolean := False;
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
      Put_Line ("Usage: market-history-server --db ABSOLUTE_PATH --token-file ABSOLUTE_PATH [--port PORT]");
      return;
   elsif Argument_Count not in 4 | 6 then
      raise Invalid_Arguments;
   end if;

   for Pair in 1 .. Argument_Count / 2 loop
      declare
         Name : constant String := Argument (2 * Pair - 1);
         Value : constant String := Argument (2 * Pair);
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
   end loop;

   if Length (Database_Path) = 0 or else Length (Token_Path) = 0 then
      raise Invalid_Arguments;
   end if;
   History.Run (To_String (Database_Path), To_String (Token_Path), Port);
   Put_Line ("market-history-server: stopped");
exception
   when Invalid_Arguments =>
      Put_Line (Standard_Error, "market-history-server: invalid arguments (see --help)");
      Set_Exit_Status (2);
   when Startup_Failure =>
      Put_Line (Standard_Error, "market-history-server: startup failed (configuration, database, or listener)");
      Set_Exit_Status (Failure);
   when others =>
      Put_Line (Standard_Error, "market-history-server: unexpected service failure");
      Set_Exit_Status (Failure);
end Market_History_Server;