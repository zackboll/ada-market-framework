# ALPACA-005 — Incremental minute collection and gap recovery

Offline qualification ledger; see [incremental collection](../incremental-collection.md)
for the published operator guide and compiled example. Base `d841ae7e161c9d472bef1e97c2243b056a1e8e80`
incorporates PR #64. The pinned Alire baseline passed the affected provider,
storage, sync, transport, service, replay, web, example and production terminal
suites. Bare system Make lacked Sparrow; use private copies of the pinned
Sparrow sources and configuration on `GPR_PROJECT_PATH` with system GNAT.
Do not mix compiler outputs or share mutable dependency objects.

## Design and scope

The v1 planner and schema stay separate. `Market.Collection.Intraday` orders
complete keys, clips each span to a single UTC snapshot and merges cursor gaps
with bounded timestamp-only reads. `Market.Collection.Intraday.Calendars`
validates explicit v2 intervals; timezone metadata never changes their labels.
`Market.Storage.Timestamp_Reader` is optional, not an added obligation on
existing backends. The SQLite implementation uses the v1 unique covering index.
The external `storage_example.gpr` consumer uses the collection and storage
projects without an Alpaca dependency.

`Alpaca.Sync.Plan_Minutes` checks acquisition capacity as well as planner
bounds. `Synchronize` shares one collector budget, publication path, verified
import and failure report across profiles. The latest release is a lower bound
on collector start and on the verified manifest start, not an assertion about
historical availability. Empty archives do not create datasets or suppress
future work. No service, protocol, trading, chart, replay or research extension.

## Reproduction (invented data only)

```sh
alr -n exec -- make test-intraday-sync test-sync test-intraday test-examples-storage
alr -n exec -- make benchmark-intraday-sync
alr -n exec -- python3 -B sync/tests/mutate_minutes.py
alr -n exec -- python3 -B providers/alpaca/tests/mutate_intraday.py
```

`test_minutes.py` compares exact UTC datetime enumeration with the compiled
planner over temporary SQLite files. Seed 5005 generates 1,000 plans and 40
additional below-capacity rejection checks. It checks order, endpoints,
per-window release, counts, uniqueness and set equality. The ten-minute fixture
at 14:39 with 120 seconds delay includes only seven eligible minutes, two
present, five missing in three windows and three deferred. The 14:38 row,
off-grid seconds, off-calendar, daily and different-asof rows cannot fill gaps.
A year-2399 case checks release overflow even for a wholly deferred interval.

The transport oracle compares exact queries and monotonic starts; every call
is injected. Tests exercise pagination, sparse and empty archives, invalid rows
and tokens, retries and budget exhaustion, wall-clock reversal, deadline
expiry, rename failure, busy and read-only imports, unavailable recheck,
late identical rows and complete SQL dump equality after a late conflict.
A partial commit resumes at minute five. A recovered archive imported twice
leaves ten provenance links and a subsequent synchronization makes zero calls.

The mutation driver exports committed HEAD, copies isolated Sparrow source and
configuration, passes controls first, deletes framework objects, libraries and
executables for every fault, and checks the named assertion before restoring.
The 13 compiled faults cover forming minutes, delay, exclusive close, daily and
mapping identity, break and existing-row bridges, window size, empty coverage,
out-of-window provider timestamps, shared attempts, unknown coverage and
acquisition floor. The outside fault removes the upper bound in the shared page
decoder; the independent sync guard still prevents import. No compilation or
unrelated test failure counts as a kill. The ALPACA-003/004 driver is unchanged.

## Synthetic measurements

One Linux x86-64 pinned-toolchain sample, not a performance threshold. Each
successful row reports scheduled labels, shape, symbols, sessions per symbol,
observed, query calls, rows read, windows, planning seconds, recheck seconds,
logical payload bytes, process peak KiB and SQLite file bytes. Workloads use
256-row chunks; `EXPLAIN QUERY PLAN` must report a covering index search.
Recheck times cover all planned windows, so complete histories recheck none.
Payload estimates use interval and gap sizes, excluding allocator overhead,
vector spare capacity and owned key strings. Linux VmHWM includes runtime,
parser, plan copies and SQLite. Fragmentation above the 10,000 window bound
rejects the whole plan, not a truncated prefix. The failed cases report
elapsed rejection time, RSS and file bytes instead of a partial plan.

```text
390 empty 1 1 0 1 0 1 0.000131357 0.000045255 194 5684 32768
390 full 1 1 390 2 390 0 0.000660144 0.000002204 50 5576 106496
390 sparse 2 1 370 2 370 2 0.000667358 0.000078167 338 5596 102400
390 fragmented 1 1 195 1 195 195 0.000590393 0.005988669 28130 5676 65536
1950 empty 1 5 0 5 0 5 0.000286620 0.000162987 970 5604 32768
1950 full 1 5 1950 10 1950 0 0.002857015 0.000002605 250 5764 380928
1950 sparse 2 3 1890 10 1890 6 0.002933439 0.000199466 1014 5668 360448
1950 fragmented 1 5 975 5 975 975 0.002218932 0.025325887 140650 6024 208896
9750 empty 1 25 0 25 0 25 0.000837248 0.000654504 4850 5628 32768
9750 full 1 25 9750 50 9750 0 0.015834848 0.000003035 1250 6424 1761280
9750 sparse 2 13 9490 50 9490 26 0.014471357 0.000874218 4394 6320 1716224
9750 fragmented 1 25 4875 25 4875 4875 0.013544541 0.103426248 703250 7808 897024
100000 empty 4 65 0 260 0 260 0.010045766 0.008685291 40690 5804 32768
100000 full 4 65 100000 516 100000 0 0.135619949 0.000002235 3250 7668 17911808
100000 sparse 4 65 97440 516 97440 256 0.136916872 0.007909699 40114 7696 17453056
100000 fragmented 4 65 50000 rejected at window ceiling 0.024455396 10044 8929280
1000000 empty 4 642 0 2568 0 2568 0.075193681 0.072857948 401892 6868 32768
1000000 full 4 642 1000000 5132 1000000 0 0.745012854 0.000002535 32100 7684 179671040
1000000 sparse 4 642 974360 5132 974360 2564 0.801557065 0.055523859 401316 8480 175071232
1000000 fragmented 4 642 500000 rejected at window ceiling 0.014417023 10220 89808896
```

A separate end-to-end 390-bar synthetic synchronization (three real archives,
verification, transactions and rechecks) measured about 5,671 bars/s; the
no-work repeat took 0.64 ms. Neither number measures live provider behavior.
Final-toolchain and hosted results belong to the delivery report, not a claim
about future runs.
