--  SPDX-License-Identifier: Apache-2.0

--  WEB-001 extension over the already parsed Sparrow HTTP 1.0.0 request.
--  Upstream Header/Has_Header cannot distinguish one value from duplicates.
package Sparrow.Http.Requests.Market_Local is
   function Header_Count (This : Request; Name : String) return Natural;
   function Has_Query_Delimiter (This : Request) return Boolean;
end Sparrow.Http.Requests.Market_Local;