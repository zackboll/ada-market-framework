--  SPDX-License-Identifier: Apache-2.0

package Market.Data_Access is
   --  Shared side of the local market-data service protocol, version 1
   --  (`market_data_access.gpr`): requests and their JSON (`Protocol`),
   --  length-prefixed frames on a Unix socket (`Wire`), the client exchange
   --  (`Client`) and normalized dataset exports (`Exports`). The service,
   --  which alone holds provider credentials, is a separate project; this
   --  side holds none. Used by `market-data-request`, the service, the
   --  collection terminal and `market-storage import-export`.
   --  `docs/data-access.md` describes the protocol, bounds and trust model.
   --  This is an internal component, not a supported library API.

   --  Socket path that clients use by default.
   Default_Socket : constant String := "/run/marketdata/request.sock";
   --  Largest request payload, in bytes.
   Max_Request : constant := 2_048;
   --  Largest response payload, in bytes: 1 MiB.
   Max_Response : constant := 1_048_576;
   --  Most symbols in one collection request or export.
   Max_Symbols : constant := 10;
   --  Most bars in one collection or export.
   Max_Bars : constant := 3_000;
   --  A frame or message is malformed, too large, or not of version 1.
   Invalid_Message : exception;
end Market.Data_Access;