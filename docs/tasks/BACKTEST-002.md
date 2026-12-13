# BACKTEST-002 — Cash-constrained execution and portfolio accounting

## Baseline and scope

Starts from `origin/main` at `698a5ae8d58e7260e07e0826c7a08957ebff711c`, tree
`39f3b8fe2b0f8ea1562868497b7d18ca07ed82f6`, after BACKTEST-001 (PR #27,
`fd3a3706f486219b623c14f56d869e5d0f8d82b3`, tree
`ab2041d120b1e6738d1e402c69958757674dc299`) and the merged documentation
work. No pins changed. The idealized API and trace remain available. The
standalone `market_backtest.gpr` also builds `Market.Backtest.Money`,
`.Costs`, `.Performance` and `.Portfolios`. The portfolio driver shares
opening admission and the strategy runner, including the new trusted EOF
validation hook; it never runs a second strategy or consumes an idealized fill
trace. No provider, broker or production data was used.

See [portfolio accounting](../portfolio-accounting.md) and
[analytics](../backtest-performance.md) for assumptions, exact trace grammar,
unsupported financial behavior and resource ceilings.

## Qualification

- `make test-portfolio` exercises the hand example exactly, including equity
  of `$1034` and `$1052` and the partial sale's `$206.40` basis release and
  `$16.60` realized P&L. It covers repeated buys, fractional allocations and
  extinguishing the entire basis on the final sale, adverse price rounding,
  fee and capital bounds, excess sell fees, one-tick funding shortages, sell
  proceeds funding later buys at the same open, deterministic priority, target
  supersession, lifecycle failures and failure exception preservation.
- Valuation qualification includes repeated all-missing sessions, causal mark
  provenance and unchanged early values after a future close changes. The
  private valuation and accounting checks are exercised by a test-only child,
  since the admitted public inputs cannot produce a holding without a valid
  mark or deliberately corrupt the ledger. The runner EOF failure path is also
  checked, including a cleanup that raises a second exception. Arithmetic
  overflow is checked directly at the money/cost boundary; admitted workload
  and parameter bounds leave portfolio accounting headroom.
- The standalone analytics cases include sample risk and return, drawdown ties,
  empty and single observation intervals, stale inputs, constant equity and
  constant nonzero returns, ACT/365, zero denominator, zero-equity recovery and
  unrepresentable derived CAGR.
- An independent Python standard-library oracle builds the replay digest,
  exact Decimal trade journal, valuations and complete 5,009-byte financial
  trace, compares wide and halfway arithmetic cases, and independently tests
  ratios to absolute or relative `2e-12`. The existing BACKTEST-001 Ada checks
  and v1 trace oracle are unchanged and pass.
- New APIs are measured via the existing backtest GNATdoc project; the pinned
  documentation checks classify 75 specifications, report no new gaps against
  the accepted 283-gap baseline, and regenerate the published site byte for
  byte. The portfolio tests run in both Debian and Alire hosted jobs.

The complete requested serial regression matrix passed, plus
`test-strategy-clock` and `benchmark-portfolio`. The export/import suite
skipped one optional previous-client/service compatibility case because
reviewed baseline binaries were not supplied. Documentation checks used the
verified GNATdoc binary selected by merged main. The documentation-only
`docs-tokens` comparison is not applicable to this code change.

### Synthetic report

`make demo-portfolio` starts with `$85.00000000` and ends with cash
`$22.69102131`, invested value `$67.75000000`, and equity `$90.44102131`.
It records four buys, two sells, three cash deferrals, six missing opens, one
unresolved target and two stale valuations. Commission is `$5.46155369`;
modeled slippage is `$0.59742500`. The retained-mark total return is about
6.40%, maximum drawdown 13.46%, annualized volatility 107.89%, and Sharpe
2.5354; ACT/365 CAGR over eight calendar days is about 1596%, illustrating
the sensitivity of annualized figures on a short invented interval, not
evidence of profitability.

## Benchmark

`alr exec -- make benchmark-portfolio JOBS=4`; Debian 13.8 x86-64 on AMD Ryzen
9 7945HX, Alire 2.1.1, pinned `gnat_native=14.2.1`, `gprbuild=25.0.1`.
Switches: `-gnat2022 -gnata -gnato -gnatf -g -O0 -O2` (last optimization
level wins). Single observations below are not timing gates. Both models
process identical alternating targets on identical complete invented inputs.
The financial run has sufficient funding, a $1 fixed plus 10-bp proportional
commission, and 15 bp of slippage. Execution measured from `Start` to entry
to `Finish`; validation includes result allocation and replay digest.

| Series × sessions | Model | Snapshot admission (ms) | Validation (ms) | Runner and processing (ms) | Trace (ms) | Peak RSS (KiB) |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 10 × 2,520 | Idealized | 5.94 | 17.80 | 7.30 | 15.79 | 11,564 |
| 10 × 2,520 | Portfolio | 5.95 | 21.13 | 8.17 | 46.99 | 13,092 |
| 32 × 4,096 | Idealized | 32.90 | 76.64 | 37.57 | 80.04 | 34,644 |
| 32 × 4,096 | Portfolio | 31.73 | 108.99 | 47.01 | 223.46 | 51,884 |

The portfolio processing times include exact costs, the ledger, marks,
valuations and the summary. The net processing differences (0.87 and 9.45 ms)
do not isolate components. Supplemental probes were run after the main pass:
the pricing/fee probes took 1.43 and 7.06 ms; proportional basis allocation
1.19 and 6.16 ms, both including event accessor overhead. The exact mark
multiplication kernel took 0.08 and 0.41 ms; recomputing the performance
summary over the completed curve took 0.46 and 0.68 ms. These are separate,
non-additive probes, not instrumentation of the end-to-end path. Each
workload filled 25,190 or 131,040 times respectively. Finance trace sizes
were 6,623,201 and 31,864,618 bytes, streamed to a counting sink. RSS includes
the process, input, result and benchmark scratch, not only the result.