--  SPDX-License-Identifier: Apache-2.0
--  Replaces only the production destination body in https_tests.gpr.

with Ada.Command_Line; use Ada.Command_Line;

package body Alpaca.HTTPS_Destination is
   function URL (Query : String) return String is
      Port : constant Positive := Positive'Value (Argument (1));
      Host : constant String :=
        (if Argument (2) = "dns" then "probe-dns.invalid"
         elsif Argument (2) = "nxdomain" then "probe-nxdomain.invalid"
         else "localhost");
   begin
      return "https://" & Host & ":" & Image (Port) & "/v2/stocks/bars?" & Query;
   end URL;

   function Trust_File return String is (if Argument (3) = "-" then "" else Argument (3));
end Alpaca.HTTPS_Destination;