# Extending the framework

This page describes where your own code plugs in, what each place requires, and where there
is no plug yet. It assumes that you know the [libraries](library-selection.md) and the
[architecture](architecture.md).

| You want to add | Plugs into | From your own project |
| --- | --- | --- |
| A strategy | An abstract type with three operations | Yes |
| A strategy that sees its account | A second abstract type | Yes |
| A grid of parameters | Generic packages with seven formal parts | Yes |
| An indicator | A convention, not an interface | Yes, with limits |
| Another source of replay data | One callback | Yes |
| A storage backend | Four interfaces | For libraries, yes; for the programs, no |
| A data provider | A closed list in the framework | No, it needs a framework change |

## A strategy

Extend [`Market.Strategies.Strategy`](api:Market.Strategies.Strategy) for daily bars or
[`Market.Strategies.Intraday.Strategy`](api:Market.Strategies.Intraday.Strategy) for minutes. The two are
unrelated types. A rule for both clocks needs two thin strategy types around shared code.
There is nothing to register.

| Operation | Called | What it must do |
| --- | --- | --- |
| `Start` | Once, before the first release | Reset **all** state. The runner does not do it for you |
| `On_Release` | For every release, also during warm-up and when every bar is missing | Update state; during evaluation, optionally set targets |
| `Finish` | Once, after success or failure | Release resources. It must cope with a `Start` that failed halfway |

Rules that are easy to miss:

- Check `Available` before you read a slot. An absent bar is not an error, but reading it or
  setting a target for it is.
- Set targets only when the batch's stage is `Evaluation`. A target during warm-up fails the run.
- A target is a number of shares to hold. Omitting it keeps the earlier one; zero sells.
- One invalid target rejects the whole release, even if your code handles the exception.
- Do not keep the decision set after the call. A batch may be kept; it owns its bars.
- Do not store the snapshot in your strategy. The interface hides the future from you, but it
  cannot stop code that already holds all the data.

Test the rule with a runner first, which needs no money. See the
[strategy example](example-strategy.md) and the [minute example](example-minute-strategy.md).

## A strategy that sees its account

Extend [`Market.Backtest.Portfolios.Account_Strategy`](api:Market.Backtest.Portfolios.Account_Strategy) or
[`Market.Backtest.Intraday.Portfolios.Account_Strategy`](api:Market.Backtest.Intraday.Portfolios.Account_Strategy).
Override `Start`, `Finish` and `On_Account_Release`, and leave `On_Release` alone. Run it with
`Run_With_Account`; the plain runner raises `Account_Feedback_Required`.

The account you receive is a copy, taken after this release's openings have settled and its
closes have been valued. It contains nothing of the decision you are about to make. See
[account feedback](example-account-feedback.md) and its
[minute version](example-minute-account-feedback.md).

## A grid of parameters

Create an instance of `Market.Optimization.Sweeps` or `Market.Optimization.Intraday_Sweeps`. You supply:

| Formal | Purpose |
| --- | --- |
| `Parameters` | One candidate's settings, a plain copyable type |
| `Axes` | The values to try |
| `Shape`, `Axis_Field` | The size of each axis and the text of each value; index 0 is the axis name |
| `Build` | Turns grid coordinates into settings |
| `Canonical` | A unique text for every distinct candidate, with a version. It becomes part of its identity |
| `Admit` | `False` leaves a combination out; an exception stops the sweep |

You also pass a factory that returns a **new** strategy for each candidate. With a parallel
policy, factories and strategies of different candidates run at the same time, so they must not
share changing state. A grid has at most 16 axes and 4,096 candidates, and a pool at most
32 workers.

The validation packages take your sweep instance as a generic parameter. One definition of the
grid therefore serves the sweep, both validations, cost sensitivity and stability. See the
[daily tutorial](tutorial-daily.md) and the [optimization guide](optimization.md).

## An indicator

There is no indicator interface. The built-in ones share a convention: a limited `State` with
`Initialize`, `Update`, `Current`, `Is_Ready` and `Reset`. You have two ways to follow it:

- **In your own project**, write an ordinary package over [`Market.Bars`](api:Market.Bars). You can reuse
  [`Market.Indicators.Value`](api:Market.Indicators.Value), [`Market.Indicators.Sample`](api:Market.Indicators.Sample) and the
  exceptions. The built-in checks for mixed or unordered streams and the rolling windows are
  private, so your package needs its own.
- **In the framework**, add a child of [`Market.Indicators`](api:Market.Indicators), which can use those
  helpers. Bring tests against independently computed values, as in
  [`test_reference.py`](https://github.com/zackboll/ada-market-framework/blob/main/indicators/tests/test_reference.py).

A strategy can use a new indicator at once. The terminals cannot: they offer a fixed list.

## Another source of replay data

A replay does not need the storage interface. [`Market.Replay.Admit`](api:Market.Replay.Admit) and
[`Market.Replay.Intraday.Admit`](api:Market.Replay.Intraday.Admit) take a `Read` callback that delivers the
bars of one series in a range, in ascending order and never more than asked for. All reads of
one admission must see the same state of your source.
[`Market.Replay.SQLite`](https://github.com/zackboll/ada-market-framework/blob/main/replay/sqlite/market-replay-sqlite.adb)
is a short model: open a consistent read, call `Admit` and close. The
[replay example](example-replay.md) uses bars in memory.

## A storage backend

[`Market.Storage`](api:Market.Storage) defines four interfaces, and a backend implements those its
consumers need:

| Interface | Purpose | Needed by |
| --- | --- | --- |
| [`Market.Storage.Database`](api:Market.Storage.Database) | Open, import with provenance, query one series | Daily gap planning, dataset import |
| [`Market.Storage.Timestamp_Reader`](api:Market.Storage.Timestamp_Reader) | Read timestamps in order | Minute gap planning |
| [`Market.Storage.Bounded_Reader`](api:Market.Storage.Bounded_Reader) | Read limited, ordered pages | Replay capture, terminal analysis; daily planning if available |
| [`Market.Storage.Window_Reader`](api:Market.Storage.Window_Reader) | Read a window around a position | Minute browsing |

An import is atomic. Its identity is the SHA-256 of its manifest, a repeated import writes
nothing, and a bar that contradicts a stored one raises `Conflict`. The order of `Query` results is
not fixed; use the bounded reader when order matters.

SQLite is the only complete implementation. The libraries accept yours, but the programs do
not: `market-storage`, `market-sync`, the history and collection terminals, the research
programs and the SQLite replay packages are all tied to the SQLite backend.

## A data provider

This needs a change to the framework. [`Market.Bars.Data_Source`](api:Market.Bars.Data_Source) and
[`Market.Bars.Data_Feed`](api:Market.Bars.Data_Feed) are closed enumerations, and bars and storage accept only
the pairs listed there: synthetic data, or Alpaca with one of its two feeds. That is deliberate,
because the source is part of a series' identity. Do not label other data as Alpaca to get around
it.

A new provider would consist of:

1. New source and feed values in the core, with their validation, storage encoding and tests.
2. An adapter in its own project under `providers/` that keeps HTTP, authentication, paging and
   response parsing to itself and returns validated bars.
3. An archive or manifest format, so that an import can be verified offline.
4. Offline tests with invented responses. Public checks must never need an account.

`Alpaca.Collector` accepts another transport and clock, which its tests use. It knows only
Alpaca's requests, so it is not a general provider interface. Discuss a new provider in an issue
before you write one.

## What cannot be extended yet

- There is no order submission, broker connection or live trading, and no place to add one.
- Programs do not load plugins. `market-backtest` and its terminal run the four built-in
  reference rules only. Run your own strategy from your own program.
- Market regimes, the import of sweep trials into the overfitting register and cost sensitivity
  with new capital for each fold exist for daily data only.
