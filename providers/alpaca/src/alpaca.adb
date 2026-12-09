--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Fixed;

package body Alpaca is
   procedure Require (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         raise Error with Message;
      end if;
   end Require;

   function Image (Value : Natural) return String is
     (Ada.Strings.Fixed.Trim (Value'Image, Ada.Strings.Both));
end Alpaca;