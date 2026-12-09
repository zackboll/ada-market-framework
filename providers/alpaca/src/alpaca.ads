--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Indefinite_Vectors;

package Alpaca is
   Endpoint : constant String := "https://data.alpaca.markets/v2/stocks/bars";
   Error : exception;
   --  Messages attached to Error are safe to show (no untrusted payloads).
   procedure Require (Condition : Boolean; Message : String);
   function Image (Value : Natural) return String;

   package Strings is new Ada.Containers.Indefinite_Vectors (Positive, String);
end Alpaca;