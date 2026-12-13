# MARKET-DOC-002 — Complete the core Ada API documentation

Documents `Market`, `Market.Bars` and `Market.Fixtures` to the
[documentation standard](../documentation-standard.md), with no change to
their code. Campaign status and findings:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-002-core-packages).

## Identities

| Item | Value |
| --- | --- |
| Branch | `docs/market-doc-002-core-api` |
| Start (`origin/main`, MARKET-DOC-001 merged as PR #23) | commit `54779627c81f45574e9c7afe987c977eacddb10b`, tree `c217e83a92bcfcba0fa4a16f654c1cb3ca05e9c9` |
| Base after rebase (`origin/main`, STRATEGY-001 merged as PR #24) | commit `260d8e216c4b8cbf6dd1e3f336d9d634070eb402`, tree `f01b4afaeae1418500cfa2883038230437bb1f51` |
| GNATdoc | 26.0.0 (20260415), Alire release binary (`toolchain.json`) |
| Enhancer | ada-gnatdoc-enhancer 0.1.9 (pinned wheel) |
| Compiler for checks and probes | Debian GCC/GNAT 14.2.0 |
| Final commit and tree | Recorded in the PR, with hosted CI |

STRATEGY-001 merged while this task was in progress. The single local commit
was rebased onto it; only the Makefile `.PHONY` block conflicted, and both
lines are kept. STRATEGY-001 changed nothing under `src/` and added the
measured `Market.Strategies` and `Market.Strategies.Runner` with no coverage
gaps, so its `main` still had 513 accepted gaps (measured in a scratch
worktree of `260d8e2`). The figures below are for the rebased tree; token and
checksum comparisons use `260d8e2` as the base.

## Changes

| File | Change |
| --- | --- |
| `src/market.ads`, `src/market-bars.ads`, `src/market-fixtures.ads` | Comments and layout only |
| `docs/gnatdoc/coverage-baseline.txt` | 106 resolved lines removed (513 → 407), none added |
| `docs/gnatdoc/ada_specs.py`, `docs/gnatdoc/docs.py`, `Makefile` | `make docs-tokens`: code token comparison with a base revision |
| `docs/gnatdoc/tests/test_docs.py` | 3 tests for the token comparison (23 in total) |
| `docs/documentation-standard.md` | Placement rules found in this task: description before pragmas; enumeration layout |
| `docs/api-documentation.md` | `make docs-tokens` |
| `docs/gnatdoc-campaign-progress.md` | MARKET-DOC-001 merged; MARKET-DOC-002 coverage, review, findings, backlog |

No declaration, aspect, body, test program, signature, GPR, Alire
dependency or tool pin changed.

### Comment layout

- `Market`: the description precedes `pragma Pure;`. A comment after the
  pragma is ignored by GNATdoc, which then shows the SPDX header.
- `Market.Bars` and `Market.Fixtures`: a package description followed by a
  blank line, so it is not also attached to the first declaration (the
  baseline's `Market.Bars` defect).
- Enumerations: `type T is (` with a comment above each literal. GNATdoc
  drops a snippet line that starts with `(--` (finding G1).
- Each overload (`Image` ×3) and each accessor has its own description,
  `@param` and `@return`. Operations that raise list `@exception`.
- The group comments of the baseline (above `Validate_Symbol`, above
  `Parse_CSV_Row`, above `Load`/`Inspect`, and the `Price` comment that also
  covered volume) were replaced by per-declaration contracts.
- No multi-line examples. The only code in comments is one-line call forms
  such as `Parse_CSV_Row (To_CSV (Item)) = Item`.

## Evidence

Each claim comes from a body, a test, a consumer or an executed probe.
Probes were scratch Ada programs and synthetic CSV files built against the
unmodified library (base commit). They are not committed.

| Topic | Documented behavior | Evidence |
| --- | --- | --- |
| `Market` | Pure; no declarations; children per library | `src/market.ads`; GPR source directories; `docs/architecture.md`, `docs/replay.md`, `docs/incremental-collection.md` |
| `Price`, `Volume` | Grid 1e-8, 18 digits, symmetric range; negatives and zero representable but rejected by `Create` | Declarations; `Create` (`market-bars.adb:88–94`) |
| Numeric text | One or more digits, optional `.` and 1–8 digits; leading zeros accepted; sign, exponent, `_`, leading or trailing `.`, 9 digits and values above the maximum rejected | `Validate_Decimal` (`:111`), `Parse_Price`/`Parse_Volume` (`:134`, `:143`); tests (NaN, `1e2`, excess precision, out of range); probe (`.5`, `+5`, `-5`, `5.`, `1_000`, `0100.5`, `10000000000`) |
| Truncation | Client conversions to `Price` truncate toward zero; the package performs none | Ada RM 4.6(31); probe: `Price (Long_Float'(1.000000019)) = 1.00000001`, `Price (-1.000000019) = -1.00000001`; body converts only text through `'Value` after `Validate_Decimal` |
| Provenance | Valid pairs; adjustment unchecked; texts are exact lowercase | `Create` (`:95–97`), `Parse_Source`/`Parse_Feed`/`Parse_Adjustment` (`:152–185`); tests (mixed feed, unknown adjustment); probe (`SIP`, `Alpaca`, ` alpaca`, `all_adjustments` rejected; synthetic with split accepted) |
| Alpaca meanings | `iex`, `sip`, `raw`, `split`, `dividend`, `all`; no `spin-off` literal | Alpaca historical bars reference (`docs.alpaca.markets/us/reference/stockbars`), attributed to Alpaca in the comments; `docs/historical-api.md` |
| Symbols | 1–32 characters, first `A`–`Z`, then `A`–`Z`, `0`–`9`, `.`, `-` | `Validate_Symbol` (`:21`); test (lowercase); probe (`BRK.B`, `BRK-B`, 32 and 33 characters, `1A`, `.A`, `A_B`, empty) |
| Timestamps | Exact 20-character UTC form, 0001–9999, Gregorian leap rule, no leap second; any index bounds | `Validate_Timestamp` (`:32`); tests (`+00:00`, hour 24, 2024-02-29); probe (1900-02-29, 2000-02-29, 2026-04-31, year 0000, second 60, lowercase `t`/`z`, fractional seconds, bounds 5..24) |
| `Create` order | Symbol, timestamp, positive prices, high/low, volume, provenance; values stored unchanged | `Create` (`:73–109`) |
| `Bar` | Unknown discriminants; copies independent; `=` compares all fields; accessor bounds 1..N and 1..20 | Private record; probe (copy, equality, bounds) |
| Stream attributes | Not validated | Probe: `Bar'Output` (76 bytes), opening price patched to -5.00000000, `Bar'Input` returned it, `Parse_CSV_Row` rejected its `To_CSV` text |
| CSV row | Ten comma-separated fields, no quotes, CR or LF, spaces trimmed (not tabs), no empty field, header rejected | `Parse_CSV_Row` (`:188–218`), `Trim` (`:11`); tests (missing and extra column); probe (spaces, tab, quote, CR, header line) |
| `To_CSV` | Eight fractional digits, no spaces; round trip; at most 182 characters | `To_CSV` (`:236`), `Decimal_IO.Put` with `Aft => 8`; tests (round trip, boundary row); probe (`0.00000001`, `0.50000000`; longest row 182 characters) |
| Diagnostic order | Unspecified when several fields are invalid | Probe: an invalid `open` and `close` reported `close` |
| Fixture rules | Header, rows, provenance consistency, per-symbol strict order, interleaving, extrema | `Read_Rows` (`market-fixtures.adb:30–120`); tests (4-row fixture, duplicate and non-monotonic timestamps, mixed feed, header only); probe (interleaved file: first 14:29 from row 2) |
| Messages | `path:line: reason`; line 0 for empty input, 1 for the header | `Fail`; test (`missing_field.csv:2: CSV row has an empty field`); probe (`CSV:0: empty file`, `CSV:1: fixture has no bars`) |
| `Load`/`Inspect` | Text_IO, one CR removed, one trailing empty line ignored, BOM rejected, file closed, other exceptions wrapped, no limits | `Read_File` (`:122–140`), `Without_CR` (`:22`); probe (CRLF, no final LF, one and two trailing blank lines, blank middle line, BOM, doubled CR, missing file, directory → `a-textio.adb:870`) |
| `Inspect` memory | Last timestamp per symbol only | `Inspect` calls `Read_File` with `Keep_Rows` false (`:171–177`); `Read_Rows` keeps a map of last timestamps |
| `Parse` | Canonical rows, LF on every line, no CR, lines up to 256 characters, messages without input, limits | `Parse` (`:142–161`, window `Natural'Min (256, ...)`), canonical branch (`:75`, `:113`); probe (256 accepted by the scan, 257 rejected, no final LF, blank line, CRLF header and row, `Max_Rows`/`Max_Symbols` 1–3, shifted `Content` bounds) |
| `Parse` outputs | Cleared first; partial on failure; `Symbol_Count` 0 until success | `Rows.Clear; Result := (others => <>)` (`:50–51`), `Symbol_Count` set at `:119`; probe (pre-filled outputs after header, row and limit failures) |
| Consumer use | Caller bounds `Content`; outputs discarded on failure | `services/market_data/src/local/market-data_access-exports.adb` (`Validate_CSV`) |

Not claimed: calendar, session or market-hours completeness; which instant
of an interval a timestamp names; task safety beyond "no state; synchronize
shared objects"; any property of IEX, SIP or an adjustment beyond what the
producer states.

The committed tests do not cover every documented edge case. Probe-only
behaviors include `Parse`'s line limit, partial outputs and diagnostics,
tab handling, trailing blank lines and stream attributes. A follow-up could
turn them into regression tests; the behavior proposals are in the
[campaign notes](../gnatdoc-campaign-progress.md#behavior-findings-and-proposals).

## Semantics preservation

**Token comparison.** `make docs-tokens` (`TOKEN_BASE` defaults to `origin/main`, here `260d8e2`)
lexes every changed `.ads`/`.adb` file with the inventory lexer
(`ada_specs.code_tokens`). That lexer treats string literals (including
doubled quotes) and character literals as single tokens, so `--` inside them
is not a comment. The target compares `(kind, text)` sequences with the base
revision and fails if a file was added or deleted.

| File | Code tokens | Comment lines (before → after) |
| --- | --- | --- |
| `src/market-bars.ads` | 399, identical | 14 → 236 |
| `src/market-fixtures.ads` | 196, identical | 11 → 106 |
| `src/market.ads` | 12, identical | 1 → 16 |

The new tests check that comments and layout are ignored and that edits a
line-based `--` filter would miss are reported: inside `"a--b"` and
`"say ""--"" now"`, in `'-'`, in a literal list and in identifier case.

**Compiler oracle.** Independently of that lexer, the base and documented
sources were compiled with GNAT 14.2 (`-gnat2022 -gnata -gnato -gnatf -O0`,
the project's switches without `-g`). GNAT's source checksums ignore comments
and layout. Every `U` and `D` checksum in `market.ali` (3), `market-bars.ali`
(77) and `market-fixtures.ali` (86) is identical. `market.o` is
byte-identical. In `market-bars.o` and `market-fixtures.o`, the only
differences are source line numbers that moved:

- 10 immediate operands passed to runtime check routines such as
  `__gnat_rcheck_PE_Finalize_Raised_Exception` and
  `__gnat_rcheck_CE_Overflow_Check`. Lines 74/75 of `Bar` became 306/307, and
  lines 17/20/21 of `Summary` became 53/61/64.
- The string `instantiated at market-fixtures.ads:12`, which became `:36`.

## Coverage

| | Before | After |
| --- | --- | --- |
| Gaps (baseline) | 513 | 407 |
| `Market` | license header, 1 gap | present, 0 |
| `Market.Bars` | shared description; 4/29 declarations, 0/58 elements; 84 gaps | 29/29, 58/58, 0 |
| `Market.Fixtures` | license header; 2/6 declarations, 0/16 elements; 21 gaps | 6/6, 16/16, 0 |
| Public "not documented" warnings, coverage build | 500 (also on `260d8e2`) | 397 |
| Public warnings, published build | 220 (83 Bars, 20 Fixtures) | 117 (0 in the three files) |

`make docs-coverage-baseline` reported `0 added, 106 removed`, and the diff
of `coverage-baseline.txt` has only deletions: 1 `Market`, 84 `Market.Bars`
and 21 `Market.Fixtures` lines. `make docs-coverage` then reported no new
gaps.

## Generated documentation review

Native output (`build/docs/native`) and the enhanced site were inspected for
the three pages.

- **Native pages.** A dump of every entry shows the package descriptions,
  every declaration description, 30 + 7 parameters, 19 + 2 return values,
  9 literals, 7 components and the `@exception` entries, all attributed to
  the right declaration, and no group comment shared by two declarations.
- **Changed site files.** Of the 20 site files, only the three pages, the
  search index and the two files that embed their digests (`api/index.html`,
  `api/presentation.json`) changed. Native output changed only in the three
  pages.
- **Chromium.** Playwright 1.65.2 ran a scripted check over loopback HTTP
  (53 checks, all passed):
  - descriptions and the absence of the SPDX header;
  - parameters, returns and exceptions of every operation, and the three
    `Image` overloads as separate entries;
  - enumeration snippets with the opening parenthesis, and literal and
    component documentation;
  - the `Price` type link within the page and `Data_Feed` across packages;
  - search for `Parse_CSV_Row`, `transactional`, `Investors Exchange` and
    `Symbol_Count`;
  - light and dark theme in both the shell and the document frame;
  - no external requests and no console errors.
- **Screenshots.** Light and dark screenshots of the `Market`, `Market.Bars`
  and `Market.Fixtures` pages, plus a search screenshot, were inspected and
  are not committed.
- **Reproducibility.** `make docs-check` regenerated the site byte-identically:
  site `9546361d5ac7777ccdfcbacbbc3155977d1701c078c23959fc632ce5098d95b0`,
  native `9938969197ad04649d6e2ad09f4fb5c3bc14c07850ba9e037d490ed4ba9da16d`
  (start commit: `48d3a6dd…`, `8f077d49…`). The rebase onto STRATEGY-001
  did not change either digest.

Observed limitations (campaign notes U4, U5):

- Package descriptions are not in the package search records; the
  `Market.Bars` description is searchable only through the `Price` record.
- `Market.Bars.Bar` in `Bar_Vectors`' actuals and `Bar_Vectors.Vector` are
  not linked.

## Qualification

Run on the working tree of the final commit.

| Check | Result |
| --- | --- |
| `make test` | 43 market checks; CLI checks passed |
| `make test-indicators` | Indicator suite passed; reference comparison within tolerance |
| `make test-replay` | Replay tests passed |
| `make test-strategies` | Strategy tests passed (added to the Debian CI job by STRATEGY-001) |
| `make check` | Passed |
| `make test-docs` | 23 tests passed |
| `make docs-check` | 10 packages, 20 files, 339 links, 85 search records; regeneration byte-identical |
| `make docs-coverage` | 407 gaps = baseline; warnings 397 public, 48 private-unit, 27 private-part |
| `make docs-inventory` | 69 specifications classified (66 before STRATEGY-001) |
| `make docs-tokens` | 3 changed Ada files; code tokens unchanged |
| GNAT checksum comparison | Identical (above) |
| `git diff --check` | Clean |
| `test-alpaca`, `test-storage`, `test-sync`, `test-filesystem`, `test-data-access`, `test-export-import`, `test-replay-sqlite` | Not run locally: they need Sparrow through Alire, and this host has no Alire workspace (setting one up would download a toolchain). The hosted Alire job runs them; results are in the PR. |

## Limitations

- Probe programs and screenshots are scratch artifacts, summarized here and
  not committed.
- G1 has not been reported to GNATdoc, and U4 and U5 have not been reported to
  the enhancer. Filing them is outward-facing and left to the maintainer.
- `make docs-tokens` proves only that code is unchanged. The comments'
  accuracy rests on the evidence above and on review.
