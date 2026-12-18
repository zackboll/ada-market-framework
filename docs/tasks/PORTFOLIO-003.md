# PORTFOLIO-003 — Cash-constrained intraday portfolio accounting

## Integration and design

Started at `7f9a030714198852f8109bdf3f685fe47015cb04`, second parent
`4e0b962e1242c0e2f86335e89e8fcef002a1c40f`, tree
`905065c6403914a4c9aa2c9512c55a3f70206e51`. Before library edits the
Alire baseline passed minute replay, strategies, idealized execution and
daily portfolio tests. Daily account feedback and allocation are not ported.
See the [contract and wire order](../intraday-portfolio.md) and
[external example](../example-minute-portfolio.md).

Two independent forward cursors traverse the same admitted schedule. By
induction, upon entry to each release only earlier validated targets exist;
the previous drain already consumed every scheduled opening through the last
publication. The next drain includes ties, so all origins it sees precede each
opening. Only the completed cursor contributes closing marks. The last label
is necessarily evaluation and publishes even with zero proposals; EOF checks
belong in its consumer, not after the runner has called Finish. Journal
capacity is one per slot: a present fill clears the pending target, a deferral
cannot change side, and an absent observation can only enter the gap pass.

One proposed notional is at most 10^28 ticks (18-digit price times 18-digit
shares, divided by 10^8). A commission is at most twice that bound. A million
slots cannot accumulate more than 10^34 notional or 2 times 10^34 commission.
Even including initial capital up to 10^35 and all marked slots, ledger sums
fit the 37-digit signed coefficient. Intermediate price/share products fit;
Money splits the potentially larger basis numerator before multiplication.
The oracle exercises rejection of over-range buys and sub-tick adjusted sells
before affordability. Model, share ceiling and rate bounds are Ada types.

## Numerical evidence

`test-portfolio-minute` uses integer coefficients and rational `Fraction`
rounding. The oracle sorts the whole clock and independently searches each
key's complete proposal and observation histories. It verifies callback bars,
release metadata, decisions, mark provenance, valuation equity, every wire
field and SHA-256 on both backends. The audited SQLite path waits for close
before strategy start; later opens/prepares abort. Seed 3003, per backend:
2000 generated scenarios, 30187 releases, 29971 intentions, 55926 events,
5621 fills; concatenated SHA-256
`b7d8af6f1efa144bf962d59fb978a034e5004ec5c2b3b62831c7e4b884fdcd44`.
500 generated zero-cost, fully funded scenarios also compare against the
BACKTEST-004 economic oracle, ignoring event order. The core links both Ada
engines and compares minute/slot economics with separate strategies.

Date crossings, split sessions, multiple releases in breaks, exact ties,
seven-day lag, absent and all-empty releases, competing and reverse-funded
transactions, repeated intentions after deferral, liquidation, fractional
basis, half-even products, fee-only trades and one-tick shortfalls have
synthetic controls. Each of the 18 present worked observations is separately
perturbed in high, low, close and volume. Before its availability the verified
financial record prefix must not change; the global digest must change.
The financial golden has 5358 bytes and SHA-256
`85fc351754ed5f321398688fd28fbeeba7faa199097878b30c1ade35205d049e`.
The existing 2362-byte idealized minute and 5009-byte daily portfolio controls
remain separate. With $200 and one share, 100 bp each of price adjustment and
commission plus $0.50 fixed, the $100 and $110 opens execute at $101 and
$108.90. Fees are $1.51 and $1.589. Cash goes to $97.49 then $204.801,
including $2.10 slippage exactly once. Realized profit is $4.801.

## Linux workload measurements

`alr -n exec -- make JOBS=8 benchmark-portfolio-minute`, Debian 13 x86-64,
Ryzen 9 7945HX, GNAT native 14.2.1 package, checked builds with `-O2` last.
First ordinary sample, concurrent machine load, no timing gates. Each row
compares SHA-256 across two ordinary runs and a disposable instrumented build.
Capture is SQLite admission, ideal is BACKTEST-004 with an independent rule,
full includes allocation through Finish, valuation is the sum of calls to
Value_Release in the instrumented copy (includes clock overhead, **part of**
full, not additive). Encode includes streaming SHA-256. Peak is process VmHWM
including snapshot and ideal baseline. Retained is the result record size
excluding heap strings and allocator overhead. N also counts valuations.
Stride 1 is dense with lag 120 seconds; 20 is sparse with lag 604800 seconds.
The $1.75 account faces alternating zero/one and unaffordable two-share
targets at $1.00000001. The financial run uses more space and time than
ideal execution; serialization dominates execution on these workloads.

| N | K | Stride | Capture ms | Ideal ms | Full ms | Value ms | Encode ms | Events | Fills | Deferrals | Peak KiB | Retained B |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 390 | 1 | 1 | 6.275 | 0.382 | 0.528 | 0.047 | 10.158 | 351 | 331 | 20 | 5056 | 184768 |
| 1950 | 1 | 1 | 19.819 | 1.837 | 2.478 | 0.214 | 45.050 | 1757 | 1657 | 100 | 6416 | 921088 |
| 9750 | 1 | 1 | 138.988 | 25.586 | 45.604 | 1.112 | 338.411 | 8785 | 8275 | 510 | 14372 | 4602688 |
| 100000 | 1 | 1 | 697.438 | 92.245 | 121.483 | 14.260 | 1302.891 | 90104 | 84845 | 5259 | 76532 | 47200688 |
| 100000 | 1 | 20 | 150.169 | 31.899 | 42.900 | 7.903 | 958.504 | 99608 | 4353 | 255 | 59732 | 47200688 |
| 100000 | 10 | 1 | 3626.538 | 724.413 | 934.561 | 110.062 | 6046.442 | 705818 | 84845 | 620973 | 365072 | 241603280 |
| 100000 | 10 | 20 | 504.867 | 303.616 | 319.822 | 41.057 | 6115.679 | 984551 | 4353 | 30198 | 261184 | 241603280 |
| 31250 | 32 | 1 | 6979.458 | 934.471 | 1402.074 | 69.983 | 6776.076 | 685917 | 26512 | 659405 | 338224 | 224009616 |
| 31250 | 32 | 20 | 659.129 | 142.881 | 197.574 | 41.594 | 5705.521 | 981345 | 1276 | 30085 | 238736 | 224009616 |

## Reproduction and failure controls

Run from separate clean trees. Debian 13 system `/usr/bin/gnat` and GCC
report 14.2.0; Debian `gprbuild` 2025.0.0-4 has a legacy Pro 18.0w banner.
For storage checks copy the resolved Sparrow 1.0.0 projects' GPRs, `config`
and `src` to separate build directories and put those on `GPR_PROJECT_PATH`.
For Alire 2.1.1 select `alr -n toolchain --select --local gnat_native=14.2.1
gprbuild=25.0.1`, then `alr -n update`. Verify `which gnat gcc gprbuild`
under `alr -n exec --`: the paths must contain those package versions. Their
banners are GNAT/GCC 14.2.0 and GPRBUILD 25.0.0 (2025-05-16), not the crate
versions. Use `alr -n exec -- make OPTIMIZATION_FAULT_RUNTIME=pinned` for the
pinned optimization run. Keep the portable default on system GNAT.

```sh
make build-portfolio-minute test-portfolio-minute demo-portfolio-minute
make test test-indicators test-replay test-replay-sqlite test-replay-minute
make test-strategies test-strategy-clock test-strategies-minute test-reference-strategies
make test-backtest test-backtest-minute test-portfolio test-backtest-cli test-external-research
make test-optimization test-external-optimization test-optimization-analysis
make test-validation test-external-validation test-validation-continuous test-external-validation-continuous
make test-validation-sensitivity test-external-validation-sensitivity
make test-validation-continuous-sensitivity test-external-validation-continuous-sensitivity
make test-validation-benchmarks test-external-validation-benchmarks
make test-validation-statistics test-external-validation-statistics
make test-validation-stability test-validation-regimes test-external-validation-regimes
make test-validation-overfitting test-external-validation-overfitting
make test-examples test-examples-storage test-intraday test-backtest-web
alr -n exec -- make mutate-portfolio-minute
```

The minute target includes the SQLite-free external application and core.
Core checks exercise preflight failures, sticky invalid decisions, failed
start, early and last callback failures, failing cleanup and completed finish,
detached results, four simultaneous runs and reuse after a throwing sink.
The benchmark-mode empty SQLite probe covers 65535, 65536 and 100000 in
minute, valuation and event references, both million-slot geometries and
oversize rejection. The full oracle does not perform quadratic searches on
these stress sizes. Documentation commands and GNATdoc pin are in the
[developer guide](../api-documentation.md). No production clock instrumentation,
SQLite dependency or trace-sized buffer is needed.

## Compiled fault results

Pinned `mutate-portfolio-minute` passed on `be5dd3e` (library unchanged since
`c9e5540`). Clean exports passed before and after all 19 rebuilt faults.
Two additional exports injected late exceptions at the last valuation and
EOF accounting, requiring exactly one failed cleanup and original exception
preservation even when cleanup raises. A separate core link with
`-largs -fsanitize=leak` completed without a leak report. Each mismatch below
is the first differing zero-based byte offset from the independent trace.

| Change | Detection |
| --- | --- |
| Accept equal availability | 434, release before tied opening |
| Future close | 666, wrong fresh price |
| Open substituted for missing close | 1630, wrong stale price |
| Purchase before sale | 2430, deferral instead of sale |
| Reverse purchase priority | 1081, slot 2 instead of 1 |
| Partial execution | 1318, fill instead of deferral |
| Charge on deferral | unbalanced_ledger |
| Discard deferred intent | 1868, lost retry |
| Missing slot clears target | 3673, lost sale |
| Round buy slippage down | 809, adjusted price tick |
| Debit slippage twice | unbalanced_ledger |
| Omit fee from basis | unbalanced_ledger |
| Truncate basis allocation | 2651, remaining basis tick |
| Leave basis after full sale | invalid_position |
| Skip stale detection | 1809, held count |
| Round monetary ties up | 818, notional tick |
| Compare with desired rather than actual | 1281, repeated deferral lost |
| Drop proposed commission | 1161, cost field |
| Drop unresolved intent | 5062, target field |

Both clean toolchains passed the minute portfolio suite and compiled example
on `be5dd3e`. The guide and inventory checks passed with 113 documentation
tests, 137 specifications and 232 bodies classified, 56 guides and zero
measured or accepted gaps. Chromium followed example links, checked syntax
highlighting and verified the rendered nine-row equity table. Source and
native pins are unchanged; only the authored publication contract changed.
