--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Indefinite_Vectors;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Sparrow.Json;

package Market.Data_Access.Protocol is
   package J renames Sparrow.Json;
   package Strings is new Ada.Containers.Indefinite_Vectors (Positive, String);
   type Operation is (Status, Collect, Export, Export_Dataset);
   type Request (Op : Operation := Status) is record
      case Op is
         when Status => null;
         when Collect =>
            Symbols : Strings.Vector;
            First, Last, Asof : Unbounded_String;
         when Export | Export_Dataset =>
            Run_ID : Unbounded_String;
      end case;
   end record;

   function Decode (Text : String) return Request;
   function Encode (Item : Request) return String;
   function Valid_Run_ID (ID : String) return Boolean;
   function Quote (Text : String) return String;
   function Image (Value : Natural) return String;
   procedure Check_Object (Doc : J.Document);
   function Integer_Field (Doc : J.Document; Name : String) return Long_Long_Integer;
end Market.Data_Access.Protocol;