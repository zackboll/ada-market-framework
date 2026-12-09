--  SPDX-License-Identifier: Apache-2.0

with Sparrow.Http;
with Sparrow.Http.Responses;

private package Market.Web.API is
   procedure Health (Response : in out Sparrow.Http.Responses.Response);
   procedure Demo_Bars (Query : String; Response : in out Sparrow.Http.Responses.Response);
   procedure Error_Response
     (Response : in out Sparrow.Http.Responses.Response;
      Status : Sparrow.Http.Status_Code;
      Code, Message : Sparrow.UTF8_String);
end Market.Web.API;