--  SPDX-License-Identifier: Apache-2.0

with Market.Replay;
with Market.Storage;
with Research_Config;
with Sparrow.Json.Builders;

private package Market.Web.Server.Research_Json is
   --  JSON fragments that the daily and minute research documents share.

   --  Removes the surrounding blanks of a numeric image.
   --  @param Text Text to trim.
   --  @return Text without leading and trailing blanks.
   function Trim (Text : String) return String;

   --  Writes a string member.
   --  @param Json Builder inside an object.
   --  @param Name Member name.
   --  @param Value ASCII text.
   procedure Text (Json : in out Sparrow.Json.Builders.Builder; Name : Sparrow.UTF8_String; Value : String);

   --  Writes an integer member.
   --  @param Json Builder inside an object.
   --  @param Name Member name.
   --  @param Value Number to write.
   procedure Count (Json : in out Sparrow.Json.Builders.Builder; Name : Sparrow.UTF8_String; Value : Natural);

   --  Writes a complete series identity as an object of seven members.
   --  @param Json Builder positioned where a value is expected.
   --  @param Value Series identity.
   procedure Write_Key (Json : in out Sparrow.Json.Builders.Builder; Value : Storage.Series);

   --  Writes the `strategy` member of a settings object.
   --  @param Json Builder inside an object.
   --  @param Choice Strategy and parameters.
   procedure Write_Strategy (Json : in out Sparrow.Json.Builders.Builder; Choice : Research_Config.Rule);

   --  Writes the `series` member: ascending one-based IDs of the approved
   --  keys that are selected.
   --  @param Json Builder inside an object.
   --  @param Approved Startup keys.
   --  @param Selected Selected keys.
   procedure Write_Selection
     (Json : in out Sparrow.Json.Builders.Builder; Approved, Selected : Market.Replay.Series_List);
end Market.Web.Server.Research_Json;
