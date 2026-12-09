--  SPDX-License-Identifier: Apache-2.0

with Sparrow.Http.Requests;
with Sparrow.Http.Responses;

package Probe_Routes is
   procedure Show
     (Req : Sparrow.Http.Requests.Request;
      Res : in out Sparrow.Http.Responses.Response);
end Probe_Routes;