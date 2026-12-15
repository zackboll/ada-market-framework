--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Indefinite_Holders;
private with Ada.Containers.Vectors;
with Market.Backtest.Performance.Relative;
with Market.Backtest.Portfolios;
with Market.Backtest.Sizing;

package Market.Backtest.Benchmarks is
   --  Compare a completed portfolio with one explicit, independently funded
   --  passive simulation. Uses the next-open ledger, not a price index.
   --  No strategy, provider connection or factory is accepted from callers.

   --  Initial passive funding policy.
   type Kind is (
      --  Zero-interest cash only; never submits a target.
      Cash,
      --  Requests an explicit share quantity once.
      Fixed_Shares,
      --  Sizes once from a completed close and a basis-point cash budget.
      Allocated_Capital);

   --  Explicit benchmark choice. Only the full Key may be purchased.
   --  @field Mode Selects the initial acquisition policy.
   type Definition (Mode : Kind) is record
      case Mode is
         when Cash => null;
         when Fixed_Shares | Allocated_Capital =>
            --  Complete selected raw USD daily identity in the benchmark replay.
            Key : Storage.Series;
            case Mode is
               when Fixed_Shares =>
                  --  Exact initial target, bounded by the configured ceiling.
                  Shares : Strategies.Target_Quantity;
               when Allocated_Capital =>
                  --  Share of original capital (bps) available for estimated cost.
                  Allocation : Sizing.Allocation_Rate;
               when Cash => null;
            end case;
      end case;
   end record;

   --  Caller-selected admission ceilings within the replay hard limits.
   type Budget is record
      --  Most paired evaluation sessions, 0 .. Replay.Max_Sessions.
      Sessions : Natural range 0 .. Replay.Max_Sessions;
      --  Most benchmark replay slots times all releases, including warm-up.
      Slot_Releases : Natural range 0 .. Replay.Max_Observations;
      --  Most retained comparison rows (one per evaluation release).
      Rows : Natural range 0 .. Replay.Max_Sessions;
   end record;

   --  Admission would exceed a caller-supplied ceiling.
   Limit_Exceeded : exception;

   --  Funding, costs, execution model, periods/year, or evaluation schedule differ.
   Incompatible_Portfolios : exception;

   --  Definition's key is not selected or fixed shares exceed the ceiling.
   Invalid_Definition : exception;

   --  Owned, copyable execution evidence. The two configurations may differ
   --  only in ceiling; replay keys and warm-up schedules need not match.
   type Evidence is record
      --  Completed active configuration (including its own target ceiling).
      Strategy_Settings : Portfolios.Configuration;
      --  Passive configuration used by the ledger.
      Benchmark_Settings : Portfolios.Configuration;
      --  Admitted replay identity for the completed active portfolio.
      Strategy_Replay : Performance.Relative.Digest;
      --  Admitted replay identity for the passive simulation.
      Benchmark_Replay : Performance.Relative.Digest;
      --  Exact-trace SHA-256 of the completed active ledger.
      Strategy_Trace : Performance.Relative.Digest;
      --  Exact-trace SHA-256 of the passive ledger.
      Benchmark_Trace : Performance.Relative.Digest;
      --  Versioned benchmark policy and passive trace digest.
      Benchmark_ID : Performance.Relative.Digest;
      --  Versioned matched comparison digest of policy and exact evidence.
      Comparison_ID : Performance.Relative.Digest;
      --  Final active balances and execution diagnostics.
      Strategy_Report : Portfolios.Report;
      --  Final benchmark balances and execution diagnostics; absent openings
      --  count replay slots, including inactive slots of a cash benchmark.
      Benchmark_Report : Portfolios.Report;
      --  Frozen acquisition target and its provenance, absent if never selected.
      Desired : Target_Intent;
      --  Actual final shares for the selected key, zero for cash.
      Held : Strategies.Target_Quantity;
   end record;

   --  Owned analytics and evidence, independent of both ledgers and the replay.
   --  Serialize access to each copy.
   type Result (<>) is private;

   --  Optional monotonic wall seconds for core comparison stages, not hashed.
   type Timings is record
      --  Passive portfolio engine, including its absolute analytics.
      Simulation : Duration;
      --  Capture of the two completed exact equity arrays.
      Capture : Duration;
      --  Ordinal date and release-time alignment of the completed series.
      Alignment : Duration;
      --  Remaining equity analysis and exact equity hashing after capture.
      Analytics : Duration;
   end record;

   --  Preflight, execute the passive policy once and compare at every exact
   --  evaluation opening/release. The inputs are borrowed synchronously.
   --  Both curves are funded at the opening (Opens_At) of the first
   --  evaluation release; with no evaluation release the funding instant is
   --  0001-01-01T00:00:00Z, which then labels the relative drawdown
   --  endpoints.
   --  @param Strategy Successful completed portfolio, standalone or segmented.
   --  @param Input Admitted replay for the passive benchmark, possibly with
   --    different keys and warm-up releases but the same evaluation calendar.
   --  @param Schedule Opening for every release in Input, in order.
   --  @param Choice Explicit benchmark definition.
   --  @param Settings Starting capital, costs, model and annualization must
   --    match Strategy. The passive ceiling is independent.
   --  @param Limits Work and retention ceilings, checked before simulation.
   --  @param Inspect Optional synchronous visitor of the successful passive
   --    ledger. May copy values but not retain the ledger; exceptions propagate.
   --  @param Profile Optional timing output written only on successful comparison.
   --  @return Owned comparison; no active callbacks or sweeps are performed.
   --  @exception Invalid_Definition Missing full key or excessive fixed target.
   --  @exception Limit_Exceeded Work or retention ceiling exceeded.
   --  @exception Incompatible_Portfolios Nonmatching settings or times.
   --  @exception Invalid_Configuration (Market.Backtest) Invalid replay or schedule.
   --  @exception Not_Admitted (Market.Replay) Input is not admitted.
   --  @exception Invalid_Commission (Market.Backtest.Costs) Invalid fixed commission.
   --  @exception Invalid_Execution_Price (Market.Backtest.Costs) Invalid adjusted price.
   --  @exception Execution_Failure (Market.Backtest) Ledger consistency failure.
   function Compare
     (Strategy : Portfolios.Result; Input : not null access constant Replay.Snapshot;
      Schedule : Execution_Schedule; Choice : Definition; Settings : Portfolios.Configuration;
      Limits : Budget; Inspect : access procedure (Ledger : Portfolios.Result) := null;
      Profile : access Timings := null) return Result;

   --  Read the completed aligned analytics.
   --  @param Item Completed comparison.
   --  @return Owned copy (linear in evaluation session count).
   function Analytics (Item : Result) return Performance.Relative.Result;

   --  Count scheduled pairs without copying aligned analytics.
   --  @param Item Completed comparison.
   --  @return Number of matched evaluation releases, including undefined periods.
   function Scheduled_Count (Item : Result) return Natural;

   --  Read the common opening checked before passive execution.
   --  @param Item Completed comparison.
   --  @param Index One-based evaluation ordinal excluding warm-up.
   --  @return Matched session date and modeled UTC opening.
   --  @exception Constraint_Error Index exceeds Scheduled_Count.
   function Opening_At (Item : Result; Index : Positive) return Session_Opening;

   --  Read the exact-trace identities, assumptions and execution totals.
   --  @param Item Completed comparison.
   --  @return Independent copy of the summary evidence.
   function Execution (Item : Result) return Evidence;

   --  Read the benchmark definition.
   --  @param Item Completed comparison.
   --  @return Owned copy of the explicit definition, including the full key if investable.
   function Policy_Of (Item : Result) return Definition;

private
   --  Owns one completed curve with no reference to a ledger.
   package Curves is new Ada.Containers.Indefinite_Holders
     (Performance.Relative.Result, Performance.Relative."=");

   --  Preserve exact evaluation clocks without retaining either ledger.
   package Openings is new Ada.Containers.Vectors (Positive, Session_Opening);

   --  Hold the owned summary and paired observations without either ledger.
   --  @field Clock One matched opening per evaluation pair.
   --  @field Mode Variant of the retained definition.
   --  @field Choice Benchmark definition for audit after input finalization.
   --  @field Curve Aligned observations and aggregate analytics.
   --  @field Logs Execution summary and exact evidence hashes.
   type Result (Mode : Kind) is record
      Choice : Definition (Mode);
      Curve : Curves.Holder;
      Logs : Evidence;
      Clock : Openings.Vector;
   end record;
end Market.Backtest.Benchmarks;