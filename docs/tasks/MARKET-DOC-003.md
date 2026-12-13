# MARKET-DOC-003 — Complete the technical indicator documentation

Documents `Market.Indicators` and its public children `SMA`, `EMA`, `RSI`,
`MACD`, `Bollinger` and `ATR` to the
[documentation standard](../documentation-standard.md), with no change to
their code. Campaign status and findings:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-003-indicators).

## Identities

| Item | Value |
| --- | --- |
| Branch | `docs/market-doc-003-indicators` |
| Parent | `main` at commit `a53ec94762d3d7675f2141468e6a5105ec975728`, tree `cc5be4438b38265cebb3913c49db27149dd8f01b` (MARKET-DOC-009, PR #26, merged after BACKTEST-001, PR #27) |
| Original parent, before restack 1 | `docs/market-doc-009-pages` at `d5d254b667727fd267bc1e680a7424b05a15af70` on `main` `7b2aace712694919778896dd4aa581b356fde149` |
| GNATdoc | 26.0.0 (20260415), Alire release binary (`toolchain.json`) |
| Enhancer | ada-gnatdoc-enhancer 0.1.9 (pinned wheel) |
| Compiler for checks and probes | Debian GCC/GNAT 14.2.0 |
| Final commit and tree | Recorded in the PR, with hosted CI |
| Merged (recorded by MARKET-DOC-005A) | PR #28 as merge commit `698a5ae8d58e7260e07e0826c7a08957ebff711c` (parents `a53ec94` and the PR head `927b72e`), 2026-12-13 UTC. The `main` push run 49066950528 deployed it; `verify-live` reported the site serving `698a5ae` (23 URLs byte-identical) |

MARKET-DOC-009 and BACKTEST-001 change no indicator source (`git diff
7b2aace a53ec94 -- indicators/` is empty), so the token and checksum
comparisons below against `7b2aace` hold for the new parent.

## Changes

| File | Change |
| --- | --- |
| `indicators/src/market-indicators.ads` and the six public child specifications | Comments only; the two variant records keep their layout |
| `docs/gnatdoc/coverage-baseline.txt` | 124 resolved lines removed (407 → 283), none added |
| `docs/documentation-standard.md` | Discriminants and shared component declarations: `@field` (finding G2) |
| `docs/api-documentation.md` | The SPDX-header limitation now names the three packages it still affects; search limitation U7 |
| `docs/gnatdoc-campaign-progress.md` | MARKET-DOC-003 coverage, G2, U7, remaining backlog, regression count |

The unattached comment before `private` in `market-indicators.ads` (life
cycle, ownership and concurrency) and the old one-line comments above
`Value` and `MACD.Is_Ready` were replaced by the package and declaration
descriptions that now carry those rules.

### Comment layout

- Each package description is the first comment after `package ... is`,
  followed by a blank line.
- The discriminants `Sample.Ready` and `Bollinger.Reading.Ready` are
  documented with `@field` in the type's description. A comment above a
  discriminant is also prepended to the first component (finding G2,
  [ledger](../gnatdoc-campaign-progress.md#market-doc-003-indicators)).
- `Middle, Upper, Lower, Standard_Deviation` and `Line, Signal, Histogram`
  are single declarations. A comment above them would give every name the
  same text, and splitting them would change the code, so each name has its
  own `@field` tag.
- `Rolling` and `Smoothing` are private child units and are not published or
  measured; their comments are unchanged.

## Evidence

Line references are to `indicators/src` bodies; "tests" means
`indicators/tests/test_indicators.adb` unless noted. The probe is a scratch
program built against `gpr/market_indicators.gpr` with the public API only
(not committed); all 26 of its checks passed.

| Topic | Documented behavior | Evidence |
| --- | --- | --- |
| Life cycle | `Initialize` reconfigures any state; `Update`/`Reset` on a never-initialized state raise `Not_Initialized`; `Current`/`Is_Ready` on it report not ready; `Reset` equals `Initialize` with the same parameters | `Require_Initialized` (`market-indicators.adb:6`); every `Reset`; tests (`Stream_Contract`: default ready, update/reset before initialize, reset differs from initialize, reinitialize retained result); probe (default `Reset`) |
| Series binding | First bar after `Initialize`/`Reset` binds symbol, source, feed and adjustment; later bars must match and have strictly later timestamps; `Invalid_Stream` otherwise, state unchanged | `Next_Stream` (`market-indicators.adb:13–38`), applied before any field changes in each `Update`; tests (`Stream_Contract`: duplicate, older, each identity field; rejected bar did not change output or warm-up) |
| Gaps | Periods count accepted bars; time gaps do not reset | Tests (gap of 60 000 s, "gap reset state"); `docs/indicators.md` |
| Rejected `Initialize` | State unchanged | `Checked_Period` and the multiplier and MACD checks run before any assignment; rings are allocated before the old one is freed (`market-indicators-rolling.adb:13–19`); tests (invalid periods after updates); probe (MACD 4/4/3 and Bollinger multiplier -1.0 after updates, compared with a control) |
| `Numerical_Error` | Results checked by `Finite`; Bollinger reachable through a large multiplier; RSI range check is a safeguard; other indicators bounded by the price range | `Finite` (`market-indicators.adb:51`), `Bands_After_Push` (`market-indicators-bollinger.adb:21–40`), RSI range check (`market-indicators-rsi.adb:41`); tests (`Check_Parameters`: `Value'Last` multiplier, transactional) |
| `Value` | Binary, at least 53-bit significand enforced at compile time; 64-bit significand on the qualified toolchains | `pragma Compile_Time_Error` in the specification; `docs/indicators.md` "Precision and resource bounds" |
| `Sample` | Fields only when ready; non-ready access raises `Constraint_Error` | Ada discriminant checks; probe (non-ready `Amount`) |
| SMA | Mean of the last `N` closes, exact integer ring sum, ready at bar `N`, `O(N)` memory, constant-time update | `market-indicators-sma.adb:11–23`, `Rolling` (`Sum_After_Push`, `Push`); tests (hand values: seed 3.0, eviction 3.5 with timestamp); `docs/indicators.md` |
| EMA | Weight `2/(N+1)`; seed is the mean of the first `N` closes; ready at bar `N`; `N = 1` equals the close; compensated recurrence | `Smoothing.EMA_Weight`, `Smoothing.Push` (`market-indicators-smoothing.adb:12–29`); tests (hand values); probe (seed 3.0, next 5.0, `N = 1`) |
| RSI | Wilder smoothing of exact close changes; `100*gain/(gain+loss)`, 50 when both zero; ready at bar `N + 1`; `N = 1` gives 0/50/100; flat bar republishes with the new timestamp; averages still decay | `market-indicators-rsi.adb:15–52`; tests (`Check_RSI_Flat_Tail`, hand value 200/3); probe (`N = 1` cases, `N = 3` ready only at bar 4, flat bar timestamp) |
| ATR | First bar high − low, then the maximum of the three ranges; Wilder seed and smoothing; ready at bar `N`; `Reset` restarts with high − low | `market-indicators-atr.adb:15–30`; tests (hand values: 2.0, 1.5, 3.75 across a price gap); probe (first bar 1.25, gap 4.5, after `Reset` 1.5) |
| Bollinger | Middle equals SMA; population deviation; bands `Middle ± K*sd`; lower can be negative; sd exactly zero for equal closes; `N = 1` bands equal the close; `O(N)` update when ready | `Bands_After_Push` (`market-indicators-bollinger.adb:21–40`), `Squared_Offsets_After_Push` (`market-indicators-rolling.adb:38–54`); tests (hand values: 3, 7, −1); `test_reference.py` (exact-zero dispersion); probe (middle bitwise equal to SMA over 5 windows, lower −10.2, sd 0 at the price limit, `N = 1`) |
| MACD | Both EMAs from the first bar; line ready at `Slow_Period`; signal seeded from line values, ready with the histogram at `Slow_Period + Signal_Period − 1`; `Signal_Period = 1` gives signal = line, histogram 0; offset by the first close | `market-indicators-macd.adb:26–61`; tests (hand values; `Check_Parameters`); probe ((2, 4, 3): line at bar 4, signal at bar 6, equal timestamps; (2, 4, 1)) |
| Complexity and memory | Rings of `8*N` bytes allocated at `Initialize`, freed at finalization; no per-update allocation | `Rolling.Configure`, `Finalize` (`market-indicators-rolling.adb:8–19`); `Buffer` `Component_Size => 64`; `docs/indicators.md` |
| Concurrency | Separate states share no mutable data; serialize calls on one state | States hold only their own record and ring; no package-level variables in the bodies; `docs/indicators.md` |

Accuracy figures are not repeated in the comments. They are in
[INDICATOR-001](INDICATOR-001.md); `make test-indicators` on this branch
reproduced them exactly (for example SMA `9.45480000E-10`, 5.450 % of its
budget).

## Semantics preservation

| File | Code tokens | Comment lines (before → after) |
| --- | --- | --- |
| `indicators/src/market-indicators.ads` | 353, identical | 7 → 88 |
| `indicators/src/market-indicators-atr.ads` | 127, identical | 1 → 54 |
| `indicators/src/market-indicators-bollinger.ads` | 163, identical | 1 → 83 |
| `indicators/src/market-indicators-ema.ads` | 119, identical | 1 → 51 |
| `indicators/src/market-indicators-macd.ads` | 172, identical | 2 → 78 |
| `indicators/src/market-indicators-rsi.ads` | 133, identical | 1 → 63 |
| `indicators/src/market-indicators-sma.ads` | 111, identical | 1 → 51 |

`make docs-tokens` (base `7b2aace`) reports only comments and layout changed.
GNAT 14.2 compiled all nine indicator units (including the private
`Rolling` and `Smoothing`) at the base and on this branch with
`-gnat2022 -gnata -gnato -gnatf -O0`. All ALI source checksums are
identical. Seven objects are byte-identical. In `SMA` and `Bollinger` six
instructions differ: line numbers of the private `State` record and its
controlled `Closes` component (13 → 65 and 15 → 67; 22 → 105 and 24 → 107),
passed by the compiler-generated initialization and finalization procedures.
The shift equals the added comment lines.

## Qualification

| Check | Result |
| --- | --- |
| `make test-docs` | 32 tests passed |
| `make docs-check` | 10 packages, 20 files; links, search records and byte-identical regeneration verified (figures in the PR) |
| `make docs-coverage` | 283 gaps = baseline; `make docs-coverage-baseline` reported 0 added, 124 removed |
| `make docs-inventory` | Unchanged classification (figures in the PR) |
| `make docs-tokens` | 7 files, code tokens unchanged |
| `make test-indicators` | Indicator checks and the 75-digit reference oracle passed; error table identical to INDICATOR-001 |
| GNAT checksum comparison | See above |
| Browser | Chromium on the staged site under `/ada-market-framework/` (figures in the PR) |
| `git diff --check` | Clean |

## Limitations

- Claims about IEEE behavior beyond what the code checks are not made; the
  comments state the finite-result guarantee that `Finite` enforces.
- The RSI range check has no test that reaches it; it is documented as a
  safeguard.
- `Storage_Error` from ring allocation is described but not exercised:
  allocating 4096 entries does not fail on the qualified hosts.
- G2 has not been reported to GNATdoc, nor U7 to the enhancer.
- Exceptions and `Max_Period` are not found by search (U7); the browser
  check asserts this behavior so that a fixed enhancer release shows up as a
  changed result.
