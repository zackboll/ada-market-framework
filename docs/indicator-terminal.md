# Historical technical indicators

Unlock the [historical terminal](historical-terminal.md) or the history side
of the [collection terminal](collection-terminal.md). Select a stored symbol
and a complete `1Day` identity, or a `1Min` identity if the operator enabled
[one-minute series](#one-minute-series). Nothing here collects data or issues
orders. The steps below describe daily series; the differences for minutes follow.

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

## One-minute series

The same six indicators, defaults and limits apply to stored `1Min` series in the
historical terminal started with `--minute-history`. The collection terminal does
not offer them.

**What is calculated.** These are continuous indicators over stored observations.
One period is one stored observation, not one elapsed minute. A missing minute
adds nothing: no bar, no interpolated price, no zero. Gaps, midnight, closures and
session boundaries reset nothing, and stored extended-hours observations count
like any other. An SMA (20) shortly after the open can therefore include prices of
the previous evening, and ATR compares the first bar after a gap with the last
close before it. Calculations per session or without extended hours are not
available. A line is drawn from one observation to the next, also across the empty
slot that marks a gap.

**Settings.** The minute list, **Calculate from** and the visibility of studies are
separate from the daily ones, and each returns with its timeframe. **Calculate
from** is a whole UTC minute here, whatever the browser's time zone.

**Applying.** Editing the list or the calculation start leaves the loaded window in
place. **Apply indicators** loads bars and samples together and then replaces the
window, its samples and its settings in one step. If the request fails or is
overtaken, all of them stay, and the paging buttons continue with the settings of
the window shown. With an empty applied list, the ordinary minute request is used.
Editing the query range clears the window but not the applied settings: **Load minute
data** uses the last settings that loaded successfully, never those of a failed
attempt. An empty result counts as success. If there is no range to load yet,
**Apply indicators** says so and applies nothing. In each case your edited list and
calculation start stay in the fields, so you can apply them again.

**Long histories.** Blank **Calculate from** starts at the earliest stored
observation. More than 16,384 observations up to the end of the range are refused;
nothing is shortened for you. **Calculate from requested start** sets the
calculation start to the first label of the range you last asked for and applies
the list. You can also enter an earlier minute to keep some warm-up. A shorter
history delays readiness and can change EMA, RSI, MACD and ATR values.

An explicit start stays where you set it. If you page to a window that begins
before it, the terminal refuses and keeps the current window. Then apply an earlier
or blank start, or choose **Calculate from requested start**. If that fails, or you
choose it again while it is loading, it asks for the same window again. Loading,
applying, paging, editing the range or selecting another series gives that window up.

![Invented one-minute series with six indicators, four gaps and aligned inspection](images/web-008-minute-indicators.png)

![The same invented one-minute series and indicators on a narrow screen](images/web-008-minute-indicators-narrow.png)

## Settings and authorization

Settings survive symbol changes in the unlocked page only. Lock, a current
history 401, navigation or reload clears private results, settings and tokens.
If the server withdraws one-minute history, only the minute settings are cleared.
Superseded replies, including obsolete 401s, do not own the chart or catalog
controls. No automatic retries. Browser cancellation is not server cancellation.

![Invented daily series with SMA, EMA, Bollinger, volume, RSI, MACD, ATR and aligned inspection](images/web-006-indicators.png)