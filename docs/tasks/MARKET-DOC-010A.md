# MARKET-DOC-010A — Document the collection planner

Documents `Market.Collection` (`sync/planner/market-collection.ads`) to the
[documentation standard](../documentation-standard.md), with no change to
its code. The package stays measured only: its publication is blocked by
enhancer finding U1 (MARKET-DOC-010C). Campaign status and findings:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-010a-collection-planner).

## Identities

| Item | Value |
| --- | --- |
| Branch | `docs/market-doc-010a-collection` |
| Parent (stack position 1, MARKET-DOC-005A, PR #29) | `docs/market-doc-005a-storage` at commit `84ac38e01a8d84fc2d1f9385d0ce1d31c982bcd3`, tree `7f9c44880f508795084c85e2a69c24915bad2f84` |
| `main` under the stack | commit `698a5ae8d58e7260e07e0826c7a08957ebff711c` (MARKET-DOC-003, PR #28, merged) |
| Parent before restack 2 | `docs/market-doc-005a-storage` at `c9c10f935fb3a3fe4e9e80948327dd2b638fc804` |
| Original parent, before restack 1 | `docs/market-doc-005a-storage` at `eb5ffa89871f87f7ad6640b05726a52d3381c7dd` on `main` `7b2aace` |
| GNATdoc, enhancer, compiler | As MARKET-DOC-003 |
| Final commit and tree | Recorded in the PR, with hosted CI |
| Merged (recorded by MARKET-DOC-008) | PR #30 as merge commit `3479ad8c8ac5a5dc036de88a8c2eda950597f4de` (parents `eba341b` and the PR head `5773a2a`), 2026-12-13 UTC; its tree equals the PR head's tree. `5773a2a` is the owner's merge of `main` `eba341b` into `ac72204`. The `main` push run 49070546136 deployed it; `verify-live` reported the site serving `3479ad8` (23 URLs byte-identical) |

## Changes

| File | Change |
| --- | --- |
| `sync/planner/market-collection.ads` | Comments only; the same-line comment on `Window.First, Last` moved into the type description |
| `docs/gnatdoc/coverage-baseline.txt` | 92 resolved lines removed (168 → 76), none added |
| `docs/api-documentation.md` | The SPDX-header limitation now names only `Market.Replay` |
| `docs/gnatdoc-campaign-progress.md` | MARKET-DOC-010A coverage, behavior findings, backlog |

## Caller data and planner behavior

The task requires separating caller-supplied calendar data from planner
behavior and inventing no exchange-calendar guarantee. The comments
therefore:

- describe each `Session` component as a value the caller chooses
  (`Eligible_UTC`: "the planner adds nothing to it");
- state that `Create_Calendar`'s checks are structural, that the declared
  span is the caller's assertion, and that omitted or added sessions are
  accepted;
- state that the planner adds no sessions, holidays, hours, time zone
  rules or delays, never treats weekdays as sessions, and cannot detect an
  omitted session;
- keep the original sentences "v1 labels use the session's date in UTC.
  The timezone is schedule metadata, not an offset rule. No dates are
  inferred from it." and "Expected counts eligible observations only;
  Deferred is counted separately, even if stored."

The only example timestamp, `2024-07-05T04:00:00Z` for a daily bar labeled
at midnight New York daylight time, is the label used by
`sync/tests/test_sync.adb` (`Fri`) and the guide's "US Eastern midnight
labels can be `05:00Z` in winter and `04:00Z` in summer".

## Evidence

Every behavioral statement comes from `sync/planner/market-collection.adb`,
the guide `docs/incremental-collection.md`, or the callers
(`sync/alpaca/alpaca-sync.adb`,
`services/market_collection/src/market-data_access-coordinator.adb`, which
passes `Days_Per_Window => Max_Days` with `Max_Days = 366`). The
statements about `Market.Storage` and SQLite come from MARKET-DOC-005A:
`Market.Storage.SQLite.Query` calls `Validate (Key)` through `Bind_Range`.
`Exact_Byte_Digest` comes from `Market.Collection.Calendars.Decode`, which
stores `GNAT.SHA256.Digest (Bytes)`.

An executable probe checked the statements against the planner on
synthetic data with an in-memory `Market.Storage.Database` double (and a
variant that also implements `Bounded_Reader`). It is not committed, since
`sync/tests/test_sync.adb` already covers the behavior through SQLite. All
**54 of 54 checks passed**:

| Area | Checked |
| --- | --- |
| Coverage | Expected, existing, missing and deferred counts; a deferred session counted although stored; an off-calendar bar ignored; the eligibility boundary (`Eligible_UTC = Now_UTC` is eligible, one second earlier is not); the date range |
| Windows | A date omitted by the calendar and a weekend do not split a run; an existing session does; `Sessions_Per_Window` splits; `Days_Per_Window` 6 keeps 2024-07-03..2024-07-08 together (6 inclusive days) and 5 splits it |
| Queries | One query per series from the first to the last expected label; no query and no `Checkpoint` call when nothing is expected; `Checkpoint` runs once before the query and once per visited bar; a `Bounded_Reader` gets the bounded `Query` with limit 16,385 |
| Order | Provider in `Market.Bars` declaration order (`Synthetic` before `Alpaca`, the reverse of text order); the order of targets does not change the plan; totals are field-wise sums |
| `Invalid_Input` | A default calendar; a range outside the span or reversed; an invalid date; a non-canonical `Now_UTC`; no targets; too many; duplicates; a lowercase symbol; each limit one above its maximum; a reversed or out-of-range window; every `Create_Calendar` rule (identifier of 64 vs. 65 characters, empty, with a space; zone with a non-ASCII character; span; `Session_Limit` 4,097; too many sessions; a session outside the span; a label on another date; eligibility equal to the label; repeated dates; decreasing eligibility; a non-canonical label) |
| Not checked | A target with an empty timeframe produces a plan when nothing is expected, and reaches the store when something is (behavior finding 1) |
| `Limit_Exceeded` | `Window_Limit` 1 with two windows; 16,384 off-calendar bars in range accepted and 16,385 rejected, by `Build` on both store variants and by `Count_Missing` |
| Propagation | An exception from `Checkpoint` and `Market.Storage.Busy` from the store propagate |
| `Includes`, `Count_Missing` | Key ignored; an omitted date, a non-canonical label and a label outside the window give `False`; eligibility boundary; `Count_Missing` ignores eligibility |
| Accessors | Values of a created calendar; empty identity and zone, blank dates and 0 sessions for a default calendar; `Session_At` beyond the count raises `Constraint_Error`; `Exact_Byte_Digest` empty for a created calendar |

Not run: the decoder-digest case. `Market.Collection.Calendars` needs
Sparrow (JSON) through Alire, so the digest claim rests on the code above.

## Semantics preservation

- `sync/planner/` and `storage/interface/` are identical on `main` `7b2aace`
  and `a53ec94`, so the comparisons below, made before restack 1, still
  apply.
- `make docs-tokens` (base `docs/market-doc-005a-storage`):
  `sync/planner/market-collection.ads` has 530 code tokens, unchanged;
  comment lines went from 9 to 236.
- **GNAT checksums.** GNAT 14.2 compiled `market-collection.adb` at the
  parent and on this branch with `-gnat2022 -gnata -gnato -gnatf -O0`; the
  ALI source checksums are identical (85 U/D lines).
- **Object code.** 48 disassembly lines differ, all `mov $N,%esi` immediates
  holding source line numbers of the records with controlled components
  (`Session_Calendar`, `Window`, `Coverage`, `Series_Coverage`, `Plan`) and
  of their components. These are passed by compiler-generated
  initialization and finalization code (for example 42 → 176 for `type
  Window is record`).
- `gprbuild -P gpr/market_collection.gpr` builds.

## Qualification

| Check | Result |
| --- | --- |
| `make test-docs` | 32 tests passed |
| `make docs-check` | Published site unchanged from the parent; figures in the PR |
| `make docs-coverage` | 76 gaps = baseline; `make docs-coverage-baseline` reported 0 added, 92 removed |
| `make docs-inventory` | Unchanged classification |
| `make docs-tokens` | 1 file, code tokens unchanged |
| Rendering | GNATdoc coverage page of `Market.Collection` read in full: every declaration, parameter, field and return has its own text; the two exceptions share one list by design |
| Sync and replay tests | Need Sparrow through Alire; not run locally. Hosted CI (`alire`) runs them; results in the PR |
| `git diff --check` | Clean |

## Limitations

- The three behavior findings in the ledger are not fixed here.
- The comments cite the collection terminal's 366-day window. If the
  terminal changes `Max_Days`, that sentence needs the same change.
