# PORTFOLIO-001 — Causal account feedback and position sizing

## Baseline and implementation

`git fetch origin main` returned 0. The feature branch starts at the requested
merge `65626fc1d54a4e8e523e42f4e9cfadcaa335b77b`, tree
`b7e1afc5d0120fbaa1c6ad9c39c474b90ca80eeb`. The implementation revision is
`4edd9e1eb2d0ae81ac1361f2910b2ebd19e7624e`, tree
`de4450b9b5d0f90faa73664b3c034e544e009786`. This record is a follow-up
documentation commit; the PR identifies its exact delivered HEAD and merge
candidate so this file does not need to embed its own hash.

The strategy API remains independent of backtest accounting. The additive
public entry point `Portfolios.Run_With_Account` is typed to `Account_Strategy`;
the original `Run` and `Strategy` interface remain intact. Both portfolio entry
points share one execution engine and runner lifecycle. The runner's optional
trusted release dispatcher uses the existing `Decision_Set`; it replaces only
the release callback, after opening settlement and validated closing valuation,
before the runner validates and publishes new targets. The engine retains no
feedback history. An application can retain owned copies if it needs history.
As with the fixed-share runner, one caller-owned strategy instance runs per
simulation. A strategy that composes several rules can pass the same snapshot
to them, but it owns their coordination and must emit a valid decision set.

`Market.Backtest.Sizing` uses checked integer ticks. Fixed allocation and
equity allocation floor once on the share grid. The cash helper finds the
largest quantity affordable under the supplied price and fee assumptions using
the existing notional/fee rules. No helper predicts the next open or resolves
shared cash competition. No provider, private application, research schema,
terminal controls, or dependency pins changed. See [the strategy guide](../strategies.md)
and [the portfolio guide](../portfolio-accounting.md) for the public contracts.

## Independent test evidence

- The Ada account test compares every account field to hand-calculated integer
  tick values on six releases. It covers an unmarked slot, initial capital,
  canonical buy competition with reverse proposal order, a deferral with no
  fees charged, an all-missing release with stale marks and pending targets,
  sell-funded later buys, weighted-average basis, and liquidation. Changing a
  later close does not change the earlier snapshots. It also tests a retained
  copy, repeat trace bytes, empty replay and initialization, callback, cleanup,
  warm-up validation and completion failures on a reused instance.
- The cash sizing oracle exhaustively enumerates a small share grid for 35
  budgets, 25 limits and three reference prices with a fixed and proportional
  fee. Direct boundary cases cover zero, minimum price and quantity, exact
  ties, maximum input magnitudes, invalid amounts, rates, limits and fees, and
  overflowing target quantities.
- The compiled [account example](../guides/example-account-feedback.md) uses
  only public Ada packages. At a constant $10 reference close it requests 25,
  27.5, 22.5 and zero shares as marked equity moves. A $50 opening gap leaves
  the actual holding zero and the target pending. It liquidates at later opens
  and finishes with $900 in cash. `test-examples` matches independently checked
  expected stdout on two runs.

## Maximum admitted workload

`alr -n exec -- make JOBS=4 benchmark-portfolio` returned 0 on Linux x86-64,
AMD Ryzen 9 7945HX, with checked Ada and `-O2`. The two strategies emit the same
targets; the account variant additionally reads balances and every position
on every release. Trace hashing is outside the timed runner interval.

| Slots × sessions | Fixed / account runner interval | Fixed / account process peak RSS | Snapshot inline bytes |
| --- | --- | --- | --- |
| 10 × 2,520 | 9.44 / 15.89 ms | 12,820 / 13,008 KiB | 3,120 |
| 32 × 4,096 | 52.39 / 72.62 ms | 51,948 / 52,136 KiB | 9,456 |

At 131,072 supplied observations and 131,040 fills, the observed increment
was 20.23 ms and 188 KiB of process high-water RSS. These are single-run
measurements, not resource guarantees; inline size excludes any out-of-line
string storage and peak RSS includes input, replay, ledger and result.
The 31,864,618-byte financial traces match (SHA-256
`7d8fd7025c0319ca6c4e3baebdc94e25f3bec7659c4c0980e0ff460bf3b7ab07`).

## Qualification commands

All commands below run from the repository root. The Ada toolchain is Alire
2.1.1 with `gnat_native=14.2.1` and `gprbuild=25.0.1` (selected toolchain paths
verified). The frontend uses Node 22.23.5, npm 10.9.9 and Playwright 1.65.2.
`$GNATDOC` denotes the checked `gnatdoc_bin=26.0.0` executable reporting
`GNATdoc 26.0.0 (20260415)`.

Baseline, exit 0 for each command:

```sh
TEST_FIREFOX=1 alr -n exec -- make JOBS=4 test-strategies test-strategy-clock test-backtest test-portfolio test-reference-strategies test-backtest-cli test-external-research test-examples test-examples-storage
TEST_FIREFOX=1 alr -n exec -- make JOBS=4 test-backtest-terminal
alr -n exec -- make docs-check docs-coverage docs-inventory GNATDOC="$GNATDOC"
```

An initial baseline documentation invocation omitted `GNATDOC` and returned
1 because the executable on `PATH` did not match the binary pin. With the
pinned binary, 41 tooling tests, deterministic site regeneration, zero gaps,
and 87 classified specifications passed.

Implementation, exit 0 for the core and documentation checks:

```sh
TZ=America/New_York alr -n exec -- make -k JOBS=4 test test-indicators test-replay test-replay-sqlite test-strategies test-strategy-clock test-backtest test-portfolio test-reference-strategies test-backtest-cli test-external-research test-examples test-examples-storage
alr -n exec -- make docs-check docs-coverage docs-inventory GNATDOC="$GNATDOC"
alr -n exec -- make JOBS=4 benchmark-portfolio
alr -n build
git diff --check
```

The final core run supersedes a development run that caught the empty-replay
trace regression (the final `Position_At` must allow a zero session count)
and a missing line terminator in the expected example output. GNATdoc measures
`Sizing` alongside `Portfolios` and `Runner`: 0 gaps, 88 specifications
classified, byte-identical site regeneration, and 505 verified links.
The existing enhancer limitation for publishing the measured abstract
interfaces is unchanged. `docs-tokens` is for documentation-only changes and
does not apply. No live broker, live market-data or deployment checks ran.

## Compatibility evidence

The existing independent strategy tests still compare literal canonical
`market-decisions-v1` bytes. The idealized and portfolio tests retain their
independent exact trace oracles. The CLI and research HTTP suites retain
their independent ledger, metrics and hash oracles.

In addition, a local Python harness reused the existing public test fixture
and loopback server helpers to capture actual baseline and implementation
outputs, using a new synthetic database per capture. The capture and
`cmp` over each matched file returned 0 for all 37 files:

- CLI trace, JSON and text report for each of the four existing strategies;
- REST v1 summary, equity, events, decisions and slot-1 bars (first page where
  paginated) for each existing strategy, normalizing only the ephemeral
  `run_id`; content and reproducibility hashes were not normalized;
- the standalone portfolio example trace, three research demo CLI outputs
  (`--trace`, `--json`, text), and the embedded asset manifest.

SHA-256 of the sorted capture checksum listing: `bfa53fa278cb90bff548571a0a022d1fbbbbd627a15796257f8e12d7b629e0f7`.
The portfolio example trace including its console newline has SHA-256
`81207c585bd144c23ef2f2f0deb88649a2a59f288107c4c1310e9ebf59ca257c`.
The CLI demo JSON has SHA-256
`8520ed3b63432cb1664ced1df4a4fa0f9b1d3b4ca1430117d43cb76171820bc2`.

The frontend batch passed with exit 0, including generated asset verification,
research REST, frontend unit tests and 42 Chromium/Firefox browser tests
across the public, history, collection, synchronization and research terminals:

```sh
TEST_FIREFOX=1 TZ=America/New_York alr -n exec -- make -k JOBS=4 test-frontend test-history-terminal test-collection-terminal test-synchronization-terminal test-backtest-terminal
```

The additional offline backend checks returned 0:

```sh
TEST_FIREFOX=1 TZ=America/New_York alr -n exec -- make -k JOBS=4 test-alpaca test-storage test-sync test-web test-history-web test-indicator-web test-https test-filesystem test-data-access test-export-import
```

`test-export-import` skipped only `test_actual_previous_client_and_service`
because no reviewed previous binaries were supplied. No other skips were
reported by the required regression targets.

The account example also built from a separate GPR importing only
`market_backtest.gpr` by name. With `$probe` set to the absolute probe GPR and
`$binary` to its executable, these commands returned 0:

```sh
alr -n exec -- env GPR_PROJECT_PATH="$PWD/gpr" gprbuild -p -j4 -P "$probe"
"$binary" > "$probe_output"
cmp "$probe_output" examples/ada/expected/example_account_feedback.txt
```

Delivery checks and any hosted status updates are recorded on the PR against
the exact delivered revision. No approval, auto-merge, merge or deployment is
part of this delivery.
