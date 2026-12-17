# REPLAY-002 — Deterministic offline replay of completed minute bars

## Base and design

Started at `d0bfa84cedb26b3c2ce7b87e59b230deebd20779` on main. GitHub
reported PR #65 merged; its second parent is the reviewed
`b1113256082121c51ed0d2fa5e0b1e1da296e924` and both trees are
`36747d7a5e2b8262d7cba809680747acd9e3d4f0`. All 14 existing targets below
passed on the detached baseline. A fresh crate initially resolved GNAT 16.1;
the baseline was repeated successfully after explicitly selecting the CI pins.
The direct Ada containment test first passed February 29 and failed the
negative February 30 assertion against that planner. The isolated correction
also covers malformed and reversed endpoints. The minute CLI still rejects
the impossible date.

See the [replay contract and byte vector](../replay.md) and the
[standalone SMA example](../example-minute-replay.md). The minute child uses
the daily key comparator and owned batch slot storage, not the daily
admission path, clock or identity. The planner exposes read-only interval
ordinals and checked release arithmetic. A sizing pass validates the selected
schedule before allocating a timeline and zero-initialized slot map. A linear
merge accepts exact bars only. After a full page ending at T before the
inclusive upper bound, the next query starts at T + one second. The selected
timestamps are unique by the v1 index. Thus every remaining row is strictly
after T and included in the suffix, even a bad row at T + one second. The
visitor rejects repeats and non-minute labels. A short page exhausts that
span under the source contract. One scoped read transaction covers all of
these reads. The owner takes the candidate only after cleanup.

## Offline checks

Run from the repository root, with separate build trees for Debian GNAT
14.2.0 and Alire 2.1.1 selecting `gnat_native=14.2.1 gprbuild=25.0.1`.
For system GNAT use private source/configuration copies of the same Sparrow
1.0.0 dependencies on GPR_PROJECT_PATH; do not share objects between builds.

```sh
alr -n exec -- make test test-replay-minute test-replay test-replay-sqlite test-intraday test-intraday-sync test-sync test-storage test-indicators test-strategies test-strategy-clock test-backtest test-portfolio test-validation test-examples test-examples-storage
alr -n exec -- make mutate-replay-minute
alr -n exec -- make benchmark-replay-minute
make test-docs docs-guard
make docs-check docs-inventory
alr -n exec -- make docs-coverage
make docs-browser
```

Both compiler runs passed the existing targets, daily 1Min rejection and
independent v1 identity check, financial trace and portfolio checks, and the
minute oracle. `test-replay-minute` also builds an external Ada project with
only the replay and indicator projects on its dependency path. The Python
standard-library oracle (seed 2002) independently expands UTC intervals and
frames SHA-256 input from invented source data. Each of 1,000 cases matches
both memory and SQLite for the entire release stream, keys, counts and digest;
100 additional one-second-early cutoffs per path are rejected. Cases include
overnight leap day, explicit spring offsets, adjacent intervals, breaks,
extended hours, same-symbol mappings, shuffled keys and insertion order,
empty streams, full and sparse streams, and delays through seven days.

The January 2 fixture produces seven batches at 14:33–14:39 UTC, three
warm-up and four evaluation. A and B each contribute two bars; both 14:31
bars arrive together at 14:34. Labels 14:30, 14:32, 14:33 and 14:35 have no
bars. Ten of fourteen slots are absent. The strict policy rejects gaps and
14:38:59 fails even without B's last bar. Changing only B at 14:36 changes
the final batch and digest but not the six earlier batches. Changing A at
14:38 affects neither. Daily and other-asof decoys stay out. The independent
golden digest is `55f2e8bf181c9bc27c42b5961f9aa55fd1eb37afa7b4ddffc32a5cec56ae3f4e`.

The SQLite audit checks one read-only open, a live read transaction with no
previous statement at page two and no outstanding statements on close. A
separate writer's commit is busy between pages but succeeds after capture
and before playback; only a fresh capture sees it. Cases also exercise an
exclusive lock, invalid rows, cleanup, synchronous cancellation and target
reuse, EOF, reset, retention and independent cursors.

The mutation driver exports committed HEAD, copies dependencies privately
and discards framework libraries, objects and executables between builds.
Clean controls passed before and after. All 12 faults compiled and failed
their named runtime assertion: early release, ignored lag, inclusive close,
lost timeframe, lost mapping date, dropped empty release, forward fill,
lost page suffix, split simultaneous bars, cutoff bypass, future leakage and
omitted calendar-byte evidence. No failed build counts as detection.

The contracts, architecture, minute collection/data and replay guides,
example, guide index and package inventory changed. Source-pin adoption
changed only authored evidence and its guide hash. The native/source pins
and zero-gap coverage baseline are unchanged. Local documentation checks
passed with the pinned GNATdoc 26.0.0 (20260415), including Chromium.

## Synthetic benchmark

One Debian 13 x86-64 Ryzen 9 7945HX sample with the CI Alire toolchain,
SQLite 3.46.1, default checked `-O0` build, 390-minute intervals (last
clipped), lag 120 seconds, page size 256. Stride 1 stores every label;
stride 20 stores one in twenty. Columns: keys, stride, scheduled minutes,
present bars, SQLite capture seconds including identity, iteration seconds
including presence enumeration, single reset seconds, measured exact-bar
queries and child `wait4` peak KiB. Peak includes process/runtime overhead
and can reflect inherited memory at launch. The clock excludes fixture
generation and calendar decoding. Reset is near timer resolution. These are
observations, not gates or memory guarantees.

```text
1 1 390 390 0.001709535 0.000055445 0.000000110 2 21788
1 20 390 20 0.000955466 0.000034275 0.000000100 1 22044
1 1 1950 1950 0.005534429 0.000256753 0.000000090 10 22044
1 20 1950 98 0.002458013 0.000153458 0.000000100 5 22044
1 1 9750 9750 0.026267442 0.001669320 0.000000261 50 23836
1 20 9750 488 0.010342191 0.000786680 0.000000110 25 23836
1 1 100000 100000 0.270367874 0.014822428 0.000000270 513 30500
1 20 100000 5000 0.094754780 0.008026787 0.000000100 257 29836
10 1 100000 1000000 1.968727510 0.120214814 0.000000331 5130 182556
10 20 100000 50000 0.265693925 0.038003435 0.000000411 2570 32380
```

All benchmark workloads admitted. Separate negative controls reject 100,001
releases, 33 keys and 11 × 100,000 slots rather than publishing prefixes.
Only synthetic offline evidence was used. This does not qualify a provider,
an actual vintage or a live publication clock. No schema, installed service,
trading, strategy, accounting or validation engine changes.

## R1 — Internal interval tails

The fetched PR #66 head was the reviewed
`69e93ee91f1301b5dbb7310ad4f49ce30462cb09`; fetched `main` was still
`d0bfa84cedb26b3c2ce7b87e59b230deebd20779`. Before changing Ada, the new
regression ran against a compiled system-GNAT build of that head, with only
the Python test changed. The normal suite reported 36 unexpected admissions
per backend. In separate memory and SQLite probe runs, the three valid
January 2 minute bars plus either `14:31:01Z` or `14:31:59Z` gave these
results at **each** of page sizes 1, 2 and 16,384:

| Schedule | Reviewed memory | Reviewed SQLite | Corrected memory | Corrected SQLite |
| --- | --- | --- | --- | --- |
| `[14:30,14:33)` | `Invalid_Observation` | `Invalid_Observation` | `Invalid_Observation` | `Invalid_Observation` |
| `[14:30,14:32)`, `[14:32,14:33)` | Admitted | Admitted | `Invalid_Observation` | `Invalid_Observation` |

The schedule still supplies only whole-minute release labels. For each key
and interval, admission validates the inclusive range from the later of
`Request.First` and the interval open to the earlier of `Request.Last` and
one second before close. A full page does not establish exhaustion unless
its last row reaches that upper bound. Otherwise the next read starts one
second after that row. Every successful full page consumes at least one
scheduled slot, so the scan strictly advances; after the last slot the next
read is empty or rejects the first additional row. The SQLite snapshot and
publication rules are unchanged.

The second-level oracle intersects the request with the union of the
half-open UTC intervals. In addition to the table, the regression covers
`Allow_Missing` with and without the interval's last bar, a one-minute
internal interval, an actual break and an overnight span. Decoys before the
first selected label, in the break, after the inclusive final label and on an
unselected mapping date have no effect. The adjacent open appears once;
the valid whole and split schedules keep ordinals `1,1,1` and `1,1,2` and
different digests. The golden digest above is unchanged. The late-rejection
test audits transaction and statement cleanup in the capture process and
reuses the same empty target after failure from each backend.

SQLite query counts for the three clean January 2 bars (one key):

| Page size | Whole, before → after | Split, before → after |
| --- | --- | --- |
| 1 | 3 → 3 | 3 → 4 |
| 2 | 2 → 2 | 2 → 3 |
| 16,384 | 1 → 1 | 2 → 2 |

The additional read is an indexed suffix check for the final 59 seconds
of the internal interval when its final label fills the page. A short page
already covers that suffix; when the replay ends at the returned label,
that label is the upper bound and no extra read is needed. There are no reads
across breaks or fallback per-minute queries.

Clean builds with system GNAT 14.2.0 and repository-pinned Alire 2.1.1
(`gnat_native=14.2.1`, `gprbuild=25.0.1`) used separate private Sparrow
1.0.0 source/configuration copies and no shared objects. Both passed:

```text
test-replay-minute test-external-replay-minute test-replay test-replay-sqlite
test-intraday test-intraday-sync test-storage test-examples test test-sync
test-indicators test-strategies test-strategy-clock test-backtest test-portfolio
test-validation test-examples-storage test-reference-strategies test-backtest-cli
```

The compiled mutation suite detected all 14 faults with both clean controls
passing. `tail-upper-bound` restored the last whole-minute label as the
read bound and was detected on a short page (capacity 16,384).
`tail-page-stop` kept the corrected bound but stopped after the last slot;
it was detected with an exactly full two-row first page. In both targeted
mutants the invalid replay matched the clean-bar output on **both**
backends instead of raising `Invalid_Observation`. No compile failure,
unrelated mismatch or runtime crash counted as detection.

`benchmark-replay-minute` admitted all ten workloads on both toolchains;
all query counts matched the reviewed benchmark. The 390-minute internal
intervals at page size 256 end on short pages, and the last selected label
clips the final interval. At one million present bars, capture and iteration
remain separate measurements; elapsed timings under concurrent validation are
not suitable for a performance comparison. This is synthetic, local evidence,
not a provider, vintage, service, or performance qualification.

`test-docs` (113 tests), `docs-guard`, `docs-check`, `docs-inventory`
(133 specifications and 219 bodies), `docs-coverage` (zero gaps), and
`docs-browser` (Chromium) passed. README and the two minute API comments
clarify scope; the published replay guide documents the exact second bounds.
Source-pin adoption refreshed only `docs/replay.md` in the authored manifest
and its manifest hash. No new publication input, source/native pin, toolchain
pin, or coverage-baseline change was needed for R1. Hosted checks and
independent re-review are tracked separately on PR #66.