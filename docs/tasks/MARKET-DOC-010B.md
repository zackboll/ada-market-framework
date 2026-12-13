# MARKET-DOC-010B — Document the replay library

Documents `Market.Replay` (`replay/src/market-replay.ads`) to the
[documentation standard](../documentation-standard.md), with no change to
its code. The package stays measured only: its publication is blocked by
enhancer finding U1 (MARKET-DOC-010C). This task removes the last 76 accepted
gaps; the coverage baseline is now empty. Campaign status and findings:
[campaign progress](../gnatdoc-campaign-progress.md#market-doc-010b-replay).

## Identities

| Item | Value |
| --- | --- |
| Branch | `docs/market-doc-010b-replay` |
| Parent (stack position 2, MARKET-DOC-010A, PR #30) | `docs/market-doc-010a-collection` at commit `ac72204f426f2aafde4022530ab3bf17da230d3f`, tree `4750d4cb6c5b3f7cb17d8812ce7bc3d3eea2adb7` |
| `main` under the stack | commit `698a5ae8d58e7260e07e0826c7a08957ebff711c` (MARKET-DOC-003 merged; includes BACKTEST-001's `Market.Replay` metadata functions) |
| Parent before restack 2 | `docs/market-doc-010a-collection` at `13faa7a9f029a0ef3be957da4e1688e0c09f8001` on `main` `a53ec94` |
| GNATdoc, enhancer, compiler | As MARKET-DOC-003 |
| Final commit and tree | Recorded in the PR, with hosted CI |
| Merged (recorded by MARKET-DOC-008) | PR #31 as merge commit `b2bf0a4ef84b259a025f09a7a39b620e569f1b63` (parents `3479ad8` and the PR head `712044d`), 2026-12-13 UTC; its tree equals the PR head's tree `ce8caf2f18a1c88d5afa8434dbe3fa341c82f231`. `712044d` is the owner's merge of `main` `3479ad8` into `096e81e`. The [main push run 49071133381](https://github.com/zackboll/ada-market-framework/actions/runs/49071133381) deployed it; `verify-live` reported the site serving `b2bf0a4` (23 URLs byte-identical) |

## Changes

| File | Change |
| --- | --- |
| `replay/src/market-replay.ads` | Comments, plus the `type T is (` layout for `Missing_Policy` and `Phase` so each literal has its own comment |
| `docs/gnatdoc/coverage-baseline.txt` | 76 resolved lines removed (76 → 0), none added |
| `docs/api-documentation.md` | The limitation about packages without a description is removed |
| `docs/gnatdoc-campaign-progress.md` | MARKET-DOC-010B coverage, behavior findings, empty backlog |

All existing comments are kept word for word, including BACKTEST-001's
tagged comments on the snapshot accessors. The new text adds to them.

## What a strategy sees, and what is not promised

The task asks to document what a strategy sees at each phase and to promise
no absence of look-ahead bias beyond what is established. The package
description states:

- **Before the first `Advance`:** no release, and whether one is pending.
- **After the `N`-th `Advance`:** the batch of release `N`. It carries its
  `Release` information (sequence, session date, `Available_At` = the
  session's `Eligible_UTC`, phase) and, per slot, the key, the presence and
  the bar labeled at session `N`. Nothing labeled later is reachable through a
  `Session` or `Batch`, and earlier batches are not kept.
- **Warm-up and evaluation:** the same kind of data with no reset, so state
  carries over. The phase is only a label (`Day < Evaluation_Start`), and
  `Market.Strategies.Runner` rejects targets in warm-up batches.
- **Not promised.** The ordering is an API-level boundary for code that
  holds only a `Session` or `Batch`. A holder of the `Snapshot` (whose
  `Digest` covers every release) or of the source can see more.
  Availability is the caller's modeled eligibility, not evidence. The
  replay does not establish freedom from look-ahead bias through revisions,
  calendar or eligibility errors, survivorship or vintage.

## Evidence

Every behavioral statement comes from `replay/src/market-replay.adb`,
`docs/replay.md`, `docs/strategies.md` or `replay/tests/test_replay.adb`.
`test_replay.adb` already pins:

- the release clock and its order;
- `Warm_Up` before session 51 and `Evaluation` from it on;
- slot presence and `Absent_Observation`;
- `End_Of_Replay` leaving `Current` at the last release;
- `Reset` replaying release 1 with the same content;
- an independent second session;
- digest invariance to key order;
- every `Admit` failure class.

An executable probe checked the statements those tests do not pin. It used
synthetic data, a callback source and the public API, and it is not
committed. All **30 of 30 checks passed**:

| Area | Checked |
| --- | --- |
| `Read` contract | One call per key; First `…T00:00:00Z` of `Replay_Start`, Last `…T23:59:59Z` of `Replay_End`; the default limit is 4,097, and `Per_Series` 3 gives 4 |
| Slot order | `Alpaca`/`ZZZ` sorts before `Synthetic`/`AAA`: provider first, compared as text, not by enumeration position |
| Snapshot | Release count and first scheduled session within the replay dates; the digest is 64 lowercase hexadecimal digits; `Already_Admitted` is raised before the request is checked, and the digest is unchanged; `Not_Admitted` from `Initialize` and `Digest` |
| Session and batch | No release before the first `Advance`; a default batch has no release and 0 slots; release 1's date, `Available_At` and stage; the observation's label equals the session label; a slot beyond the count raises `Constraint_Error` (`Key_At`, `Observation`); evaluation starts on the `Evaluation_Start` date; a kept copy does not change when the session advances into another batch; at the end, `Advance` raises `End_Of_Replay` and leaves the batch and `Current` unchanged; `Reset` |
| Missing bars | `Require_Complete` raises `Incomplete_Coverage`; `Allow_Missing` keeps the release with an absent slot; `Absent_Observation` |
| `Admit` checks | A release after the cutoff is rejected before any `Read`, with message `release_after_cutoff`; no keys; a `1Hour` key; repeated keys; `Bounds.Sessions` counts the whole calendar (6 sessions > 5); `Events_Per_Batch`; an exception from `Read` propagates; `Market.Storage.Invalid_Input` from `Read` becomes `Invalid_Request` (behavior finding 1) |

## Semantics preservation

- `make docs-tokens` (base `docs/market-doc-010a-collection`):
  `replay/src/market-replay.ads` has 716 code tokens, unchanged; comment
  lines went from 39 to 244.
- **GNAT checksums.** GNAT 14.2 compiled `market-replay.adb` at the parent
  and on this branch with `-gnat2022 -gnata -gnato -gnatf -O0`; the ALI
  source checksums are identical (82 U/D lines).
- **Object code.** 28 disassembly lines differ, all `mov $N,%esi` immediates
  holding source line numbers of the controlled private records
  (`Snapshot_Data`, `Batch`) and their components, and of `Series_List`
  (for example 117 → 330 for `type Snapshot_Data`). They are passed by
  compiler-generated initialization and finalization code.
- `gprbuild -P gpr/market_replay.gpr` builds.

## Qualification

| Check | Result |
| --- | --- |
| `make test-docs` | 32 tests passed |
| `make docs-check` | Published site unchanged from the parent; figures in the PR |
| `make docs-coverage` | 0 gaps = baseline; `make docs-coverage-baseline` reported 0 added, 76 removed |
| `make docs-inventory` | Unchanged classification |
| `make docs-tokens` | 1 file, code tokens unchanged |
| Rendering | GNATdoc coverage page of `Market.Replay` read: `Release` fields have their own text (no discriminant leak, G2), the literals have their own text, and the two exception declarations share lists by design |
| `make test-replay`, `test-strategies`, `test-backtest` | Passed locally ("replay tests passed", "strategy tests passed", backtest simulation and trace oracle PASS); the SQLite replay test needs Sparrow and runs in hosted CI |
| `git diff --check` | Clean |

## Limitations

- The two behavior findings in the ledger are not fixed here.
- The `Read` contract text documents what `Admit` passes and checks. A
  source that breaks it (for example by not propagating a visitor exception)
  is not detected by `Admit` in every case.
