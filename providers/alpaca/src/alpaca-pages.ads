--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Strings.Unbounded;
with Alpaca.Requests;
with Market.Fixtures;

package Alpaca.Pages is
   --  Decoder of one Alpaca stock-bars response page into validated
   --  `Market.Bars.Bar` values (source `Alpaca`, feed `SIP`, adjustment
   --  `Raw`).
   use Ada.Strings.Unbounded;
   use type Market.Fixtures.Bar_Vectors.Vector;
   --  Bars collected so far for each requested symbol, keyed and iterated
   --  in ascending symbol order.
   package Symbol_Bars is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Market.Fixtures.Bar_Vectors.Vector);

   --  Decodes a page and appends its bars. The page is a JSON object with
   --  `bars`, an object that maps requested symbols to arrays of bar
   --  objects, `next_page_token`, a nonempty string or null, and optionally
   --  `currency`, which must be `USD`. Each bar has `t` (an RFC 3339 time
   --  inside the inclusive request window, later than the symbol's previous
   --  bar even across pages; minute labels must be whole UTC minutes),
   --  `o`, `h`, `l`, `c` and `vw` (positive JSON numbers exactly
   --  representable as `Market.Bars.Price`; after applying the decimal
   --  exponent and removing insignificant zeros, at most eight fractional
   --  places are allowed, without rounding), `v` (an
   --  integer volume up to 9,999,999,999) and `n` (a nonnegative trade
   --  count); the OHLC values must pass `Market.Bars.Create`. `vw` and `n`
   --  are checked but not kept. Other members are allowed.
   --  @param Body_Text Response body, at most the request's
   --  `max_response_bytes_per_page` bytes.
   --  @param Config Request that produced the page.
   --  @param Rows Bars so far; it must hold an entry for every requested
   --  symbol, and the page's bars are appended to them.
   --  @param Total Bars in the run so far; increased by the page's bars.
   --  @param Next_Token Continuation token, or empty after the last page.
   --  @param Has_Currency Whether the page reported a currency.
   --  @exception Error The page is too large, not valid JSON, has a
   --  duplicate key, misses a required member, names an unrequested
   --  symbol, holds an invalid bar, or exceeds the run's `max_bars` or the
   --  page's `limit`. Rows and Total may then hold part of the page.
   procedure Decode
     (Body_Text : String; Config : Requests.Request; Rows : in out Symbol_Bars.Map;
      Total : in out Natural; Next_Token : out Unbounded_String; Has_Currency : out Boolean);
end Alpaca.Pages;