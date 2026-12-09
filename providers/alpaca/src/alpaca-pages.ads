--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Strings.Unbounded;
with Alpaca.Requests;
with Market.Fixtures;

package Alpaca.Pages is
   use Ada.Strings.Unbounded;
   use type Market.Fixtures.Bar_Vectors.Vector;
   package Symbol_Bars is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Market.Fixtures.Bar_Vectors.Vector);

   procedure Decode
     (Body_Text : String; Config : Requests.Request; Rows : in out Symbol_Bars.Map;
      Total : in out Natural; Next_Token : out Unbounded_String; Has_Currency : out Boolean);
end Alpaca.Pages;