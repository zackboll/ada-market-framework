--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Bars;
with Research_Report;
with Sparrow.Json.Builders; use Sparrow.Json.Builders;

package body Market.Web.Server.Research_Json is
   use type Storage.Series;

   function Trim (Text : String) return String is (Ada.Strings.Fixed.Trim (Text, Ada.Strings.Both));

   procedure Text (Json : in out Builder; Name : Sparrow.UTF8_String; Value : String) is
   begin
      Json.Member (Name, Sparrow.UTF8_String (Value));
   end Text;

   procedure Count (Json : in out Builder; Name : Sparrow.UTF8_String; Value : Natural) is
   begin
      Json.Member (Name, Long_Long_Integer (Value));
   end Count;

   procedure Write_Key (Json : in out Builder; Value : Storage.Series) is
   begin
      Json.Begin_Object;
      Text (Json, "provider", Market.Bars.Image (Value.Provider));
      Text (Json, "symbol", To_String (Value.Symbol));
      Text (Json, "feed", Market.Bars.Image (Value.Feed));
      Text (Json, "adjustment", Market.Bars.Image (Value.Adjustment));
      Text (Json, "timeframe", To_String (Value.Timeframe));
      Text (Json, "currency", To_String (Value.Currency));
      Text (Json, "asof", To_String (Value.Asof));
      Json.End_Object;
   end Write_Key;

   procedure Write_Strategy (Json : in out Builder; Choice : Research_Config.Rule) is
      procedure Parameter (Name, Value : String) is
      begin
         if Name in "target_shares" | "entry_threshold" | "exit_threshold" then
            Text (Json, Sparrow.UTF8_String (Name), Value);
         else
            Json.Key (Sparrow.UTF8_String (Name));
            Json.Raw_Value (Sparrow.UTF8_String (Value));
         end if;
      end Parameter;
   begin
      Json.Key ("strategy");
      Json.Begin_Object;
      Text (Json, "type", Research_Config.Name (Choice.Kind));
      Json.Key ("parameters");
      Json.Begin_Object;
      Research_Report.Parameters (Choice, Parameter'Access);
      Json.End_Object;
      Json.End_Object;
   end Write_Strategy;

   procedure Write_Selection (Json : in out Builder; Approved, Selected : Market.Replay.Series_List) is
   begin
      Json.Key ("series");
      Json.Begin_Array;
      for ID in Approved'Range loop
         if (for some Value of Selected => Value = Approved (ID)) then
            Json.Value (Long_Long_Integer (ID));
         end if;
      end loop;
      Json.End_Array;
   end Write_Selection;
end Market.Web.Server.Research_Json;
