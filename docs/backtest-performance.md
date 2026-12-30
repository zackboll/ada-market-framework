# Portfolio return and risk metrics

For minute portfolios, use [intraday performance](intraday-performance.md).
It applies the same annualization conventions to trading-day endpoints only.
The daily analyzer still requires strictly increasing dates and at most
4096 observations; never substitute artificial dates for minute releases.

For completed paired equity curves and executable passive simulations, see
[benchmark-relative analytics](benchmark-analytics.md). Relative wealth
drawdown is separate from the absolute metrics described here.

[`Market.Backtest.Performance`](api:Market.Backtest.Performance) analyzes exact monetary equity over scheduled
evaluation releases. It also accepts a standalone chronological `Observations`
sequence for testing or independent research. Dates and UTC availability times
must increase strictly; equity is nonnegative, and the separate starting
baseline is positive. The portfolio engine timestamps the baseline at the
first evaluation opening, immediately before execution. With no evaluations
the baseline has no date or fabricated daily observation.

| Metric | Definition and readiness |
| --- | --- |
| Net profit | Exact final marked equity minus starting capital. Zero for an empty interval. |
| Total return | `(final − initial) / initial` as a fraction; zero for an empty interval. |
| Period return | `(current − prior) / prior`; prior is the baseline for the first period. Zero prior makes this return unavailable, including `0/0`. `Period_Return` also works independently. |
| Drawdown | `equity / max(initial, equity to date) − 1`. `Maximum_Drawdown` reports positive loss magnitude, the earliest peak time for a tied peak, and the earliest trough for a tied maximum loss. A never-falling curve has a legitimate zero and no peak/trough pair. |
| Annualized volatility | Sample standard deviation of period returns, times `sqrt(periods per year)`. Requires at least two defined returns and **no** undefined returns in the series. Constant returns produce zero. |
| Sharpe | Mean period return divided by sample standard deviation, times `sqrt(periods per year)`, with zero risk-free rate. Unavailable with undefined risk or zero volatility. |
| CAGR | `(final / initial)^(365 / elapsed calendar days) − 1`; ACT/365 from first to last **evaluation session date**, using proleptic Gregorian dates. Unavailable for zero elapsed days or overflow of the floating result. Zero final equity with positive duration, or an annualized ratio too small to represent, is `−1`. |

Choose periods per year explicitly (1–366); 252 is the daily US-equity example.
The risk convention treats each scheduled evaluation release as one period,
not a separate period for each calendar day or instrument. No warm-up periods
or wall-clock time enter any formula. The full series is used or risk metrics
are unavailable; returns with a zero denominator are not silently dropped.

Risk/return ratios are approximate `Long_Long_Float` derivatives; the monetary
inputs and differences are exact. Sample variance uses an online centered
recurrence; drawdown ordering and constant-return detection compare rational
values exactly via quotient/remainder. Low-order digits and the libm results
of square root, logarithm and exponentiation can differ across toolchains or
architectures; differences below floating resolution need not produce
nonzero dispersion. Approximate ratios are not serialized into the canonical
financial trace. The synthetic oracle checks them with absolute or relative
tolerance `2e-12`.

The daily and [intraday](intraday-performance.md) analyzers share ACT/365
arithmetic. For small gains and losses the logarithm uses the exact tick
change divided by starting ticks rather than first rounding a wealth ratio
near one. Each of `log(1+x)` and `exp(x)-1` independently uses a degree-seven
series when its argument has magnitude at most 0.001. This improves daily
CAGR near zero without changing date admission or annualization. For example,
a 100-tick gain on 10000000000 ticks over 365 days gives `1e-8`. Daily
Sharpe still uses the ordinary online floating mean; it can differ from the
higher precision intraday session calculation when returns nearly cancel.

With `Allow_Missing` the metrics **include retained marks**. Nonzero
`Stale_Valuations` labels the entire report accordingly. Retained marks can
suppress measured volatility or drawdowns on missing days, move apparent
price changes to the next available day, and distort Sharpe and ending
returns. A stale mark is not an executable price. Use `Require_Complete`
for baseline qualification and inspect per-valuation stale-held counts and
the mark timestamps when reporting incomplete histories.

Run `make demo-portfolio` for a public synthetic report, `make test-portfolio`
for independent qualification or `alr exec -- make benchmark-portfolio` to
compare timing with the idealized model. See [accounting](portfolio-accounting.md)
for event, fee, settlement and EOF conventions.

[Completed experiment analysis](optimization-analysis.md) uses these same
summary definitions and the original ratio values. It preserves optionality
and rejects nonfinite available inputs; it does not recompute returns or risk.