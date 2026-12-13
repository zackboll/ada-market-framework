--  SPDX-License-Identifier: Apache-2.0

with Ada.Directories;
with Ada.Unchecked_Deallocation;
with GNAT.SHA256;
with Market.Filesystem.Paths;
with Market.Filesystem.Privacy;
with Sparrow.Json;

package body Market.Collection.Calendars is
   package J renames Sparrow.Json;
   use type J.Kind, J.Node_Count;

   function Decode (Bytes : String; Session_Limit : Positive := Max_Sessions) return Snapshot is
      type Document_Access is access J.Document;
      procedure Free is new Ada.Unchecked_Deallocation (J.Document, Document_Access);
      Doc : Document_Access;
      Sessions : Session_Lists.Vector;
      Valid : Boolean;

      function Field (Item : J.Node_Count; Name : Sparrow.UTF8_String) return J.Node_Count is
        (J.Member (Doc.all, Item, Name));

      function Text (Item : J.Node_Count; Name : Sparrow.UTF8_String) return String is
         Node : constant J.Node_Count := Field (Item, Name);
      begin
         if J.Kind_Of (Doc.all, Node) /= J.String_Kind then
            raise Invalid_Calendar;
         end if;
         return String (J.Value (Doc.all, Node));
      end Text;

      function Read_Calendar return Session_Calendar is
         Version : Long_Long_Integer;
         List, Item : J.Node_Count;
      begin
         --  Exact cardinalities plus lookup of every required member exclude
         --  duplicate or unknown fields, including decoded duplicate names.
         if not Valid or else J.Kind_Of (Doc.all, J.Root) /= J.Object_Kind or else
           J.Child_Count (Doc.all, J.Root) /= 6
         then
            raise Invalid_Calendar;
         end if;
         J.Get_Integer (Doc.all, Field (J.Root, "schema_version"), Version, Valid);
         List := Field (J.Root, "sessions");
         if not Valid or else Version /= 1 or else J.Kind_Of (Doc.all, List) /= J.Array_Kind or else
           J.Child_Count (Doc.all, List) > Session_Limit
         then
            raise Invalid_Calendar;
         end if;
         Item := J.First_Child (Doc.all, List);
         while Item /= J.No_Node loop
            if J.Kind_Of (Doc.all, Item) /= J.Object_Kind or else J.Child_Count (Doc.all, Item) /= 3 then
               raise Invalid_Calendar;
            end if;
            Sessions.Append (Session'(Text (Item, "date"), Text (Item, "label_utc"), Text (Item, "eligible_utc")));
            Item := J.Next_Sibling (Doc.all, Item);
         end loop;
         return Create_Calendar (Text (J.Root, "calendar_id"), Text (J.Root, "timezone"),
                                 Text (J.Root, "from_date"), Text (J.Root, "through_date"), Sessions, Session_Limit);
      end Read_Calendar;
   begin
      if Bytes'Length not in 1 .. Max_Bytes or else Session_Limit > Max_Sessions then
         raise Invalid_Calendar;
      end if;
      Doc := new J.Document (J.Node_Index (7 + 4 * Session_Limit), Bytes'Length);
      J.Parse (Doc.all, Bytes, Valid);
      return Result : Snapshot := (Read_Calendar, GNAT.SHA256.Digest (Bytes)) do
         Result.Calendar.Byte_Digest := Result.SHA256;
         Free (Doc);
      end return;
   exception
      when Invalid_Input | Constraint_Error =>
         Free (Doc);
         raise Invalid_Calendar;
      when others =>
         Free (Doc);
         raise;
   end Decode;

   function Read_Private (Path : String) return Snapshot is
      Buffer : String (1 .. Max_Bytes);
      Last : Natural;
   begin
      if Path'Length = 0 or else Path (Path'First) /= '/' then
         raise Invalid_Calendar;
      end if;
      declare
         Resolved : constant String := Filesystem.Paths.Outside_Git_File (Path);
      begin
         Filesystem.Privacy.Require_Private_Directory (Ada.Directories.Containing_Directory (Resolved));
         Filesystem.Privacy.Read_Private_File (Resolved, Buffer, Last);
      end;
      return Decode (Buffer (1 .. Last));
   exception
      when Filesystem.Unsafe_Path | Filesystem.Unavailable => raise Invalid_Calendar;
   end Read_Private;
end Market.Collection.Calendars;