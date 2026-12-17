# STRATEGY-003 — Deterministic strategy execution on completed one-minute bars

## Base and contract

GitHub reported #66 merged at `a8c33d60989a924c9d6c261f84a9949ba326f74b`.
Its reviewed second parent `fae1f883155c21ddf7e070cab97eb316d2ad6057`
and fetched main had tree `b5edcc71b68646b8a4497eb625050668b4298c1f`.
Before production edits, pinned Alire passed `make test test-replay-minute
test-strategies test-strategy-clock test-reference-strategies test-examples`.
An initial direct Make attempt lacked the Sparrow projects for SQLite.

See the [interface contract](../intraday-strategies.md) and [compiled external
consumer](../example-minute-strategy.md). Only the strategy library gains
production code. The minute child shares the parent's exact quantities,
outcomes and private proposal vocabulary, not its daily callback or replay
session. SQLite and indicators remain outside the production dependency graph.
The synchronous loop only borrows the current batch, checks the sticky fault
before copying, and publishes in ascending slot order. No time arithmetic,
indicator resets or financial assumptions are hidden in dispatch.

## Reproduction and results

Clean exports of `85019dbd06ba161ba95998a8460031a30bf65f8c` passed all 20
targets below on Debian GNAT 14.2.0 (private copies of Sparrow 1.0.0 sources
and configuration on GPR_PROJECT_PATH) and Alire 2.1.1 with the CI pins.
Use a separate tree for each toolchain. An additional Alire run initially
resolved GNAT 16.1.0 and passed, but was not counted as the pinned run.
After local toolchain selection, run `alr -n update` and check the actual
paths before building. The final example's operator visibility was narrowed
to avoid suppressing lexical links; both required toolchains repeated the
external consumer and all 20 non-storage examples after this edit.

```sh
alr -n toolchain --select --local gnat_native=14.2.1 gprbuild=25.0.1
alr -n update
alr -n exec -- which gnat gprbuild
alr -n exec -- make OPTIMIZATION_FAULT_RUNTIME=pinned build-strategies-minute test-strategies-minute test-external-strategies-minute test test-indicators test-replay test-replay-sqlite test-replay-minute test-strategies test-strategy-clock test-reference-strategies test-backtest test-portfolio test-backtest-cli test-optimization test-validation test-examples test-examples-storage test-intraday test-external-research
alr -n exec -- make mutate-strategies-minute
alr -n exec -- make benchmark-strategies-minute
```

For direct Make omit the Alire prefix and use the default portable optimization
fault runtime. The separate public GPR consumer needs no Sparrow or SQLite.
Daily byte comparisons (`market-decisions-v1`), replay identity tests,
backtest chronology, the complete 5,009-byte portfolio trace and four
research financial oracles passed. REPLAY-002's original fixture still gives
`55f2e8bf181c9bc27c42b5961f9aa55fd1eb37afa7b4ddffc32a5cec56ae3f4e`.

The Python oracle uses integer differences, not a rolling sum: for a two-close
mean the sign of the difference from that mean is the sign of the change
from the previous present close. Seed 3003 expands adjacent spans, gaps,
a midnight crossing and shortened next sessions; label clipping, readiness,
page sizes, lags, densities and keys (including one symbol with distinct
identities) vary. The probe proposes in reverse order and emits callback
metadata, keys, presence and exact observations, then decision metadata,
individual intentions and canonical images. SQLite execution waits for the
parent's confirmation of the audited close; the audit forbids another open
or preparation on a closed reader and shifts the wall clock. A separate
clock check verifies an actual shift of more than ten years.

Per backend and required compiler: 1,000 generated scenarios, 5,411 evaluation
batches, 100 additional final-label perturbations and three demonstration
cases, zero mismatches. The generated baseline images concatenated in case
order have SHA-256 `6ad7735d15ee157af7099e8222bbe55567785634fb002d265283ffd9c28092ca`.
The separate 708-byte golden trace has SHA-256
`9259c5c3e24136b64cc07c68aa1aa4c1a46052274d9a2ca56325feef3cf7ad42`.
The compiled demonstration asserts 1 start, 7 calls (3 warm), 4 publications
(2 empty), 4 intentions and 1 completed finish. B at 14:36 changed from 22
to 14 makes only its final target zero; changing B at 14:37 has no effect.

Focused tests also vary all seven identity fields singly, reject invalid
slots, missing and warm-up proposals, negative, duplicate and excessive
quantities, and check zero, the inclusive ceiling, one unit above it and
quantity extremes. Replay admits at most 32 keys, so after accepting 32
distinct slots a 33rd must already violate slot selection or uniqueness.
Failure tests check cursor and publication counts, sticky rejection, stale
sessions, independent sessions, repeated runs, retained output after snapshot
destruction and errors from initialization, dispatch, consumption and cleanup.

Both clean controls passed. All 14 compiled mutations reached their named
runtime assertions: skipped all-absent callback, suppressed empty publication,
accepted warm-up, missing observation, wrong key, duplicate, excessive target,
cleared caught error, actual insertion order, missing label, missing availability,
masked original exception, restart at evaluation, and stale session acceptance.
The driver exports HEAD, deletes all build outputs before each build, restores
sources, and requires the expected exit code and exact diagnostic. A generic
assertion in an initial run was not counted; the missing-target check is now
explicit at the consumer.

## Linux streaming measurements

One Ryzen 9 7945HX Linux x86-64 sample using pinned Alire, `-O2`, assertions
and overflow checks. No gates. One process per workload; SQLite admission
includes identity but excludes fixture generation and calendar decoding.
Intervals contain up to 390 labels. Stride 20 stores one bar in twenty;
stride 1 is dense. The five fresh-session passes are cumulative workloads:
iteration only, minimal dispatch, two-close SMA updates, SMA plus validated
intentions, then the same with serialization. Rates count scheduled releases
(callbacks except in replay-only), logical slots including gaps, and accepted
intentions. VmHWM is the process peak through each pass, not a per-phase
allocation count. It did not grow beyond admission in this sample. The
consumer retains only counters, not a historical trace. The runner retains
one replay batch, one bounded proposal set and at most one published value;
only snapshot storage grows with history here. Short timings are noisy.

```text
minutes keys stride mode seconds releases/s slots/s intentions/s peak_KiB
390 1 1 ADMIT 0.001990261 - - - 4800
390 1 1 REPLAY 0.000032762 11904035 11904035 - 4800
390 1 1 DISPATCH 0.000043933 8877154 8877154 - 4800
390 1 1 AVERAGE 0.000066095 5900598 5900598 - 4800
390 1 1 DECIDE 0.000139633 2793036 2793036 2785874 4800
390 1 1 ENCODE 0.000630966 618100 618100 616515 4800
1950 1 1 ADMIT 0.006844246 - - - 5404
1950 1 1 REPLAY 0.000270799 7200913 7200913 - 5404
1950 1 1 DISPATCH 0.000319400 6105197 6105197 - 5404
1950 1 1 AVERAGE 0.000457691 4260516 4260516 - 5404
1950 1 1 DECIDE 0.000690207 2825239 2825239 2823791 5404
1950 1 1 ENCODE 0.003293521 592072 592072 591768 5404
9750 1 1 ADMIT 0.026732581 - - - 8932
9750 1 1 REPLAY 0.001968821 4952202 4952202 - 8932
9750 1 1 DISPATCH 0.001931852 5046970 5046970 - 8932
9750 1 1 AVERAGE 0.001876658 5195406 5195406 - 8932
9750 1 1 DECIDE 0.003616177 2696218 2696218 2695941 8932
9750 1 1 ENCODE 0.012174215 800873 800873 800791 8932
100000 1 1 ADMIT 0.285121915 - - - 30484
100000 1 1 REPLAY 0.009546315 10475246 10475246 - 30484
100000 1 1 DISPATCH 0.013888628 7200135 7200135 - 30484
100000 1 1 AVERAGE 0.021486780 4654024 4654024 - 30484
100000 1 1 DECIDE 0.042102503 2375156 2375156 2375132 30484
100000 1 1 ENCODE 0.143928353 694790 694790 694783 30484
100000 1 20 ADMIT 0.090921792 - - - 13688
100000 1 20 REPLAY 0.005332464 18753057 18753057 - 13688
100000 1 20 DISPATCH 0.007874082 12699893 12699893 - 13688
100000 1 20 AVERAGE 0.008302687 12044294 12044294 - 13688
100000 1 20 DECIDE 0.009772240 10233068 10233068 511551 13688
100000 1 20 ENCODE 0.064891832 1541026 1541026 77036 13688
100000 10 1 ADMIT 2.295135123 - - - 182216
100000 10 1 REPLAY 0.214089789 467094 4670937 - 182216
100000 10 1 DISPATCH 0.211936151 471840 4718402 - 182216
100000 10 1 AVERAGE 0.312986692 319502 3195024 - 182216
100000 10 1 DECIDE 0.539924352 185211 1852111 1852093 182216
100000 10 1 ENCODE 0.982075413 101825 1018252 1018242 182216
100000 10 20 ADMIT 0.291506514 - - - 26256
100000 10 20 REPLAY 0.042948514 2328369 23283693 - 26256
100000 10 20 DISPATCH 0.045178896 2213423 22134228 - 26256
100000 10 20 AVERAGE 0.048193803 2074956 20749556 - 26256
100000 10 20 DECIDE 0.066291182 1508496 15084963 754097 26256
100000 10 20 ENCODE 0.124427465 803681 8036811 401760 26256
```

## Documentation checks

`make test-docs docs-guard`, `make docs-check docs-inventory`,
`alr -n exec -- make docs-coverage` and `make docs-browser` passed with the
qualified GNATdoc 26.0.0 (20260415). The explicit measured-set test now
requires both units. Inventory classified 135 specifications and 224 bodies;
96 measured public packages, zero measured and zero accepted gaps. GNATdoc
also reported 14 package-renaming and 18 private-part warnings outside that
gate. Regeneration was byte-identical. Chromium checked 52 guides and 25
highlighted examples; the minute strategy block contains 11 API links to
published declarations. The strategy packages themselves remain measured,
not rendered. Publication adoption changed authored inputs and the guide
hash only; native evidence and the coverage baseline did not change.

## R1 — Debian clock-test prerequisites

Both Debian jobs at `1bbef96` passed the normal Ada lifecycle test, then
failed at `Makefile:105` with `cc: No such file or directory` (error 127).
A fresh `debian:13-slim` container reproduced the failure: GNAT installed
`gcc-14` but not the `cc` command used by Make. The Debian job now installs
`gcc` and `libc6-dev` explicitly, still with `--no-install-recommends`.

A second clean container passed the full Debian workflow. `/usr/bin/cc`
14.2.0 built the shared library with `-Werror`; `LD_PRELOAD` advanced the
clock by exactly 400,000,000 seconds. Both normal and shifted Ada runs and
the external minute consumer passed. Local system GNAT also passed the daily
clock tests and all 20 examples. Pinned Alire passed `test-strategies-minute`
and `test-replay-minute` with all three SHA-256 identities above unchanged.
