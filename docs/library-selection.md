# Choosing a library

Pick a library by what you want to do, import its project file, and GPRbuild brings in the
rest. This page lists the thirteen supported libraries, their packages, what each one
depends on, and which programs need more than a compiler.
[Getting started](getting-started.md) shows a complete external project.

## By task

| You want to | Import | Main packages | Learn it from |
| --- | --- | --- | --- |
| Create, check and print bars | `market_framework.gpr` | [`Market.Bars`](api:Market.Bars), [`Market.Fixtures`](api:Market.Fixtures) | [Bar example](example-bar.md) |
| Compute indicators | `market_indicators.gpr` | [`Market.Indicators`](api:Market.Indicators) and its children | [Indicators](indicators.md) |
| Write code against any store | `market_storage_interface.gpr` | [`Market.Storage`](api:Market.Storage) | [Storage](storage.md) |
| Keep bars in SQLite | `market_storage.gpr` | [`Market.Storage.SQLite`](api:Market.Storage.SQLite) | [Storage example](example-storage.md) |
| Find missing observations | `market_collection.gpr` | [`Market.Collection`](api:Market.Collection), [`Market.Collection.Intraday`](api:Market.Collection.Intraday) | [Incremental collection](incremental-collection.md) |
| Read calendar files | `market_session_calendar.gpr` | [`Market.Collection.Calendars`](api:Market.Collection.Calendars), [`Market.Collection.Intraday.Calendars`](api:Market.Collection.Intraday.Calendars) | [Incremental collection](incremental-collection.md) |
| Replay history in order | `market_replay.gpr` | [`Market.Replay`](api:Market.Replay), [`Market.Replay.Intraday`](api:Market.Replay.Intraday) | [Replay](replay.md) |
| Replay from SQLite | `market_replay_sqlite.gpr` | [`Market.Replay.SQLite`](api:Market.Replay.SQLite), [`Market.Replay.Intraday.SQLite`](api:Market.Replay.Intraday.SQLite) | [Daily tutorial](tutorial-daily.md) |
| Write a strategy | `market_strategies.gpr` | [`Market.Strategies`](api:Market.Strategies), [`Market.Strategies.Intraday`](api:Market.Strategies.Intraday) | [Strategies](strategies.md) |
| Use a ready-made rule | `market_reference_strategies.gpr` | [`Market.Reference`](api:Market.Reference) and its children | [Reference strategies](reference-strategies.md) |
| Simulate an account and measure it | `market_backtest.gpr` | [`Market.Backtest.Portfolios`](api:Market.Backtest.Portfolios), [`Market.Backtest.Intraday.Portfolios`](api:Market.Backtest.Intraday.Portfolios) | [Portfolio accounting](portfolio-accounting.md) |
| Sweep parameters | `market_optimization.gpr` | `Market.Optimization.Sweeps`, `Market.Optimization.Intraday_Sweeps` | [Optimization](optimization.md) |
| Validate out of sample | `market_validation.gpr` | [`Market.Validation.Walk_Forward`](api:Market.Validation.Walk_Forward), [`Market.Validation.Continuous`](api:Market.Validation.Continuous) | [Validation](validation.md) |

For the full offline research path of the tutorials, import `market_validation.gpr`,
`market_indicators.gpr` and `market_replay_sqlite.gpr`. The first of these already brings
replay, strategies, backtests and optimization.

`market_optimization.gpr` is supported like the others, but this site has no reference pages
for its packages yet. Use its [guide](optimization.md) and the
[specifications](https://github.com/zackboll/ada-market-framework/blob/main/optimization/src/market-optimization.ads).

## Dependencies

The left column depends on the libraries in the middle, directly and only on those. Alire
supplies the Sparrow crates.

| Library | Imports | Sparrow crate |
| --- | --- | --- |
| `market_framework` | None | None |
| `market_indicators` | `market_framework` | None |
| `market_storage_interface` | `market_framework` | None |
| `market_collection` | `market_storage_interface` | None |
| `market_replay` | `market_collection` | None |
| `market_strategies` | `market_replay` | None |
| `market_reference_strategies` | `market_strategies`, `market_indicators` | None |
| `market_backtest` | `market_strategies` | None |
| `market_optimization` | `market_backtest` | None |
| `market_validation` | `market_optimization` | None |
| `market_storage` | `market_storage_interface`, `market_filesystem` | `sparrow_sqlite` |
| `market_session_calendar` | `market_collection`, `market_filesystem` | `sparrow_json` |
| `market_replay_sqlite` | `market_replay`, `market_storage` | None directly; `sparrow_sqlite` through `market_storage` |

A check in `make test-docs` compares this table with the project files. A simplified
picture, with arrows pointing at what is imported, leaves out `market_filesystem` and the direct
imports of the core and the storage interface further up:

```text
market_validation
  -> market_optimization
       -> market_backtest
            -> market_strategies   <- market_reference_strategies -> market_indicators
                 -> market_replay  <- market_replay_sqlite -> market_storage -> sparrow_sqlite
                      -> market_collection  <- market_session_calendar -> sparrow_json
                           -> market_storage_interface
                                -> market_framework
```

Three things follow from it:

- **The first ten libraries need only a compiler.** They contain no database, JSON, network
  or provider code. You can test a strategy in full without SQLite.
- **Strategies do not depend on indicators.** Import `market_indicators.gpr` as well if your
  rule uses them.
- **No library depends on a provider.** Alpaca code is in separate components. Only the
  collection programs and `market-storage`, which imports archives offline, link them.

## Public libraries and internal parts

| Part | Can you build on it? |
| --- | --- |
| The thirteen libraries above | Yes. Their public parts are documented and are the framework's API |
| Child packages marked `private`, and private parts of packages | No. They change without notice, and the compiler keeps you out |
| [`Market.Backtest.Portfolios.Segmented`](api:Market.Backtest.Portfolios.Segmented) | It is public because validation needs it. Use continuous validation instead of calling it |
| Support projects, for example `market_filesystem`, `market_http`, `market_sync` and `market_alpaca_provider` | Not as an API. They exist for the programs in this repository |
| Command-line programs and local services | Use their documented commands, files and HTTP routes |

There is no stable release yet, so public declarations can still change between commits. Pin a
commit, as [getting started](getting-started.md) shows, and read the pull requests before you
move the pin.

## Programs

These programs are built from the libraries. [Operating local services](operations.md) says how
to run each one.

| Program | Purpose | SQLite | Provider network |
| --- | --- | --- | --- |
| `market` | Validate and summarize a CSV dataset | No | No |
| `market-alpaca` | Collect a bounded dataset | No | Yes |
| `market-storage` | Create, fill and query a database | Yes | No |
| `market-sync` | Plan and collect missing observations | Yes | Only for `sync` |
| `market-backtest` | Run one configured daily backtest | Yes | No |
| `market-data-service` | Collect on behalf of local users | No | Yes |
| `market-data-request` | Ask that service for something | No | No |
| `market-server`, `market-terminal` | Show synthetic bars in a browser | No | No |
| `market-history-server`, `market-history-terminal` | Show stored bars and indicators | Yes | No |
| `market-collection-terminal` | Plan, collect and import from a browser | Yes | No; it asks the service |
| `market-backtest-terminal` | Run configured research in a browser | Yes | No |
