--  SPDX-License-Identifier: Apache-2.0

pragma Ada_2022;

package Market is
   --  Root of the Ada Market Framework namespace. It declares nothing. It is
   --  `Pure`: it has no state and no elaboration code, so units of any
   --  categorization may depend on it.
   --
   --  The `market_framework` library adds the provider-independent core:
   --  `Market.Bars` defines validated OHLCV bars, their exact decimal price
   --  and volume types, their provenance and the canonical CSV row, and
   --  `Market.Fixtures` reads and checks small CSV datasets of such bars. The
   --  core has no network access, writes no files and places no orders.
   --
   --  Other libraries of this repository add children with their own
   --  projects, for example `Market.Indicators` (streaming technical
   --  indicators), `Market.Storage` (the historical storage contract),
   --  `Market.Collection` (session calendars and collection planning) and
   --  `Market.Replay` (deterministic historical replay).

   pragma Pure;
end Market;
