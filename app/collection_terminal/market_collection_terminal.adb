--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Data_Access;
with Market.Web.Server.History.Collection; use Market.Web.Server;

--  `market-collection-terminal` (`gpr/market_collection_terminal.gpr`):
--  the local browser terminal for stored history, collection jobs and
--  synchronization plans, served by `Market.Web.Server.History.Collection`.
--  See `docs/collection-terminal.md` and `docs/synchronization-terminal.md`.
--
--  Usage: `market-collection-terminal --db PATH --token-file PATH
--  --collection-token-file PATH [--socket PATH] [--port PORT]
--  [--calendar PATH] [--batch-seconds 1..3600] [--batch-attempts 10..640]`.
--  Paths are absolute and each option appears at most once. Defaults: the
--  socket `Market.Data_Access.Default_Socket`, port 8080 on 127.0.0.1, and
--  batch budgets of 3,600 seconds and 640 attempts. Without `--calendar`,
--  synchronization planning is unavailable. A budget of 0 or with more
--  than five digits is an invalid argument; other budgets outside their
--  ranges fail at startup. Runs until SIGINT or SIGTERM.
--
--  Exit status: 0 after a clean stop; 1 startup or service failure;
--  2 invalid arguments.
procedure Market_Collection_Terminal is
   Name : constant String := "market-collection-terminal";
   type Option is (Database, History_Token, Collection_Token, Socket, HTTP_Port, Calendar, Seconds, Attempts);
   Paths : array (Option) of Unbounded_String;
   Seen : array (Option) of Boolean := (others => False);
   Port : Listening_Port := Default_Port;
   Batch_Seconds : Positive := 3_600;
   Batch_Attempts : Positive := 640;
   Invalid_Arguments : exception;

   function Key (Flag : String) return Option is
   begin
      if Flag = "--db" then return Database;
      elsif Flag = "--token-file" then return History_Token;
      elsif Flag = "--collection-token-file" then return Collection_Token;
      elsif Flag = "--socket" then return Socket;
      elsif Flag = "--port" then return HTTP_Port;
      elsif Flag = "--calendar" then return Calendar;
      elsif Flag = "--batch-seconds" then return Seconds;
      elsif Flag = "--batch-attempts" then return Attempts;
      else raise Invalid_Arguments;
      end if;
   end Key;
begin
   if Argument_Count = 1 and then Argument (1) = "--help" then
      Put_Line ("Usage: " & Name & " --db ABSOLUTE_PATH --token-file ABSOLUTE_PATH " &
                "--collection-token-file ABSOLUTE_PATH [--socket ABSOLUTE_PATH] [--port PORT] [--calendar ABSOLUTE_PATH] " &
                "[--batch-seconds 1..3600] [--batch-attempts 10..640]");
      return;
   elsif Argument_Count not in 6 | 8 | 10 | 12 | 14 | 16 then
      raise Invalid_Arguments;
   end if;
   Paths (Socket) := To_Unbounded_String (Market.Data_Access.Default_Socket);
   for Pair in 1 .. Argument_Count / 2 loop
      declare
         Item : constant Option := Key (Argument (2 * Pair - 1));
         Value : constant String := Argument (2 * Pair);
      begin
         if Seen (Item) then
            raise Invalid_Arguments;
         end if;
         Seen (Item) := True;
         if Item in HTTP_Port | Seconds | Attempts then
            if Value'Length not in 1 .. 5 or else (for some C of Value => C not in '0' .. '9') then
               raise Invalid_Arguments;
            end if;
            case Item is
               when HTTP_Port => Port := Listening_Port'Value (Value);
               when Seconds => Batch_Seconds := Positive'Value (Value);
               when Attempts => Batch_Attempts := Positive'Value (Value);
               when others => raise Program_Error;
            end case;
         else
            if Value = "" or else Value (Value'First) /= '/' then
               raise Invalid_Arguments;
            end if;
            Paths (Item) := To_Unbounded_String (Value);
         end if;
      exception
         when Constraint_Error => raise Invalid_Arguments;
      end;
   end loop;
   if not (Seen (Database) and Seen (History_Token) and Seen (Collection_Token)) then
      raise Invalid_Arguments;
   end if;
   History.Collection.Run (To_String (Paths (Database)), To_String (Paths (History_Token)),
                           To_String (Paths (Collection_Token)), To_String (Paths (Socket)), Port,
                           To_String (Paths (Calendar)), Batch_Seconds, Batch_Attempts);
   Put_Line (Name & ": stopped");
exception
   when Invalid_Arguments =>
      Put_Line (Standard_Error, Name & ": invalid arguments (see --help)");
      Set_Exit_Status (2);
   when Startup_Failure =>
      Put_Line (Standard_Error, Name & ": startup failed (configuration, database, or listener)");
      Set_Exit_Status (Failure);
   when others =>
      Put_Line (Standard_Error, Name & ": unexpected service failure");
      Set_Exit_Status (Failure);
end Market_Collection_Terminal;