--  SPDX-License-Identifier: Apache-2.0
with Market.Backtest.Intraday.Performance.Relative;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Sizing;

package Market.Backtest.Intraday.Benchmarks is
   --  One offline price-return simulation against a completed ledger. No
   --  active callbacks, liquidation, dividends, corporate actions or yield.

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
            --  Complete selected raw USD minute identity in the benchmark replay.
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

   --  Unselected seven-field key or fixed shares above passive ceiling.
   Invalid_Definition : exception;

   --  Caller ceilings, checked before any passive callbacks.
   type Budget is record
      --  Maximum passive releases including warm-up.
      Scheduled : Natural range 0 .. Replay.Intraday.Max_Releases;
      --  Maximum scheduled releases times passive width, bounding ledger
      --  cells, events and preflight traversal.
      Slots : Natural range 0 .. Replay.Intraday.Max_Slots;
      --  Evaluations, sessions and logical retention limits.
      Rows : Performance.Relative.Budget;
   end record;

   --  At most one buy can settle.
   --  @field Present True only for a completed fill.
   type Acquisition (Present : Boolean := False) is record
      case Present is
         when True =>
            --  Exact quantity, origin, prices, cash flows and commission.
            Event : Portfolios.Opening_Event;
            --  Execution at Label, not Available_At.
            Opening : Minute_Timing;
         when False => null;
      end case;
   end record;

   --  Execution evidence independent of both ledgers and snapshots.
   type Evidence is record
      --  Original active funding, costs and constraints.
      Strategy_Settings : Portfolios.Configuration;
      --  Matched passive settings with its own share ceiling.
      Benchmark_Settings : Portfolios.Configuration;
      --  Passive totals including cash deferrals, charged costs and balances.
      Account : Portfolios.Statistics;
      --  Passive starts (one on success).
      Passive_Runs : Natural;
      --  Single decision and origin, absent for cash or no eligible bar.
      Desired : Target_Intent;
      --  Still pending at EOF, if any.
      Unresolved : Pending_Target;
      --  Actual final passive shares.
      Held : Strategies.Target_Quantity := 0.0;
      --  Acquisition evidence if settled.
      Fill : Acquisition;
      --  SHA-256 of unchanged active portfolio bytes.
      Strategy_Trace : Performance.Relative.Digest;
      --  SHA-256 of unchanged passive portfolio bytes.
      Benchmark_Trace : Performance.Relative.Digest;
      --  Passive trace and complete definition digest.
      Benchmark_ID : Performance.Relative.Digest;
      --  Combined trace, policy and relative evidence digest.
      Comparison_ID : Performance.Relative.Digest;
   end record;

   --  Optional elapsed seconds, excluded from all identities.
   type Timings is record
      --  Input and schedule checks.
      Admission : Duration;
      --  One portfolio execution.
      Execution : Duration;
      --  Pairing, analytics and hashing including both financial traces.
      Analysis : Performance.Relative.Timings;
   end record;

   --  Immutable limited owner. Concurrent reads until finalization.
   type Result (<>) is limited private;

   --  Validate the entire evaluation schedule, then run exactly one
   --  cash-constrained portfolio. Select once on a present evaluation;
   --  allocated shares use the slipped close and an all-in tick budget.
   --  @param Strategy Completed ledger of any minute strategy mode.
   --  @param Input Admitted immutable passive snapshot, borrowed for this call.
   --  @param Choice Cash or a single selected raw USD 1Min key and policy.
   --  @param Settings Matched passive finance; ceiling may differ.
   --  @param Strategy_Rate Explicit sessions per year.
   --  @param Benchmark_Rate Same annualization assumption.
   --  @param Limits Passive work and retained evidence ceilings.
   --  @param Profile Optional timings written on success.
   --  @param Inspect Optional synchronous read-only visitor called once,
   --  on the calling task, with the completed passive ledger after the
   --  analysis and all identities are complete and before return. The
   --  ledger is valid only during the call. An exception propagates
   --  unchanged and no result is returned. Null (default) skips it.
   --  It never affects evidence, identities or timings.
   --  @return Independent complete comparison, never a partial result.
   --  @exception Not_Admitted Replay snapshot is empty.
   --  @exception Invalid_Definition Key absent or shares above ceiling.
   --  @exception Incompatible Relative: clock, costs, model, funds or frequency differ.
   --  @exception Limit_Exceeded Relative: excessive or empty geometry.
   --  @exception Invalid_Configuration Unsupported portfolio inputs.
   --  @exception Invalid_Execution_Price Off-grid adjusted price.
   --  @exception Execution_Failure Portfolio invariant violation.
   --  @exception Constraint_Error Checked monetary overflow.
   function Compare
     (Strategy : Portfolios.Result; Input : not null access constant Replay.Intraday.Snapshot;
      Choice : Definition; Settings : Portfolios.Configuration; Strategy_Rate, Benchmark_Rate : Performance.Frequency;
      Limits : Budget; Profile : access Timings := null;
      Inspect : access procedure (Ledger : Portfolios.Result) := null) return Result;

   --  Count passive portfolios started by this package in this process,
   --  across all tasks and callers, including runs that later failed.
   --  Counted when the runner starts the passive strategy, so a rejected
   --  admission adds nothing and a repeated run is always visible. Other
   --  tasks may start runs between two calls. Never part of an identity.
   --  @return Count since elaboration.
   function Portfolio_Starts return Long_Long_Integer;

   --  Inspect the passive run.
   --  @param Item Live comparison.
   --  @return Owned execution evidence.
   function Execution (Item : Result) return Evidence;
   --  Inspect acquisition inputs.
   --  @param Item Live comparison.
   --  @return Original definition, including complete selected key if any.
   function Policy_Of (Item : Result) return Definition;
   --  Inspect paired metrics and both replay identities.
   --  @param Item Live comparison.
   --  @return Owned summary.
   function Summary_Of (Item : Result) return Performance.Relative.Comparison;
   --  Inspect a release.
   --  @param Item Live comparison.
   --  @param Index Evaluation ordinal starting at one.
   --  @return Owned release pair.
   --  @exception Constraint_Error Index beyond Releases.Count.
   function Release_At (Item : Result; Index : Positive) return Performance.Relative.Pair;
   --  Inspect an observed endpoint.
   --  @param Item Live comparison.
   --  @param Index Trading day ordinal starting at one.
   --  @return Owned session pair.
   --  @exception Constraint_Error Index beyond Sessions.Count.
   function Session_At (Item : Result; Index : Positive) return Performance.Relative.Pair;
   --  Measure owned storage.
   --  @param Item Live comparison.
   --  @return Inline and reserved bytes excluding heap text and allocator overhead.
   function Retained_Bytes (Item : Result) return Long_Long_Integer;
private
   --  Exclusive ownership of one indefinite analysis.
   type Handle is access Performance.Relative.Result;
   --  Owns all evidence independently of passive settlement.
   --  Mode governs which policy details survive.
   type Result (Mode : Kind) is limited new Ada.Finalization.Limited_Controlled with record
      --  Policy including copied key text where applicable.
      Choice : Definition (Mode);
      --  Fixed-size settlement evidence.
      Log : Evidence;
      --  Set once after simulation.
      Curve : Handle;
   end record;
   --  Release the owned analysis on normal or exceptional exit.
   --  @param Item Comparison being finalized; its analysis may still be null.
   overriding procedure Finalize (Item : in out Result);
end Market.Backtest.Intraday.Benchmarks;
