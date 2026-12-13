# STRATEGY-001 — Provider-independent Ada strategy interfaces

Started from `origin/main` after REPLAY-001 PR #22, commit
`563261039a4bd658e90d540c575896253240e525`, tree
`632a18a5e78b7682bb5d6232a03da71bdfa9e22e`. During the task, MARKET-DOC-001
PR #23 merged. The working branch fast-forwarded to the merged `main`, commit
`54779627c81f45574e9c7afe987c977eacddb10b`, tree
`c217e83a92bcfcba0fa4a16f654c1cb3ca05e9c9`. No unmerged docs infrastructure or
changes to the documentation branch were used.

## Contract and qualification

- `Market.Strategies` defines the limited dispatch interface and a callback-only
  decision set. `Market.Strategies.Runner` owns the lifecycle, publishes only
  fully validated evaluation batches and never executes intentions. The share
  type is distinct exact decimal, with an eight-place grid. An explicit zero is
  an intention; an omission is not. The first invalid proposal rejects the
  whole release, even if the strategy catches the exception. This includes warm-up
  proposals, which never reach the consumer.
- The separate `Strategy_Example` GPR compiles the invented moving-average
  example against the same public units an external strategy uses. There is no
  indicators dependency in the strategy library itself and no SQLite, network,
  browser, provider or credentials in the qualification executable. A copy
  of the example also built using only named GPR imports via `GPR_PROJECT_PATH`.
  No toolchain or dependency pins changed.
- The synthetic Ada tests assert exact release metadata and OHLCV, full identity
  checks (each of the seven fields), 32-intention capacity, empty and all-missing
  releases, atomic rejection, and cleanup on initialization, strategy, validation,
  consumer and finish failures. They verify the original exception survives a
  cleanup error, no cursor advances or callbacks occur after terminal failure,
  and an explicit new run starts fresh. They do not assume rollback of the
  strategy or consumer.
- An independently calculated canonical trace includes fractional and explicit
  zero targets. Warming up is necessary to match the first evaluation release.
  A missing bar would cause a different target later if silently filled or
  carried forward. Changing a future price changes its own result, not the
  earlier prefix. Complete traces match on repeat runs, simultaneous independent
  instances, permuted input keys, reversed proposal order and a slow consumer.
  `make test-strategy-clock` runs the same oracle with a verified process-local
  wall-clock shift greater than a decade, without changing the system clock.
- Pinned GNATdoc coverage and inventory include both new packages with no new
  documentation gaps. The enhanced site still excludes this closure because
  the pinned enhancer cannot render the abstract subprogram output. No change
  to the documentation generator, tools or publication scope was needed.

See [the strategy guide](../strategies.md) for the API and private project setup.

## Performance and memory

One local measurement on x86-64 AMD Ryzen 9 7945HX (32 logical CPUs), Debian 13,
using Alire 2.1.1, `gnat_native=14.2.1` and `gprbuild=25.0.1`. The benchmark
uses separate `strategy-opt` output directories and retains assertion and
overflow checks (`-gnata -gnato`, Ada 2022, `-O2` instead of `-O0`). Run
`alr exec -- make benchmark-strategies` from the repository root.

| Workload | 10 × 2,609 (26,090 bars) | 32 × 4,096 (131,072 bars) |
| --- | ---: | ---: |
| Replay and presence enumeration | 2.32 ms / 11.26 M bars/s | 15.16 ms / 8.64 M bars/s |
| Runner dispatch, enumeration and empty decision delivery | 2.73 ms / 9.57 M bars/s | 15.45 ms / 8.48 M bars/s |
| Runner plus SMA 20 and EMA 50 updates | 5.82 ms / 4.48 M bars/s | 30.57 ms / 4.29 M bars/s |
| Runner, indicators, validation and delivery (one target per slot) | 10.19 ms / 2.56 M bars/s | 57.81 ms / 2.27 M bars/s |
| Replay-only child peak RSS | 11,736 KiB | 26,196 KiB |
| Dispatch-only child peak RSS | 12,052 KiB | 26,400 KiB |
| Indicator child peak RSS | 12,052 KiB | 26,500 KiB |
| Full decision child peak RSS | 12,052 KiB | 26,760 KiB |

Each phase uses a separate process with a synthetic calendar of consecutive
invented days and a fresh snapshot. The timed section excludes fixture creation
and snapshot admission but includes strategy setup. The dispatch control
measures runner work together with the dispatch call; it does not isolate the
cost of CPU indirect calls. The full workload visits every delivered intention
but does not serialize traces or retain decisions. Peak RSS (`wait4`) includes
snapshot admission, fixture scratch storage, benchmark state and the runtime.
Timings and RSS are observations, not guarantees or CI thresholds.

## Local regression

All 26 commands in the requested serial matrix returned zero: direct core,
demo, indicator, replay and strategy targets; full Alire build; Alire core,
indicator, replay (both in-memory and SQLite), strategy, Alpaca, storage, sync,
web, HTTPS, filesystem, data-access, export/import, history-web and indicator-web
tests; all four frontend/terminal targets with Chromium; and `git diff --check`.
Alpaca and sync ran with `TZ=America/New_York`, using synthetic data. The
export/import suite skipped only its optional actual previous-client/service
check, because `MARKET_TEST_LEGACY_BIN` was not supplied. The standalone clock
test, documentation build/check, coverage and inventory also passed.

## Limitations

Replay still supports completed daily bars only. Causality is by API, not a
sandbox or a guarantee of historical availability. Determinism depends on the
strategy and its inputs. A desired target is not a holding or an order; actual
instrument mapping, execution eligibility, fills, accounting and backtest
manifests are deferred. Only synthetic observations were used.
