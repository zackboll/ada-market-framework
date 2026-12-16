--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar;
with Ada.Command_Line; use Ada.Command_Line;
with Ada.Exceptions;
with Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Alpaca;
with Alpaca.Collector;
with Alpaca.HTTPS;
with Alpaca.Requests;

--  `market-alpaca` (`gpr/market_alpaca.gpr`): one Alpaca historical bar
--  collection (daily v1 or minute v2) into a new run directory.
--  See `docs/intraday-market-data.md` for the request profiles.
--
--  Usage: `market-alpaca collect --request REQUEST.json --output-dir
--  DIRECTORY` (the two options in either order). Loads the request, then
--  checks the environment with `Alpaca.HTTPS.Check_Environment` (valid
--  credentials, no `SSLKEYLOGFILE`, no credential text in the request or
--  output path), collects with `Alpaca.Collector.Collect`, prints the run
--  directory and names each requested symbol without bars on standard
--  error.
--
--  Exit status: 0 success; 1 collection failure (`Collection failed:` and
--  a fixed message); 2 invalid arguments.
procedure Market_Alpaca is
   type System_Clock is new Alpaca.Collector.Clock with null record;
   overriding function Monotonic (Timer : System_Clock) return Ada.Real_Time.Time is
     (Ada.Real_Time.Clock);
   overriding function Wall (Timer : System_Clock) return Ada.Calendar.Time is
     (Ada.Calendar.Clock);
   overriding procedure Sleep_Until (Timer : in out System_Clock; Until_Time : Ada.Real_Time.Time) is
   begin
      delay until Until_Time;
   end Sleep_Until;

   procedure Usage (File : File_Type) is
   begin
      Put_Line (File, "Usage: market-alpaca collect --request REQUEST.json --output-dir DIRECTORY");
   end Usage;

   Request_Path, Output_Path : Unbounded_String;
begin
   if Argument_Count = 1 and then Argument (1) = "--help" then
      Usage (Standard_Output);
      return;
   end if;
   if Argument_Count = 5 and then Argument (1) = "collect" then
      if Argument (2) = "--request" and then Argument (4) = "--output-dir" then
         Request_Path := To_Unbounded_String (Argument (3));
         Output_Path := To_Unbounded_String (Argument (5));
      elsif Argument (2) = "--output-dir" and then Argument (4) = "--request" then
         Request_Path := To_Unbounded_String (Argument (5));
         Output_Path := To_Unbounded_String (Argument (3));
      end if;
   end if;
   if Length (Request_Path) = 0 or else Length (Output_Path) = 0 then
      Usage (Standard_Error);
      Set_Exit_Status (2);
      return;
   end if;

   declare
      Config : constant Alpaca.Requests.Request := Alpaca.Requests.Load (To_String (Request_Path));
      Client : Alpaca.HTTPS.Client;
      Timer : System_Clock;
   begin
      Alpaca.HTTPS.Check_Environment (Client, Alpaca.Requests.Provenance (Config), To_String (Output_Path));
      declare
         Run : constant Alpaca.Collector.Completed_Run := Alpaca.Collector.Collect
           (Config, To_String (Output_Path), Client, Timer);
      begin
         Put_Line (To_String (Run.Directory));
         for Missing of Run.Missing loop
            Put_Line (Standard_Error, "Missing requested symbol: " & Missing);
         end loop;
      end;
   end;
exception
   when E : Alpaca.Error =>
      Put_Line (Standard_Error, "Collection failed: " & Ada.Exceptions.Exception_Message (E));
      Set_Exit_Status (Failure);
   when others =>
      Put_Line (Standard_Error, "Collection failed: unexpected local error");
      Set_Exit_Status (Failure);
end Market_Alpaca;