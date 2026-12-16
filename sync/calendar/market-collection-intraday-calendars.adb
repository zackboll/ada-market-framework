--  SPDX-License-Identifier: Apache-2.0

with Ada.Unchecked_Deallocation;
with GNAT.SHA256;
with Sparrow.Json;

package body Market.Collection.Intraday.Calendars is
   package J renames Sparrow.Json;
   use type J.Kind, J.Node_Count;

   function Decode (Bytes : String; Session_Limit, Interval_Limit : Positive) return Schedule is
      type Owner is access J.Document;
      procedure Free is new Ada.Unchecked_Deallocation (J.Document, Owner);
      Doc : Owner;
      Spans : Interval_Lists.Vector;
      Valid : Boolean;
      Version : Long_Long_Integer;
      List, Item, Group, Span : J.Node_Count;
      Previous : Date := (others => ' ');

      function Field (Parent : J.Node_Count; Name : Sparrow.UTF8_String) return J.Node_Count is
        (J.Member (Doc.all, Parent, Name));

      function Text (Parent : J.Node_Count; Name : Sparrow.UTF8_String) return String is
         Node : constant J.Node_Count := Field (Parent, Name);
      begin
         Check (J.Kind_Of (Doc.all, Node) = J.String_Kind);
         return String (J.Value (Doc.all, Node));
      end Text;

      --  Lookup of every mandatory member plus exact cardinality excludes
      --  extra fields and duplicates (including escaped names).
      procedure Object_Size (Node : J.Node_Count; Size : Positive) is
      begin
         Check (J.Kind_Of (Doc.all, Node) = J.Object_Kind and then J.Child_Count (Doc.all, Node) = Size);
      end Object_Size;
   begin
      Check (Bytes'Length in 1 .. Max_Bytes and then Session_Limit <= Max_Sessions
             and then Interval_Limit <= Max_Intervals);
      Doc := new J.Document (J.Node_Index (7 + 3 * Session_Limit + 3 * Interval_Limit), Bytes'Length);
      J.Parse (Doc.all, Bytes, Valid);
      Check (Valid);
      Object_Size (J.Root, 6);
      J.Get_Integer (Doc.all, Field (J.Root, "schema_version"), Version, Valid);
      Check (Valid and then Version = 2);
      List := Field (J.Root, "sessions");
      Check (J.Kind_Of (Doc.all, List) = J.Array_Kind and then J.Child_Count (Doc.all, List) <= Session_Limit);
      Item := J.First_Child (Doc.all, List);
      while Item /= J.No_Node loop
         Object_Size (Item, 2);
         Check (Text (Item, "date") > Previous);
         Previous := Text (Item, "date");
         Group := Field (Item, "intervals");
         Check (J.Kind_Of (Doc.all, Group) = J.Array_Kind and then J.Child_Count (Doc.all, Group) > 0);
         Span := J.First_Child (Doc.all, Group);
         while Span /= J.No_Node loop
            Object_Size (Span, 2);
            Check (Spans.Last_Index < Interval_Limit);
            Spans.Append (Interval'(Previous, Text (Span, "open_utc"), Text (Span, "close_utc")));
            Span := J.Next_Sibling (Doc.all, Span);
         end loop;
         Item := J.Next_Sibling (Doc.all, Item);
      end loop;
      return Result : Schedule := Create (Text (J.Root, "calendar_id"), Text (J.Root, "timezone"),
                                        Text (J.Root, "from_date"), Text (J.Root, "through_date"), Spans) do
         Result.Header.Byte_Digest := GNAT.SHA256.Digest (Bytes);
         Free (Doc);
      end return;
   exception
      when Constraint_Error => Free (Doc); raise Invalid_Input;
      when others => Free (Doc); raise;
   end Decode;
end Market.Collection.Intraday.Calendars;
