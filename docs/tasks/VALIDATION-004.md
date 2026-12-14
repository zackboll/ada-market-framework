# VALIDATION-004 qualification ledger

## Base and delivery

- Initial refreshed `main` and merged PR #55: `01803280dea87762b641a105ca244c6bfffe3e71`, tree `cec260eabc5dbd0080385ab057088089a03328b9`. PR #56 was open at audit, then merged during implementation.
- Reconciled base (PR #56): `9e8d2750b506631494a6ea575d0cebd4bc9efdec`, tree `23c81e3e6e57333df121355f3b2589eae2f21753`.
- On the initial tree the pinned Alire portfolio, performance, allocation,
  replay, optimization, validation, external Ada, research and research browser
  regression sequence passed through `docs-guard`. The first documentation
  build stopped because `gnatdoc` on `PATH` was not the pinned binary. The
  final documentation checks use the installed matching Alire binary.
- The PR delivery note records the exact HEAD, local integration tree and
  GitHub trial merge tree. These cannot be embedded as self-referential Git
  hashes in this file. Hosted status is tracked on the PR; local success is
  not evidence of a hosted pass or independent approval.

## Design and exact evidence

- `Performance.Relative` consumes only exact completed observations. It checks
  alignment before stats, reuses `Performance` for the absolute curves, and
  keeps one owned row per session. `Benchmarks` executes cash or a one-time
  fixed/allocated target through the existing portfolio engine. Allocation is
  an all-in budget estimated at a slippage-adjusted completed close. No
  opening price is available at the initial decision. No forced EOF sale.
- `Validation.Benchmarks` borrows the archived active ledger via
  `Visit_Portfolio`, runs one passive ledger across the held-out interval, and
  partitions the exact evidence by fold. Factory and callback counters show
  no archived strategy or sweep was run again. Tests inspect carried capital
  and pending targets, and the result is read after input finalization.
- Exact fixture: a 9-share buy at a 9 USD open costs 81.81 USD notional,
  1.8181 USD commission and 0.81 USD slippage; the prior 12 USD open defers.
  EOF remains invested with 106.3719 USD equity. With 100 USD funding and the
  same fees and slippage, the maximum estimated initial allocation target
  is 9.70493088 shares; another quantum exceeds the budget.
- The continuous demo reconciles active equity `100 → 110.60 → 82.60` and
  passive equity `100 → 100.80 → 102.80`. It independently checks relative
  drawdown `1 - (74.60 × 98.80)/(102.80 × 118.60)`, from paired ordinal 2
  to 7 across the boundary. A second passive replay defers the original
  target through fold one and fills it in fold two without a new decision.
- Exact trace fixtures are unchanged. Continuous identities on the checked
  scenario remain `6ff9d7629a21cc4894b0c645fe8294ff886b1a8824262149c4a5df8a49dbcf0e`
  and financial trace `574ed6e889cfa665637edda46a7cc8713e36bd859a8094e1ee2ac2f4681bb66a`.
  New identities hash exact observations, policy, finance, replay and schedule
  evidence, not approximate relative analytics or timings.

## Qualification

The Python oracle independently evaluates 54 expected metrics via rational
arithmetic and 70-digit Decimal roots and powers, and checks the execution
rounding boundary independently. Its ratio tolerance is `2e-13 × max(1,|x|)`;
monetary assertions are exact on the Ada grid. Tests cover capital and
calendar mismatch, duplicate and reversed observations, negative amounts,
empty and singleton series, zero prior equity and later recovery, constant and
identical returns, sub-mantissa active variation at large funding, real stale
valuations, distinct benchmark keys, and budget rejection. The continuous
regression checks no isolated warm-up mark is imported into a missing first
live release; production continuous execution code is unchanged.

`alr -n exec -- python3 -B validation/tests/mutate_benchmarks.py` builds each
mutation in a disposable copy. Each compiled and was rejected at runtime:

| Mutation | Rejection |
| --- | --- |
| Move benchmark return by one session | Period diagnostics |
| Truncate an unequal evaluation range | Range mismatch accepted |
| Divide beta by strategy variance | Oracle beta |
| Use population tracking error | Oracle tracking error |
| Annualize IR by periods | Oracle information ratio |
| Subtract absolute drawdowns | Oracle relative drawdown |
| Reset benchmark at fold boundaries | Exact carried funding/cost assertion |
| Treat unavailable returns as zero | Undefined return count and metric availability |

Local regression used Alire 2.1.1 with the pinned GNAT 14.2.1 and GPRbuild
25.0.1 releases. Covered core and CLI, indicators, replay including SQLite,
strategy/reference strategy, portfolio accounting/performance, sizing and
allocation, optimization/parallel and external Ada, independent validation,
cost sensitivity, continuous validation, named-GPR benchmark consumption,
compiled examples, and the research CLI/terminal. The initial local
documentation results did not qualify the delivered Git inventory; see R1
below for the failure and clean-checkout results. No real data, network
providers or private applications were used in benchmark qualification.

## Linux characterization

One run of `make benchmark-validation-benchmarks` on the pinned toolchain
covered 2,016 scheduled sessions and eight synthetic instruments. It retained
2,016 paired rows × 240 payload bytes = 483,840 bytes (excludes container and
summary overhead). The passive simulation took 0.01265 s, capture 0.000403 s,
alignment 0.000030 s, analytics 0.06798 s, and the full first comparison
0.16536 s. Process elapsed 0.741 s includes replay generation, the original
active run and a deterministic repeat comparison. Peak RSS was 16,416 KiB.
No time or memory thresholds are asserted. Both comparisons produced ID
`e7b9eb904f0a1f480d4e5b590887df2da02052082fdefa9235aa6ca2cd559bae` and passive
trace `157ee45209144bf0cce202842231113ba9556b6e3b113b9d2a29ebcef71c6e95`.

## Limits and review

One benchmark per call. An independently reset experiment is not a continuous
curve. Relative wealth and drawdown ordering are approximate; exact period
ordering and money are not. The low-level equity API cannot prove the caller
did not omit the same scheduled record on both sides. Raw-price returns omit
dividends, corporate actions and cash yield. Neither capture nor regression
implies significance or suitability. CLI, HTTP, GUI and trading are unchanged.

Independent ChatGPT technical review is requested against the exact PR HEAD,
including alignment, execution causality, numeric availability, and artifact
identity. No self-approval, merge or auto-merge.

## R1: Hosted documentation inventory correction

The API documentation workflow failed on reviewed HEAD
`8387b72eecaece1b8c31eb07338b3b8ca397838d` and its [PR trial merge run][r1-ci].
`ScopeTests.test_every_tracked_specification_is_classified` failed at line
1103: the tracked measured set contained three packages missing from the
expected set. Both hosted documentation browser jobs were skipped after the
GNATdoc jobs failed. The offline Ada and production terminal jobs passed.
Refreshed `origin/main` remained at the reconciled base above.

The earlier local documentation log preceded staging the new files. The
inventory enumerates `git ls-files`, so it omitted the new untracked sources
even though the coverage tool scanned them on disk. A clean checkout of the
reviewed HEAD reproduced exactly one failure in the 95-test suite. With
the same checkout but a temporary index populated from the base, the focused
test passed and the inventory reproduced the earlier counts of 110
specifications and 176 bodies. The real index listed 113 and 181.

R1 adds only `Market.Backtest.Benchmarks`,
`Market.Backtest.Performance.Relative` and `Market.Validation.Benchmarks`
to the exact expected set. It changes no classification, coverage baseline,
production source, canonical fixture, or observable contract.

Clean integration checkout results with pinned GNATdoc 26.0.0:

| Check | Result |
| --- | --- |
| `make test-docs docs-guard` | 95 tests passed; no regressions, no historical gaps admitted |
| `make docs-check docs-inventory docs-browser` | Byte-identical regeneration; 113 specs and 181 bodies classified; Chromium checked 141 source links and 19 source pages |
| `alr -n exec -- make docs-coverage` | 74/74 packages documented, including all three benchmark packages; zero gaps and zero accepted gaps |
| `alr -n exec -- make test-validation-benchmarks test-external-validation-benchmarks` | 54 independent ratio checks, exact execution assertions and named-GPR consumer passed |

The PR records the corrected HEAD and verified trial merge tree separately;
hosted status and independent re-review are tracked against that HEAD.

[r1-ci]: https://github.com/zackboll/ada-market-framework/actions/runs/49199714516/job/151354153207