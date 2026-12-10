--  SPDX-License-Identifier: Apache-2.0
--  Linked only in the independent synthetic loopback composition.

with Ada.Environment_Variables;

package body Alpaca.HTTPS_Destination is
   function URL (Query : String) return String is
      Port : constant Positive := Positive'Value (Ada.Environment_Variables.Value ("TEST_TLS_PORT"));
   begin
      return "https://localhost:" & Image (Port) & "/v2/stocks/bars?" & Query;
   end URL;

   function Trust_File return String is (Ada.Environment_Variables.Value ("TEST_TLS_CA"));
end Alpaca.HTTPS_Destination;