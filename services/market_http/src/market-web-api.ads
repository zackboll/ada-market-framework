--  SPDX-License-Identifier: Apache-2.0

with Market.Bars;
with Sparrow.Http;
with Sparrow.Http.Responses;
with Sparrow.Json.Builders;

private package Market.Web.API is
   Max_Chart_Content : constant := 65_536;
   procedure Health (Response : in out Sparrow.Http.Responses.Response);
   procedure Demo_Bars (Query : String; Response : in out Sparrow.Http.Responses.Response);
   procedure Chart_Bars (Query : String; Response : in out Sparrow.Http.Responses.Response);
   procedure Write_Bar (Json : in out Sparrow.Json.Builders.Builder; Item : Bars.Bar);
   procedure Finish (Json : Sparrow.Json.Builders.Builder);
   procedure Error_Response
     (Response : in out Sparrow.Http.Responses.Response;
      Status : Sparrow.Http.Status_Code;
      Code, Message : Sparrow.UTF8_String);
end Market.Web.API;