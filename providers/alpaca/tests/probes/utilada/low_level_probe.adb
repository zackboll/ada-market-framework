--  SPDX-License-Identifier: Apache-2.0
--  Expected compile failure: the natural consumer cannot name the bindings.

with Util.Http.Clients.Curl;

procedure Low_Level_Probe is
   package Curl renames Util.Http.Clients.Curl;
   Handle : Curl.CURL := Curl.Curl_Easy_Init;
begin
   Curl.Curl_Easy_Cleanup (Handle);
end Low_Level_Probe;