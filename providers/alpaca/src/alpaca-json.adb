--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Indefinite_Ordered_Sets;
with Sparrow;

package body Alpaca.JSON is
   use type J.Kind;
   use type Node;
   package Key_Sets is new Ada.Containers.Indefinite_Ordered_Sets (String);

   procedure Parse (Doc : in out Document; Text : String) is
      Valid : Boolean;

      procedure Check (Item : Node) is
         Child : Node := First (Doc, Item);
         Seen : Key_Sets.Set;
         Is_Object : constant Boolean := Kind (Doc, Item) = J.Object_Kind;
      begin
         while Child /= J.No_Node loop
            if Is_Object then
               declare
                  Position : Key_Sets.Cursor;
                  Inserted : Boolean;
               begin
                  Seen.Insert (Name (Doc, Child), Position, Inserted);
                  Require (Inserted, "duplicate JSON object key");
               end;
            end if;
            Check (Child);
            Child := Next (Doc, Child);
         end loop;
      end Check;
   begin
      J.Parse (Doc.Data, Text, Valid, (Allow_Nul => True));
      Require (Valid, "invalid JSON document");
      Check (J.Root);
   end Parse;

   function Kind (Doc : Document; Item : Node) return J.Kind is
     (J.Kind_Of (Doc.Data, Item));
   function Size (Doc : Document; Item : Node) return Natural is
     (J.Child_Count (Doc.Data, Item));
   function First (Doc : Document; Item : Node) return Node is
     (J.First_Child (Doc.Data, Item));
   function Next (Doc : Document; Item : Node) return Node is
     (J.Next_Sibling (Doc.Data, Item));
   function Name (Doc : Document; Item : Node) return String is
     (String (J.Name (Doc.Data, Item)));
   function Field (Doc : Document; Item : Node; Key : String) return Node is
     (J.Member (Doc.Data, Item, Sparrow.UTF8_String (Key)));

   function Text (Doc : Document; Item : Node) return String is
   begin
      Require (Kind (Doc, Item) = J.String_Kind, "expected a JSON string");
      return String (J.Value (Doc.Data, Item));
   end Text;

   function Number (Doc : Document; Item : Node) return String is
   begin
      Require (Kind (Doc, Item) = J.Number_Kind, "expected a JSON number");
      return String (J.Value (Doc.Data, Item));
   end Number;

   function Integer_64 (Doc : Document; Item : Node) return Long_Long_Integer is
      Value : Long_Long_Integer;
      Valid : Boolean;
   begin
      J.Get_Integer (Doc.Data, Item, Value, Valid);
      Require (Valid, "expected a signed 64-bit JSON integer");
      return Value;
   end Integer_64;
end Alpaca.JSON;