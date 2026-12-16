# ALPACA-004 — Exact decimal and exponent normalization

Offline qualification ledger, not an authored site guide. The [profile
guide](../intraday-market-data.md) describes the reader-facing contract.
Base: PR #63 merge `e3bcb29cee74b8e78b75abc065e3f2c88da59a43`.

## Reproduction and correction

The test-only commit `da2a090` exercised `Alpaca.Pages.Decode` before the
production edit. On both system and Alire GNAT, with both schema 1 / `1Day`
and schema 2 / `1Min`, the original 11 intraday tests passed but the new
equivalence test failed on four of nine spellings per profile. The diagnostic
was `price exceeds the supported range`, not an unhandled exception.

| JSON spellings | Before (units of 1e-8) | After (same units) |
| --- | ---: | ---: |
| `123.4`, `1.234e2`, `123400e-3` | 12340000000 | 12340000000 |
| `0.1234e3`, `0.01234e4` | rejected | 12340000000 |
| `123.45678912`, `1.2345678912e2` | 12345678912 | 12345678912 |
| `0.12345678912e3`, `0.0012345678912e5` | rejected | 12345678912 |

An unconstrained string initialized from an Ada slice inherits its bounds.
For `0.1234e3`, the slice starts at 2 but the mixed branch split it at
`1 .. 3`. The resulting `Constraint_Error` became the range diagnostic.
Constraining `Significant` to `1 .. Right - Left + 1` makes the split
relative to the first significant digit. Integral and sub-unit branches
concatenate the entire digit sequence and retain their old behavior. Scale
at least -8 and at most ten integer places imply at most 18 significant
digits. No response workspace, exponent guard, numeric conversion or
exception mapping changed.

## Independent checks

`make test-intraday` runs `test_prices.py`. Each line sent to the Ada batch
probe is a fresh one-bar page with equal OHLC and VWAP, including at both
endpoints. The probe returns the open's `Integer_Value` or the provider
error. Python constructs `Decimal` directly from each spelling and compares
the positive bounds before calling `as_integer_ratio()` so extreme exponents
cannot force enormous integer powers. Integer `divmod` of the numerator
times 100,000,000 by the denominator must leave no remainder. This does not
reconstruct a decimal point or use floating point.

Seed 4004 plus fixed controls produced 12,028 distinct spellings per profile:
both exponent cases and signs, fractional padding, insignificant zeros,
integral, mixed and sub-unit results, ninth-place violations, nonpositive
values, range endpoints and neighbors, exponents of ±100000000000 and long
significands including runs of 2,048 zeros. A full baseline batch comparison
found 1,005 mismatches per profile. After correction, each profile on each
toolchain matched all 7,518 admissions (including exact coefficients) and
4,510 rejections: 48,112 comparisons overall, zero discrepancies.

`Intraday.test_price_fields` varies one field at a time with valid OHLC
relationships. Three spellings per field and profile give 30 verified
acquisitions. Within each triple, raw bytes equal the injected input, raw
SHA-256 hashes and manifest digests differ, normalized CSV bytes agree and
three provenance links reference one exact SQLite bar. Ten ninth-place
failures leave no published or staging archive. Eight OHLC conflicts differ
by one unit after a new earlier row; exit 3, `conflicting_observation` and
identical complete SQL dumps before and after check rollback. VWAP is
validated evidence, not part of financial identity.

## Runtime mutations

Run `alr -n exec -- python3 -B providers/alpaca/tests/mutate_intraday.py`
from a committed tree. The driver exports HEAD, copies Sparrow sources and
configuration without objects, builds and runs the clean controls first,
then restores and rebuilds after each fault. One system rerun with incremental
builds unexpectedly passed the ninth-place mutant. To rule out stale objects
or links, every decimal mutation and restoration now starts with empty
framework object, library and executable directories. Both toolchains compiled and
detected all 11 ALPACA-003 controls and all six new controls. For the latter,
the oracle must fail with the specific input and observed result below;
compiler failures, crashes and unrelated assertions do not count.

| Fault | Input | Observed faulty result (coefficient or error) |
| --- | --- | ---: |
| Original slice bounds | `0.1234e3` | supported range error |
| Decimal point one place left | `123.4` | 1234000000 |
| Inverted exponent sign | `1.234e2` | 1234000 |
| Admit ninth place | `0.000000001` | 1 |
| Admit overflow | `10000000000` | 999999999999999999 |
| Lose final digit | `123.4` | 12300000000 |

## Benchmark

One local `alr -n exec -- make benchmark-intraday` run each on the base and
correction, synthetic input, project `-O0`. Decode is in-process; child RSS
is the largest child high-water mark per workload, not aggregate memory.

| Rows | Decode rows/s before | After | Peak KiB before | After |
| ---: | ---: | ---: | ---: | ---: |
| 390 | 151,053 | 200,225 | 21,456 | 21,420 |
| 1,950 | 199,195 | 194,074 | 25,604 | 25,556 |
| 9,750 | 202,663 | 188,370 | 51,316 | 50,668 |
| 107,250 | 203,835 | 207,262 | 53,712 | 54,068 |
| 1,004,250 | 199,250 | 211,659 | 53,556 | 52,576 |

At 103 archives the corrected run collected 148,428, verified 114,997 and
imported 53,952 rows/s. Smaller samples varied in both directions (including
a 7% decode drop at 9,750 rows); neither cumulative workload showed a
material decode or memory regression. These are observations, not speedup
claims, timing gates or measurements of network performance.

## Compatibility and environment

Debian 13 x86-64, Python 3.13.5 and SQLite 3.46.1. System GNAT 14.2.0
(`gnat-14` 14.2.0-19, GPRbuild package 2025.0.0-4) used a private source
copy of the pinned Sparrow dependencies. Alire 2.1.1 selected
`gnat_native=14.2.1` (GNAT reports 14.2.0) and `gprbuild=25.0.1`.
An initial archive-only export lacked `.git` and could not exercise the
checkout exclusion in the Alpaca and storage suites. In isolated Git clones
both toolchains passed all of these root Make targets without changing that
check:

- `test-alpaca`, `test-intraday`, `test-storage`, `test-sync`, `test-https`;
- `test-data-access`, `test-export-import`, `test-replay`, `test-replay-sqlite`;
- `test-examples` and `test-examples-storage`.

The daily manifest SHA-256 after substituting just the run ID remains
`05011e342b6eb0cec0992ec6e515a44001972842a1f26d6d119c115ea1e73f99`.
Archive checks enforce the original `alpaca-stock-bars/1+sparrow_json/1.0.0`
and `alpaca-stock-bars/2+sparrow_json/1.0.0` identities. No schema, SQLite
v1 key, dataset identity, limit, CLI, service, replay or research code
changed. Only synthetic injected responses and local test peers were used;
no live provider or installed-service qualification is implied.

`make test-docs docs-guard`, `make docs-check docs-inventory`,
`alr -n exec -- make docs-coverage` and `make docs-browser` passed with
the pinned GNATdoc 26.0.0 (20260415): 113 tooling tests, reproducible site,
129 specifications and 211 bodies inventoried, 90 packages with zero
measured or accepted gaps, and Chromium source and guide checks. The
default PATH binary was not the pinned build; `GNATDOC` selected the
matching Alire release. Only `docs/intraday-market-data.md` changed as a
published input. The native/source pin and gap baseline are unchanged.