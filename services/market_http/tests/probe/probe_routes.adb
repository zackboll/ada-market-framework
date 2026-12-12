--  SPDX-License-Identifier: Apache-2.0

with Sparrow.Json.Builders;

package body Probe_Routes is
   use Sparrow.Http;

   procedure Show (Req : Requests.Request; Res : in out Responses.Response) is
   begin
      if Requests.Path (Req) = "/" then
         Responses.Send (Res, OK, "<!doctype html><title>Probe</title>", Text_Html);
      elsif Requests.Path (Req) = "/probe-asset-bound" then
         --  Exercise the terminal's selected whole-response ceiling without npm.
         Responses.Send_Bytes (Res, OK, (1 .. 393_215 => 'x') & "!", "text/plain");
      elsif Requests.Path (Req) = "/probe-body" then
         Responses.Send_Bytes (Res, OK, Requests.Content (Req), "text/plain");
      else
         Responses.Begin_Content (Res, OK, Application_Json);
         declare
            J : Sparrow.Json.Builders.Builder (Res.Content'Access);
         begin
            J.Begin_Object;
            J.Member ("host", Sparrow.UTF8_String (Requests.Header (Req, "Host")));
            J.Member ("origin", Sparrow.UTF8_String (Requests.Header (Req, "Origin")));
            J.Member ("q", Sparrow.UTF8_String (Requests.Query_Value (Req, "q")));
            J.End_Object;
         end;
      end if;
   end Show;
end Probe_Routes;