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
Decimal square roots, exact rational differences and normalized binary readings
(R1 below replaces the original absolute tolerance). Decisions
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

## R1 — precision, evidence and detection corrections

Independent review of `c07285fd681959246f3db2e09178c37c3b2fcae8` held the
change for three findings. Each was reproduced on that revision first.

**Financial distributions.** The running mean and unshifted Welford update
lost information that the session engines keep. Equity paths in USD quanta,
held through real portfolios and passive comparisons:

| Path | Quantity | Exact | Reviewed | Corrected |
| --- | --- | --- | --- | --- |
| `[1, X, Y, Y]` against `[1, 1, 1, X]`, X = 127·2^52, Y = 2^59 | active mean | 1/381 = 2.62467191601049869e−3 | 0 | 2.62467191601049869e−3 |
| `[4807526976, 7778742049, 12586269025]` | sample deviation | 1.89083617383938233e−20 | 0 | 1.89083617383938233e−20 |

All four distributions now sum exact fractions truncated at 168 decimal
places, as `Performance.Relative` does, and round once after cancellation.
Sign counts, extrema, availability and the N−1 denominator are unchanged. An
exactly zero sum reports a zero mean, where the engines keep a truncation
residue near 1e−108 or 1e−168. No simulation, framed field or identity uses
these values, so no digest or golden output changes. The daily
`Market.Validation.Regimes.Analysis` and the reference volatility window keep
their documented floating recurrences; they are outside this correction.

The oracle adds 132 exact equity paths of one to eight sessions: both paths
above, near-equal, constant, singleton, mixed-sign, zero-equity and 35-digit
cases, and 120 generated ones. Expected values come from `Fraction` and
70-digit `Decimal`; tolerances are relative to the value, never absolute. Both
whole-session engines are compared on the same paths. The reviewed binary
fails 40 of the 132, and 12 means of the original 248 experiments.

**Oracle evidence.** The original comparison allowed 2e−17 absolutely, so
values that contradict their own record were clean, and larger ones were
credited as discrepancies. Values that follow from exact fields of the same
output (returns, extrema, singletons, coverage, episode lengths, drawdown
magnitudes, signs, availability, retained decisions, feasible deviations) now
reject the campaign when wrong. Digests, readings, means and deviations that
are possible but wrong stay discrepancies. Controls run each impossible value
alone and beside a genuine digest discrepancy.

**Mutation detection.** An identity fault was credited from its first
diagnostic; one wrong clock digest in 248 experiments sufficed. The oracle now
returns every discrepancy, with a separate bounded sample for people. Credit
needs valid evidence and an ordered list equal to the model's prediction for
the omitted field: 248 `clock/3` and 496 `report/3` for the reference or the
threshold, 496 `report/3` alone for the parent. The counts derive from the
fixtures and the identity dependencies. Seven compiled faults for the
accumulators join the original thirty. A first campaign on `ca104e9` refused
one of them, 18 decimal places, because it raised `lost dispersion` where
`cancelled mean` had been declared: 1/127 happens to truncate closely enough
there, while the two near-equal returns collapse. Only that declaration was
corrected, and the complete campaign was repeated.

**Integration.** Main `3ce0d890567e7a90e93ced6fe7231a97b88a050f` (WEB-009 and
SECRETS-004) is merged normally. Only guide digests conflicted; both
inventories are kept and the digests regenerated with the repository tool.
VALIDATION-015 (#92) is still open and is not included.

**Cost.** The [benchmark record](VALIDATION-016-benchmark.txt) holds the
original run and a new pair, reviewed then corrected code, on one host. That
host ran both slower than the original record, so compare within the pair. At
1,000 sessions of five minutes, where accumulation matters most, attribution
rose from 62.840 to 69.053 ms for a ledger and from 19.181 to 29.785 ms for a
pair, about 6 and 11 microseconds per session. At 250 sessions of 240 minutes
the ledger measured 805.176 then 746.142 ms and the pair 89.004 then 98.589 ms;
the ledger difference is run-to-run noise. Retained heap differs by less than
1 KiB in every cell. The integer sums are temporary and not retained.

**R1 qualification.** System GNAT, pinned Alire and the benchmark ran on
`ca104e9bce834f957d9c3aba0fa0eee7e1da8409`; the complete 37-fault campaign ran
on `1e97ba7524c856298e0def8cb4eccaa131ffddd6`, which differs only in one
declared mutation reason and these records. Later commits change only `docs/`.
The pull request records lane results and final identities.

## R2 — remaining oracle evidence corrections

Independent review of `202c50a98f52dcc450a82c68d87a5677706cb977` confirmed the
R1 production correction and mutation detection, and found two defects in the
Python oracle. Both were reproduced on that revision first, through its functions
and its command line, by altering one value of real program output. R2 changes
only the oracle, its controls and these records. No expected value changed.

| Altered value | Reviewed oracle | Corrected oracle |
| --- | --- | --- |
| ±2^−350 as an engine deviation or tracking error of constant returns (path 7) | clean | invalid evidence |
| ±2^−350 as the engine mean of entirely flat returns (path 7) | clean | invalid evidence |
| `16089125464937546488p-63` as a 252-period volatility (experiment 34, decision 3) | clean | discrepancy |
| zero volatility of a LOW window that varies (experiment 4, decision 4) | discrepancy | invalid evidence |
| each of 76 annualized volatilities moved by 2e−15 of its largest return, up or down | 74 clean, 2 invalid | 74 discrepancies, 2 invalid |

**Engine residue.** The allowance for a nonzero value where the exact value is
zero covered deviations as well as means, below 1e−100 for every engine. Only a
mean can keep a truncation residue. The oracle now predicts it: the sum of the
exact returns, each truncated at the engine's own last place (108 for the ledger
and passive engines, 168 for the relative one), over their number. A mean of
exactly zero may read zero or that value. Entirely flat returns truncate nothing,
so any nonzero mean is invalid. Deviations and tracking errors must be
nonnegative, exactly zero for constant returns and feasible for the known range.
A lost dispersion or a slightly wrong deviation stays a discrepancy.

**Volatility tolerance.** Annualization multiplies the reading and its error by
the square root of the periods, but the allowance was multiplied by the periods
themselves, 15.9 times too much at 252. The check is now the exact comparison
`(value - exact)**2 <= periods * (2e-17 * largest return)**2`, and a zero is
never merely inexact. The single-period constant is unchanged. A zero reading
must also be feasible: the recurrence's error has to be able to hide the
window's range. Distributions sum exactly and have no such allowance, so a zero
there remains a lost-precision discrepancy unless the printed extrema differ.

**Controls.** The 14 existing controls are unchanged. Five new ones fail on the
reviewed oracle. They cover every engine deviation of the 132 paths, both
residue scales, one unit in the last place of every nonzero volatility, all 76
annualized readings in both directions, and both sides of the new bound. Each
kind of invalid evidence runs alone and beside the complete consequences of each
of the three identity faults, through the mutation judgment itself. Those faults
keep their exact ordered lists: 248 `clock/3` and 496 `report/3` for the
reference or the threshold, 496 `report/3` for the parent.

**Integration.** Main is merged normally, twice. `c9939ffaa7e5cfaf1c5170d65823c70f1d8ff264`
brought VALIDATION-015 (#92), beside WEB-009 and SECRETS-004. All lanes passed on
that merge, `56891eef68937e46e6785136acd000a93ba51019`, but main then moved to
`f0c61adeafd6265e5be140daa4d8b8137dce18b9` (#97) before delivery. #97 changes only
comments in Ada files, and publishes the `market_validation` library. The four
regime packages are therefore published with it: they join the publication lists
and the landing page, and their guides link to them. Six of their operations
(`Classify`, `Identity`, `Summary`, `Frequency` and both `Attribute` overloads)
name types through a parent, a renaming or the unpublished `Market.Optimization`,
which the enhancer does not resolve. Each has one matching body and is listed in
`unresolved_body_links`, like the existing entries of that kind. No Ada file of
this change was edited. Shared lists keep both features; publication evidence was regenerated
with the repository tool. Both merges change files that the mutation campaign
copies and builds, so all 37 faults run again on the final merge instead of
retaining the 34 directed results. The pull request records lane results and
final identities.
