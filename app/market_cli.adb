--  SPDX-License-Identifier: Apache-2.0
with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Strings;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Bars;
with Market.Fixtures;

--  `market` (`gpr/market_cli.gpr`): offline inspection of a bar CSV
--  dataset.
--
--  Usage: `market inspect FILE.csv`, `market --help` or `market --version`.
--  `inspect` validates the file with `Market.Fixtures.Inspect` and prints
--  `key=value` lines: bars, symbols, first and last timestamps, source,
--  feed and adjustment. Makes no network requests.
--
--  Exit status: 0 success; 1 invalid or unreadable dataset (the validation
--  message, or a generic line so that no other exception details reach
--  shared logs); 2 invalid arguments (prints the usage).
procedure Market_CLI is
   use Ada.Command_Line;
   use Ada.Strings.Unbounded;
   use Ada.Text_IO;

   procedure Usage is
   begin
      Put_Line ("Ada Market Framework 0.1.0-dev");
      Put_Line ("Usage: market inspect FILE.csv");
      Put_Line ("       market --help | --version");
      Put_Line ("Offline bootstrap: validates bars; makes no network requests.");
   end Usage;

   function Image (Value : Natural) return String is
     (Ada.Strings.Fixed.Trim (Value'Image, Ada.Strings.Both));
begin
   if Argument_Count = 1 and then Argument (1) = "--help" then
      Usage;
   elsif Argument_Count = 1 and then Argument (1) = "--version" then
      Put_Line ("0.1.0-dev");
   elsif Argument_Count = 2 and then Argument (1) = "inspect" then
      declare
         Result : constant Market.Fixtures.Summary :=
           Market.Fixtures.Inspect (Argument (2));
      begin
         Put_Line ("bars=" & Image (Result.Count));
         Put_Line ("symbols=" & Image (Result.Symbol_Count));
         Put_Line ("first_timestamp=" & To_String (Result.First_Timestamp));
         Put_Line ("last_timestamp=" & To_String (Result.Last_Timestamp));
         Put_Line ("source=" & Market.Bars.Image (Result.Source));
         Put_Line ("feed=" & Market.Bars.Image (Result.Feed));
         Put_Line ("adjustment=" & Market.Bars.Image (Result.Adjustment));
      end;
   else
      Usage;
      Set_Exit_Status (2);
   end if;
exception
   when Error : Market.Fixtures.Invalid_Fixture =>
      Put_Line (Standard_Error, "Invalid dataset: " &
                Ada.Exceptions.Exception_Message (Error));
      Set_Exit_Status (Failure);
   when others =>
      --  Do not dump arbitrary exception context into shareable CLI logs.
      Put_Line (Standard_Error, "Unable to inspect dataset.");
      Set_Exit_Status (Failure);
end Market_CLI;
