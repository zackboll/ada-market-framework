--  SPDX-License-Identifier: Apache-2.0

package body Alpaca.HTTPS_Destination is
   function URL (Query : String) return String is (Endpoint & "?" & Query);
   function Trust_File return String is (""); --  libcurl's system trust store
end Alpaca.HTTPS_Destination;