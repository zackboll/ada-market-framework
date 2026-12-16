--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Indefinite_Vectors;

package Alpaca is
   --  Alpaca historical stock-bar provider (`market_alpaca_provider.gpr`):
   --  request files (`Alpaca.Requests`), the collector that pages through
   --  `Endpoint` with an injected transport and clock (`Alpaca.Collector`),
   --  the response decoder (`Alpaca.Pages`) and the writer of private
   --  `run-*` archives (`Alpaca.Datasets`). Only the HTTPS transport
   --  (`Alpaca.HTTPS`, `market_alpaca_http.gpr`) uses the network; the rest
   --  works offline with test doubles. Daily and one-minute raw SIP USD
   --  bars in ascending order are supported, with an explicit mapping date.
   --
   --  This is an internal engineering interface of `market-alpaca`,
   --  `market-sync`, the Alpaca storage importer and the local market-data
   --  service, not a supported library API. Guides:
   --  `docs/https-transport.md` (transport and credentials),
   --  `docs/storage.md` (archive import), `docs/intraday-market-data.md`
   --  (minute labels and completion) and
   --  `docs/incremental-collection.md` (sync).
   --
   --  The comments describe what this code accepts, rejects and writes.
   --  That behavior is qualified offline only, with synthetic responses,
   --  test transports and loopback HTTPS peers; it does not establish how
   --  the live Alpaca service responds (its fields, pagination, limits or
   --  data). The response format accepted here is the provider contract
   --  this code assumes.

   --  The only provider endpoint: Alpaca's historical stock bars, API v2.
   Endpoint : constant String := "https://data.alpaca.markets/v2/stocks/bars";
   --  Raised by the provider packages for every rejected request file,
   --  response, budget, file operation or transport outcome. Its message is
   --  short, fixed text, sometimes with a field name or an HTTP status.
   Error : exception;
   --  Messages attached to Error are safe to show (no untrusted payloads).
   --  Raises `Error` with Message unless Condition holds.
   --  @param Condition Requirement to check.
   --  @param Message Fixed text without request, response or credential
   --  data.
   --  @exception Error Condition is false.
   procedure Require (Condition : Boolean; Message : String);
   --  Decimal digits of Value, without the leading space of `'Image`.
   --  @param Value Number to format.
   --  @return The digits, for example `42`.
   function Image (Value : Natural) return String;

   --  Lists of strings, such as request symbols and missing symbols.
   package Strings is new Ada.Containers.Indefinite_Vectors (Positive, String);
end Alpaca;