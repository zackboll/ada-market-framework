--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Fixed;
with Ada.Text_IO;
with Market.Fixtures;
with Market.Web.Chart_Data;
with Market.Web.Demo;
with Market.Web.Queries; use Market.Web.Queries;

package body Market.Web.API is
   use Sparrow.Http;
   use Sparrow.Http.Responses;
   use Ada.Strings.Fixed;

   Max_Rows : constant := 3;
   subtype Timestamp is String (1 .. 20);
   type Filter is record
      Start_At, End_At : Timestamp;
      Limit : Positive;
   end record;

   function Parse (Query, Expected_Symbol : String; Max_Count : Positive; Accept_Limit : Boolean) return Filter is
      type Field is (Symbol, Start_At, End_At, Limit);
      Seen : array (Field) of Boolean := (others => False);
      Result : Filter;

      procedure Read_Field (Name, Value : String) is
         Key : Field;
      begin
         if Name = "symbol" then
            Key := Symbol;
         elsif Name = "start" then
            Key := Start_At;
         elsif Name = "end" then
            Key := End_At;
         elsif Accept_Limit and then Name = "limit" then
            Key := Limit;
         else
            raise Invalid_Query;
         end if;
         if Seen (Key) then
            raise Invalid_Query;
         end if;
         Seen (Key) := True;
         case Key is
            when Symbol =>
               Bars.Validate_Symbol (Value);
               if Value /= Expected_Symbol then
                  raise Invalid_Query;
               end if;
            when Limit => Result.Limit := Limit_Value (Value, Max_Count);
            when Start_At | End_At =>
               Bars.Validate_Timestamp (Value);
               if Key = Start_At then
                  Result.Start_At := Value;
               else
                  Result.End_At := Value;
               end if;
         end case;
      end Read_Field;

   begin
      Result.Limit := Max_Count;
      Read (Query, Read_Field'Access);
      if not (Seen (Symbol) and then Seen (Start_At) and then Seen (End_At))
        or else Result.Start_At > Result.End_At
      then
         raise Invalid_Query;
      end if;
      return Result;
   exception
      when Bars.Invalid_Bar => raise Invalid_Query;
   end Parse;

   function Price_Image (Value : Bars.Price) return Sparrow.UTF8_String is
      package IO is new Ada.Text_IO.Decimal_IO (Bars.Price);
      Buffer : String (1 .. 40);
   begin
      IO.Put (Buffer, Value, Aft => 8, Exp => 0);
      return Sparrow.UTF8_String (Trim (Buffer, Ada.Strings.Both));
   end Price_Image;

   function Volume_Image (Value : Bars.Volume) return Sparrow.UTF8_String is
      package IO is new Ada.Text_IO.Decimal_IO (Bars.Volume);
      Buffer : String (1 .. 40);
   begin
      IO.Put (Buffer, Value, Aft => 8, Exp => 0);
      return Sparrow.UTF8_String (Trim (Buffer, Ada.Strings.Both));
   end Volume_Image;

   procedure Write_Bar (Json : in out Sparrow.Json.Builders.Builder; Item : Bars.Bar) is
   begin
      Json.Begin_Object;
      Json.Member ("timestamp", Sparrow.UTF8_String (Bars.Timestamp (Item)));
      Json.Member ("open", Price_Image (Bars.Open_Price (Item)));
      Json.Member ("high", Price_Image (Bars.High_Price (Item)));
      Json.Member ("low", Price_Image (Bars.Low_Price (Item)));
      Json.Member ("close", Price_Image (Bars.Close_Price (Item)));
      Json.Member ("volume", Volume_Image (Bars.Trade_Volume (Item)));
      Json.End_Object;
   end Write_Bar;

   procedure Finish (Json : Sparrow.Json.Builders.Builder) is
   begin
      if not Json.Complete then
         raise Program_Error with "incomplete web response";
      end if;
   end Finish;

   procedure Health (Response : in out Responses.Response) is
      Json : Sparrow.Json.Builders.Builder (Response.Content'Access);
   begin
      Begin_Content (Response, OK, Application_Json);
      Json.Begin_Object;
      Json.Member ("status", "ok");
      Json.Member ("service", "ada-market-framework");
      Json.Member ("api_version", Long_Long_Integer'(1));
      Json.End_Object;
      Finish (Json);
   end Health;

   procedure Error_Response
     (Response : in out Responses.Response; Status : Status_Code;
      Code, Message : Sparrow.UTF8_String)
   is
      Json : Sparrow.Json.Builders.Builder (Response.Content'Access);
   begin
      --  A late error can replace a partially serialized success response.
      --  Sparrow appends Content-Type; clear the headers as well as the body.
      Clear (Response);
      Begin_Content (Response, Status, Application_Json);
      Json.Begin_Object;
      Json.Key ("error");
      Json.Begin_Object;
      Json.Member ("code", Code);
      Json.Member ("message", Message);
      Json.End_Object;
      Json.End_Object;
      Finish (Json);
   end Error_Response;

   procedure Serve_Bars (Query : String; Response : in out Responses.Response; Chart : Boolean) is
      Symbol : constant String := (if Chart then Chart_Data.Symbol else Demo.Symbol);
   begin
      declare
         Range_Filter : constant Filter := Parse
           (Query, Symbol, (if Chart then Chart_Data.Max_Rows else Max_Rows), Chart);
         Rows : constant Market.Fixtures.Bar_Vectors.Vector := (if Chart then Chart_Data.Rows else Demo.Rows);
         Count : Natural := 0;
         Previous : Timestamp := (others => ' ');
         Json : Sparrow.Json.Builders.Builder (Response.Content'Access);
      begin
         Begin_Content (Response, OK, Application_Json);
         Json.Begin_Object;
         Json.Member ("schema_version", Long_Long_Integer'(1));
         Json.Key ("series");
         Json.Begin_Object;
         Json.Member ("provider", "synthetic");
         Json.Member ("symbol", Sparrow.UTF8_String (Symbol));
         Json.Member ("feed", "synthetic");
         Json.Member ("adjustment", "raw");
         Json.Member ("timeframe", "1Day");
         Json.Member ("currency", "USD");
         Json.End_Object;
         Json.Key ("bars");
         Json.Begin_Array;
         for Item of Rows loop
            declare
               Stamp : constant Timestamp := Bars.Timestamp (Item);
            begin
               if Stamp <= Previous then
                  raise Program_Error with "unordered web fixture";
               end if;
               Previous := Stamp;
               if Stamp >= Range_Filter.Start_At and then Stamp <= Range_Filter.End_At then
                  if Count = Range_Filter.Limit then
                     Error_Response (Response, Bad_Request, "result_limit", "Choose a narrower range.");
                     return;
                  end if;
                  Count := Count + 1;
                  Write_Bar (Json, Item);
               end if;
            end;
         end loop;
         Json.End_Array;
         Json.End_Object;
         Finish (Json);
      end;
   exception
      when Invalid_Query =>
         Error_Response (Response, Bad_Request, "invalid_query", (if Chart then
           "Supply SYNTHD, start and end in UTC, and optionally a valid limit."
           else "Supply one supported symbol, start, and end in UTC."));
   end Serve_Bars;

   procedure Demo_Bars (Query : String; Response : in out Responses.Response) is
   begin
      Serve_Bars (Query, Response, Chart => False);
   end Demo_Bars;

   procedure Chart_Bars (Query : String; Response : in out Responses.Response) is
   begin
      Serve_Bars (Query, Response, Chart => True);
   end Chart_Bars;
end Market.Web.API;