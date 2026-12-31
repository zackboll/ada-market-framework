# Provider-independent technical indicators

This guide defines each indicator's formula, warm-up and precision. The [daily tutorial](tutorial-daily.md)
feeds one from a replay with a missing bar.

`gpr/market_indicators.gpr` builds the static Ada library on top of
`market_framework.gpr` only. Import `with "market_indicators.gpr";` from an
Alire consumer of this crate, or use the GPR path directly from a checkout.
No provider, persistence, network, browser or external numerical library is
linked. The existing full Alire crate still resolves the dependencies of its
other projects; use the standalone GPR or `make build-indicators` when only
the Ada toolchain and core are wanted.

For historical visualization, [Market.Analysis and the terminals](https://github.com/zackboll/ada-market-framework/blob/main/docs/indicator-terminal.md)
consume these same updates for stored daily and one-minute series. The optional HTTP adapter restricts multiplier
syntax and work, not the library. It serializes approximate samples separately
from exact quotes; the browser does not implement indicator algorithms.

## Interface and stream contract

[`Market.Indicators`](api:Market.Indicators) defines the distinct
floating-point [`Value`](api:Market.Indicators.Value),
[`Sample`](api:Market.Indicators.Sample),
[`Timestamp`](api:Market.Indicators.Timestamp), `Max_Period`, and the
exceptions. Its public children are [`SMA`](api:Market.Indicators.SMA),
[`EMA`](api:Market.Indicators.EMA), [`RSI`](api:Market.Indicators.RSI),
[`MACD`](api:Market.Indicators.MACD),
[`Bollinger`](api:Market.Indicators.Bollinger), and
[`ATR`](api:Market.Indicators.ATR). Each has its own `State`, `Initialize`,
`Update`, `Current`, `Is_Ready`, and `Reset`. Periods are checked integers in
`1 .. 4096`; there are no implicit period defaults. MACD requires
`Fast_Period < Slow_Period`; Bollinger requires a positive, finite
`Multiplier`.

- States are limited private: declare and own each instance in the caller;
  assignment and copying are not supported. Distinct instances can be used
  concurrently; serialize all access to a shared instance, including reads.
  A reading is an ordinary copyable snapshot, not a view into the state.
- A default state is not ready. `Update` and `Reset` require initialization
  (`Not_Initialized` otherwise). Successful `Initialize` also works on a
  previously configured state, discarding its history and identity. `Reset`
  discards history and identity but keeps parameters and reuses any ring.
- Update with completed, validated [`Market.Bars.Bar`](api:Market.Bars.Bar)
  values from one logical series. The first accepted bar binds symbol, source,
  feed, and adjustment. The library checks all four and requires strictly
  increasing canonical UTC timestamps. Duplicates, older bars, and identity
  changes raise `Invalid_Stream` without changing state or publishing a
  result. The caller must separate timeframe, currency, and asof mapping date,
  and decide when a bar really is complete/available: none of these is
  represented by `Bar`.
- Gaps do not trigger resets or generated observations. Periods count accepted
  bars, not calendar intervals; for one-minute bars, not elapsed minutes. A
  session boundary is not known to the library. A caller that wants one calculation
  per session calls `Reset` itself. Corrections/reordering require caller-managed
  replay, e.g. after `Reset`. No future observations are needed or consulted.
- `Sample` has `Ready` and, only when ready, `At_Time` and `Amount`.
  [`MACD.Current`](api:Market.Indicators.MACD.Current) contains separate
  `Line`, `Signal`, and `Histogram` samples.
  [`MACD.Is_Ready`](api:Market.Indicators.MACD.Is_Ready) refers to the line;
  [`Signal_Ready`](api:Market.Indicators.MACD.Signal_Ready) covers signal and
  histogram. [`Bollinger.Current`](api:Market.Indicators.Bollinger.Current)
  has one readiness flag and timestamp for `Middle`, `Upper`, `Lower`, and
  `Standard_Deviation`. All ready values label the bar that produced them, not
  its availability or retrieval time. Zero is a valid result. Access
  discriminated fields only when ready.
- Invalid configuration raises `Invalid_Parameter`. Non-finite results raise
  `Numerical_Error` (for instance, overflow from a finite Bollinger multiplier).
  Rejected calculations do not advance the stream or commit a candidate result.
  There is no value clamping. Allocation for a rolling window can raise
  `Storage_Error` during initialization, not during updates.

The [minute strategy example](example-minute-strategy.md) keeps one SMA per
full replay key, updates only present bars, and preserves the windows across
warm-up and gaps. Its two-sample period counts observations, not elapsed minutes.

### Ada replay example

```ada
with Ada.Text_IO;
with Market.Bars;
with Market.Fixtures;
with Market.Indicators.SMA;

procedure Replay_SMA is
   Bars    : constant Market.Fixtures.Bar_Vectors.Vector :=
     Market.Fixtures.Load ("tests/fixtures/synthetic_bars.csv");
   Average : Market.Indicators.SMA.State;
begin
   Market.Indicators.SMA.Initialize (Average, Period => 2);
   for Item of Bars loop
      -- The example fixture has two symbols; select one logical series.
      if Market.Bars.Symbol (Item) = "TESTA" then
         Market.Indicators.SMA.Update (Average, Item);
         declare
            Reading : constant Market.Indicators.Sample :=
              Market.Indicators.SMA.Current (Average);
         begin
            if Reading.Ready then
               Ada.Text_IO.Put_Line (Reading.At_Time & Reading.Amount'Image);
            end if;
         end;
      end if;
   end loop;
end Replay_SMA;
```

The same state can be fed by a file, a sequence of consecutive chunks, or one
bar at a time. Keep state across chunks; no separate batch calculation exists.

## Definitions and first ready observation

Let `N` be the period and `x` the current close except where noted.

| Indicator | Seed and recurrence | First ready |
| --- | --- | --- |
| SMA | Arithmetic mean of the last `N` closes. | `N` |
| EMA | Mean of the first `N` closes, then `a*x + (1-a)*EMA_prev` with `a = 2/(N+1)`. | `N` |
| Wilder RSI | Split each close change `d` into `max(d,0)` and `max(-d,0)`. Seed each mean with the first `N` changes, then apply `(prev*(N-1)+current)/N` to each. RSI is `100*gain/(gain+loss)`; 100 for gain only, 0 for loss only, 50 for both zero. | `N+1` |
| MACD | Line is fast EMA minus slow EMA; signal is an EMA of the available line, seeded with its first `Signal_Period` values; histogram is line minus signal. | Line: `Slow_Period`. Signal and histogram: `Slow_Period + Signal_Period - 1`. |
| Bollinger Bands | Middle is SMA; upper/lower are middle plus/minus `K` times the population standard deviation (divisor `N`). A negative lower band is valid. | `N` |
| Wilder ATR | True range is the maximum of `high-low`, `abs(high-prev_close)`, and `abs(low-prev_close)`; first bar uses `high-low`. Seed with the mean of the first `N` true ranges, then smooth as `(prev*(N-1)+TR)/N`. | `N` |

For period 1 the moving averages equal their input, Bollinger dispersion is
zero, ATR is true range, and RSI is 0, 50, or 100 from the latest change.
MACD supports a fast or signal period of 1 (signal then equals the line), but
not equal fast/slow periods. Commercial platforms can give different results
because of seeds, smoothing, missing-data policy, or sample versus population
variance. Results here are causal, not a claim of point-in-time trading fitness.

## Precision and resource bounds

[`Market.Bars.Price`](api:Market.Bars.Price) and
[`Volume`](api:Market.Bars.Volume) remain exact, with eight decimal places and
maximum magnitude `9,999,999,999.99999999`. They and their serialization are
unchanged. `Value` derives from `Long_Long_Float`: the build requires binary
arithmetic with at least a 53-bit significand. The pinned GNAT x86-64
toolchain and direct Debian GNAT both supply a 64-bit significand (18 declared
decimal digits, 80-bit extended format in a 16-byte object). Near the maximum
price, adjacent extended-precision values are about `9.31e-10` apart (binary64
would be about `1.91e-6`); not every decimal result is exact, especially if
the result has a much wider range than the inputs. Do not serialize `Value` as
an exact quote, quantity, or database value.

RSI and ATR take exact price differences before converting. MACD runs the
shared EMA kernel after translating closes by the first close in exact units
(the offset cancels). The EMA/Wilder kernel uses a compensated recurrence;
RSI preserves its published ratio through zero changes after seeding when
`N > 1` while decaying both means. This is mathematically equivalent even
when the tiny means eventually underflow. Changes after a long flat tail may
lose the contribution of such underflowed historical weights.

| Indicator | State storage | Per-bar update |
| --- | --- | --- |
| SMA | `O(N)`; exact 64-bit ticks in a ring | `O(1)` using an exact wide-integer sum |
| EMA, RSI, MACD, ATR | `O(1)` | `O(1)` |
| Bollinger | `O(N)`; same ring representation as SMA | `O(1)` during incomplete warm-up, `O(N)` when ready |

Both rings allocate `8*N` payload bytes at initialization and release the
storage on finalization. No per-update heap allocation or unbounded history
is needed; warm-up counts saturate. The GNAT target must also support the
wide integer used by the exact sum (up to `4096*(10**18-1)` ticks). Bollinger
uses the exact rolling sum to find the mean, then scans squared deviations
centered in integer price units before converting and subtracting the
fractional part of the mean. This avoids the subtractive cancellation of
floating-point `E[x²] - E[x]²`, even near the price limit, and is simple to
check across evictions. Runtime cost is reported below; a stable rolling
variance with periodic recentering is a future optimization for large windows.

## Qualification and benchmark

Run `make test-indicators` (GNAT and Python 3 standard library only) and, for
optional timings, `alr exec -- make benchmark-indicators`. The latter builds
the same library with `-O2` in separate output directories; normal checks
use `-O0`. Both retain assertion and overflow checks. See
[INDICATOR-001](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/INDICATOR-001.md) for oracle budgets, measured errors,
performance and regression results. No wall-clock threshold runs in CI.