# VALIDATION-001 qualification ledger

## Repository and qualification baseline

- Refreshed base: `14e7fe6ae53a53d178c979379af3ec27ec2027d1` (merge of PR
  #51, OPTIMIZATION-003). Base tree: `ecb0f40c607dd1398eb3e776b420a00d88fc7b3b`.
  The starting checkout was OPTIMIZATION-003 feature commit
  `39f8b5265d43bd9ef898a6c37fa662dd1866247a`, with the same tree and no
  working changes.
- The initial PR audit covered #45–#48 and #50, all documentation work.
  During implementation they were superseded by consolidated documentation
  PR #52, with potential overlap in GNATdoc scope/tests and replay and
  optimization source comments. No competing feature PR was open. Refreshed
  main still pointed to the #51 merge at local qualification.
- Implementation revision (before the ledger and inventory test update):
  `2b97c6cf78f470ae9290d601b824193ae398b969`, tree
  `64121b1c1914a00803c66097ff77803ba7570217`. The enclosing commit/tree and the
  GitHub trial merge identity are recorded in the PR review request, avoiding
  a self-referential commit or tree hash in this file.
- Baseline passed replay (including SQLite), strategies (including clock
  shift), reference rules, backtesting, portfolios, optimization, external
  optimization/research, research CLI and terminal/Chromium, and Ada examples.
  Baseline docs tests, guard, build/check, inventory and zero-gap coverage
  passed with the pinned GNATdoc after selecting the correct binary; the
  default PATH initially resolved a different build of GNATdoc 26.0.0.
- Qualification environment: Debian 13, Alire 2.1.1, `gnat_native=14.2.1`,
  `gprbuild=25.0.1`, GNATdoc 26.0.0 (20260415). Validation and its external
  application were also built and tested against Debian's system toolchain.

## Contracts and independent evidence

- `Market.Replay.Slice` copies only the requested calendar/observation interval
  with its original timestamps, missing slots and full series keys. No replay
  or optimization identity format changes. `Sweep.Candidate_Count` and
  `Optimization.Check_Capacity` support cumulative preflight. The named
  `market_validation.gpr` composes the same offline libraries.
- `Windows` computes nonoverlapping evaluation windows over exact session
  ordinals including irregular UTC labels, gaps and partial end policies.
  `Walk_Forward` reuses bounded concurrent sweeps, completed-summary capture
  and ranking; tests run sequentially on independent capital after freezing
  the winner. `Analysis` summarizes independent folds and never creates a
  compound portfolio curve.
- On the 12-session invented oracle, a $100 portfolio trains to $110 and
  tests to $90. A one-share signal at test close buys at the next supplied
  open ($20), then marks to $10. A different future-only price makes held-out
  equity $120 but leaves every training metric, decision, selection digest and
  winning parameter unchanged. A missing opening defers the target, rather
  than fabricating a fill. Both the strategy and account assert fresh state
  before decisions; a warm-up order is rejected and a training pending target
  cannot execute at a testing open.
- For rolling tests the independently computed returns are −0.10, 0 and +0.20;
  mean is 1/30, median zero, worst drawdown 0.10, profitable fraction 1/3 and
  paired mean degradation 1/30. The account tests check exact amounts plus
  ACT/365 CAGR, sample volatility and zero-rate Sharpe. Winners are ordinals
  1, 2, 1; candidate 4 ties 1 and candidate 3 is explicitly excluded. Filtering
  out the middle winner gives an even median of 0.05 and no comparable
  adjacent pair. Singleton missing objectives, an empty grid, failed filters
  and zero-trade behavior have separate assertions.
- Negative controls include widening the training interval over the changed
  observation and deliberately selecting on what should be test data, which
  flips the winner. Implementation mutations were also exercised in a
  detached checkout, widening training by one release and selecting the last
  ranked candidate instead of the first. The oracle rejected both mutations.
  Neither mutation is in the delivery tree.
- Repeat runs and three-worker training agree with sequential results, including
  selection and exact trace evidence in the composed identity. Training and test
  strategy callback failures, a failing factory, and a simultaneous cleanup
  exception verify fail-closed publication and finalization. Preflight tests
  cover cumulative limits, concurrent capacity, maximum count inputs, and an
  invalid objective list before factory entry. Ownership is tested by returning
  the completed result from a scope where the input snapshot is finalized.

## Build, documentation and benchmark

- Local pinned-toolchain offline regression passed: `test`, `test-indicators`,
  `test-replay`, `test-replay-sqlite`, `test-strategy-clock`,
  `test-reference-strategies`, `test-backtest`, `test-portfolio`,
  `test-optimization` (pinned fault runtime, 12 parallel repetitions, including
  analysis), `test-external-optimization`, `test-validation`,
  `test-external-validation`, `test-backtest-cli`, `test-external-research`,
  `test-examples`, `test-examples-storage` and `test-backtest-terminal`.
  The existing experiment/financial trace oracles passed and the existing
  canonical fixture files and optimization golden outputs have no diff.
- The hosted browser command matrix also passed locally: `test-frontend`,
  `test-history-terminal`, `test-collection-terminal`,
  `test-synchronization-terminal`, and `test-backtest-terminal` (21 Chromium
  cases plus frontend unit tests and offline loopback service tests). Two
  additional Firefox cases passed for the demo terminal.
- The remaining offline CI targets returned success: Alpaca fake transport,
  storage, sync, HTTP, history/indicator web, HTTPS loopback, filesystem,
  local data access and export/import. The non-root filesystem test omitted
  the foreign-ownership case; export/import skipped the optional previous
  client/service binary check (reviewed baseline binaries not supplied).
- Ada public contracts, README, architecture, replay and optimization guides,
  the [validation guide](../validation.md), compiled examples and GNATdoc scope
  and inventory were updated. The new validation units are measured, not
  published, because the existing abstract dependency output is not supported
  by the pinned enhancer. No accepted coverage gaps added. There is no CLI or
  HTTP contract change.
- `make test-docs docs-guard`, `make docs-check docs-inventory` and
  `alr -n exec -- make docs-coverage` passed with pinned GNATdoc: 76 documentation
  tests, 100 classified specifications, 52 measured public package descriptions
  and zero measured gaps.
- Bounded `make benchmark-validation` (`-O2`): 600 scheduled sessions, one
  series, 25 folds, 100 training and 20 test sessions plus eight warm-up
  sessions per fold, 32 raw/admitted candidates per fold. Per policy: 800
  training evaluations, 25 selected tests and 80,700 charged slot releases.
  Measured sequential 0.962 s (832 training candidates/s), four workers 0.701 s
  (1,141/s), combined process wall 1.678 s and peak RSS 11,712 KiB. These are
  local observations, not performance thresholds or portability guarantees.
- No live/private data or services, brokerage code, or continuous-capital
  portfolio was used. No cross-toolchain equality of approximate metric
  identities is asserted. External code is trusted, and caller-provided
  provenance and availability may not reflect acquisition vintage. Hosted CI
  and independent review status are tracked on the PR.