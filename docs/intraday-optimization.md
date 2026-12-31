# Intraday sweeps and native workers

This guide runs one minute strategy with many parameter values on the same history. The [minute tutorial](tutorial-minute.md)
shows how a small change in costs changes the winner.

Use `Market.Optimization.Intraday_Sweeps` in a private [`Market`](api:Market)
consumer importing `market_optimization.gpr`. Pin the framework revision;
keep source, data, parameters and output private. The library is offline.
The [compiled example](example-minute-optimization.md) supplies a synthetic
reader; an already admitted SQLite snapshot works through the same interface.
The snapshot supplies the entire clock. Do not pass a daily schedule, rebuild
bars, add lag or fill gaps. See [minute settlement](intraday-portfolio.md).

## Define an experiment

1. Instantiate with definite independently copyable parameters and typed
   axes. Return ordered lengths from `Shape`. Use index zero in `Axis_Field`
   for each unique name, then positions starting at one for distinct values.
   Translate positions relative to the Ada array's first index. `Build` gets
   one-based coordinates with the last axis changing fastest. No axes means
   one candidate; an empty axis means none. Raw ordinal one is the first row.
2. `Canonical` must encode all effective settings, including constants and
   exclusions. Use a stable injective format, not addresses or file names.
   Equivalent decisions by construction need the same text; two distinct
   settings can still happen to trade alike. Return nonempty printable ASCII
   (32–126), at most 512 bytes per field including provenance. Give the
   strategy and encoding a version and the admission policy a stable ID.
   `Admit=False` excludes without renumbering. Duplicate admitted settings
   invalidate the entire experiment before dispatch.
3. Pass immutable axes and snapshot for the full synchronous call. Settings,
   frequency, budgets and provenance are copied before callbacks. Supply a
   fresh limited [minute strategy](intraday-strategies.md) for `Run_Fixed`,
   or an [account strategy](intraday-account-feedback.md) for `Run_Account`.
   The latter may use [allocation plans](intraday-allocation.md). Do not
   share mutable state or reenter. Each admitted row starts from original
   funding with a fresh cursor. Warm-up and absent batches still dispatch.
   Only an opening strictly after modeled availability can fill a decision.
   The original engine carries pending targets and marks across breaks.
4. On callback or execution failure the sweep stops and returns no partial
   result. `Candidate_Failure` reports stage, ordinal (zero outside a row)
   and exception name, not the private exception message. The runner owns
   Finish, including failed cleanup. Keep finalizers nonraising.

## Resource limits and results

The [daily grid](optimization.md) limits also apply here: 16 axes, 4096
positions per axis, 4096 raw rows. Budget for raw rows times `Totals.Expected`
(all scheduled instrument slots, including missing, warm-up and exclusions),
at most 16777216. This check precedes Build. Capture defaults off. Enable it
with an explicit cell allowance up to 1000000, charged on **admitted** rows
times all scheduled releases, not slots, before the first factory.

`Candidate_At` returns the typed row; inspect `Result.Executed` before
reading financial fields. Each outcome includes exact USD ticks (10⁻⁸ USD),
settlement statistics and [both performance clocks](intraday-performance.md).
Check availability before reading optional metrics. Session endpoints may
hide intraday losses. Only session risk statistics use sessions per year.
`Mark_At` copies evaluation observations including all-missing releases,
original timing, equity and separate stale held and flat counts. Use
[Relative.Analyze](intraday-benchmarks.md) on matching observations; allocate
long input buffers on the heap under controlled ownership. No rerun is needed.

The detached limited result owns typed rows and axis metadata, not a snapshot,
strategy, trace or ledger. Serialize its use. `Summary_Bytes` and `Capture_Bytes`
measure inline payload separately, not descriptor, allocator, axis text or
caller-owned indirect storage. Each worker releases its ledger and strategy before taking another row.

## Bounded native execution

Omit `Execution` or pass `Market.Optimization.Sequential` to run on the
caller. Pass `Execution => Market.Optimization.Parallel (8)` to either
runner for up to eight native Ada tasks. A request of one still uses a
worker for nonempty work. The [compiled example](example-minute-optimization.md)
compares both policies, then analyzes the parallel curves without rerunning.

Let `C` be `Market.Replay.Intraday.Totals (Input.all).Expected`. The pool
size is the least of requested workers (1–32), admitted rows and
`Concurrent_Slot_Releases / C` rounded down. Capacity defaults to its
maximum of 524288. For C = 7, capacity 13 permits one task, 14 two.
`Market.Optimization.Check_Capacity (Policy, C)` tests one run. Empty or
fully excluded grids start no tasks. Otherwise insufficient capacity raises
`Invalid_Execution_Policy` before dispatch. For a valid million-slot
snapshot explicitly choose sequential; there is no automatic fallback.
This workspace bound is separate from cumulative work and capture; it is
not a byte limit. Each task requests a 2 MiB primary stack.

Finish admission (including SQLite) before the call. The caller freezes
policy and runs all grid callbacks before activation. Each worker owns a
fresh strategy, cursors, account, ledger, digest contexts and capture vector.
Different factories, controlled copies, callbacks and finalizers can overlap;
keep these deterministic and synchronize shared state and storage pools.
Do not abort tasks. One strategy lifecycle is serial. No worker reads storage.
After join the caller moves capture vectors without copying histories and
assembles rows in raw order. Daily parallel capture remains unsupported.

Startup failure releases and joins siblings without dispatch and raises
`Worker_Startup_Failure`. A recorded row failure closes claims. Already
claimed work finishes cooperatively; after join `Candidate_Failure` reports
the lowest failing raw ordinal, not the first failure by time. No partial
experiment escapes. Keep finalizers nonraising even during cleanup.

`Execution_Statistics` retains the original four-field `Wall_Timings`
record (measurement flag, total, preflight and candidates per second).
`Worker_Statistics` returns `Worker_Timings`: `Effective_Workers` is zero
for sequential, empty or fully excluded experiments and one for admitted
`Parallel (1)` work, even without measurement. `Worker_Startup` measures
pool creation through activation; `Worker_Shutdown` measures last row
cleanup through join. Durations and throughput are zero unless `Measure => True`.
Neither record affects financial identities. Ordered assembly failures use
stage `execution` with the current raw ordinal and exception name only.
`Profile` sums simulation, trace serialization and hashing, and summary
including capture across rows; overlapping durations can exceed wall time.
Use `make benchmark-optimization-minute-parallel` to measure your workload.
Start small: dense replay can slow down at high concurrency even as hashing
overlaps. See the [qualification record](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/OPTIMIZATION-005.md).

## Reading the examples

With $100 and a $1 fixed fee, shares 3, 6, 10 crossed with signal evaluations
1 and 2 cost 42 slots and 35 capture cells after excluding (3,2). Of those
cells 30 are evaluations. The $1 opening ties the first decision and cannot
fill it. Rows 1 and 3 buy at 14:32 UTC and finish at $105 and $111; row 4
buys at 14:34 and finishes at $117. Rows 5 and 6 both buy at 14:35 and
finish at $139, with two versus one cash deferrals. Their identical equity
paths do not imply identical financial traces. Row 3 loses 7% from peak on
the release clock but has zero session drawdown. Row 4 versus 3 gains $6,
six percentage points, terminal relative wealth 39/37 and cumulative relative
return 2/37. In the allocation fixture, ranking B first yields $111.63636362;
equal priorities yield $117.16363635. These are in-sample comparisons, not
evidence of out-of-sample performance.

## Minute identities v1

Hash ordered ASCII fields with SHA-256, framing each as decimal byte length,
colon, bytes. Use lowercase hexadecimal digests and unsigned decimal integers
without padding. Every list starts with `market-optimization-minute-KIND-v1`,
substituting the kind below. Canonical caller text preserves spaces.

- `assumptions`: strategy, version, `fixed` or `account`, uppercase Ada model
  image, funding ticks, share ceiling (eight decimals), fixed fee ticks,
  commission and slippage basis points, sessions per year.
- `parameters`: canonical effective parameter text.
- `configuration`: assumptions digest, parameters digest.
- `definition`: assumptions digest, `market-replay-minute-v1` digest, policy,
  candidate and slot limits, axis count, each name and length followed by
  its values, raw count, then each configuration digest and `admitted` or
  `excluded` in raw order.
- `execution`: configuration digest, replay digest, SHA-256 of the streamed
  `market-portfolio-minute-v1` bytes without extra separators.
- `completed`: definition digest, then `excluded` or `executed` followed
  for executed rows only by execution digest and financial trace hash.

Reordering changes ordered identities, not matching configuration or execution
IDs. Capture, timings and approximate metrics never enter these hashes.
Worker count, capacity and completion order are also excluded. Validation
and the research CLI remain separate from this API. To filter, rank and
compare completed rows without rerunning them, use the
[intraday analysis API](intraday-optimization-analysis.md).
