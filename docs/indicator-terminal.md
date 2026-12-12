# Historical technical indicators

Unlock the [historical terminal](historical-terminal.md) or the history side
of the [collection terminal](collection-terminal.md). Select a stored symbol
and a complete `1Day` identity. Nothing here collects data or issues orders.

1. Expand **Technical indicators**. Choose an indicator, enter the parameters,
   and **Add indicator**. Repeat to build the list. To revise an entry choose
   **Edit**, change the fields and choose **Update indicator**. Remove one or
   clear the list to stop calculating those studies on the next apply.
2. **Apply indicators** commits the list and optional **Calculate from** date
   and loads the current database dates if available. Edits invalidate the
   displayed snapshot and cancel pending loads. **Load historical data** and
   automatic loads use the last applied settings, not unfinished edits. Applying
   an empty list with no calculation date restores ordinary bars requests.
3. Use the colored checkboxes to hide/show individual studies without changing
   the calculation. Volume is independent. SMA, EMA and the three band lines
   share the candle scale (including negative lower bands). RSI has a 0–100
   range with 30/70 guides. MACD line, signal and histogram share a zero guide;
   ATR uses a separate scale. Drag pane separators to resize. Re-enabled
   indicator panes can appear at the bottom. Zoom, pan, fit, resizing and
   visibility never load data. Small screens can scroll vertically.
4. Move the crosshair in any pane or use **Previous observation** and **Next
   observation**. The inspector shows the UTC label, complete identity and
   original eight-place OHLCV, then the server's **approximate** strings for
   every configured output (including hidden studies and band standard
   deviation). **Not ready** means no sample yet, not zero. Chart coordinates
   can round or underflow; the inspector does not reconstruct values from pixels.

Defaults: SMA 20, EMA 50, Bollinger 20 × 2, RSI 14, MACD 12/26/9 and ATR 14.
These are visualization examples, not strategy advice. Use up to four distinct
SMA/EMA pairs in any combination and one of each other type (eight total).
Periods are integers 1–4,096, fast below slow. Multipliers are 0.001–100,
at most three fractional places; omit redundant zeroes. See [definitions and
first-ready counts](indicators.md#definitions-and-first-ready-observation).

## What history contributes?

- **Stored availability** describes the full seven-field series when checked.
  **Database query range** is the requested inclusive UTC interval. **Loaded
  UTC extent** describes only observations returned inside it. **Visible range**
  is a client-side view of those rows. No time gaps are filled.
- **Calculation** reports the actual first label (none for no input), full
  stored prefix vs explicit lower bound, preceding count and total processed.
  Blank **Calculate from** replays from the earliest stored label through the
  query end. Observations before the display start warm up the states but are
  not sent as bars. Each output uses only that observation and earlier ones.
  With unchanged inputs and seed, overlapping display intervals agree and
  appending later rows does not revise earlier results.
- More than 1,000 displayed observations: narrow the display dates. More than
  16,384 calculation observations including display: explicitly choose a later
  calculation date **no later than the database Start date** and apply again,
  or choose an earlier end. No silent truncation. Explicit means the selected
  lower bound was used, even if no rows were excluded. A shorter prefix can
  change recursive values and readiness. Earlier backfills can change full-prefix
  results. The prefix is stored history, not proof of complete provider coverage.
- Bars and samples in one [analysis response](historical-api.md#daily-analysis)
  share a SQLite statement snapshot. A later load can see new compatible commits,
  including after import or synchronization. Manual dates are not replaced on
  settlement. A fresh automatic load uses the same applied configuration.
  A retained explicit date may need adjustment on another series.

Settings survive symbol changes in the unlocked page only. Lock, a current
history 401, navigation or reload clears private results, settings and tokens.
Superseded replies, including obsolete 401s, do not own the chart or catalog
controls. No automatic retries. Browser cancellation is not server cancellation.

![Invented daily series with SMA, EMA, Bollinger, volume, RSI, MACD, ATR and aligned inspection](images/web-006-indicators.png)