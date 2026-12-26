# VALIDATION-016 — intraday regime attribution

## Design before implementation

Base: refreshed main `1a7236cfe2b2a7c63af048ccdf6edf5eccb861f8`.
No pending feature branch is a dependency. #92 shares CI, Make, examples
and guide inventories; #96 shares guide pins and build files; #97 changes
documentation scope and tooling; #98 shares Make. Reconcile authored inputs
before regenerating publication evidence. Keep all four worktrees untouched.

* REPLAY-002: consume the admitted one-minute clock, not storage or a UTC
  date projection. Require inclusive original evaluation ordinals and an
  explicit represented-endpoint convention: even a sliced reference has
  scheduled endpoints, not necessarily official market closes. Exclude the
  entire current Day from both windows. Never skip a missing endpoint.
* VALIDATION-007: reuse daily policy, enums, coverage, optional metrics,
  exact price-grid tests and arbitrary precision contribution types. Use a
  bounded rolling centered-moment queue rather than rescanning history.
  Frame the full evaluation clock separately so validation needs no retained
  minute tape. Reference replay digest plus canonical slot selects the key.
* VALIDATION-008 through 010: never consult training or selection; no
  adapter from independently funded folds. VALIDATION-011 through 014:
  use typed children like Sources to reach completed continuous ledgers
  and comparisons (also inside sensitivity visitors), retaining origin IDs.
  Statistics.Intraday supplies uninterrupted returns and endpoint indexes.
  Difference ledger balances only there. Paired evidence lacks session costs.
* PORTFOLIO-006/007: reconcile session drawdown against the existing
  performance summary; compare active numerators before rounding. Keep
  all seven buckets, original funding and owned session assignments.
  Admission precedes variable allocation; episode limits apply at onset.
* Qualify with real fixed/account and passive simulations, independent
  chronological Fraction/Decimal and identity reconstruction, malformed
  evidence controls, isolated compiling mutations and density measurements.
  No historical result is assumed to qualify this change.

## Implementation and independent expectations

Design commit `0bb40a39a7addd79159a1c9856d059ebcf184c08`. Executable
candidate `228aec3805ad5a0a25d3e27871b9c89a60685e8e`, tree
`597d8ba5e3a3ec292b22d89de73e71d28e3eb477`. See the
[contract](../intraday-market-regimes.md) and [compiled example](../example-minute-regimes.md).
The rolling implementation combines disjoint block suffix and prefix
moments without subtracting outgoing extremes. Each return enters at most
one prefix and one reversed suffix. The minute clock digest is independent
of side-specific sequence numbers. No daily package, parent trace, golden
file, training, fill, settlement or performance implementation changed.

* A: prior closes 64,64,72,63 give 0,1/8,−1/8, mean 0, sample variance
  1/64, last move −1/8; 64,64,56,63 reverses signs. Equality is High in
  both cases, Falling then Rising. Scaling by four periods doubles sigma.
* B/C: use the actual V11 rolling identity and V13 five-share comparison.
  Two prior represented $64 closes cannot yield two returns; three give
  zero trend and dispersion. Unknown then Sideways_Low therefore receive
  $10 and $11, starting at $100 and $110, both 10%. Passive earns $5 and
  $5.50; excess is $5 and $5.50, active 1/20 and 1/21. The returned report
  outlives the run, passive snapshot and comparison.
* D: V11 account identity, $100 → $130.60 → $99.36. $30.60 − $31.24 =
  −$0.64 net, not gross. Each session pays $1, plus $0.40 then $0.24
  slippage already embedded. First unrecovered session drawdown is
  31.24/130.60 versus 41.24/138.60 at releases. Sensitivity visitor and
  matched scenario preserve validation/comparison origin plus an explicit
  cost outcome digest. Caller is responsible for pairing that digest.
* E/F: strict prior close at −1/0/+1 seconds, missing endpoint and whole
  represented session, gap expiry, price perturbations, split overnight
  clipping, interior clock disagreement, warm-up exclusion, exhausted
  budgets, one-quantum fees, stale flat and held instruments, zero strategy
  and recovering zero benchmark, exact ties, equal highs/lows and an open
  final drawdown. Directed failure checks use named assertions.

## Qualification evidence

`make test-validation-minute-regimes test-external-validation-minute-regimes`
uses checked O0/O2 builds. The independent Python model generates the
calendar and expected structure before reading output, with 70-digit
Decimal square roots, exact rational differences, normalized binary readings
and a 2e−17 absolute/relative tolerance on approximate values only. Decisions
are compared individually, including comparison to the retained volatility.
It treats existing replay, ledger, validation and comparison digests as
opaque inputs; it reconstructs the new clock and both new identities and
the intervening session-source digest. The scenario extension and unusually
late releases are directed Ada checks, not random-oracle coverage.

Per build: 248 synthetic continuous experiments, 1,011 decisions (803
Unknown; Rising low/high 18/78, Sideways 11/20, Falling 21/60), 763 edges,
496 reports, 2,022 assignments, 3,472 buckets and 638 strategy episode
records across both views. 317 wins, 469 losses, 225 ties. 35 single-session
cases and 150 entirely Unknown. Controls reject malformed records both alone
and beside a genuine digest discrepancy. No invalid output counts as a kill.

[Mutation evidence](VALIDATION-016-mutations.txt): 30 isolated O0 faults,
including one-session fold resets, detected only by the declared named
assertion, reconciliation exception or independently recomputed digest.
Both clean controls and byte restoration passed. An exploratory run gave no
credit to two unexpected first assertions; explicit prior-reading and full
window checks now isolate those faults. Clean controls run the full oracle.

[Benchmark](VALIDATION-016-benchmark.txt): Linux x86-64 system GNAT 14.2,
three fresh O2 processes per cell. At 250 sessions increasing density from
5 to 240 releases raised unpaired retained heap from 370,656 to 380,240
bytes; median classification and attribution at 240 were 27.104 and 442.004
ms. Paired attribution at 240 took 43.576 ms and retained 357,584 bytes
including classification. Peak process RSS includes replay, ledger and
comparison preparation. Heap deltas use glibc mallinfo2, include allocator
reuse and omit stack; these are observations, not portable size guarantees.

Qualification uses independent checkouts for Debian, pinned Alire, benchmark
and mutation. The initial documentation inventory assertion correctly
rejected four unlisted measured units; add those names, not a coverage
exception. The delivery PR records final identities, commands, retained
results, publication inputs, trial merge and the single hosted observation.
