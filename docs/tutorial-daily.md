# Tutorial: daily research from data to validation

This tutorial follows one small dataset through the whole daily research path: a CSV file,
SQLite, a causal replay, an indicator, a strategy, a simulated account, a benchmark, a
parameter sweep, two kinds of out-of-sample validation and a bootstrap. The code comes
from one program, [`example_daily_research`](example-daily-research.md), which is compiled
and run on every change. The numbered output lines below are its real output.

The prices are invented. The strategy is a teaching example, and none of its results says
anything about a real market.

## Run the program

You need the Alire build from [getting started](getting-started.md):

```sh
alr exec -- make test-examples-storage
dir=$(mktemp -d)
./build/bin/example_daily_research "$dir/daily.sqlite" examples/data/tutorial_daily.csv
```

The database must be a new file in a private directory outside every Git checkout. A
directory from `mktemp -d` is one.

## Step 1: get a dataset

[`tutorial_daily.csv`](https://github.com/zackboll/ada-market-framework/blob/main/examples/data/tutorial_daily.csv)
holds 90 weekdays of two invented instruments. DEMOA moves in short trends with noise on
top. DEMOB drifts, and its bar for 2024-01-10 is missing on purpose.
[`generate.py`](https://github.com/zackboll/ada-market-framework/blob/main/examples/data/generate.py)
writes the file from fixed seeds, so everyone gets the same bytes.

Each row names its source, feed and price adjustment. Those are part of a series' identity,
because prices from different feeds or adjustments must never be mixed. For real data, see
[incremental collection](incremental-collection.md).

## Step 2: validate the observations

[`Market.Fixtures.Load`](api:Market.Fixtures.Load) reads the file and checks each bar: the
timestamp is canonical UTC, the prices are positive, and the high and low enclose the open
and close. One bad row rejects the file. To show the last rule, the program
offers one bar with a high of 10.50 twice, once with a close below it and once with a close
above it:

```ada
      Market.Fixtures.Parse
        (Market.Bars.CSV_Header & ASCII.LF
         & "DEMOA,2024-01-01T00:00:00Z,10.00000000,10.50000000,9.90000000,"
         & Closing & ",5.00000000,synthetic,synthetic,raw" & ASCII.LF,
         Max_Rows => 1, Max_Symbols => 1, Rows => Rows, Result => Counts);
      return True;
   exception
      when Market.Fixtures.Invalid_Fixture =>
         return False;
   end Accepts;
```

```text
2. close 10.20 accepted: TRUE
2. close 11.00, above the high, accepted: FALSE
2. bars accepted 179
```

[`Parse`](api:Market.Fixtures.Parse) reads text in memory and also insists on the exact form with
eight decimals; `Load` accepts `10.2` too. Neither repairs or rounds a bar.

Validation proves that each bar is possible. It cannot tell you that a day is missing:
179 bars are accepted, and only a calendar can say that there should be 180.

## Step 3: store and query

[`Market.Storage.SQLite`](api:Market.Storage.SQLite) imports a whole dataset in one transaction,
together with a manifest that says where it came from. The manifest identifies the dataset:
importing the same manifest again changes nothing, even if you have edited the bars. Additional bars
need a manifest of their own. A bar that contradicts a stored one raises `Conflict`, so import
edited data into a new database. The program imports the same dataset twice:

```ada
         declare
            Result : constant Storage.Import_Result :=
              DB.Import_Dataset (Metadata, Bars.Synthetic_Feed, Bars.Raw, "1Day", "USD", "2024-01-01", Rows);
         begin
            Put_Line ("3. import" & Attempt'Image & ": " & Result.Disposition'Image
                      & ", new bars" & Result.New_Bars'Image);
         end;
```

```text
3. import 1: IMPORTED, new bars 179
3. import 2: ALREADY_IMPORTED, new bars 0
   DEMOB bars stored for the week of 2024-01-08: 4
```

A query needs all seven fields of the series key, and its time range includes both ends.
The missing day shows as four bars in a week of five trading days. Storage reports what it
has and does not fill gaps. The [storage guide](storage.md) explains provenance and conflicts.

## Step 4: replay in order

A replay is the only thing a strategy sees. [`Market.Replay.SQLite.Capture`](api:Market.Replay.SQLite.Capture)
reads the selected series once, in one read-only transaction, and then no longer needs the
database:

```ada
      Replay.SQLite.Capture
        (Target   => Input,
         Path     => Database,
         Request  =>
           (Replay_Start        => Openings (1).Day,
            Evaluation_Start    => Openings (Warm_Up + 1).Day,
            Replay_End          => Openings (Sessions).Day,
            Availability_Cutoff => Openings (Sessions).Day & "T21:00:00Z",
            Missing             => Replay.Allow_Missing),
         Calendar => Calendar,
         Keys     => [Key ("DEMOA"), Key ("DEMOB")]);
```

```text
4. releases 90, first evaluated release 11
```

Three choices matter here:

- **The calendar comes from outside the data.** It lists every session and the time at which
  that session's bar is known, here 21:00 UTC. If you derived it from the stored bars, the
  missing DEMOB day would vanish without a trace.
- **Missing bars need a decision.** The default policy refuses an incomplete replay.
  `Allow_Missing` keeps the session and marks the slot as absent. No price is carried
  forward or invented.
- **The first ten sessions are warm-up.** Indicators see them, but the strategy may not yet
  set a target. Release 11 is the first that counts. This rule belongs to this replay; the training
  runs of step 10 start without a warm-up.

Time only moves forward. Each release delivers the bars that have just become known, and
a strategy receives only the current one. That protects you from accidents, not from yourself:
this program holds the whole snapshot and could read any day of it. Never hand the snapshot to
a strategy.

## Step 5: compute an indicator

Indicators are fed one completed bar at a time. This loop averages DEMOB's closes and skips
the absent bar:

```ada
      SMA.Initialize (Average, Warm_Up);
      while not SMA.Is_Ready (Average) loop
         Replay.Advance (Run, Batch);
         if Replay.Available (Batch, 2) then
            SMA.Update (Average, Replay.Observation (Batch, 2));
         else
            Put_Line ("5. release" & Replay.Information (Batch).Sequence'Image & " has no DEMOB bar");
         end if;
      end loop;
```

```text
5. release 8 has no DEMOB bar
5. ten-bar average of DEMOB first ready at release 11
```

The average counts bars, not days. With one bar missing among the first ten sessions, a
ten-bar average is ready one release later. If your rule must not act after a gap, test
`Available` yourself, as the strategy below does. The [indicator guide](indicators.md) lists
all indicators and their warm-up lengths.

## Step 6: write a strategy

A strategy extends [`Market.Strategies.Strategy`](api:Market.Strategies.Strategy) and overrides
three operations. This one holds 100 shares of DEMOA while its close is above its own
average:

```ada
   overriding procedure Start (Self : in out Trend) is
   begin
      SMA.Initialize (Self.Average, Self.Window);
   end Start;

   overriding procedure On_Release
     (Self : in out Trend; Batch : Replay.Batch; Decisions : in out Strategies.Decision_Set) is
   begin
      if not Replay.Available (Batch, 1) then
         return;
      end if;
      SMA.Update (Self.Average, Replay.Observation (Batch, 1));
      if Replay.Information (Batch).Stage = Replay.Evaluation and then SMA.Is_Ready (Self.Average) then
         Strategies.Set_Target
           (Decisions, 1, Replay.Key_At (Batch, 1),
            (if Market.Indicators.Value (Bars.Close_Price (Replay.Observation (Batch, 1)))
               > SMA.Current (Self.Average).Amount
             then 100.0 else 0.0));
      end if;
   end On_Release;
```

`Set_Target` states how many shares you want to hold, not an order to buy. Leaving a
target out keeps the previous one, and zero means sell everything. The strategy gets the
current batch and nothing else: no later bars, no account and no database.
[`Market.Strategies.Runner`](api:Market.Strategies.Runner) runs it without any money, which is a good way
to test the decisions alone:

```text
6. first decision at 2024-01-15T21:00:00Z, targets 1
6. decision batches 80, none during warm-up
```

There are 80 decision batches for the 80 sessions after warm-up. The first decision is
made on 15 January, after that day's close is known.

## Step 7: add money and costs

[`Market.Backtest.Portfolios.Run`](api:Market.Backtest.Portfolios.Run) gives the same strategy a cash
account. The configuration states every assumption:

```ada
   --  $10,000; $1 per fill; fills five basis points worse than the open.
   Finance : constant Portfolios.Configuration :=
     (Starting_Capital => Money.Parse ("10000"),
      Ceiling          => 100.0,
      Commission       => (Fixed => Money.Parse ("1"), Rate => 0),
      Slippage         => 5,
      Model            => Portfolios.Cash_Constrained_Next_Open,
      Periods          => 252);
```

```text
7. first fill: decided 2024-01-15T21:00:00Z, filled at the open of 2024-01-16T14:30:00Z
   buys 6, sells 5, commissions 11.00000000, slippage 24.39850000
   final equity 10437.60150000
```

The accounting rules are simple and strict:

- **A decision never fills at the price it was based on.** What is decided after Monday's
  close fills at Tuesday's open. The two timestamps in the output show it.
- **Sales settle before purchases** at each opening, so their cash can be reused.
- **A change is made in full or not at all.** Cash cannot go below zero. A refused target
  is tried again at later openings until it fills or you replace it.
- **Money is exact.** Amounts use eight decimal places and fixed rounding rules. Returns
  and other ratios are approximate.
- **A missing opening fills nothing**, and the last known close values the position. The
  report counts such stale valuations.
- **Nothing is sold at the end.** The final equity here includes 100 shares at the last close.

Fills assume that your trades do not move the price and that the open is available to you.
The [portfolio guide](portfolio-accounting.md) lists all assumptions.

## Step 8: measure against something

A return means little alone. The program compares the account with one that buys 100 shares
at the first opportunity and keeps them, using the same capital, prices and costs:

```ada
      Pair   : constant Performance.Relative.Report := Performance.Relative.Summary_Of
        (Benchmarks.Analytics (Benchmarks.Compare
           (Ledger, Input'Access, Openings, Hold, Finance, Limits => (Sessions, 2 * Sessions, Sessions))));
```

```text
8. return 4.38%, maximum drawdown 1.54%
   buy and hold -2.19%, excess 6.57%
```

Choose the benchmark before you look at results. The [benchmark guide](benchmark-analytics.md)
describes tracking error, beta and the other relative measures.

## Step 9: sweep a parameter

Was five days a good window? [`Market.Optimization.Sweeps`](https://github.com/zackboll/ada-market-framework/blob/main/optimization/src/market-optimization-sweeps.ads)
runs every value on the same data. You supply a few functions that describe the grid, and a
factory that makes a fresh strategy for each candidate:

```ada
   function Create
     (Window : Positive; Settings : Portfolios.Configuration with Unreferenced) return Strategies.Strategy'Class is
   begin
      return Trend'(Strategies.Strategy with Window => Window, Average => <>);
   end Create;
```

```text
9. window 2: net profit 265.05500000, fills 32
9. window 3: net profit 272.52000000, fills 26
9. window 5: net profit 437.60150000, fills 11
9. window 8: net profit 338.36800000, fills 8
9. window 10: net profit 286.39400000, fills 8
```

This table is where research most often goes wrong. The best of five results is partly
luck, and it was measured on the same sessions that chose it. Picking window 5 and
reporting 437.60 would be a look-ahead error, even though no single run looked ahead. The
[optimization guide](optimization.md) covers grids, filters and parallel runs.

## Step 10: validate on unseen sessions

Walk-forward validation separates choosing from measuring. Each fold sweeps 30 training
sessions, fixes the winner, and only then runs that winner on the next 15 sessions:

```ada
   --  Train on 30 sessions, test on the next 15, then move on by 15. The
   --  indicators of each test warm up on the ten sessions before it.
   Split : constant Windows.Configuration :=
     (Kind => Windows.Rolling, First => 1, Last => Sessions, Training => 30, Testing => 15, Step => 15,
      Gap => 0, Warm_Up => Warm_Up, Incomplete => Windows.Reject);
```

```text
10. fold 1 tests 2024-02-12 to 2024-03-01: window 5, training 449.49700000, held out -30.05350000
10. fold 2 tests 2024-03-04 to 2024-03-22: window 8, training 185.57000000, held out 179.76700000
10. fold 3 tests 2024-03-25 to 2024-04-12: window 8, training 179.76700000, held out -72.67200000
10. fold 4 tests 2024-04-15 to 2024-05-03: window 5, training 129.36900000, held out 72.55600000
```

Compare the two amounts in each line. The training profit is that of the best candidate, so
it is biased upwards. Two of the four held-out results are losses. That gap is what the
sweep in step 9 could not show you.

- **The boundary is strict.** Training receives a copy of its own sessions and nothing
  later. Ranking never sees a held-out number.
- **Test warm-up is history, not a leak.** The ten sessions before a test fill the
  indicator. They may be training sessions, and no trade is made in them.
- **Training has no separate warm-up.** Every session of a training window may trade, even
  sessions 1 to 10 in the first fold, which were warm-up in step 4. Each candidate's average fills
  up inside the window, so long windows start to trade a little later.
- **You can still cheat by hand.** If you change the strategy after reading held-out
  results and run again, those sessions are no longer unseen.

Walk-forward starts every test with fresh capital. Continuous validation instead carries
one account through all folds, with its positions and its cash. Targets that have not filled
when a fold ends are cancelled, so a decision on its last close never trades:

```text
10. one account through all folds: 10000.00000000 to 10114.00250000
```

See [walk-forward validation](validation.md) and
[continuous validation](validation-continuous.md).

## Step 11: ask how much to trust it

Two last questions. Does the choice of parameter hold still, and could the result be luck?

```text
11. winners: 2 distinct, 2 changes in 3 transitions
    excess over buy and hold 3.70%, resampled 5% to 95%: -1.99% to 9.17%
    behind buy and hold in 91 of 500 paths
```

- **Stability.** The winner changed in two of three transitions, between windows 5 and 8.
  Neighbouring values that trade places suggest a broad region rather than one lucky
  setting. A winner that jumps across the grid would suggest noise. The
  [stability guide](parameter-stability.md) also measures how neighbours performed.
- **Uncertainty.** The bootstrap redraws the 60 held-out daily returns in blocks of five
  sessions, 500 times, and compares each path with buy and hold. The range runs from a loss
  to a gain, so this result does not show that the strategy beats buy and hold. Blocks keep
  some of the dependence between neighbouring days, and the seed makes the result repeatable.

The bootstrap knows only the returns you give it. It does not know how many ideas you tried
first. [Overfitting diagnostics](overfitting-diagnostics.md) handles that: keep a register of
all trials, including the failures. The [robustness guide](statistical-robustness.md) lists
further limits.

## What to change first

Copy the program to your own project, as in [getting started](getting-started.md), and
import `market_validation.gpr`, `market_indicators.gpr` and `market_replay_sqlite.gpr`. Then:

- Raise `Slippage` from 5 to 15 basis points. Window 2, which trades most, loses more than
  half of its profit, and window 5 about a tenth.
- Set `Missing` to `Require_Complete` and see the replay refuse the gap.
- Replace the rule in `On_Release`. Everything after it stays the same.

The [minute tutorial](tutorial-minute.md) repeats this path with intraday data.
