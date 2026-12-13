# PORTFOLIO-002 — Deterministic portfolio risk and capital allocation

## Revisions and integration

| Role | Commit | Tree |
| --- | --- | --- |
| Starting `origin/main` (PR #38) | `92d321b1206ece57ab66961ec8d27d5a931aa63c` | `c1decb7e06881fea01508acbbe0522f7e727380e` |
| Refreshed qualification base (PRs #37 and #39 merged) | `294a947148b4df16efd76b58d2e33d6ff06fdd4e` | `81ba549f244e99414ddc5b5a1bb317bf2dd2337e` |
| Qualified implementation | `1a20a50b65d6097a8fd11092d832da565131a93e` | `b6442e1dcbf96db22fde11439396265ec9ae2430` |

`git fetch origin main` returned 0 before starting, during documentation
integration, and before qualification closeout. PR #37 added the documentation
guard; PR #39 changed documentation and research specification comments only.
The feature was rebased onto both merged PRs. No code or build depends on PRs
#40–42. The PR records the exact delivered HEAD and tree (including this
evidence file), GitHub's merge-candidate identity and tree comparison, and
hosted status; this file does not embed its own commit hash.

## Public contract

`Market.Backtest.Allocation` adds an owned `Assessment` and `Allocation_Plan`
to the existing `market_backtest.gpr` library. Full release metadata, canonical
keys and the current presence and closing prices must match; the API checks
these values, not a cryptographic identity of the source replay. No new input
can include later observations. No other production Ada unit, versioned trace,
research hash contract, endpoint, or UI changed.

Caps use floored fractions of ledger equity; the reserve uses a ceiling.
Exposure compares per-slot closing-price products rounded up, then summed;
ledger mark values and estimated buy notional and fees use ties-to-even.
Neither equity nor cash changes during planning. Unexecuted sales do not release
exposure or cash. Omitted and ineligible replacements keep their original
targets. The plan books those retained buys before sizing new requests, in
ascending rank and slot order. An eligible replacement removes the old pending
delta; a clipped replacement can publish actual shares to cancel the delta.
Unknown exposure or unknown required buy cost blocks additional purchases.
Stale but usable closes still contribute; the output identifies them as stale.
The [portfolio guide](../portfolio-accounting.md#portfolio-wide-assessment-and-allocation)
specifies diagnostics and assumptions, the [strategy guide](../strategies.md#opt-into-simulated-account-feedback)
shows how to consume `Publish`, and `make demo-portfolio-allocation` runs the
[compiled guide example](../guides/example-portfolio-allocation.md).

## Qualification evidence

- The checked Ada test enumerates 13,500 independent expected-value cases on a
  $1-price tick grid, and runs every case in both request orders. It checks
  accepted and clipped quantities, cap and reserve rounding, fees, priority
  ties, share ceiling and the final exposure and purchase-cost invariants.
- Direct oracles cover explicit rank priority, fixed and proportional fees
  on a slipped price, already-exhausted budgets, maximum coefficients and
  adjusted-price overflow, a positive sub-grid holding with zero ledger
  equity, reserve and aggregate breaches, invalid requests, mismatched release,
  warm-up and repeat planning. A future price perturbation leaves the earlier
  plan row equal and changes the later affordable quantity as expected.
- Multi-release tests cover pending buy retention, eligible replacement and
  cancellation, stale pending and holding marks, an absent-slot zero request,
  a price-appreciation breach that blocks an increase but allows a reduction,
  and no funding from unexecuted sales. A test-only private snapshot copy
  exercises the unmarked holding and unmarked pending paths separately; the
  production runner does not make such snapshots.
- Two identical public example outputs match checked expected bytes. An
  external Ada GPR importing only `market_backtest.gpr` by name builds the
  same example. Existing CLI/REST/ledger tests retain their independent trace,
  metrics and hash oracles. A separate baseline worktree at `b053937` gives
  byte equality for the original portfolio example trace, research demo trace
  and JSON, and the trace, JSON and text outputs for each of four existing
  research strategies against the same synthetic SQLite fixture. For the two
  example outputs the matching SHA-256 values are:
  - Portfolio trace: `81207c585bd144c23ef2f2f0deb88649a2a59f288107c4c1310e9ebf59ca257c`
  - Research demo JSON: `8520ed3b63432cb1664ced1df4a4fa0f9b1d3b4ca1430117d43cb76171820bc2`

### Maximum workload

On Linux x86-64 (AMD Ryzen 9 7945HX), checked GNAT `-O2`, with 32 ranked
requests at every one of 4,096 releases, 131,072 admitted observations and
131,040 executed fills, `benchmark-allocation` measured **0.212 s** in the
runner, **0.254 s** child elapsed, **52,176 KiB** process peak RSS. These are
single-run observations, not guarantees. RSS includes replay, input, ledger,
example strategy and result.

At most 32 work records and 32 rows of assessment and diagnostics are live per
plan; there is no per-session planner history and no search scratch proportional
to quantity. The measured inline plan is 9,056 bytes and the caller's 32-entry
request array is 3,328 bytes, excluding series-string storage and transient
copies. Internal workspace consists of one 32-row scalar work table, the
temporary assessment returned by `Assess` (at most 32 positions), and scalar
search/commitment state; batch key comparisons use transient copies of bounded
series keys. The bounded selection scan visits at most 32 × 32 entries. Each
buy uses at most three sizing searches (one allocation, up to two for reserve
diagnostics), each with at most 60 cost probes. Cap division multiplies only
after verifying the cap is below the maximum candidate's product; estimated
notionals and fees and their 32-slot sums fit checked `Money.Amount`.

### Commands and results

Run from the repository root with Alire 2.1.1, selected `gnat_native=14.2.1`,
`gprbuild=25.0.1`, GNATdoc `gnatdoc_bin=26.0.0`, Python 3.13.5, Node 22.23.5,
npm 10.9.9 and pinned Playwright. `$GNATDOC` below is the absolute pinned
binary path. These offline qualification commands returned **0**:

```sh
TZ=America/New_York alr -n exec -- make -k JOBS=4 test test-indicators test-replay test-replay-sqlite test-strategies test-strategy-clock test-backtest test-portfolio test-reference-strategies test-backtest-cli test-external-research test-examples test-examples-storage test-alpaca test-storage test-sync test-web test-history-web test-indicator-web test-https test-filesystem test-data-access test-export-import
TEST_FIREFOX=1 TZ=America/New_York alr -n exec -- make -k JOBS=4 test-frontend test-history-terminal test-collection-terminal test-synchronization-terminal test-backtest-terminal
alr -n exec -- make JOBS=4 benchmark-allocation
alr -n exec -- make JOBS=4 demo-portfolio-allocation
alr -n build
alr -n run market --args='inspect tests/fixtures/synthetic_bars.csv'
make test-docs docs-guard DOCS_BASE=origin/main
alr -n exec -- make docs-check docs-coverage docs-inventory GNATDOC="$GNATDOC"
git diff --check origin/main
```

The external example probe also returned 0 for build, run and comparison:

```sh
alr -n exec -- env GPR_PROJECT_PATH="$PWD/gpr" gprbuild -p -j4 -P "$probe/probe.gpr" -cargs:Ada -gnat2022
"$probe/obj/example_portfolio_allocation" > "$probe/actual.txt"
cmp "$probe/actual.txt" examples/ada/expected/example_portfolio_allocation.txt
```

The terminal batch verified embedded assets, frontend unit tests, research
REST and 42 Chromium/Firefox tests. Its revision predates the final comments-only
base advance and the late change to the opt-in planner's sizing path; none of
those executables calls the planner. Core regression and documentation were
run after integration. The documentation tooling ran 68 tests, verified 530
links and byte-identical regeneration, classified 89 specs and reported zero
coverage gaps. The existing enhancer restriction on publishing abstract
interfaces still applies; the new package is measured under `market_backtest`.

During development, nonzero runs caught an Ada reserved identifier, invalid
example range syntax, a test exception raised during elaboration instead of
inside its handler, an expected-output fence/newline and the updated measured
package set. The benchmark initially found `/usr/bin/time` absent; it now uses
Python's `resource` module on Linux. An external compile without `-gnat2022`
and a scratch Alire command during parallel cache setup returned 1; the
explicit Ada 2022 probe and serial regression passed.

`test-export-import` skipped the optional reviewed previous client/service
case because those binaries were not supplied; the unprivileged filesystem
run did not exercise foreign ownership. No authenticated data, broker,
deployment or private application checks were run. The allocator cannot promise
exposure or cash constraints at later execution prices or after market moves.