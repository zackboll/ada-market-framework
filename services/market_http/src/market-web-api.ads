--  SPDX-License-Identifier: Apache-2.0

with Market.Bars;
with Sparrow.Http;
with Sparrow.Http.Responses;
with Sparrow.Json.Builders;

private package Market.Web.API is
   --  JSON responses of the health and synthetic data routes, and the bar
   --  and error writers shared with the history, collection and research
   --  compositions. Each procedure writes a complete response into the
   --  library-owned Response; nothing is retained between requests.

   --  Largest successful `/api/v1/demo/chart-bars` body, in bytes.
   Max_Chart_Content : constant := 65_536;

   --  Writes `200 {"status":"ok","service":"ada-market-framework",
   --  "api_version":1}`.
   --  @param Response Response to fill.
   procedure Health (Response : in out Sparrow.Http.Responses.Response);

   --  Serves `/api/v1/demo/bars` from the four `Market.Web.Demo` bars.
   --  The query must name `symbol` (`SYNTHA`), `start` and `end`, each
   --  once; the range is inclusive, and more than three matching bars
   --  is `400 result_limit`. Other problems are `400 invalid_query`.
   --  @param Query Raw query string.
   --  @param Response Response to fill.
   procedure Demo_Bars (Query : String; Response : in out Sparrow.Http.Responses.Response);

   --  Serves `/api/v1/demo/chart-bars` from the `Market.Web.Chart_Data`
   --  bars, like `Demo_Bars` but for `SYNTHD` and with an optional `limit`
   --  (1 to 252, the default); more than `limit` matching bars is
   --  `400 result_limit`.
   --  @param Query Raw query string.
   --  @param Response Response to fill.
   procedure Chart_Bars (Query : String; Response : in out Sparrow.Http.Responses.Response);

   --  Writes one bar as a JSON object with `timestamp` and the decimal
   --  strings `open`, `high`, `low`, `close` and `volume` (8 places).
   --  @param Json Builder positioned where a value is expected.
   --  @param Item Bar to write.
   procedure Write_Bar (Json : in out Sparrow.Json.Builders.Builder; Item : Bars.Bar);

   --  Checks that a response document is complete.
   --  @param Json Builder of the response body.
   --  @exception Program_Error The document is incomplete; the server turns
   --    this into `500 internal_error`.
   procedure Finish (Json : Sparrow.Json.Builders.Builder);

   --  Replaces whatever the response holds, headers included, with
   --  `{"error":{"code":Code,"message":Message}}` and Status. Code and
   --  Message must be fixed, non-sensitive text.
   --  @param Response Response to fill.
   --  @param Status HTTP status.
   --  @param Code Stable machine-readable error code.
   --  @param Message Short human-readable text.
   procedure Error_Response
     (Response : in out Sparrow.Http.Responses.Response;
      Status : Sparrow.Http.Status_Code;
      Code, Message : Sparrow.UTF8_String);
end Market.Web.API;