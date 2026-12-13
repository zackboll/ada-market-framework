# STRATEGY-002 — Reference strategies and offline research

## Baseline and scope

Starts from `origin/main` at `b2bf0a4ef84b259a025f09a7a39b620e569f1b63`,
tree `ce8caf2f18a1c88d5afa8434dbe3fa341c82f231`. This includes the specified
BACKTEST-002 merge `35a654cc6ff405cc74071f0db24dc2ff65eb8480` (tree
`a5e92335ef9908d258a8128821e51395983023e6`) and merged documentation PRs
#29–#31. The separate documentation branches, including PR #33, were left
unchanged. No schema, existing trace, dependency or toolchain pin changed.

`market_reference_strategies.gpr` exposes the four statically linked rules;
`market_backtest_cli.gpr` composes private configuration, explicit calendar
and openings, read-only replay capture, and the unchanged financial engine.
See [reference strategies](../reference-strategies.md) and the
[runner guide](../research-runner.md). Development and qualification used
invented observations only.

## Synthetic comparison

`alr exec -- make demo-reference-strategies` uses the same 4 instruments,
64 sessions (first 4 warm-up), $32 starting capital, $0.33 fixed plus 37 bp
proportional commission, 23 bp adverse slippage and 252 periods/year in all
four runs. Each active strategy uses 1.25 shares per series with a 2-share
ceiling. SMA uses 2/4 and RSI uses period 2 with thresholds 30/70 to exercise
the rules on a short sequence. No parameters were selected by profitability.

| Strategy | Final cash (USD) | Final equity (USD) | Buy fills | Sell fills | Cash deferrals |
| --- | ---: | ---: | ---: | ---: | ---: |
| Cash | 32.00000000 | 32.00000000 | 0 | 0 | 0 |
| Buy and hold | 0.84924822 | 28.65789020 | 2 | 0 | 118 |
| Dual SMA | 16.07289722 | 58.88153920 | 15 | 13 | 4 |
| RSI | 16.23248668 | 30.13680767 | 13 | 12 | 8 |

Different exposure and fixed-share targets limit interpretation. Cash and
buy-and-hold are controls, not profitability endorsements.
Replay SHA-256 for all four: `5c28a855bff85ca64c1396ad4966c12984db0b54beb0cf6acb29f4e0ed213513`.

| Strategy | Financial trace bytes | Trace SHA-256 (without console newline) |
| --- | ---: | --- |
| Cash | 21,349 | `88897908a2ba322532e6b9bdc8c6794809b8ceab27df72b03b7d0dc3d8ed3628` |
| Buy and hold | 44,266 | `5c7fb63b5d4642b94407d64f6c67aec6ce22ee6191c91bd0a471dd0ae826251d` |
| Dual SMA | 30,141 | `f94cef866997156665e9bc8bfc5833d0e3758e12f62509f6cf2d2d1cb92402f5` |
| RSI | 29,368 | `15d016b14380c5432afb011d87c7362bbdfdc1441dcfdef2bd3abad8edca4a10` |

## Qualification

- The independent Python standard-library oracle computes decisions from
  invented closes, not Ada output. It compares the complete canonical trace
  byte for byte, independently derives all reproducibility hashes, and checks
  the complete JSON report (exact fields by equality, ratios to `2e-12`
  relative or absolute tolerance). The cases include fractional bars/shares,
  gaps, flat/rising/falling/oscillating and reversing trends, missing sessions,
  costs and tight cash, insufficient RSI history, and a 140-session fixture
  with 52 warm-up sessions. Hand checks include an unaffordable $50 opening,
  a later $8 fill and $39.50 final equity, plus threshold equality at RSI 0
  and 100. Interior RSI after warm-up does not create a pending target.
- Full series selection uses distractors across identity fields. Database
  bytes and SQLite schema are checked before/after. The same traces and
  exact report fields survive reversed insertion order, scrambled config/key
  order, a separate copied database and a paced trace consumer. Replacing a
  final observation preserves earlier trace release bodies and valuations.
  A test-only preload audit terminates on any libc `socket` or `connect`
  attempt; symbol/link inspection excludes provider, HTTP and data service
  units. This audit is evidence, not a runtime sandbox.
- Standalone Ada tests exercise complete-release callbacks (including an
  all-missing release), warm-up, independent same-symbol full keys, invalid
  parameters and decision-trace equivalence after `Start` on reused and fresh
  instances, plus repeated portfolio trace hashes across reused instances.
  Strict config rejection and late invalid execution price tests
  verify nonzero exit and no successful report or trace prefix.
- The external consumer builds in a separate temporary Alire crate, pins the
  framework by path and imports public projects by GPR name. It captures
  invented SQLite bars, defines its own limited SMA strategy and verifies an
  exact closing equity of `$28.25000000`. The operator-facing guide also
  describes a Git commit pin; no private repository was created.
- The requested serial regression matrix passed, including the direct and
  Alire builds, terminals and documentation checks. One optional export/import
  compatibility case skipped because reviewed previous binaries were not
  supplied. GNATdoc covered 25 packages with zero gaps and published the
  unchanged reference site byte-identically. The new application specs are
  inventoried but not published as library API. Hosted status is tracked on
  the pull request.

## Performance

`alr exec -- make benchmark-research JOBS=4`, Debian 13 x86-64, Ryzen 9
7945HX, Alire 2.1.1, GNAT Native 14.2.1/GPRbuild 25.0.1, `-O2` with
assertions and overflow checks. One process per strategy/workload, no timing
gates. Times are milliseconds. SQLite capture includes replay admission in
the same transaction. The replay digest probe is separate from (not additive
to) run setup, which hashes the replay internally. Engine residual includes
runner dispatch, financial reconciliation and valuation, and in-run analytics
outside strategy callbacks; the analytics probe recomputes over the completed
curve. Trace encoding counts bytes; encoding + SHA-256 streams to a hash
sink, not disk or a maximum-size string. Peak RSS is Linux `VmHWM`.

| Keys × sessions | Strategy | Capture/admit | Replay digest probe | Run setup | Callbacks | Engine residual | Analytics probe | Trace encode / +hash | Peak RSS KiB |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 10 × 2,520 | Cash | 17.49 | 14.86 | 17.37 | 0.05 | 3.46 | 0.42 | 5.79 / 9.33 | 18,356 |
| 10 × 2,520 | Buy and hold | 17.57 | 15.29 | 17.48 | 0.06 | 2.95 | 0.42 | 7.19 / 10.68 | 18,412 |
| 10 × 2,520 | Dual SMA | 17.16 | 14.94 | 17.96 | 3.51 | 6.85 | 0.39 | 12.31 / 18.16 | 18,436 |
| 10 × 2,520 | RSI | 17.59 | 16.33 | 16.22 | 1.86 | 2.90 | 0.42 | 7.08 / 10.55 | 18,332 |
| 32 × 4,096 | Cash | 83.04 | 91.83 | 94.94 | 0.08 | 24.28 | 0.70 | 20.55 / 32.10 | 57,748 |
| 32 × 4,096 | Buy and hold | 83.26 | 90.56 | 95.00 | 0.23 | 25.47 | 0.74 | 22.95 / 35.04 | 57,708 |
| 32 × 4,096 | Dual SMA | 86.73 | 89.13 | 94.95 | 18.18 | 36.76 | 0.63 | 48.71 / 72.79 | 57,704 |
| 32 × 4,096 | RSI | 85.97 | 90.79 | 94.65 | 9.73 | 22.82 | 0.67 | 22.97 / 34.78 | 57,688 |

Synthetic SQLite/calendar setup took 144/564 ms outside the probes; config
and calendar validation took 3.54–3.87/5.46–5.96 ms. Strategy initialization
was below 0.01 ms with the benchmark periods. The largest financial trace was
8,176,349 bytes (dual SMA at the maximum workload). These measurements do
not separate SQLite I/O from in-transaction replay admission or establish
thresholds for other hosts, strategies or workloads.