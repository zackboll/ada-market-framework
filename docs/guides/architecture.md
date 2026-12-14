# Architecture guides

For Ada research development, see the [cost sensitivity guide](https://github.com/zackboll/ada-market-framework/blob/main/docs/cost-sensitivity.md)
for standalone and walk-forward API use, budgeting, and qualification commands.

The repository's Markdown guides describe component boundaries, contracts
and qualification. The links open the guides on GitHub's `main` branch,
which can be newer than the build you are reading. The examples at the
end of this page are compiled and run by the checks.

| Guide | Covers | Published API |
| --- | --- | --- |
| [Architecture](https://github.com/zackboll/ada-market-framework/blob/main/docs/architecture.md) | Component responsibilities, dependency direction, and the split between the public framework and a private application. | [Market](api:Market) |
| [README](https://github.com/zackboll/ada-market-framework/blob/main/README.md) | Builds, the CSV dataset contract and its limits, and how a consuming project imports the libraries. | [Market.Bars](api:Market.Bars), [Market.Fixtures](api:Market.Fixtures) |
| [Technical indicators](https://github.com/zackboll/ada-market-framework/blob/main/docs/indicators.md) | Stream rules, formulas, precision, readiness and benchmark results for the indicator library. | [Market.Indicators](api:Market.Indicators) |
| [Historical storage](https://github.com/zackboll/ada-market-framework/blob/main/docs/storage.md) | The backend-independent storage contract, the SQLite backend, schema, exact values and provenance. | Not yet published |
| [Local filesystem](https://github.com/zackboll/ada-market-framework/blob/main/docs/filesystem.md) | Paths outside Git, file creation, publication and ownership checks, and SQLite locking rules. | Not yet published |
| [Incremental collection](https://github.com/zackboll/ada-market-framework/blob/main/docs/incremental-collection.md) | Calendar-relative gap planning and bounded collection. | Not yet published |
| [Historical replay](https://github.com/zackboll/ada-market-framework/blob/main/docs/replay.md) | Snapshot admission against a session calendar, the simulated release clock and batches, SQLite capture, content identity, bounds and lifetime. | Not yet published |
| [Strategy interfaces](https://github.com/zackboll/ada-market-framework/blob/main/docs/strategies.md) | Implementing a strategy and running it against an admitted replay session. | Not yet published |
| [Reference strategies](https://github.com/zackboll/ada-market-framework/blob/main/docs/reference-strategies.md) | Four ready-made strategies (cash, buy and hold, dual moving average, RSI) for qualifying daily-bar runs. | Not yet published |
| [Simulated execution](https://github.com/zackboll/ada-market-framework/blob/main/docs/backtest.md) | Deterministic daily-bar simulated execution over an admitted replay snapshot. | Not yet published |
| [Portfolio accounting](https://github.com/zackboll/ada-market-framework/blob/main/docs/portfolio-accounting.md) | Cash-constrained daily portfolio backtests: settlement, exact arithmetic, the ledger and valuation, and the financial trace. | Not yet published |
| [Typed experiments](https://github.com/zackboll/ada-market-framework/blob/main/docs/optimization.md) | Cartesian indexing, sequential portfolio runs, resource bounds and reproducible identities. | Not yet published |
| [Credential-isolated data access](https://github.com/zackboll/ada-market-framework/blob/main/docs/data-access.md) | The local service trust model, protocol and normalized export. | Not yet published |
| [HTTPS transport](https://github.com/zackboll/ada-market-framework/blob/main/docs/https-transport.md) | The Alpaca HTTPS transport contract, the selected implementation and its loopback qualification. | Not yet published |
| [Web architecture](https://github.com/zackboll/ada-market-framework/blob/main/docs/web-architecture.md) | The local HTTP service and browser demo: HTTP contract, lifecycle and bounds. | Not yet published |
| [Indicator terminal](https://github.com/zackboll/ada-market-framework/blob/main/docs/indicator-terminal.md) | How the history terminals evaluate indicators over stored series. | [Market.Indicators](api:Market.Indicators) |
| [Privacy and publication](https://github.com/zackboll/ada-market-framework/blob/main/docs/privacy.md) | What may and may not be committed or published. | – |

## Compiled examples

Each example page shows a complete program from `examples/ada/` and its
output. `make test-examples` compiles the programs against the public
library projects, runs each twice and requires exactly the output shown;
the documentation build requires each page to show its program and output
unchanged. The data are invented.

| Example | Shows | API |
| --- | --- | --- |
| [Bar example](example-bar.html) | Creating, writing and reading back a validated bar; a rejected bar. | [Market.Bars](api:Market.Bars) |
| [Dataset example](example-dataset.html) | Checking and loading a synthetic CSV dataset; parsing text in memory. | [Market.Fixtures](api:Market.Fixtures) |
| [Indicator example](example-indicators.html) | Warm-up and readiness of SMA, EMA and RSI; a rejected update; reset. | [Market.Indicators](api:Market.Indicators) |
| [Storage example](example-storage.html) | Importing a dataset into SQLite once, querying a series and its provenance. | Not yet published |
| [Replay example](example-replay.html) | Admitting a snapshot and what each release makes visible. | Not yet published |
| [Strategy example](example-strategy.html) | A minimal strategy run by the replay runner. | Not yet published |
| [Account feedback example](example-account-feedback.html) | Exact simulated account state, equity-based sizing and later fills. | Not yet published |
| [Portfolio allocation example](example-portfolio-allocation.html) | Shared budgets, allocation priority, retained buys and opening gaps. | Not yet published |
| [Fixed-share sweep](example-optimization-fixed.html) | Typed periods and shares with deliberately excluded combinations. | Not yet published |
| [Account-aware sweep](example-optimization-account.html) | 192 runs varying windows, position allocations and cash reserves. | Not yet published |
| [Completed experiment analysis](example-optimization-analysis.html) | Typed filters, rankings, Pareto frontier and descriptive grid sensitivity. | Not yet published |
| [Chronological validation](example-validation.html) | Training-only parameter selection with an independent test reset in each fold. | Not yet published |
| [Continuous-capital validation](example-continuous.html) | Training-only selection, continuous holdings, boundary target cancellation and synthetic compounding. | Not yet published |
| [Benchmark-relative comparison](example-benchmarks.html) | Executable cash and buy-and-hold comparisons, relative drawdown and carried fold balances. | Not yet published |
| [Statistical robustness](example-statistics.html) | Historical and scenario distributions, paired bootstrap and sensitivity to block length. | Not yet published |
