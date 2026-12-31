# Architecture

The framework turns a dataset into tested research results on one machine. This page explains
how the parts fit together. It starts with the paths that data and decisions take, then
describes each component. For tasks, start with [getting started](getting-started.md); to pick
a project file, see [choosing a library](library-selection.md).

## Scope

The core defines validated bars and an offline CSV format. Around it are SQLite storage, a
collector for one provider (Alpaca), deterministic replay, strategies, simulated portfolios,
optimization, validation, and local web terminals. Every research result comes from simulation.

There is no order submission, broker connection or plugin loader. The local web terminals show
data, control collection and run simulated research; none of them trades. All public examples
and tests use synthetic data and need no account.

## How data flows

```text
 provider ──HTTPS──> collector ──> private archive ──verify──> SQLite
                                                                 │
 synthetic CSV ──validate──> bars ──import───────────────────────┤
                                                                 │
              calendar ──────────────┐                    read-only capture
                                     v                           │
                               replay snapshot  <────────────────┘
                                     │
          ┌──────────────────────────┼───────────────────────────┐
          v                          v                           v
   strategy runner           portfolio backtest          sweep and validation
   (decisions only)          (cash, costs, fills)        (many backtests on slices)
                                     │                           │
                                     v                           v
                              performance and            stability, statistics,
                              benchmarks                 overfitting diagnostics
```

- **Values never improve on the way.** A bar is checked once and then stays as it is. Missing
  observations remain missing: no stage fills or interpolates them.
- **The snapshot separates storage from research.** Capture reads all series in one read-only
  transaction. After that no research code touches the database, so a run cannot change because
  someone imported data meanwhile.
- **The calendar is an input of its own.** It says which observations should exist and when they
  are known. Data alone cannot show what is missing.
- **Results own their contents.** They hold no reference to the replay or the strategy, and each
  carries a digest of its inputs, so two runs can be compared.

## How a strategy is called

The runner, or an engine that contains one, drives your strategy:

```text
 Start                                      once; reset all state here
 for each release, in time order:
    the release's bars become visible       absent slots stay absent
    On_Release (Batch, Decisions)           also during warm-up
    the decision set is checked             one bad target rejects the release
    evaluation only: targets are published  also when there are none
 Finish (Completed)                         once

 any exception on the way:  Finish (Failed), then the original exception
```

That last line describes the runner. Engines that run many strategies can replace the exception:

| Engine | Daily | Minute |
| --- | --- | --- |
| Sweep | `Candidate_Failure`, naming the cause | `Candidate_Failure`, naming the cause |
| Walk-forward test | `Candidate_Failure`, naming the cause | The original exception |
| Continuous validation | `Run_Failure`, naming the cause | `Market.Backtest.Execution_Failure`, naming the fold but not the cause |

To find a hidden cause, run the strategy alone. An exception from `Finish (Completed)`
itself is passed on, and `Finish` is not called again.

During warm-up a strategy may update its state but not set a target. Only the current batch
is passed to it. This keeps ordinary code causal, but it is not a sandbox: a strategy that was
given the whole snapshot could look ahead. [Extending the framework](extending.md) lists the
exact rules.

## How a decision becomes a fill

Both portfolio engines use the same order for each release. Everything the strategy sees has
already settled:

```text
 daily:   opening of this session ─> earlier targets settle ─┐
 minute:  every opening up to now ─> earlier targets settle ─┤
                                                             v
          sales first, then purchases, each in slot order
          known closes value the account; absent ones use the last close
          the strategy is called (with the account, if it asked for it)
          its new targets replace the outstanding ones
```

- A target settles at a **later** opening, never at the price it was based on.
- On the minute clock a bar is known one minute after its label, plus the configured lag, and an
  opening at exactly that instant is too early. The decision on the 14:30 bar therefore fills at
  14:32 at the earliest. The [minute engine guide](intraday-backtest.md) has a table.
- A change settles in full or not at all. If cash would become negative, the target stays
  outstanding and is tried again at each later opening until it fills or is replaced. This can
  even happen to a sale whose fee exceeds its proceeds.
- A missing opening fills nothing and leaves the target in place.
- Nothing is sold when the run ends. Targets that could not fill are reported as unresolved.

Slippage first moves the price against you, the amount is then rounded, and the commission is
computed from it. Money is an exact integer number of eight-decimal dollars. Only ratios such
as returns are approximate. See [portfolio accounting](portfolio-accounting.md).

## Where training ends and testing begins

```text
 sessions   1-15    16-30   31-45   46-60   61-75
 fold 1     train   train   TEST
 fold 2             train   train   TEST
 fold 3                     train   train   TEST

 per fold:  sweep on the training slice ─> rank ─> freeze one winner
            ─> new strategy, new or continuing account ─> run the test once
```

- Training works on its own copy of the training sessions. Neither the test data nor its
  resource limit reaches the ranking.
- Test warm-up replays sessions before the test to fill indicators. They may belong to training;
  no trade is made in them.
- **Walk-forward** gives every test new capital. A fold without an eligible candidate is reported
  as such, and the others continue.
- **Continuous** validation carries one account through adjacent tests. At each boundary the
  strategy is replaced and its open targets are cancelled, while cash and holdings stay. A
  fold without an eligible candidate ends the whole run.
- Benchmarks, cost scenarios, stability and statistics read finished results. None of them can
  influence a selection.

Daily and minute training differ in one point. Daily training has no warm-up of its own, so
indicators fill up inside the training window. Minute training that starts at the beginning
of the replay includes the replay's warm-up.

## Daily and minute packages

The two clocks have separate types, so that one cannot be used for the other by mistake. All names
start with `Market.`:

| Step | Daily | Minute |
| --- | --- | --- |
| Calendar | `Collection.Session_Calendar` | `Collection.Intraday.Schedule` |
| Replay | `Replay` | `Replay.Intraday` |
| Capture from SQLite | `Replay.SQLite` | `Replay.Intraday.SQLite` |
| Strategy and runner | `Strategies`, `Strategies.Runner` | `Strategies.Intraday`, `Strategies.Intraday.Runner` |
| Reference rules | `Reference.Dual_SMA` and others | `Reference.Intraday.Dual_SMA` and others |
| Share-only backtest | `Backtest` | `Backtest.Intraday` |
| Portfolio | `Backtest.Portfolios` | `Backtest.Intraday.Portfolios` |
| Allocation | `Backtest.Allocation` | `Backtest.Intraday.Allocation` |
| Performance | `Backtest.Performance` | `Backtest.Intraday.Performance` |
| Benchmarks | `Backtest.Benchmarks` | `Backtest.Intraday.Benchmarks` |
| Sweep | `Optimization.Sweeps` | `Optimization.Intraday_Sweeps` |
| Sweep analysis | `Optimization.Analysis` | `Optimization.Intraday_Analysis` |
| One holdout | `Validation.Windows` with `Fixed_Holdout` | `Validation.Intraday.Holdouts` |
| Walk-forward | `Validation.Walk_Forward` | `Validation.Intraday.Holdouts.Walk_Forward` |
| Continuous | `Validation.Continuous` | `Validation.Intraday.Holdouts.Continuous` |
| Cost sensitivity, new capital per fold | `Validation.Sensitivity` | None |
| Cost sensitivity, continuous | `Validation.Continuous.Sensitivity` | `Validation.Intraday.Holdouts.Continuous.Sensitivity` |
| Benchmark of a validation | `Validation.Benchmarks` | `Validation.Intraday.Holdouts.Continuous.Benchmarks` |
| Statistics input | `Validation.Statistics.Continuous` | `Validation.Intraday.Holdouts.Continuous.Sources` |
| Parameter stability | `Validation.Stability` | `Validation.Intraday.Stability` |
| Market regimes | `Validation.Regimes` | `Validation.Intraday.Regimes` |
| Trials from a sweep | `Validation.Statistics.Trials.From_Sweeps` | None |

Money, costs, sizing, the window configuration and the statistics on finished results are shared by
both clocks.

## Who owns what

| Object | Owner and lifetime |
| --- | --- |
| Replay snapshot | You. Declare it `aliased`. It cannot change after admission and must outlive every session that reads it |
| Slice of a snapshot | Independent. The original may be gone |
| Replay session | You. One reader at a time; reset it or create another to run again |
| Batch, account copy, published decisions | Yours to keep: each owns its contents |
| Decision set | Valid only during the callback |
| Strategy | You. One run at a time |
| Backtest, sweep and validation results | You. Independent of the replay, the schedule and the strategy |
| SQLite connection | You. Use one per task. It closes itself when it goes out of scope |
| Indicator state | You. One per series |

Work runs on the caller's task unless you ask for a parallel sweep. Then a bounded pool runs the
training candidates over the same read-only snapshot, each with its own strategy and account, and
ends before the call returns. The snapshot must stay alive until then. Results do not depend on
the number of workers.

## Public API and program boundaries

[Choosing a library](library-selection.md) lists the thirteen supported libraries, their
dependencies and the parts that are internal. The programs draw a second boundary around the
network:

```text
 may contact the provider:   market-alpaca   market-sync   market-data-service
                                                                  ^
                                              local Unix socket   │
                                                                  │
 no provider code:           market-data-request ─────────────────┤
                             market-storage import-export ────────┤
                             market-collection-terminal ──────────┘
                             all other programs: files and SQLite only

 web programs listen on 127.0.0.1 only
```

Only the service's short-lived worker reads the credentials that systemd delivers.
[Operating local services](operations.md) describes these programs.

## Boundaries

| Component | Responsibility |
| --- | --- |
| Public framework | Domain types, validation, fixture handling, and reusable adapters as they are implemented. |
| Private application | Actual strategies, parameters, research, and deployment choices. |
| Runtime storage | Credentials, downloaded data, account state, and operational logs outside either Git repository. |

A private application consumes a pinned framework version. The framework
must build and run its offline checks independently of private code or services.
Keep it as a normal Ada project; add process boundaries only for a concrete need.

The framework, library, and executable GPR files named below live in `gpr/`.
Sibling projects import each other by filename; component test and dependency
probe projects live alongside their tests.

## Technical indicators

`market_indicators.gpr` imports only `market_framework.gpr`. Its
[`Market.Indicators`](api:Market.Indicators) children consume validated,
completed [`Market.Bars.Bar`](api:Market.Bars.Bar) values without a storage
interface, provider, UI, or network dependency. One limited state owns one
stream and publishes timestamped, explicitly ready derived values. Historical
replay and prospective event-by-event consumers use the same updates; there is
no look-ahead, gap filling, or trading logic. Exact bar representation and
serialization remain in the core. See [indicator conventions and
qualification](indicators.md).

`market_analysis.gpr` composes that library with `market_storage_interface.gpr`.
`Market.Analysis.Evaluate` takes a `Bounded_Reader`, full daily key, display
interval, ordered typed settings and optional lower bound; `Evaluate_Minutes`
takes the same for a one-minute key and also checks every label it reads. Both
run one shared replay, which counts bars and resets nothing at gaps. It collects one
bounded statement snapshot, releases the read lock, then feeds the selected
states chronologically. Only display rows and their aligned samples leave the
component. It has no HTTP or SQLite dependency. The history composition owns
the wire grammar, derived-number formatting and JSON; the collection terminal
inherits this route without a second reader. The synthetic executable does
not link analysis. See [terminal semantics](https://github.com/zackboll/ada-market-framework/blob/main/docs/indicator-terminal.md).

## Deterministic historical replay

`market_replay.gpr` builds [`Market.Replay`](api:Market.Replay) on the core, storage interface and
[`Market.Collection`](api:Market.Collection) calendar type. It admits ordered source rows against the
exact supplied calendar and delivers immutable-snapshot release batches on a
simulated clock. Indicator integration is a consumer, not a core dependency.
[`Market.Replay.Intraday`](api:Market.Replay.Intraday) in the same project traverses v2 intervals rather
than coverage gaps. It shares the collection release calculation, not the
daily clock or digest. Neither replay API mixes timeframes.
`market_replay_sqlite.gpr` alone adds the concrete SQLite backend and captures
all selected series in a scoped read-only transaction. The optional existing
calendar decoder attaches the exact-byte digest; the replay core does not
parse JSON. These libraries are not used by the historical terminal, whose
single-statement snapshot behavior is unchanged. See [replay](replay.md).

## Strategy interfaces

`market_strategies.gpr` imports replay, not its SQLite adapter or the indicators
library. [`Market.Strategies.Strategy`](api:Market.Strategies.Strategy) dispatches ordinary Ada callbacks against
caller-owned concrete state and typed configuration. [`Market.Strategies.Runner`](api:Market.Strategies.Runner)
gives the strategy only the complete current release, then delivers each
validated evaluation decision batch synchronously in canonical key order. This
is an API boundary, not isolation from arbitrary code. The separate synthetic
example opts into indicators and uses one state per full replay key. A private
project can link a pinned framework without publishing strategy code.
The [daily interface](strategies.md) and [minute interface](intraday-strategies.md)
share exact quantities, outcomes and private proposal types, not callbacks,
clocks or decision encodings. [`Market.Strategies.Intraday.Runner`](api:Market.Strategies.Intraday.Runner) consumes
already admitted minute sessions; no SQLite connection crosses admission.
Both clocks support portfolio accounting and the research terminal; the research
CLI remains daily.

## Simulated minute execution

[`Market.Backtest.Intraday`](api:Market.Backtest.Intraday) in `market_backtest.gpr` runs a private forwarding
strategy inside the minute runner. It advances an independent opening cursor
through the current availability time before forwarding each callback. Only
validated evaluation publications update desired positions. The [minute
engine](intraday-backtest.md) retains the merge boundaries for trace output,
not replay sessions or observations. It needs no second admission, opening
schedule, indicator library or provider connection.

The [minute portfolio](intraday-portfolio.md) is a separate execution engine
in the same library. It settles against actual shares and USD cash with
[`Market.Backtest.Money`](api:Market.Backtest.Money) and [`Market.Backtest.Costs`](api:Market.Backtest.Costs), then values at released
closes before dispatch. `Run_With_Account` supplies an [owned pre-decision
account](intraday-account-feedback.md) at that boundary; `Run` skips the copy.
Both use the minute runner's proposal validation and one financial journal.
Neither replays idealized fills or gives the strategy an opening cursor.
The [minute allocator](intraday-allocation.md) validates that callback pair
and keeps minute and refusal evidence. Both allocation adapters use the
private `Market.Backtest.Planning` calculation on scalar positions. Neither
adapts replay calendars or publishes decisions on behalf of a strategy.

[Intraday performance](intraday-performance.md) consumes only the completed
portfolio's initial balances, replay identity and evaluation valuations.
One scan advances independent release and session statistics. The daily
and minute analyzers share exact drawdown ordering and ACT/365 arithmetic,
not clock admission or history storage. Neither writes ratios into the ledger.

[Intraday benchmarks](intraday-benchmarks.md) preflight the passive clock
against that completed ledger and dispatch one private passive rule through
[`Market.Backtest.Intraday.Portfolios.Run`](api:Market.Backtest.Intraday.Portfolios.Run). Both exact ledger streams feed
new evidence hashes without altering either financial writer. The independent
[`Market.Backtest.Intraday.Performance.Relative`](api:Market.Backtest.Intraday.Performance.Relative) child owns two absolute reports
plus paired derivatives. It needs no replay cursor or SQLite connection.

## Simulated daily execution

`market_backtest.gpr` builds [`Market.Backtest`](api:Market.Backtest) over replay and the strategy
runner, with no concrete storage or provider dependency. It validates an
explicit UTC opening per scoped release before starting the strategy. A trusted
runner hook reconciles earlier decisions at each modeled opening, before the
strategy sees the completed bar. [BACKTEST-001](backtest.md) retains its
idealized exact share ledger and canonical trace. The separate
[`Market.Backtest.Portfolios`](portfolio-accounting.md) model settles against
actual USD cash and positions, then values available closing marks before the
same strategy callback. Exact integer accounting and independent return/risk
analytics remain offline; neither model has a brokerage interface.

## Typed offline experiments

[Intraday optimization](intraday-optimization.md) runs on the caller or a bounded Ada pool over one
minute snapshot, with independent ledgers and optional evaluation capture.
[Intraday sweep analysis](intraday-optimization-analysis.md) projects those completed
summaries, release and session clocks separately, into owned filter, ranking, frontier
and grid results. Its ranking, dominance and grid navigation are private generic and
child units shared with the daily analysis package, so both use the same algorithms.

[Intraday validation](intraday-validation.md) in `market_validation.gpr`
plans one session split on the replay clock, trains on an independently
owned slice and passes only the selected typed settings and common terms
to a new portfolio. Neither the holdout nor its budget enters ranking.
[Intraday walk-forward](intraday-walk-forward.md) indexes represented session
days once, preflights all slices, and repeats this same executor sequentially.
Only training candidates can run concurrently. Detached fold evidence supports
analysis without retaining the source replay or any execution journals.
[Continuous intraday validation](intraday-continuous.md) instead retains one
minute journal, replacing strategies but not financial ownership. Both share
the training ranker and selection encoder.
[Continuous intraday cost sensitivity](intraday-continuous-cost-sensitivity.md)
shares one immutable frozen schedule among scenario results; each scenario owns
its own minute journal.
[Continuous intraday passive benchmarks](intraday-continuous-benchmarks.md)
borrow a completed journal, run one passive portfolio through
[`Market.Backtest.Intraday.Benchmarks`](api:Market.Backtest.Intraday.Benchmarks), inspect its ledger synchronously for
fold attribution and retain only the relative analysis and compact fold reports.
[Intraday session statistics](intraday-statistical-robustness.md) read either
completed result into an owned [`Market.Validation.Statistics.Source`](api:Market.Validation.Statistics.Source), one row per
trading day, for the existing bootstrap. The `Sources` children of `Continuous`
and its `Benchmarks` borrow the private evidence;
[`Market.Validation.Statistics.Intraday`](api:Market.Validation.Statistics.Intraday) maps sessions to rows.
[Intraday market regimes](intraday-market-regimes.md) reuse that capture
behind [`Regimes.Analysis`](api:Market.Validation.Intraday.Regimes.Analysis) and the two continuous `Attribution` adapters.
The classifier consumes only an admitted reference replay, never strategy
state. No label feeds back into the simulation or training.
[Intraday parameter stability](intraday-parameter-stability.md) reads the retained
training rankings of either funding model. [`Market.Validation.Intraday.Stability`](api:Market.Validation.Intraday.Stability)
owns the report types and the comparison of two rankings. The `Stability` children
of `Walk_Forward` and `Continuous` borrow the private evidence, and one private
builder does all admission, accounting and hashing.

`market_optimization.gpr` builds on `market_backtest.gpr` and its immutable
replay dependency. `Market.Optimization.Sweeps` accepts caller-defined Ada
axis and parameter types and uses the existing portfolio engine for both
fixed-share and account-aware strategies. By default it retains only typed
summaries and hashes. An explicit capture policy also keeps each candidate's
evaluation equity; daily capture needs the sequential executor. That is the
default executor; an explicit policy can use bounded native workers over the
same snapshot.
Workers own simulation and hashing state; the caller joins them before ordered
publication. The [optimization guide](optimization.md)
specifies identity framing and external consumption. The separate
[analysis API](optimization-analysis.md) projects completed summaries into
owned filter, ranking, frontier and grid results without retaining replay or
strategy objects. No research JSON,
database, network, service or frontend dependency is added to this library.

`market_validation.gpr` builds on the same offline closure. It slices admitted
replay and explicit opening schedules by session ordinal, ranks completed
training results, then constructs a new strategy and ledger for the selected
test. Only a training sweep may use the existing worker pool; folds and tests
are sequential. It retains owned ranking evidence and summaries, not portfolio
histories. See [chronological validation](validation.md) for budgets, API-level
causality and independent-reset aggregation.

[`Market.Validation.Continuous`](api:Market.Validation.Continuous) shares the training ranking and evidence encoder,
but supplies a segmented lifecycle driver to the same portfolio engine. Each
fold runs through the ordinary strategy runner on a bounded replay. Only
evaluation releases reach the funded ledger, and only the private engine
mutates cash, holdings, basis and the active target index. Read-only boundary
and callback views keep execution state out of training. The
[continuous-capital guide](validation-continuous.md) describes the resulting
financial trace, resource model and local qualification commands.

[`Market.Backtest.Performance.Relative`](api:Market.Backtest.Performance.Relative) builds an owned, aligned result from
completed exact equity observations. It has no provider or strategy instance.
[`Market.Backtest.Benchmarks`](api:Market.Backtest.Benchmarks) validates matched assumptions, runs one passive
policy through the ordinary portfolio engine and captures the two evaluation
curves. [`Market.Validation.Benchmarks`](api:Market.Validation.Benchmarks) borrows the completed continuous ledger
and projects fold reports from that same comparison. See the
[benchmark guide](benchmark-analytics.md) for the library integration,
admission ceilings and qualification commands.

[`Market.Validation.Stability`](api:Market.Validation.Stability) reads retained training evidence, including
effective parameter identities in grid order. [Selection diagnostics](parameter-stability.md)
do not feed back into execution. [`Market.Validation.Regimes`](api:Market.Validation.Regimes) uses an explicit
reference replay and opening schedule. Its [attribution child](market-regimes.md)
joins classifications to completed portfolios or comparisons, not reset summaries.

`Statistics.Trials.From_Sweeps` imports compact equity optionally retained
by sequential daily optimization, without a reverse dependency on validation.
`Statistics.Trials` also accepts owned completed sources. `Inference`,
`Multiple_Testing` and `Overfitting.CSCV` expose [selection-bias
diagnostics](overfitting-diagnostics.md) without execution callbacks or
changes to existing financial identities.

[`Market.Validation.Statistics`](api:Market.Validation.Statistics) admits completed exact equity evidence;
`Statistics.Continuous` borrows the uninterrupted ledger or full comparison.
`Statistics.Random` and `Statistics.Bootstrap` generate one reproducible path at
a time, and `Statistics.Distributions` summarizes available replicate metrics.
Effects apply only to normalized wealth, not to executions or positions. The
[statistical robustness guide](statistical-robustness.md) explains numerical
availability, canonical evidence, and the offline consumer and test commands.

[`Market.Validation.Sensitivity`](api:Market.Validation.Sensitivity) uses that same library project and portfolio
engine. It retains the original baseline validation evidence, reuses the
completed baseline tests, and reruns each additional cost assumption with the
same typed fold winner, scoped replay and opening schedule. Stress runs are
sequential and retain only their owned summaries and exact trace digests. See
[cost sensitivity](cost-sensitivity.md) for budgets and comparison semantics.
The [`Market.Validation.Continuous.Sensitivity`](api:Market.Validation.Continuous.Sensitivity) child reuses the ordinary
continuous baseline and shares its owned frozen selection schedule across
sequential, independently funded segmented runs. Its `Analysis` child adapts
whole-run summaries to sensitivity grid analytics and compares exact aligned
equity without relaxing passive benchmark matching. See the
[continuous cost sensitivity guide](continuous-cost-sensitivity.md).

## Offline research composition

`market_reference_strategies.gpr` builds [`Market.Reference`](api:Market.Reference) and ordinary
consumers of the public strategy and indicator libraries, four for each clock.
Nothing in the framework dispatch depends on those implementations.
`market_research.gpr` owns the bounded research JSON reader, the typed
configuration, strategy dispatch and report/hash encoding, and imports the
calendar decoder and the read-only SQLite capture. `market_backtest_cli.gpr`
adds the command line. `market-backtest` validates the scope and explicit openings,
selects one concrete instance, runs the portfolio engine once and publishes a
bounded summary or streams the existing financial trace. No provider, data
service, HTTP or broker dependency enters this application. See the
[runner](research-runner.md) and [reference rules](reference-strategies.md).

The separately built `market_backtest_terminal.gpr`
adds the dedicated Sparrow research composition, one protected admission slot
and one native execution worker. The worker captures a consistent read-only
SQLite snapshot, closes SQLite, executes once, then projects drawdowns, indicators
and fill references before publishing the result. Presentation reads
only the frozen replay and portfolio. No collection client, provider adapter, libcurl or brokerage
interface is linked by the terminal.

Daily and minute research are two instances of one generic coordinator, which owns
authorization, revisions, admission, the worker and shutdown. Minute mode counts the
scheduled releases from the calendar before it opens SQLite, captures through
`Market.Replay.Intraday.SQLite`, runs `Market.Backtest.Intraday.Portfolios` once and
analyzes it with `Market.Backtest.Intraday.Performance`. It copies the admitted bars
into a grid with their indicators and frees the snapshot before publishing. See the
[research terminal](https://github.com/zackboll/ada-market-framework/blob/main/docs/research-terminal.md).

## Alpaca data collection

The separate, read-only `market-alpaca` command:

1. Request a bounded historical range for a small, explicit symbol list.
2. Convert the provider response into the framework's bar representation.
3. Record the provider, requested feed, interval, timezone, and adjustment mode.
4. Store the result outside the source tree, then load and inspect it offline.

Keep HTTP, authentication, pagination, rate limits, and provider JSON in the
adapter. Domain code should not depend on an Alpaca response format. Preserve
source timestamps and distinguish them from local receipt times when relevant.
Make incomplete responses and invalid bars visible instead of silently filling
gaps or substituting another feed.

The adapter admits a typed timeframe from schema 1 (`1Day`) or schema 2
(`1Min`). The profile links request construction, page label validation,
manifest parser identity, and the import series key. The minute label stays
at interval start; interval end gates acquisition but is not publication
time. The core bar and CSV formats remain interval-agnostic. See
[intraday market data](intraday-market-data.md).

The adapter keeps credential policy and ownership in Ada and uses a narrow
libcurl bridge for HTTPS receipt and errors, plus native atomic Linux publication.
Collector tests inject transport and time; `make test-https` also exercises the
production adapter against an independent local TLS peer with invented keys.
See [ALPACA-001](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/ALPACA-001.md) for request and output contracts and the
[HTTPS guide](https-transport.md) for policy, qualification and limitations.

## Historical storage

`market_storage.gpr` depends on the storage interface, the filesystem component
and Sparrow SQLite, not on a provider. `market_storage_interface.gpr` exposes [`Market.Storage`](api:Market.Storage), the
backend-independent Ada contract, without linking SQLite;
[`Market.Storage.SQLite`](api:Market.Storage.SQLite) implements it. `market_storage_alpaca.gpr` adds a
read-only dataset adapter over the existing request and page validators, and
`market_storage_cli.gpr` composes them. The CLI does not link Alpaca HTTPS or
authentication. See the [storage guide](storage.md) for ownership, schema,
exact values, and provenance.
Both profiles use the same SQLite v1 schema. Timeframe and `asof` distinguish
independent series even when their symbols and UTC labels agree. Daily-only
consumers do not obtain broader authorization from the offline verifier.

## Local filesystem

`market_filesystem.gpr` is shared by the offline Alpaca provider, the SQLite
backend, the calendar decoders and the web programs' token files. It owns path resolution, Git exclusion and filesystem privacy checks,
without provider, HTTP, database or synchronization dependencies. Alpaca owns
the run layout, cleanup and when to publish; SQLite owns sidecar policy and
its lock-preserving header inspection. See [filesystem policy](filesystem.md).

## Incremental collection

`market_collection.gpr` builds the provider-independent `Market.Collection`
planner using only the storage interface and core. It matches exact eligible
calendar labels to observations and coalesces consecutive missing sessions.
Its [`Market.Collection.Intraday`](api:Market.Collection.Intraday) child instead merges the eligible prefix of
each explicit UTC interval with an indexed timestamp stream. It keeps a cursor
and bounded output, not a table of scheduled minutes. The sibling project
`market_session_calendar.gpr` supplies [`Market.Collection.Intraday.Calendars`](api:Market.Collection.Intraday.Calendars)
for strict v2 decoding and exact byte digests. Neither planner contacts Alpaca.

`market_sync.gpr` provides `Alpaca.Sync`: strict configuration loading, translation
to existing Alpaca requests, shared collector work limits, and validated offline
import. The direct CLI selects the planner by schema. Both profiles use one
collection loop; minute acquisitions also enforce the release floor at the
collector's actual start and on the verified manifest before import. It needs
neither the SQLite backend nor HTTPS. `market_sync_cli.gpr`
composes it with SQLite and the production HTTPS transport. The plan command
never invokes the transport. See [incremental collection](incremental-collection.md).
`market_session_calendar.gpr` shares both calendar decoders between
synchronization, the collection terminal and the research programs, without
linking the direct Alpaca synchronization adapter.

## Credential-isolated data access

`market_data_request.gpr` uses only the core, Sparrow JSON and GNAT.Sockets.
`market_data_service.gpr` composes the same local protocol with restricted
admission, the existing collector and HTTPS adapter, and offline archive
verification. `Market.Data_Access.Exports` owns normalized export encoding,
identity and validation independent of socket transport and persistence. The
verifier's service view supplies selected acquisition metadata and exact checked
CSV bytes without disclosing the manifest or raw pages. `market_storage_export.gpr`
maps a validated dataset to [`Market.Storage.Database`](api:Market.Storage.Database); the service does not link
SQLite and the import CLI does not link the provider transport. Only the
installed service's short-lived worker reads systemd
credential values; only the explicit collection terminal web composition uses
the socket, as an unprivileged client. See
[data access](data-access.md) for the trust model, resource accounting and
private normalized export policy.

## Local web demo

`market_http.gpr` consumes the core and Sparrow HTTP/JSON, never SQLite, the
collector, or the sync planner. `market_server.gpr` supplies the standalone
loopback executable. The browser contract is HTTP/JSON; Ada financial types
remain independent of transport. See [web architecture](web-architecture.md).

`market_history_server.gpr` explicitly composes the shared HTTP server and SQLite
backend; the synthetic demo and terminal still have no storage dependency. The history layer
consumes [`Market.Storage.Bounded_Reader`](api:Market.Storage.Bounded_Reader) and selects SQLite at composition time.
Its one persistent connection belongs to a Sparrow worker from validated startup
through shutdown. This process does not depend on provider HTTPS, credentials,
or the installed data service. The default headless build has no frontend build
dependency. Its optional `history_terminal` profile adds only embedded UI assets
and the same-origin `/history` shell; the REST and storage paths are unchanged.

Availability for a complete series uses one indexed statement on the same worker
as discovery and bars. The browser requests it only on explicit series selection
or retry, and uses its whole-day recommendation to load the chart from a separate
read snapshot. Database query presets do not replace client-only viewport controls.
One-minute browsing uses its own routes and [`Market.Storage.Window_Reader`](api:Market.Storage.Window_Reader), only
after a startup opt-in that the collection composition never sets. One-minute
indicators use a further route behind the same opt-in, advertised by a header of
their own. The terminal replaces a window, its samples and its settings together.
See [historical API](historical-api.md) and [historical terminal](https://github.com/zackboll/ada-market-framework/blob/main/docs/historical-terminal.md).

`market_collection_terminal.gpr` adds the typed IPC client, normalized storage
adapter and `Market.Data_Access.Coordinator` to the historical reader and shared
HTTP infrastructure. Only that composition registers operation routes and
selects buffered JSON POST support. One protected job slot and a dedicated
worker separate service IPC and the short-lived import writer from the reactor
and the historical SQLite reader. With a trusted calendar, the same operation
slot and worker own offline planning, bounded reviewed batches and import-only
recovery. Planning reads use a separate read-only connection. Neither the
service nor the protocol changes. See the [collection terminal](https://github.com/zackboll/ada-market-framework/blob/main/docs/collection-terminal.md)
and [synchronization terminal](https://github.com/zackboll/ada-market-framework/blob/main/docs/synchronization-terminal.md) guides.

## Not provided

A brokerage execution component would need a security mapping, holdings and
outstanding orders, broker access and independent limits. The simulated
backtests and portfolios are not such a component. Strategy code does not need
broker credentials.

The framework has no order submission path. If one is ever added, paper
execution comes before live execution, as a separate and explicit task. A
data-only adapter does not by itself reduce the permissions of the credential
it uses. There is also no plugin discovery and no distributed service.

## Licensing

New framework code is offered under Apache-2.0. That choice does not grant rights
to redistribute provider data, third-party code, or the user's private work.
Keep public examples synthetic and document any later external dependency's
license when introducing it.
