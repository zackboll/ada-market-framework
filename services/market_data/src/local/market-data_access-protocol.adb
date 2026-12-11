--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Fixed;
with Sparrow;

package body Market.Data_Access.Protocol is
   use type J.Kind;
   use type J.Node_Count;

   function Image (Value : Natural) return String is
     (Ada.Strings.Fixed.Trim (Value'Image, Ada.Strings.Left));

   function Quote (Text : String) return String is
      Result : Unbounded_String := To_Unbounded_String ("""");
      Hex : constant String := "0123456789abcdef";
   begin
      for Ch of Text loop
         case Ch is
            when '"' | '\' => Append (Result, '\' & Ch);
            when ASCII.LF => Append (Result, "\n");
            when Character'Val (0) .. Character'Val (9) |
              Character'Val (11) .. Character'Val (31) =>
               declare
                  N : constant Natural := Character'Pos (Ch);
               begin
                  Append (Result, "\u00" & Hex (1 + N / 16) & Hex (1 + N mod 16));
               end;
            when others => Append (Result, Ch);
         end case;
      end loop;
      return To_String (Result) & '"';
   end Quote;

   procedure Check_Object (Doc : J.Document) is
      Item, Peer : J.Node_Count;
   begin
      if not J.Is_Valid (Doc) or else J.Kind_Of (Doc, J.Root) /= J.Object_Kind then
         raise Invalid_Message;
      end if;
      Item := J.First_Child (Doc, J.Root);
      while Item /= J.No_Node loop
         Peer := J.Next_Sibling (Doc, Item);
         while Peer /= J.No_Node loop
            if String (J.Name (Doc, Item)) = String (J.Name (Doc, Peer)) then
               raise Invalid_Message;
            end if;
            Peer := J.Next_Sibling (Doc, Peer);
         end loop;
         Item := J.Next_Sibling (Doc, Item);
      end loop;
   end Check_Object;

   function Integer_Field (Doc : J.Document; Name : String) return Long_Long_Integer is
      Item : constant J.Node_Count := J.Member (Doc, J.Root, Sparrow.UTF8_String (Name));
      Value : Long_Long_Integer;
      OK : Boolean;
   begin
      J.Get_Integer (Doc, Item, Value, OK);
      if not OK then
         raise Invalid_Message;
      end if;
      return Value;
   end Integer_Field;

   function Valid_Run_ID (ID : String) return Boolean is
     (ID'Length = 6 and then (for all Ch of ID => Ch in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9'));

   function Decode (Text : String) return Request is
      Doc : J.Document (128, Max_Request);
      OK : Boolean;
      function Field (Name : Sparrow.UTF8_String) return J.Node_Count is
        (J.Member (Doc, J.Root, Name));
      function Value (Item : J.Node_Count; Min, Max : Natural) return String is
         S : constant String := String (J.Value (Doc, Item));
      begin
         if J.Kind_Of (Doc, Item) /= J.String_Kind or else S'Length not in Min .. Max then
            raise Invalid_Message;
         end if;
         return S;
      end Value;
      function Date (Name : Sparrow.UTF8_String) return Unbounded_String is
        (To_Unbounded_String (Value (Field (Name), 10, 10)));
      function Count return Natural is (J.Child_Count (Doc, J.Root));
   begin
      if Text'Length not in 1 .. Max_Request then
         raise Invalid_Message;
      end if;
      J.Parse (Doc, Text, OK);
      Check_Object (Doc);
      if Integer_Field (Doc, "v") /= 1 then
         raise Invalid_Message;
      end if;
      declare
         Op : constant String := Value (Field ("op"), 1, 14);
      begin
         if Op = "status" and then Count = 2 then
            return (Op => Status);
         elsif Op in "export" | "export_dataset" and then Count = 3 then
            declare
               ID : constant String := Value (Field ("run_id"), 6, 6);
            begin
               if not Valid_Run_ID (ID) then
                  raise Invalid_Message;
               end if;
                return (if Op = "export" then (Export, To_Unbounded_String (ID))
                        else (Export_Dataset, To_Unbounded_String (ID)));
            end;
         elsif Op = "collect" and then Count = 6 then
            declare
               List : constant J.Node_Count := Field ("symbols");
               Child : J.Node_Count := J.First_Child (Doc, List);
            begin
               if J.Kind_Of (Doc, List) /= J.Array_Kind or else
                 J.Child_Count (Doc, List) not in 1 .. Max_Symbols
               then
                  raise Invalid_Message;
               end if;
               return Item : Request := (Collect, Strings.Empty_Vector,
                                          Date ("start"), Date ("end"), Date ("asof")) do
                  while Child /= J.No_Node loop
                     Item.Symbols.Append (Value (Child, 1, 32));
                     Child := J.Next_Sibling (Doc, Child);
                  end loop;
               end return;
            end;
         end if;
      end;
      raise Invalid_Message;
   end Decode;

   function Encode (Item : Request) return String is
      Prefix : constant String := "{""v"":1,""op"":";
      List : Unbounded_String;
   begin
      case Item.Op is
         when Status => return Prefix & """status""}";
          when Export | Export_Dataset =>
             return Prefix & Quote (if Item.Op = Export then "export" else "export_dataset") &
               ",""run_id"":" & Quote (To_String (Item.Run_ID)) & "}";
         when Collect =>
            for Symbol of Item.Symbols loop
               if Length (List) > 0 then
                  Append (List, ',');
               end if;
               Append (List, Quote (Symbol));
            end loop;
            return Prefix & """collect"",""symbols"":[" & To_String (List) & "],""start"":" &
              Quote (To_String (Item.First)) & ",""end"":" & Quote (To_String (Item.Last)) &
              ",""asof"":" & Quote (To_String (Item.Asof)) & "}";
      end case;
   end Encode;
end Market.Data_Access.Protocol;