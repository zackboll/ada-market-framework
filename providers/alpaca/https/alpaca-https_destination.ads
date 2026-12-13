--  SPDX-License-Identifier: Apache-2.0

private package Alpaca.HTTPS_Destination is
   --  Where `Alpaca.HTTPS` sends requests and which certificates it trusts.
   --  The production body uses `Alpaca.Endpoint` and libcurl's system trust
   --  store. Test projects replace only this body (for example
   --  `providers/alpaca/tests/https`) to direct the unchanged transport at
   --  loopback TLS peers with a disposable certificate authority, so the
   --  production destination and trust store are not exercised offline.

   --  Builds the request URL.
   --  @param Query Encoded query string, already checked by the caller.
   --  @return The request URL: `Alpaca.Endpoint`, `?` and Query.
   function URL (Query : String) return String;

   --  Names the certificate authorities to trust.
   --  @return A CA certificate file for libcurl (`CURLOPT_CAINFO`), or an
   --    empty string for libcurl's default trust store, which the
   --    production body always returns.
   function Trust_File return String;
end Alpaca.HTTPS_Destination;