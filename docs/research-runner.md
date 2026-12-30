# Offline daily research runner

`market-backtest` runs the cash-constrained portfolio engine once per command.
It selects only configured series, opens SQLite read-only through `Market.Replay.SQLite`,
closes the read transaction after immutable capture and never uses a provider,
broker, installed collection service, credentials, HTTP listener or browser.
For typed parameter sweeps in a separate Ada application, use the
[optimization library](optimization.md); this CLI still runs one configuration.
It cannot collect missing observations. Neither Python nor Node.js is needed
by the executable. Python is used by the invented-data qualification targets.

This command and its v1 files are daily-only. One-minute runs are configured
through the research terminal with a separate v2 file. So are benchmark comparisons,
which the operator chooses in the browser; neither file format can name a benchmark.

The optional [research terminal](https://github.com/zackboll/ada-market-framework/blob/main/docs/research-terminal.md) reuses the typed
configuration parser, strategy construction and report/hash code from
`market_research.gpr`. Its web responses represent approximate ratios as
scientific-notation strings, but the CLI v1 report, hash framing and canonical
traces are unchanged. Both applications run the Ada portfolio engine once per
admitted request.

```sh
alr exec -- make build-backtest-cli
./build/bin/market-backtest --help
./build/bin/market-backtest --demo
./build/bin/market-backtest --demo --json
./build/bin/market-backtest --demo --trace
./build/bin/market-backtest --config /absolute/private/research.json --json
alr exec -- make demo-reference-strategies
alr exec -- make test-backtest-cli
```

The self-contained demo uses invented in-memory observations. The comparison
target generates an owner-only temporary directory, initializes an actual
SQLite v1 database with invented bars and distractors, writes the v1 calendar
and research configuration, validates each of the four runs against an
independent oracle and removes the temporary files. It prints results
separately with identical data, dates, initial capital and cost settings. No
real data or configuration is needed. See the [task record](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/STRATEGY-002.md).

## Config v1

The [synthetic example](https://github.com/zackboll/ada-market-framework/blob/main/examples/research-config.json) has placeholder
absolute paths. Put a working copy of the configuration, calendar and
database in trusted owner-only directories **outside Git**. Files must be
regular, owner-only and pass the existing filesystem checks. Do not nest the
selected paths in Git worktrees, including via a symlink. The application is
not an authorization mechanism; use actual historical data only under
separate operator authorization. Do not share actual inputs, private
parameters, reports or traces. Only explicitly redirect stdout to an approved
private destination; the runner does not create report or trace files.

Every field in the example is required. `schema_version` is the JSON integer
`1`; objects reject unknown and duplicate fields, even when a duplicate is
escaped. The list of `series` holds 1–32 complete keys, each with explicit
`provider`, `symbol`, `feed`, `adjustment`, `timeframe`, `currency`, and `asof`.
Use one distinct symbol per key, `raw`, `1Day`, and `USD`; there is no
substitution or fallback. `asof` is the mapping date, not the acquisition
vintage. Dates are valid `YYYY-MM-DD`, ordered `replay_start <=
evaluation_start <= replay_end`. `availability_cutoff` is whole-second UTC.
`missing_policy` is exactly `complete` (`Require_Complete`, recommended for
baseline qualification) or `allow-missing` (`Allow_Missing`). The latter
preserves all scheduled releases, even if all slots are absent.

`openings` contains exactly one `{date, opens_at}` per scoped calendar
session in date order, including warm-up. `opens_at` is canonical UTC on the
session date, at or after the stored observation label and strictly before
the completed release. The prior release must be strictly before this open;
no release may follow the cutoff. The runner checks the scope and openings
before accessing SQLite. It reuses the unchanged
[v1 session calendar](incremental-collection.md) decoder; it does not infer
holidays, opening hours, early closes, daylight saving transitions or missing
sessions. An empty schedule is valid only with no scoped calendar sessions.

`strategy` has exactly `type` and `parameters`, whose keys and bounds are in
the [strategy guide](reference-strategies.md). Exact capital, fees and quantities
are strings with eight places, no sign or padding in this nonnegative input
grammar (e.g. `"1.25000000"`). Capital is positive and at most $10²⁷; the
fixed fee is at most $10²⁰. Share quantities are at most `9999999999.99999999`;
the strategy target may not exceed `maximum_target_quantity`. Commission bps,
slippage bps and `periods_per_year` are JSON integers in 0–10,000, 0–9,999 and
1–366, respectively. There are no implicit defaults for these fields.

Configuration and calendar each have a 512 KiB input limit; paths in the
config are limited to 4,096 bytes, and the config parser bounds its JSON
node table. A run supports up to 4,096 calendar sessions and 131,072
admitted bars. State is bounded by the selected strategy's public indicator
storage and the portfolio and replay limits. Failed validation or simulation
returns nonzero and no successful report, with only fixed diagnostic codes
on stderr. An output error during serialization can leave a prefix with the
recipient. Report paths and runtime clocks are deliberately omitted.

## Report v1 and content identity

Human-readable output uses named sections; `--json` instead emits one object
with `schema_version: 1` and these sections:

| Member | Contents |
| --- | --- |
| `run` | Strategy and implementation version, canonical parameter strings, scope and missing policy, replay/schedule/run/financial-trace SHA-256, execution/accounting model names and versions, maximum quantity, cost fields and annualization. |
| `portfolio` | Starting capital, final cash/invested value/equity, net profit, remaining basis, realized/unrealized P&L, commissions, modeled slippage and executed buy/sell notionals (USD). |
| `performance` | Total return, ACT/365 CAGR, positive maximum drawdown magnitude and peak/trough UTC timestamp, annualized sample volatility, zero risk-free Sharpe, and valuation/stale/undefined-return counts. |
| `execution` | Accepted intentions, buy and sell fills, cash deferrals, missing openings and unresolved final targets (counts). |
| `positions` | Canonical list of slots with the full seven-field `series`, exact held shares and ending accounting values, and `desired` / `unresolved` target (shares, origin sequence and availability, or null). |

Financial values are signed where applicable and always have eight decimal
places as JSON strings. Parameter periods are unsigned decimal strings;
RSI threshold parameters use canonical eight-place strings in the report.
Versions, counts, basis points and periods per year are JSON integers.
Performance ratios are finite approximate JSON numbers (fractions, not
percentages), using the underlying extended exponent range; consumers should
use a decimal parser if their binary float cannot represent that range.
Unavailable ratios, drawdown times without a loss, and absent targets are
`null` in JSON, not zero. See [performance](backtest-performance.md) for
formulas and interpretation. The bounded report has no observation list.

`--trace` writes the unchanged canonical financial trace instead of the summary;
a single console newline is not part of the trace and is excluded from its
digest. Both hashing and trace serialization are streaming. A summary run
hashes the trace of that same successful simulation; it does not rerun it.
The replay digest commits to contents, scope, selected keys, missing policy
and exact calendar bytes for decoded calendars. It does **not** establish
historical acquisition vintage.

Both new hashes use `N:value` framing as in [replay v1](replay.md). SHA-256 is
lowercase hexadecimal; all framed text is ASCII. The opening hash frames
`market-opening-schedule-v1`, the decimal session count, then each scoped
session's date and UTC opening. The run hash frames, in order:

1. `market-research-run-v1`, replay hash, opening hash, financial trace hash.
2. `scheduled-sample-returns-zero-risk-free-act365-v1`, strategy type, then
   decimal implementation version.
3. Canonical `(name, value)` field pairs: none for cash; `target_shares` for
   buy-and-hold; `fast_period`, `slow_period`, `target_shares` for SMA; and
   `period`, `entry_threshold`, `exit_threshold`, `target_shares` for RSI.

The financial trace also commits exact capital, cost and model assumptions.
Identity excludes paths, runtime timing, host and memory addresses. Copying a
database or permuting input keys does not change identity if effective content
is the same. Approximate metrics are not hashed; qualification uses `2e-12`
relative or absolute tolerance. For portability across toolchains, approximate
indicator comparisons near a boundary may yield different decisions. Do not
claim the identity applies to arbitrary external strategies without verified
implementation identity and supplied parameters.

## Separate Ada consumer

The compiled [external example](https://github.com/zackboll/ada-market-framework/blob/main/app/backtest/tests/external_research.adb)
defines a limited type and owned SMA state, captures one SQLite series and
passes an explicit schedule and costs to the portfolio engine. Its
[GPR](https://github.com/zackboll/ada-market-framework/blob/main/app/backtest/tests/external_research.gpr) imports projects by name,
not framework source directories. `alr exec -- make test-external-research`
copies it to a clean temporary crate with an Alire path pin to this checkout
and checks its invented result. To use a reviewed public commit instead, use
the [Git-pin example](strategies.md#implement-and-consume-a-strategy). Keep
private implementations and results outside the public project.

## Limitations and performance

The runner applies [research accounting assumptions](portfolio-accounting.md),
not corporate-action accounting, liquidity modeling or actual settlement.
Revision or survivorship bias and retained stale marks can distort results.
The reference rules are qualification examples, not recommendations;
controls and fixed-share exposure do not establish investment merit.
`alr exec -- make benchmark-research` runs 10 × 2,520 and 32 × 4,096 invented
workloads in separate processes, with no CI timing threshold. See the
[measurements and caveats](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/STRATEGY-002.md#performance).