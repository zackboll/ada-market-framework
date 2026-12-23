--  SPDX-License-Identifier: Apache-2.0

separate (Market.Web.Server.History)
package body Minute is

   --  The storage schema accepts any canonical second. A `1Min` row that is
   --  not on a whole minute is a defect of the database, never rounded.
   procedure Check (Stamp : String) is
   begin
      if not Valid_Label (Stamp) then
         raise Invalid_Database with "invalid_minute_label";
      end if;
   end Check;

   function Checked (Stamp : String) return Sparrow.UTF8_String is
   begin
      Check (Stamp);
      return Sparrow.UTF8_String (Stamp);
   end Checked;

   procedure Serve_Availability
     (Reader : Window_Reader'Class; Selection : Filter; Response : in out Responses.Response)
   is
      --  Check sees every offered label in the snapshot of the totals, before
      --  any content is written. The first and last labels alone cannot show
      --  a defect between them, and neither can the number of rows.
      Info : constant Series_Window :=
        Reader.Window (Selection.Key, Selection.Limit, Selection.Position, To_String (Selection.Anchor), Check'Access);
      Json : Builder (Response.Content'Access);

      procedure Extent (First, Last : Sparrow.UTF8_String; Item : Bar_Statistics) is
      begin
         Json.Member (First, Checked (To_String (Item.First_Timestamp)));
         Json.Member (Last, Checked (To_String (Item.Last_Timestamp)));
      end Extent;
   begin
      Begin_Content (Response, OK, Application_Json);
      Json.Begin_Object;
      Json.Member ("schema_version", Long_Long_Integer'(1));
      Json.Key ("series");
      Write_Key (Json, Selection.Key);
      Json.Member ("observation_count", Sparrow.UTF8_String
        (Ada.Strings.Fixed.Trim (Storage.Count'Image (Info.Stored.Rows), Ada.Strings.Left)));
      if Length (Info.Stored.First_Timestamp) = 0 then
         Json.Null_Member ("first_timestamp");
         Json.Null_Member ("last_timestamp");
      else
         Extent ("first_timestamp", "last_timestamp", Info.Stored);
      end if;
      if Length (Info.Selected.First_Timestamp) = 0 then
         Json.Null_Member ("window");
      else
         Json.Key ("window");
         Json.Begin_Object;
         Extent ("start", "end", Info.Selected);
         Json.Member ("observation_count", Long_Long_Integer (Info.Selected.Rows));
         Json.End_Object;
      end if;
      Json.End_Object;
      Finish (Json);
   end Serve_Availability;

   procedure Serve_Bars
     (Reader : Bounded_Reader'Class; Selection : Filter; Response : in out Responses.Response)
   is
      Json : Builder (Response.Content'Access);
      Seen : Natural := 0;
      Previous : String (1 .. 20) := (others => ' ');

      --  Check every row, including the excess one, so that a defective
      --  series is never reported as merely too long.
      procedure Bar_Row (Item : Market.Bars.Bar) is
         Stamp : constant String := String (Checked (Market.Bars.Timestamp (Item)));
      begin
         if Stamp <= Previous then
            raise Invalid_Database with "unordered_minute_label";
         end if;
         Previous := Stamp;
         Seen := Seen + 1;
         if Seen <= Selection.Limit then
            Write_Bar (Json, Item);
         end if;
      end Bar_Row;
   begin
      Begin_Content (Response, OK, Application_Json);
      Json.Begin_Object;
      Json.Member ("schema_version", Long_Long_Integer'(1));
      Json.Key ("series");
      Write_Key (Json, Selection.Key);
      Json.Member ("interval_seconds", Long_Long_Integer'(60));
      Json.Key ("bars");
      Json.Begin_Array;
      Reader.Query (Selection.Key, To_String (Selection.Start_At), To_String (Selection.End_At),
                    Selection.Limit + 1, Bar_Row'Access);
      Json.End_Array;
      if Seen > Selection.Limit then
         Error_Response (Response, Bad_Request, "result_limit", "Choose a narrower historical range.");
         return;
      end if;
      Json.End_Object;
      Finish (Json);
   end Serve_Bars;
end Minute;
