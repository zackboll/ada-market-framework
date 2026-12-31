# Tutorial: minute research from data to validation

This tutorial walks through the same eleven steps as the [daily tutorial](tutorial-daily.md)
with one-minute bars. Read that one first: it explains the ideas, and this one explains
what is different within a day. The code comes from
[`example_minute_research`](example-minute-research.md), and the output lines are real.

The two paths are separate on purpose. Minute packages have their own replay, strategy and
portfolio types, so a daily strategy cannot be run on minutes by accident.
[Architecture](architecture.md) lists which daily package corresponds to which minute one.

## Run the program

```sh
alr exec -- make test-examples-storage
dir=$(mktemp -d)
./build/bin/example_minute_research "$dir/minute.sqlite" examples/data/tutorial_minute.csv
```

## Steps 1 to 3: a dataset in SQLite

[`tutorial_minute.csv`](https://github.com/zackboll/ada-market-framework/blob/main/examples/data/tutorial_minute.csv)
holds twelve sessions of 30 minutes for one invented instrument. The minute 14:47 on
5 March is missing on purpose. Loading and importing work as they do for daily bars. Only
the timeframe in the key differs, `1Min` instead of `1Day`:

```text
2. bars accepted 359
3. IMPORTED, new bars 359
```

A timestamp labels the **start** of its minute. The bar labelled 14:30 covers the time up
to 14:31 and cannot be known before then.

## Step 4: replay minutes

The schedule lists trading intervals instead of days. Every whole minute inside an interval
is expected to have a bar:

```ada
         Intervals.Append
           (Calendars.Interval'(Date (Number), Date (Number) & "T14:30:00Z", Date (Number) & "T15:00:00Z"));
```

```ada
      Market.Replay.Intraday.SQLite.Capture
        (Target   => Input,
         Path     => Database,
         Request  =>
           (First               => Date (1) & "T14:30:00Z",
            Evaluation_Start    => Date (2) & "T14:30:00Z",
            Last                => Date (Days) & "T14:59:00Z",
            Lag                 => 0,
            Availability_Cutoff => Date (Days) & "T15:00:00Z",
            Missing             => Market.Replay.Allow_Missing),
         Calendar => Trading_Hours,
         Keys     => [Key]);
```

```text
4. minutes expected 360, missing 1
```

- **`Lag`** adds a delay in seconds before a completed minute counts as known. Zero is the
  most optimistic choice. Use a realistic value for your own research.
- **Breaks are real.** Nothing is expected between 15:00 and the next day's 14:30, and a
  schedule can also have a lunch break. Each interval is given in UTC, so daylight saving is
  settled when you write the schedule.
- **A missing minute is not always an error.** In real data it often means that nothing
  traded. The replay reports it and leaves the interpretation to you.

## Step 5: an indicator across minutes

```ada
         if Replay.Available (Batch, 1) then
            SMA.Update (Average, Replay.Observation (Batch, 1));
            Updates := Updates + 1;
         else
            Put_Line ("5. no bar labelled " & Replay.Information (Batch).Label & "; its absence was known at "
                      & Replay.Information (Batch).Available_At);
         end if;
```

```text
5. no bar labelled 2024-03-05T14:47:00Z; its absence was known at 2024-03-05T14:48:00Z
5. average updated 359 times in 360 releases
```

The missing minute still produces a release at 14:48, the moment at which its absence is
known. The average is not updated there. It also is not reset overnight: a 20-minute average
at the open still contains yesterday's last minutes. Reset the state yourself when the
session day changes if your rule should start fresh.

## Step 6: a strategy that ends its day

The rule is the daily one with one addition. From the minute labelled 14:55 the target is
zero, so that nothing is held overnight:

```ada
      Clock   : constant Replay.Release := Replay.Information (Batch);
      Closing : constant Boolean := Clock.Label (12 .. 16) >= "14:55";
   begin
      --  A target needs a bar: naming an absent slot fails the run.
      if not Replay.Available (Batch, 1) then
         return;
      end if;
      SMA.Update (Self.Average, Replay.Observation (Batch, 1));
      if Clock.Stage = Market.Replay.Evaluation and then SMA.Is_Ready (Self.Average) then
         Strategies.Set_Target
           (Decisions, 1, Replay.Key_At (Batch, 1),
            (if not Closing
               and then Market.Indicators.Value (Bars.Close_Price (Replay.Observation (Batch, 1)))
                          > SMA.Current (Self.Average).Amount
             then 100.0 else 0.0));
      end if;
   end On_Release;
```

```text
6. first decision: minute 2024-03-05T14:30:00Z, known at 2024-03-05T14:31:00Z
6. decision batches 330
```

A flat target needs time to fill. One set on the very last minute would have to wait for the
next morning's open. It also needs a bar: the framework refuses a target for an instrument
without one, because the strategy has nothing to base it on. The rule therefore repeats its
zero target in each of the last five minutes, so that one missing minute does no harm.

## Step 7: when a minute decision fills

```ada
   --  $10,000; $0.10 per fill; fills one basis point worse than the open.
   Finance : constant Portfolios.Configuration :=
     (Starting_Capital => Money.Parse ("10000"),
      Ceiling          => 100.0,
      Commission       => (Fixed => Money.Parse ("0.10"), Rate => 0),
      Slippage         => 1,
      Model            => Portfolios.Cash_Constrained_Next_Eligible_Minute_Open);
```

```text
7. first fill: decided in minute 2024-03-05T14:30:00Z, filled at the open of 2024-03-05T14:32:00Z
   buys 19, sells 19, commissions 3.80000000, slippage 19.18560000
   final equity 10047.01440000, shares held 0.00000000
```

Look at the first fill. The minute labelled 14:30 ends at 14:31:00, and the decision is made
then. The opening at 14:31 happens at that same instant, which is too early to use. The
first opening strictly later is 14:32. The framework skips one minute rather than assume
that you can react in zero time. The [minute backtest guide](intraday-backtest.md) has a
table of lags and fills.

The account rules are those of the daily tutorial. Openings are taken from the replay, so
there is no separate opening schedule. The account ends flat, as the strategy intended.

## Step 8: two clocks for risk

```text
8. return 0.47%, drawdown by minute 0.71%, by session 0.48%
   buy and hold -0.07%, excess 0.54%
```

A minute account can be measured after every minute or once per session. The drawdown by
minute is larger, because it also sees losses that were recovered before the close.
Annualized figures always use sessions. Never annualize minute returns by multiplying:
minutes are not independent, and nights are not minutes. See
[minute performance](intraday-performance.md) and [minute benchmarks](intraday-benchmarks.md).

## Step 9: costs decide the sweep

```text
9. window 3: net profit 215.62940000, fills 80
9. window 5: net profit 205.95770000, fills 48
9. window 10: net profit 47.01440000, fills 38
9. window 15: net profit -137.99010000, fills 38
9. window 20: net profit -259.20190000, fills 40
```

Window 3 trades twice as often as window 10 and still wins here, because this invented
series was built with short trends and the costs are small. With a slippage of three basis
points instead of one, window 5 wins and window 3 loses more than a third of its profit. At this
frequency the cost assumption matters as much as the rule, so test several with
[cost sensitivity](intraday-continuous-cost-sensitivity.md).

## Step 10: whole sessions, never half

```ada
   --  First and Last count minutes; every other number counts sessions.
   --  Train on four sessions, test on the next two, then move on by two.
   Split : constant Windows.Configuration :=
     (Kind => Windows.Rolling, First => 1, Last => Total, Training => 4, Testing => 2, Step => 2,
      Gap => 0, Warm_Up => 1, Incomplete => Windows.Reject);
```

```text
10. fold 1 tests from 2024-03-08 to 2024-03-11: window 3, training 109.11380000, held out -11.25680000
10. fold 2 tests from 2024-03-12 to 2024-03-13: window 3, training 58.28040000, held out 32.53470000
10. fold 3 tests from 2024-03-14 to 2024-03-15: window 5, training 63.32710000, held out 20.73440000
10. fold 4 tests from 2024-03-18 to 2024-03-19: window 3, training 61.63190000, held out 45.13940000
10. one account through all folds: 10000.00000000 to 10087.15170000
```

A window always contains whole sessions, so no day is split between training and testing.
`First` and `Last` are the exception: they count releases, which here are minutes. Unlike
daily training, the first fold's training starts with the replay's own warm-up session, in
which nothing may trade. Its profit therefore comes from three sessions, while later folds trade
in all four but start with an empty indicator.

The continuous account ends at the sum of the four held-out results. That is because this
strategy is flat every evening, so a fresh account and a continuing one behave alike. With
overnight positions they would differ. See [walk-forward](intraday-walk-forward.md) and
[continuous](intraday-continuous.md) minute validation.

## Step 11: eight sessions are few

```text
11. winners: 2 distinct, 2 changes in 3 transitions
    8 sessions, excess over buy and hold 1.22%
    resampled 5% to 95%: 0.66% to 1.79%
    behind buy and hold in 0 of 500 paths
```

The strategy beat buy and hold in every resampled path. Do not take that for proof:

- The sample is eight sessions, although they contain 240 minutes. The bootstrap draws whole
  sessions, because minutes within a day depend on each other. Resampling can only reshuffle
  what those eight days contain.
- The series was built with trends that a trend rule can find.
- Buy and hold keeps its shares overnight and the strategy does not, so the two carry
  different risks.

The [stability](intraday-parameter-stability.md) and
[robustness](intraday-statistical-robustness.md) guides explain both reports. For real
research use many more sessions, and record every variant you try.
