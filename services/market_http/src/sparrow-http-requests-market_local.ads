--  SPDX-License-Identifier: Apache-2.0

--  WEB-001 extension over the already parsed Sparrow HTTP 1.0.0 request.
--  Upstream Header/Has_Header cannot distinguish one value from duplicates.
--  It reads the private parse state of `Sparrow.Http.Requests.Request`,
--  so requalify it whenever the Sparrow dependency changes.
package Sparrow.Http.Requests.Market_Local is

   --  Counts the header fields named Name, ignoring ASCII case, so a
   --  duplicate `Host`, `Origin` or `Authorization` can be rejected.
   --  @param This Parsed request.
   --  @param Name Header field name.
   --  @return The number of matching fields; 0 if the request head was not
   --    completely parsed.
   function Header_Count (This : Request; Name : String) return Natural;

   --  Reports whether the request target contained `?`, even with an empty
   --  query, which `Query` alone cannot show.
   --  @param This Parsed request.
   --  @return True if the target had a query delimiter; False if the
   --    request head was not completely parsed.
   function Has_Query_Delimiter (This : Request) return Boolean;
end Sparrow.Http.Requests.Market_Local;