# Local research REST API v1

Only the `market-backtest-terminal` composition registers these routes. Public
GETs are `/api/v1/health`, `/research`, and `/charts-assets/terminal.css`,
`/charts-assets/terminal.js`, `/charts-assets/notices.txt`. They allow no query.
There are no history, collection, synchronization or synthetic demo routes.
The v1 documents below serve daily series. A server started with a minute
configuration serves the [v2 documents](#minute-mode-v2) on the same paths.

Every route below requires exactly one `Authorization: Bearer <research token>`
and the canonical `Host` for `127.0.0.1:<port>` (port may be omitted on 80).
An Origin, if supplied, must match; POST requires it. There is no CORS,
proxy or tunneling. All application responses set `Cache-Control: no-store`,
`nosniff`, framing protections and the restrictive shared CSP. Token values
are not request parameters or audit/log records. Use same-origin relative paths.

## Admission and status

Paths below are relative to `/api/v1/research/`. Queries are absent unless shown.

| Method | Path | Contract |
| --- | --- | --- |
| GET | `configuration` | `schema_version:1`, `instance`, `approved_series` (complete keys in startup order), `approved_sessions`, `availability_cutoff`, `settings` (all initial selections and assumptions). |
| GET | `status` | Current retained state, no side effects. |
| POST | `apply` | Validate and normalize a settings object; return the same typed settings shape, with IDs in ascending startup order. No stored settings or job change. |
| POST | `runs?idle=INSTANCE-REVISION` | Validate settings anew. Admit only while idle at the named revision. Return HTTP 202 and a status snapshot, which may already have advanced. |
| POST | `acknowledge` | `{"schema_version":1,"run_id":"INSTANCE-REVISION"}`. Retire only the named completed or failed job; return idle status. |

Settings require `schema_version`, `series`, `replay_start`, `evaluation_start`,
`replay_end`, `missing_policy`, `strategy`, `starting_capital`,
`maximum_target_quantity`, `fixed_commission`, `commission_bps`, `slippage_bps`
and `periods_per_year`. `series` is an array of one-based integer indices into
`approved_series`, no duplicates. Dates, types, parameter names and cost ranges
are the [runner's](research-runner.md#config-v1), except web RSI thresholds use
canonical eight-place **strings**. Periods, basis points and annualization are
JSON integers. The server derives the scoped openings from the trusted startup
schedule. Duplicate fields (including escaped duplicates), unknown fields,
invalid dates or IDs, and arbitrary database identities are not admitted.

Status has `schema_version`, `instance`, `revision`, `state`, `run_id`,
`run_sha256`, `diagnostic`, and `elapsed_ms`. Instance is 32 random lowercase
hex digits (128 bits); revision is a canonical decimal string (0 on fresh idle,
incremented on admission, never reused or wrapped). The run ID concatenates
instance, `-`, and its positive revision. An old idle precondition cannot admit
another run, even after the original was acknowledged. No response is a promise
of persistent exactly-once execution. Do not automatically retry a mutation.
`run_id` is null when idle. `run_sha256` and the whole-millisecond `elapsed_ms`
diagnostics (`capturing`, `simulating`, `hashing`, `projecting`) are present only
when completed; otherwise null. Timings are observational and not part of any
content hash. Failure categories are `capture_failed`, `incomplete_replay`,
`simulation_failed` and `finalization_failed`; `diagnostic` is otherwise null.

POST requires a single canonical `Content-Length`, exactly `application/json`,
and 1–2,048 bytes; no transfer/content encoding, streaming or `Expect`. The
whole raw target, including the encoded query, is limited to 512 bytes. Exact
query names; result query values support the shared form decoding. Admission
uses the literal `idle=INSTANCE-REVISION` query with no extra field. A maximal
canonical settings encoding (32 IDs, widest costs and RSI parameters) fits in
640 bytes; a longest result query, even with all value bytes percent encoded,
fits in 300 bytes. An arbitrary amount of JSON whitespace or unnecessary
escaping is not promised to fit. No path appears in the REST grammar.

Errors use the shared `{ "error": { "code": …, "message": … } }` envelope: 400 invalid
authority/selection/body, 401 missing or invalid bearer, 404 unknown path, 405
unsupported method, 409 occupied/stale/unavailable run or idle revision, 414
target too long, 415 wrong media type, and sanitized 500 for unexpected failure.
Parser-level rejections (including oversized body) may close the connection or
return a minimal non-JSON error. HTTP errors never echo private input.

## Immutable result resources

Every result GET requires `run_id`. The current instance, exact run revision and
`completed` state must match; other requests cannot read a newer or older run.
Every result echoes `schema_version:1`, `run_id`, and `run_sha256`.

| Path | Additional query | Response |
| --- | --- | --- |
| `result/summary` | None | `sessions`, `warmup_sessions`, `events`, `baseline:{capital,opens_at}`, `report`. |
| `result/equity` | `after` | 256 valuations, one per scheduled evaluation release. |
| `result/bars` | `after`, required `slot` | 256 present admitted OHLCV rows for one canonical result slot. |
| `result/events` | `after`, `slot`, `disposition`, or `after` with `detail=1` | 64 opening events in settlement order; `detail=1` returns just event `after+1` for marker inspection. |
| `result/decisions` | `after`, `slot` | 64 accepted targets in release/slot order. |

`after` defaults to 0. Continuation is exclusive; use `next_after` with the same
selection until null. Slots are from the immutable `report.positions` in canonical
replay order, **not** the startup series IDs. Optional filters default to all;
legal `disposition` values are `fill`, `missing`, `insufficient_cash`, `deferred`
(the last includes both deferral classes). Page envelopes echo `after`, `slot`
(0 means no filter), `series` (full identity for a selected slot or null),
`disposition` (or null), `extent`, `rows`, `next_after`. Row `index` is increasing
and may skip excluded slots, releases or events:

- Equity extent is evaluation valuations. Each row gives `sequence` (including
  the warm-up offset), `date`, `available_at`, `equity`, `cash`, `invested`,
  `stale_holdings`, `drawdown`. Separate `baseline.opens_at` is null for no
  evaluations. Each drawdown is the signed approximation of `(equity − peak) /
  peak`: Ada computes the running peak and loss exactly, then converts the loss
  and peak to floating point for division. Rounding can reverse the order of
  nearly equal chart points. The report selects the maximum using exact loss
  fractions (earliest peak and first trough on ties); use its `peak_at` and
  `trough_at`, not the minimum plotted point, to locate that loss. The reported
  magnitude is the negation of the drawdown at that trough. With no loss, the
  curve and magnitude are zero and both timestamps are null.
- Bars extent is scoped sessions. Each row gives `available_at`, `warmup`, `bar`
  (`timestamp`, `open`, `high`, `low`, `close`, `volume`), `fast`, `slow` and
  `fill`. `fast` is fast SMA or RSI; `slow` is slow SMA only. Not-ready or
  inapplicable studies are null. A fill is null or `[event_index,"buy"|"sell"]`.
- Event extent is the complete event log. Each row gives `sequence`, `slot`,
  `date`, `opens_at`, `disposition`, `intent`, `attempt`. Intent is null or
  `{sequence,available_at,target}`. An attempt has `side`, `quantity`, `before`,
  `after`, `open`, `price`, `notional`, `commission`, `realized_pnl`, `cash_after`;
  it is null for missing observations. Missing-opening events can occur during
  warm-up without intent; none is a trade. An insufficient-cash quote is not a
  fee charged. Events retain the actual settlement order.
- Decision extent is sessions × selected slots. `index=(sequence−1)×slots+slot`.
  Rows have `slot` and a nonnull `intent`. An explicit zero target is retained.

`report` preserves the [CLI v1 sections and definitions](research-runner.md#report-v1-and-content-identity)
with two web-only differences: each position adds `mark` (null or
`{price,available_at,stale}`), and available performance ratios are strings, not
JSON numbers. Extents, timings and progress are outside the four content hashes.

Exact prices, OHLCV, shares, bases, cash, equity and P&L are eight-decimal strings.
Money has up to 29 integer digits plus eight fractional digits and an optional
minus. Ratios and indicator readings use signed scientific notation (uppercase
`E`, signed exponent, 2–4 exponent digits, up to 24 fractional digits); unavailable
ratios are null. Ratios are fractions, including the nonpositive drawdown curve,
not percentages. This preserves Ada's extended range beyond binary64 (including
finite CAGR strings that a JavaScript number would turn into infinity). The UI
formats percentage exponents without converting the mantissa through binary64.
Only chart coordinates are approximate; unsupported chart coordinates are
reported rather than zeroed or clamped.

## Memory and byte budgets

One input and result, at most 32 series, 4,096 sessions and 131,072 observations.
Charts retain at most 4,096 rows each for equity and the selected instrument;
the browser does not fetch an entire execution log. The compact projection uses
a slot/session grid of indicator values and event indices, plus a drawdown curve;
there is no second full OHLCV history or buffered financial trace. The worker
streams SHA-256 and pre-encodes one bounded summary. Closing marks and executions
come from the completed portfolio, never from a new SQLite query.

With known field names, 39-byte signed amounts, 19-byte prices/shares,
20-byte UTC stamps, 32-byte symbols, and bounded scientific notation, conservative
JSON row budgets are 360 bytes equity, 400 bars, 800 events, 180 decisions.
At 256/256/64/64 rows and under 1 KiB page overhead, those fit the 128 KiB
equity/bar and 64 KiB ledger limits; 32 positions at under 1 KiB each plus
fixed metadata fit the 64 KiB summary (including envelope). All are below
Sparrow's 1 MiB capacity. The server rejects over-budget encoding; it does not
truncate a result. It keeps 16 connection slots and one Sparrow worker as in
the synthetic profile, plus one dedicated Ada research worker; route handlers
do no SQLite work. See [qualification](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/BACKTEST-003.md) for measurements.

## Minute mode v2

A server started with `--minute-config` uses the same paths, authorization,
admission, revisions and error envelope. Every document has `schema_version` 2, and
acknowledgement requires it too. Only the authenticated `configuration` announces
the mode. A daily server is unchanged and answers `result/sessions` with 404.

- `configuration` has `mode:"minute"`, `instance`, `approved_series`, `calendar`
  (`calendar_id`, `timezone`, `from_date`, `through_date`, `intervals`, `sha256`),
  `availability_lag_seconds`, `availability_cutoff`, `limits` (`series`, `releases`,
  `slots`), `settings` and `size`.
- `size` has `releases`, `warmup_releases`, `slots` and `runnable`, counted from the
  trusted calendar.
- Settings have the daily members with UTC minute labels for the three dates and
  `sessions_per_year` instead of `periods_per_year`.
- Settings may also have [`benchmark`](#benchmark-comparison); without it the documents
  are those described here.
- `apply` returns `{schema_version, settings, size}`. `apply` and `runs` answer 422
  `run_too_large` above 4,096 releases or 131,072 slots, before any capture.
- `status` keeps the v1 members.

| Path | Additional query | Rows per page |
| --- | --- | --- |
| `result/summary` | None | — |
| `result/bars` | `after`, required `slot` | 256 |
| `result/equity` | `after` | 192, one per evaluation release |
| `result/sessions` | `after` | 192, one per trading session |
| `result/events` | `after`, `slot`, `disposition`, or `after` with `detail=1` | 48 |
| `result/decisions` | `after`, `slot` | 64 |

Cursors and page envelopes work as in v1. The clocks have separate names:

- `sequence` counts scheduled releases, including warm-up; `evaluation` counts
  evaluation releases only.
- `day` is the trading-session date of the calendar, not the UTC date. `interval` is
  the ordinal in the full calendar.
- `label` is the UTC bar start and `available_at` its modeled release. `opens_at` is
  the opening at which an event happened.

Rows by resource:

- **Summary:** `releases`, `warmup_releases`, `sessions`, `events`,
  `baseline:{capital,opens_at,day}` and `report`. The report has `run`, `portfolio`,
  `performance` (`releases`, `sessions`, annualized session metrics and CAGR),
  `execution` and `positions`. Each view's `maximum_drawdown` has `loss`, `fraction`,
  `peak`, `trough` and `recovery`, or null locations.
- **Bars:** `index` is the release sequence. `decision` is the target accepted from
  this bar or null. `event` is null or `[event_index, side, disposition]`, where the
  disposition is `fill` or `insufficient_cash`.
- **Equity and sessions:** exact `equity`, `cash`, `invested`, `change` and `loss`,
  approximate `period_return` and nonpositive `drawdown`, `peak_evaluation` (0 is
  the starting capital), `stale_held` and `stale_flat`. Session rows add
  `first_evaluation`, `last_evaluation`, `count` and `any_stale`.
- **Events:** in settlement order. `intent` adds `delay_seconds` from availability to
  the opening. A deferral shows its proposed costs but unchanged cash and shares.

### Benchmark comparison

Minute `apply` and `runs` settings accept one optional member, `benchmark`:

- `{"mode":"cash"}`
- `{"mode":"fixed_shares","series":1,"shares":"0.50000000"}`
- `{"mode":"allocated_capital","series":1,"allocation_bps":10000}`

Without it the run has no benchmark; there is no `null` or `none` form. `series` is a
startup ID that the same settings must select. `shares` may not exceed
`maximum_target_quantity`, and `allocation_bps` is an integer from 0 through 10000.
Unknown, duplicate or contradictory members answer 400 before admission. The startup
file and the daily settings refuse the member.

The passive portfolio always uses the capital, ceiling, costs, execution model and
sessions per year of the strategy. Status can report the state `comparing` and the
failure `benchmark_failed`, which publishes no strategy result either. `elapsed_ms`
gains `benchmark_admission`, `benchmark_simulation`, `benchmark_analysis` and
`benchmark_identity`. The summary gains `comparison_sha256`.

| Path | Additional query | Rows per page |
| --- | --- | --- |
| `result/comparison` | None | — |
| `result/comparison-releases` | `after` | 112, one per evaluation release |
| `result/comparison-sessions` | `after` | 112, one per trading session |

All three repeat `run_id`, `run_sha256` and `comparison_sha256`. For a completed run
without a benchmark they answer 404 `no_comparison`. `comparison` has these sections:

- **`policy`:** the mode and, unless it is cash, the canonical result `slot`, the complete
  `series` and the quantity or allocation.
- **`assumptions`:** the shared funding, costs and models.
- **`identity`:** both replay digests, both trace digests, `benchmark_sha256`,
  `relative_sha256` and `comparison_sha256`, as
  [defined natively](intraday-benchmarks.md#precision-resources-and-identity).
- **`execution`:** `outcome` is `cash`, `no_decision`, `zero_target`, `pending` or
  `acquired`. `desired` is the only decision, `decision_close` its completed close,
  `unresolved` an outstanding target and `acquisition` the only fill.
- **`account`, `performance`:** the benchmark's balances and absolute views, as in the
  summary.
- **`costs`:** commissions plus modeled slippage of each side, their `difference`, and
  `excess_before_costs`, which is the excess profit plus that difference. Executed
  quantities stay as they were; it is not a simulation without costs.
- **`relative`:** `excess_profit`, `excess_return`, `terminal_wealth`,
  `cumulative_return`, the statistics of both views and the annualized session values.
  In `maximum_drawdown`, `peak`, `trough` and `recovery` are evaluation numbers; peak 0
  is the starting capital.

A paired row has the clock members of an equity or session row, then `strategy` and
`benchmark` with their own equity, change, return, drawdown, peak and stale counts, and
`strategy_wealth`, `benchmark_wealth`, `relative_wealth`, `cumulative_return`,
`active_return` and `relative_drawdown`. Drawdowns are nonpositive. A value with a zero
denominator is null, and so is every relative drawdown after a zero benchmark equity.

Besides the relations below, clients can check that the strategy side repeats the equity
and session views, that the purchase is the first affordable opening strictly after the
decision became available, and that the hashes of the displayed policy and paired rows
give the reported identities. A purchase at the second of a release settles first, so
that release already includes it.

### Relations a client can check

Clients can compare shares and money exactly as integer ticks of 0.00000001.
These checks use the supplied values, not a second simulation.

- **Clock:** labels and availability times increase with `sequence`. The `interval`
  ordinal stays constant within an interval and increases at each new one. Minutes
  within an interval are consecutive. An interval opens on the UTC date of its `day`
  and lasts at most 24 hours, so it can cross midnight.
- **Bars:** with `missing_policy` `complete` there is one row per release per instrument.
  With either policy the final `mark` identifies the last admitted close, or is null
  if there was none. A moving average of N is present from the Nth admitted bar and an
  RSI of N from bar N + 1; an RSI lies in 0 through 100.
- **Targets and markers:** a decision's grid index is
  `(sequence - 1) × series count + slot`. Its trading day, interval, label, availability
  and target agree with the admitted bar. A bar has an `event` exactly when the latest
  target available strictly before its label differs from the shares then held. The
  attempt names that decision, even if it repeated an earlier target. Its delay is
  the opening time minus the decision's availability in seconds. A detail and a ledger row with the same event
  index agree on every field.
- **Fills:** `quantity` is the absolute difference of `target` and `before`. A purchase
  changes cash by −(`notional` + `commission`) and adds the same amount to basis. A sale
  changes cash by `notional` − `commission`; `realized_pnl` is that amount less
  `released_basis`. Both raw and executed notionals round to the nearest tick, with
  exact halves going to the even tick. Their absolute difference is `slippage`.
- **Consecutive pages:** one release has one opening time. Missing openings precede
  sales, then purchases, each group in series order. Shares and basis continue per
  instrument. Only the complete fill stream must also continue account cash and match
  the report's buy and sell counts and notionals, commissions, slippage and realized
  profit. `net_profit` equals realized plus unrealized profit.
- **Cash deferrals:** cash, shares and basis are unchanged, and the proposed cash flow
  would overdraw the account. A sale is deferred when its commission exceeds its proceeds
  and the cash.
- **Valuations:** `equity` is `cash` + `invested`, `change` is the difference from the
  previous row or the starting capital, and `loss` is the highest equity through this
  row (including starting capital) minus current equity. Sessions cover every evaluation
  once. Each ends with its last release's balances and stale counts, but has its own
  change, return and drawdown. In each view the first maximum of loss divided by peak
  wins, including ties at different peaks. Compare integer cross-products rather than
  displayed fractions. Recovery is the first later equity at least as high as that peak.
- **Counts:** `report.execution` gives the number of rows of each unfiltered or
  disposition-filtered ledger. For one of several instruments the API gives no total.
  Once the client has all bars for that instrument, it can count targets and markers.
  Missing openings equal scheduled releases minus admitted bars, including warm-up.
  The `deferred` filter combines missing openings and cash deferrals.

### Minute run identity

`run_sha256` is the SHA-256 of `N:value` framed ASCII fields, in this order:

1. `market-research-minute-run-v1`, the replay digest, the financial trace digest.
2. `cash-constrained-next-eligible-minute-open`, starting capital, target ceiling,
   fixed commission, commission and slippage basis points.
3. `release-and-session-returns-zero-risk-free-act365-v1` and sessions per year.
4. The strategy, its implementation version and its parameters as name and value.

The [replay digest](replay.md) covers bars, series, labels, lag, cutoff, missing policy
and calendar. The [trace](intraday-portfolio.md#financial-identity) is hashed as it is
streamed. Paths, timings and approximate metrics are not part of the identity.
A benchmark does not change `run_sha256`; `comparison_sha256` binds the trace of the run
to the benchmark.

### Minute byte budgets

With every field at its widest, a page needs 120,256 bytes for either equity view,
118,016 for bars, 48,208 for events and 13,632 for decisions; a summary of 32
positions needs 34,724. The v1 limits therefore still hold: 128 KiB for bars and
equity views and 64 KiB for the rest. A paired page needs 124,000 bytes of 128 KiB. The
comparison document has the 64 KiB limit. The run keeps one bar grid, the ledger and the
performance report. With a benchmark, the comparison replaces that report, which it
contains; the passive ledger is freed as soon as it has been compared. The run releases
the replay snapshot before publication.
