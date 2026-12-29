# Historical one-minute market data

The Alpaca adapter accepts two historical US stock and ETF profiles on
`/v2/stocks/bars`: schema 1 with `1Day`, and schema 2 with `1Min`. Both use
SIP, raw adjustment, USD, ascending order and an explicit `asof` mapping date.
Neither falls back to IEX or advances `asof`. The
[invented one-minute request](https://github.com/zackboll/ada-market-framework/blob/main/examples/alpaca-minute-request.json)
shows the JSON and bounds; its symbols are for synthetic tests, not a live
download. Use `make test-intraday` under Alire to exercise collection, verification,
import and retrieval without credentials or a network connection.

## Labels, completion and availability

A bar labeled `2024-01-02T14:30:00Z` covers `[14:30, 14:31)` UTC: the
first instant is included, the last excluded. Normalization accepts explicit
RFC 3339 offsets and zero-only fractional seconds, checks dates and arithmetic,
and requires whole-minute labels and representable interval ends. Both request
boundaries are **inclusive labels**. The adapter sends normalized UTC boundaries
for minute requests, but retains the exact input JSON in the archive. Daily
requests and exchange-local midnight labels represented in UTC are unchanged.

The collector refuses a minute request before any transport attempt unless its
last inclusive label plus one minute is at or before the injected wall clock at
the start. Verification repeats that check against `started_at` and checks
`started_at <= retrieved_at`. This applies even if the last label was absent
from the response. These are acquisition facts and consistency checks, not a
historical publication clock. Interval end is the earliest modeled completion;
neither interval end nor retrieval proves when a provider first published or
subsequently corrected an observation.

## Sparse data and archive limits

The provider can return fewer rows than its page limit, omit a symbol, or put
its first rows on a later page. The collector follows distinct continuation
tokens to a null token and checks strictly increasing normalized labels per
symbol across pages. Equal labels across different symbols are valid. It
retains qualifying extended-hours rows, does not fill missing minutes, and
does not infer a market closure. The standalone command rejects an all-empty
run; an Ada caller can opt in to publishing a verified empty archive, which
does not create a dataset in storage.

The existing ceilings apply: 100 symbols, 20 pages, 10,000 rows per run,
1 MiB per response, at most three attempts per page, at most ten seconds per
attempt and at most 120 seconds per run. Request spacing, retry hints and the
monotonic deadline apply unchanged. Larger histories need separate bounded
acquisitions. Failed runs do not publish completed archives.

## Exact prices in both profiles

Collection and offline verification interpret JSON `o`, `h`, `l`, `c` and
`vw` as exact positive decimals. After applying the exponent, the value must
be a multiple of `0.00000001` no greater than `9999999999.99999999`.
For example, `0.1234e3`, `123400e-3` and `123.400000000` all mean `123.4`.
The decoder rejects `123.400000001` rather than rounding it. VWAP (`vw`)
is checked but stays in the raw evidence, not the CSV or stored bar.

Changing only a price spelling changes the raw bytes and their SHA-256,
not the normalized CSV. Separate acquisitions retain distinct manifests
and can link to the same observation. A difference of even one unit of
`0.00000001` in OHLC for the same key conflicts and rolls back the import.

## Offline import and retrieval

Use `market-storage import` with the finished run directory. The importer
checks the exact files and hashes and re-decodes the raw pages to compare with
the CSV. Do not treat a matching hash as validation if the raw rows and
normalized values disagree. The v2 parser identity is
`alpaca-stock-bars/2+sparrow_json/1.0.0`; a version, parser, or request profile
mismatch is an error. The CSV row format is unchanged: the verified request,
not the CSV, supplies the timeframe. The stored dataset digest identifies the
exact manifest bytes. Keep the archive for its exact provider evidence.

Select the entire `(provider, symbol, feed, adjustment, timeframe, currency,
asof)` series key and an inclusive range of UTC labels. In an existing SQLite
v1 database, daily and minute rows may share a symbol and label without a
collision. Exact coefficients, idempotent imports and conflict rollback use
the same [storage contract](storage.md). Both local service export operations,
the synchronization terminal, daily replay/backtests, the daily historical
endpoints, and the research CLI remain daily-only. The research terminal can
[simulate stored minutes](research-api.md#minute-mode-v2) when started with a
minute configuration. An operator can opt in to browsing
stored minute series through
[separate read-only routes](historical-api.md#one-minute-history), including
[technical indicators](historical-api.md#one-minute-analysis) that count stored
observations and do not reset at session boundaries.
No installed service permission is expanded. There is no interval aggregation,
streaming or tick collection. For offline completed-bar
delivery use [minute replay](replay.md). Its snapshot copies exact selected
rows, not the timestamp-only coverage scan. A scheduled but missing minute
still advances the clock under `Allow_Missing`; a break never does.
The [offline minute strategy interface](intraday-strategies.md) consumes those
releases directly and stops at validated intentions, not fills.
The optional [minute backtest](intraday-backtest.md) reconciles those targets
against the same admitted raw USD opens without reopening the database.
Use [minute portfolios](intraday-portfolio.md) for cash accounting and
[executable benchmarks](intraday-benchmarks.md) for relative performance.

## Incremental recovery

The direct [v2 synchronization workflow](incremental-collection.md) uses the
same request and archive profile. It requests only gaps in authorized UTC
intervals that have completed plus the configured delay. Missing first,
interior or last rows stay missing after a sparse response. Empty archives
are verified evidence of that response, not evidence of a closed session.
An explicit later sync can retry; no synthetic bars or negative cache are used.

## Ada example

The complete program seeds two invented rows with the same symbol and label,
then retrieves each from a read-only database connection. Run
`alr -n exec -- make test-examples-storage` to build and check it.

```ada
--  SPDX-License-Identifier: Apache-2.0

--  Creates two invented series and queries them in a read-only connection.
--  Usage: example_intraday_storage DATABASE
--  Use a new file in a private directory outside any Git checkout.
--  See docs/intraday-market-data.md. Exit 0 on success; errors propagate.

with Ada.Command_Line;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Bars;
with Market.Fixtures;
with Market.Storage.SQLite;

procedure Example_Intraday_Storage is
   Path : constant String := Ada.Command_Line.Argument (1);
   Label : constant String := "2024-01-02T05:00:00Z";
   DB : Market.Storage.SQLite.Connection;

   function Key (Timeframe : String) return Market.Storage.Series is
     (Provider => Market.Bars.Synthetic, Symbol => To_Unbounded_String ("SYNTHA"),
      Feed => Market.Bars.Synthetic_Feed, Adjustment => Market.Bars.Raw,
      Timeframe => To_Unbounded_String (Timeframe), Currency => To_Unbounded_String ("USD"),
      Asof => To_Unbounded_String ("2024-01-02"));

   procedure Seed (Timeframe : String; Close : Market.Bars.Price) is
      Rows : Market.Fixtures.Bar_Vectors.Vector;
      Metadata : constant Market.Storage.Dataset_Metadata :=
        (Market.Bars.Synthetic, To_Unbounded_String ("invented-" & Timeframe),
         To_Unbounded_String ("example"), To_Unbounded_String ("example"), 1,
         To_Unbounded_String ("2024-01-03T00:00:00Z"), To_Unbounded_String ("2024-01-03T00:00:00Z"),
         1, 1, To_Unbounded_String ("{""invented_timeframe"":""" & Timeframe & """}"));
   begin
      Rows.Append (Market.Bars.Create ("SYNTHA", Label, Close, Close, Close, Close, 10.0,
                                      Market.Bars.Synthetic, Market.Bars.Synthetic_Feed, Market.Bars.Raw));
      declare
         use type Market.Storage.Count;
         Result : constant Market.Storage.Import_Result :=
           DB.Import_Dataset (Metadata, Market.Bars.Synthetic_Feed, Market.Bars.Raw, Timeframe,
                              "USD", "2024-01-02", Rows);
      begin
         pragma Assert (Result.New_Bars = 1);
      end;
   end Seed;

   procedure Show (Item : Market.Bars.Bar) is
   begin
      Ada.Text_IO.Put_Line (Market.Bars.Timestamp (Item) & " close" &
                            Market.Bars.Price'Image (Market.Bars.Close_Price (Item)));
   end Show;
begin
   --  Only the invented demonstration seeds storage directly. For real
   --  collector archives use the offline market-storage import verifier.
   DB.Open (Path, Market.Storage.Initialize);
   Seed ("1Day", 42.12500001);
   Seed ("1Min", 41.31250002);
   DB.Close;
   DB.Open (Path, Market.Storage.Read_Only);
   Ada.Text_IO.Put_Line ("1Day:");
   DB.Query (Key ("1Day"), Label, Label, Show'Access);
   Ada.Text_IO.Put_Line ("1Min:");
   DB.Query (Key ("1Min"), Label, Label, Show'Access);
   DB.Close;
end Example_Intraday_Storage;
```

Expected output:

```text
1Day:
2024-01-02T05:00:00Z close 42.12500001
1Min:
2024-01-02T05:00:00Z close 41.31250002
```
