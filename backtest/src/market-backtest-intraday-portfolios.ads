--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Costs;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;

package Market.Backtest.Intraday.Portfolios is
   --  Offline, long-only minute settlement in a single USD account. Prices,
   --  shares and dollar amounts have eight decimal places. Sequence and slot
   --  references use the admitted schedule and canonical series order, from
   --  one. Results own all evidence and support concurrent read-only access
   --  while alive. Run_With_Account and account-aware segments supply
   --  pre-decision state.

   --  Supported full-fill execution contracts.
   type Execution_Model is (
      --  Missing slots, then sales, then purchases, each in slot order, at
      --  openings strictly later than the accepted release's availability.
      Cash_Constrained_Next_Eligible_Minute_Open);

   --  Explicit run inputs; no annualization or assumed trading calendar.
   type Configuration is record
      --  Initial USD ticks, one through Backtest.Portfolios.Max_Starting_Capital.
      Starting_Capital : Money.Amount;
      --  Inclusive target in shares per instrument, possibly zero.
      Ceiling : Strategies.Target_Quantity;
      --  Fixed USD ticks plus basis points on rounded executed notional.
      Commission : Costs.Commission;
      --  Adverse execution adjustment in basis points, 0 through 9999.
      Slippage : Costs.Slippage_Rate;
      --  Settlement rule used for every opening.
      Model : Execution_Model;
   end record;

   --  Exact USD ledger; slippage is embedded in the executed notionals.
   subtype Balances is Backtest.Portfolios.Balances;

   --  Outcome of one recorded opening slot.
   type Disposition is (
      --  No observation, even if no target is outstanding.
      Missing_Opening,
      --  Full signed cash flow would overdraw the account; retry later.
      Insufficient_Cash,
      --  Full difference from actual holdings settled.
      Filled);

   --  One opening transition. Resolve Sequence with Minute_At and Slot with
   --  Position_At. Missing openings have no proposal; Direction is immaterial
   --  and quantity, prices and proposed costs are zero in that case.
   type Opening_Event is record
      --  Scheduled opening sequence, not the most recent release.
      Sequence : Positive;
      --  Canonical instrument index.
      Slot : Positive;
      --  Whether any settlement occurred and why.
      Outcome : Disposition;
      --  Outstanding decision immediately before this slot, if any.
      Pending : Pending_Target;
      --  Side of a proposed trade.
      Direction : Side;
      --  Absolute proposed shares, without affordability scaling.
      Quantity : Strategies.Target_Quantity;
      --  Shares going into this event.
      Before : Strategies.Target_Quantity;
      --  Shares retained after settlement or deferral.
      After : Strategies.Target_Quantity;
      --  Unadjusted opening USD per share.
      Open_Price : Bars.Price;
      --  Proposed price rounded up on buys and down on sells.
      Execution_Price : Bars.Price;
      --  Proposed adjusted notional rounded to nearest, ties even.
      Notional : Money.Amount;
      --  Proposed commission; only Filled charges it.
      Commission : Money.Amount;
      --  Absolute proposed difference of rounded notionals, charged only in a fill price.
      Slippage : Money.Amount;
      --  Cash immediately before this event, after any earlier slots.
      Cash_Before : Money.Amount;
      --  Cash immediately after this event.
      Cash_After : Money.Amount;
      --  This instrument's acquisition cost before the event.
      Basis_Before : Money.Amount;
      --  Remaining acquisition cost, including buy fees.
      Basis_After : Money.Amount;
      --  Weighted-average cost removed by this sale; zero otherwise.
      Released_Basis : Money.Amount;
      --  Incremental net realized gain or loss on this event.
      Realized : Money.Amount;
   end record;

   --  Latest completed close, including original UTC label and availability.
   --  @field Present False until the first present observation is released.
   type Closing_Mark (Present : Boolean := False) is record
      --  Complete identity, including when no close is available.
      Key : Storage.Series;
      case Present is
         when True =>
            --  Exact USD closing price.
            Price : Bars.Price;
            --  Original release, never a later carry-forward time.
            Origin : Minute_Timing;
            --  True when the current release lacks this observation.
            Stale : Boolean;
         when False => null;
      end case;
   end record;

   --  Settled economic state at a release or EOF; EOF neither fills nor liquidates.
   type Position is record
      --  Complete canonical series identity.
      Key : Storage.Series;
      --  Settled shares.
      Shares : Strategies.Target_Quantity;
      --  Remaining acquisition cost, zero when flat.
      Basis : Money.Amount;
      --  Cumulative realized gain or loss on this instrument.
      Realized : Money.Amount;
      --  Rounded notional at the latest released close, zero when flat.
      Market_Value : Money.Amount;
      --  Market value less remaining basis.
      Unrealized : Money.Amount;
      --  Last validated target, even if satisfied.
      Desired : Target_Intent;
      --  Desired target only when different from Shares.
      Unresolved : Pending_Target;
   end record;

   --  Owned, copyable state after settlement and closing marks but before
   --  this release's proposals. No replay or ledger references. Retained
   --  copies cost the caller storage proportional to the instrument count.
   type Account_Snapshot (<>) is private;

   --  Identify the completed minute, not the last opening processed.
   --  @param Snapshot Pre-decision account.
   --  @return Sequence, trading day, interval, UTC label and availability, and phase.
   function Information (Snapshot : Account_Snapshot) return Minute_Timing;

   --  Recover the admitted model, costs and limits.
   --  @param Snapshot Pre-decision account.
   --  @return Run inputs captured before Start.
   function Settings_Of (Snapshot : Account_Snapshot) return Configuration;

   --  Inspect the original funding.
   --  @param Snapshot Pre-decision account.
   --  @return Initial USD ticks, not current cash.
   function Starting_Capital (Snapshot : Account_Snapshot) return Money.Amount;

   --  Bound an absolute target, including shares already held.
   --  @param Snapshot Pre-decision account.
   --  @return Inclusive per-instrument ceiling in shares.
   function Target_Ceiling (Snapshot : Account_Snapshot) return Strategies.Target_Quantity;

   --  Read settled cash and marked balances without reservations for targets.
   --  @param Snapshot Pre-decision account.
   --  @return Exact USD ledger, initially funded but otherwise zero during warm-up.
   function Balances_Of (Snapshot : Account_Snapshot) return Balances;

   --  Bound iteration in the batch's canonical order.
   --  @param Snapshot Pre-decision account.
   --  @return Number of selected series, including missing observations.
   function Instrument_Count (Snapshot : Account_Snapshot) return Positive;

   --  Inspect actual shares separately from prior intentions.
   --  @param Snapshot Pre-decision account.
   --  @param Slot One-based canonical series index.
   --  @return Owned position including satisfied and pending target evidence.
   --  @exception Constraint_Error Slot exceeds Instrument_Count.
   function Position_At (Snapshot : Account_Snapshot; Slot : Positive) return Position;

   --  Distinguish an actual cash refusal from an unattempted target. A buy
   --  or sale can be refused. Omissions and missing openings preserve the
   --  evidence; a fill or any newly accepted target (even the same quantity
   --  or a cancellation) clears it. Current proposals have no effect.
   --  @param Snapshot Owned pre-decision account after processed openings.
   --  @param Slot One-based canonical series index.
   --  @return True iff the currently unresolved origin in Slot has already
   --  received at least one Insufficient_Cash outcome. False in warm-up,
   --  without a pending target or when no such refusal has occurred.
   --  @exception Constraint_Error Slot exceeds Instrument_Count.
   function Cash_Deferred (Snapshot : Account_Snapshot; Slot : Positive) return Boolean;

   --  Inspect released prices only, including on flat positions.
   --  @param Snapshot Pre-decision account.
   --  @param Slot One-based canonical series index.
   --  @return Original completed close and provenance or explicit absence.
   --  @exception Constraint_Error Slot exceeds Instrument_Count.
   function Mark_At (Snapshot : Account_Snapshot; Slot : Positive) return Closing_Mark;

   --  Implement Start, On_Account_Release and Finish. Do not reenter or
   --  concurrently share an instance. Separate instances may share replay.
   type Account_Strategy is abstract limited new Strategies.Intraday.Strategy with private;

   --  A plain runner reached the inherited callback without an account.
   Account_Feedback_Required : exception;

   --  Reject accidental use without Run_With_Account.
   --  @param Self Account-dependent strategy; unchanged.
   --  @param Batch Ignored completed release.
   --  @param Decisions Unmodified proposal set.
   --  @exception Account_Feedback_Required Always raised by this implementation.
   overriding procedure On_Release
     (Self : in out Account_Strategy; Batch : Replay.Intraday.Batch;
      Decisions : in out Strategies.Intraday.Decision_Set);

   --  Called once per release including warm-up and all-missing minutes.
   --  @param Self Exclusive instance between Start and Finish.
   --  @param Batch Original completed release borrowed for this call.
   --  @param Account Immutable state through availability, unaffected by Set_Target.
   --  @param Decisions Callback-local proposals; only present evaluation slots qualify.
   procedure On_Account_Release
     (Self : in out Account_Strategy; Batch : Replay.Intraday.Batch;
      Account : Account_Snapshot; Decisions : in out Strategies.Intraday.Decision_Set) is abstract;

   --  Reconciled pre-decision state for one evaluation release.
   type Valuation is record
      --  Scheduled minute and valuation instant (Available_At).
      Timing : Minute_Timing;
      --  Cumulative settlement and current marked balances.
      Account : Balances;
      --  Carried closes on nonempty positions.
      Stale_Held : Natural;
      --  Carried closes on flat instruments, excluding absent marks.
      Stale_Flat : Natural;
   end record;

   --  Aggregate counts and final balances, including unresolved intentions.
   type Statistics is record
      --  Observations and scheduled slots across both phases.
      Coverage : Replay.Intraday.Coverage;
      --  Accepted targets including repetitions and explicit zeros.
      Intentions : Natural := 0;
      --  Settled purchases.
      Buys : Natural := 0;
      --  Settled sales.
      Sells : Natural := 0;
      --  Unaffordable proposals on either side, counting retries.
      Cash_Deferrals : Natural := 0;
      --  Absent scheduled slots including warm-up.
      Missing_Openings : Natural := 0;
      --  Instruments whose final desired and actual shares differ.
      Unresolved : Natural := 0;
      --  Sum of held stale counts across valuation points.
      Stale_Held : Natural := 0;
      --  Sum of flat stale counts across valuation points.
      Stale_Flat : Natural := 0;
      --  Last reconciled evaluation balances.
      Final : Balances;
      --  Ending equity less initial cash.
      Net_Profit : Money.Amount := 0;
   end record;

   --  Reject incompatible inputs without running a strategy.
   --  @param Input Admitted raw USD 1Min snapshot with distinct symbols.
   --  @param Settings Explicit model, shares, capital and costs.
   --  @exception Not_Admitted Replay snapshot is empty.
   --  @exception Invalid_Configuration Unsupported series, capital, workload or model.
   --  @exception Invalid_Commission Fixed commission outside Costs limits.
   procedure Check_Configuration (Input : Replay.Intraday.Snapshot; Settings : Configuration);

   --  Immutable heap-owned evidence released at finalization. No borrowed
   --  strategy, data source or snapshot survives Run. Space is linear in slots.
   type Result (<>) is limited private;

   --  One contiguous strategy lifetime in inclusive source coordinates.
   type Segment is record
      --  First local observation, possibly before evaluation.
      History : Positive;
      --  First financial release.
      First : Positive;
      --  Final financial release.
      Last : Positive;
   end record;
   --  Adjacent evaluation intervals in chronological order from index one.
   type Segments is array (Positive range <>) of Segment;

   --  Cumulative evaluation evidence at a strategy boundary. Counts exclude
   --  private warm-up. Before the first opening all counts are zero.
   type Boundary is record
      --  Completed financial releases.
      Releases : Natural;
      --  Scheduled slots across completed releases.
      Expected : Natural;
      --  Observed slots across completed releases.
      Present : Natural;
      --  Missing slots (each is also a missing opening).
      Missing_Openings : Natural;
      --  Accepted targets, including repetitions.
      Intentions : Natural;
      --  Filled purchases.
      Buys : Natural;
      --  Filled sales.
      Sells : Natural;
      --  Refused attempts, including retries.
      Cash_Deferrals : Natural;
      --  Outstanding targets differing from actual shares, after any retirement.
      Unresolved : Natural;
      --  Carried closes on held positions, summed over releases.
      Stale_Held : Natural;
      --  Carried closes on flat positions, summed over releases.
      Stale_Flat : Natural;
      --  Latest balances in USD ticks, initially the funded account.
      Final : Balances;
      --  Equity minus original funding in USD ticks.
      Net_Profit : Money.Amount;
   end record;

   --  Fund once. Replace strategies even for unchanged parameters. Account
   --  callbacks use local Information and fresh marks. Carried live marks
   --  and targets index the ledger; compare labels across sequence domains.
   --  Keep Plan and Input stable until the last synchronous callback.
   --  @param Input Stable source until synchronous completion.
   --  @param Plan Nonempty adjacent ranges with strictly separated transitions.
   --  @param Settings Original funding and immutable execution assumptions.
   --  @param Prepare Select the next strategy before retiring prior targets.
   --  @param Fixed Fresh fixed-share factory or null for account strategies.
   --  @param Aware Fresh account factory or null for fixed strategies.
   --  @param Inspect Receive canonical positions before Start and after Finish,
   --  with released-prefix counters, latest marks and current refusal flags.
   --  Replay_ID is empty on entry after retirement; only a successful exit
   --  supplies the completed local replay digest (including warm-up).
   --  Factories receive only the one-based ordinal, never a slice digest.
   --  @return Detached evaluation-only journal; final intentions remain live.
   --  @exception Invalid_Configuration Invalid ranges or financial terms, or Fixed and Aware
   --  are both null or both supplied.
   --  @exception Execution_Failure (Market.Backtest) Ledger inconsistency, or any exception
   --  raised by a factory, a strategy, decision validation or settlement (for example
   --  Invalid_Decision or Invalid_Execution_Price). The message gives only the range ordinal
   --  and stage, such as "fold 1 EVALUATION", not the original exception. Exceptions from
   --  Prepare and Inspect propagate unchanged.
   --  @exception Invalid_Commission (Market.Backtest.Costs) Invalid fixed commission.
   --  @exception Not_Admitted (Market.Replay) Input is not admitted.
   function Run_Segmented
     (Input : Replay.Intraday.Snapshot; Plan : Segments; Settings : Configuration;
      Prepare : not null access procedure (Ordinal : Positive);
      Fixed : access function (Ordinal : Positive) return Strategies.Intraday.Strategy'Class;
      Aware : access function (Ordinal : Positive) return Account_Strategy'Class;
      Inspect : not null access procedure
        (Ordinal, Slot : Positive; Entering : Boolean; Replay_ID : String; Totals : Boundary;
         Holding : Position; Mark : Closing_Mark; Deferred : Boolean)) return Result;

   --  Validate and reserve storage before Start. Run the minute runner once,
   --  settling openings through each availability before applying closes.
   --  Each run owns a copy of the admitted inputs before Start. Even when
   --  Settings is a component of Self, callback changes to that component
   --  cannot change this run's limits, costs, balances or profit calculation.
   --  Callback exceptions propagate; failed cleanup cannot mask a failure.
   --  @param Input Borrowed immutable snapshot; concurrent runs may share it.
   --  @param Self Exclusive strategy instance for this call.
   --  @param Settings Inputs as for Check_Configuration, copied anew on each call.
   --  @return Complete detached ledger only after successful Finish.
   --  @exception Not_Admitted Snapshot is empty.
   --  @exception Invalid_Configuration Admission fails as in Check_Configuration.
   --  @exception Invalid_Commission Fixed fee outside Costs limits.
   --  @exception Invalid_Decision Runner rejects a proposal, even if caught.
   --  @exception Invalid_Execution_Price Adjusted proposal is off the positive grid.
   --  @exception Execution_Failure Clock, mark or ledger invariant violated.
   --  @exception Constraint_Error Checked arithmetic exceeds its range.
   function Run
     (Input : not null access constant Replay.Intraday.Snapshot;
      Self : in out Strategies.Intraday.Strategy'Class; Settings : Configuration) return Result;

   --  As Run, dispatching On_Account_Release after all openings through
   --  availability and valuation at completed closes. New targets can only
   --  settle strictly later. No snapshot history is kept. Callback failures
   --  propagate even if failed cleanup raises; Finish is never retried.
   --  @param Input Borrowed immutable replay, shareable across runs.
   --  @param Self Exclusive account-aware strategy for this call.
   --  @param Settings Copied before Start even if a mutable component of Self.
   --  @return Detached financial ledger after successful Finish.
   --  @exception Not_Admitted Snapshot is empty.
   --  @exception Invalid_Configuration Admission fails as in Check_Configuration.
   --  @exception Invalid_Commission Fixed fee outside Costs limits.
   --  @exception Invalid_Decision Runner rejects a proposal, even if caught.
   --  @exception Invalid_Execution_Price Adjusted proposal is off the positive grid.
   --  @exception Execution_Failure Clock, mark or ledger invariant violated.
   --  @exception Constraint_Error Checked arithmetic exceeds its range.
   function Run_With_Account
     (Input : not null access constant Replay.Intraday.Snapshot;
      Self : in out Account_Strategy'Class; Settings : Configuration) return Result;

   --  Identify the admitted data and clock independently of strategy settings.
   --  @param Item Completed simulation.
   --  @return Original 64-character replay SHA-256 in lowercase hexadecimal.
   function Replay_Digest (Item : Result) return String;

   --  Recover the financial inputs, not strategy-specific parameters.
   --  @param Item Completed simulation.
   --  @return Exact validated run configuration.
   function Settings_Of (Item : Result) return Configuration;

   --  Read the ledger before the first opening.
   --  @param Item Completed simulation.
   --  @return Initial cash and equity with all other balances zero.
   function Initial_Balances (Item : Result) return Balances;

   --  Bound iteration over positions, marks and decisions.
   --  @param Item Completed simulation.
   --  @return Number of canonical slots per scheduled minute.
   function Instrument_Count (Item : Result) return Positive;

   --  Count releases independently of accepted decisions.
   --  @param Item Completed simulation.
   --  @param Stage Replay phase to count.
   --  @return Scheduled releases of the requested phase, including all-missing minutes.
   function Release_Count (Item : Result; Stage : Replay.Phase) return Natural;

   --  Resolve an opening, decision or mark reference.
   --  @param Item Completed simulation.
   --  @param Sequence One-based scheduled sequence including warm-up.
   --  @return Original day, interval, label, UTC availability and phase.
   --  @exception Constraint_Error Index outside the recorded range.
   function Minute_At (Item : Result; Sequence : Positive) return Minute_Timing;

   --  Inspect submission rather than the carried desired position.
   --  @param Item Completed simulation.
   --  @param Sequence One-based scheduled sequence including warm-up.
   --  @param Slot One-based canonical series index.
   --  @return Accepted target at this release; absent on omission or warm-up.
   --  @exception Constraint_Error Index outside the recorded range.
   function Decision_At (Item : Result; Sequence, Slot : Positive) return Target_Intent;

   --  Bound iteration over the opening journal.
   --  @param Item Completed simulation.
   --  @return Total missing, filled and deferred opening records.
   function Event_Count (Item : Result) return Natural;

   --  Read a missing disposition or full transaction proposal and settlement.
   --  @param Item Completed simulation.
   --  @param Index One-based event index.
   --  @return Transition in actual settlement order.
   --  @exception Constraint_Error Index outside the recorded range.
   function Event_At (Item : Result; Index : Positive) return Opening_Event;

   --  Bound iteration over the equity curve.
   --  @param Item Completed simulation.
   --  @return Number of evaluation points, excluding warm-up.
   function Valuation_Count (Item : Result) return Natural;

   --  Inspect balances before this release reaches the strategy.
   --  @param Item Completed simulation.
   --  @param Point One-based valuation index excluding warm-up.
   --  @return Reconciled point at the indexed evaluation availability.
   --  @exception Constraint_Error Index outside the recorded range.
   function Valuation_At (Item : Result; Point : Positive) return Valuation;

   --  Inspect the close known at release time, not the last processed open.
   --  @param Item Completed simulation.
   --  @param Sequence One-based scheduled sequence including warm-up.
   --  @param Slot One-based canonical series index.
   --  @return Latest released mark or explicit absence, including during warm-up.
   --  @exception Constraint_Error Index outside the recorded range.
   function Mark_At (Item : Result; Sequence, Slot : Positive) return Closing_Mark;

   --  Read actual holdings without assuming a closing trade.
   --  @param Item Completed simulation.
   --  @param Slot One-based canonical series index.
   --  @return Final position with identity and outstanding intent.
   --  @exception Constraint_Error Index outside the recorded range.
   function Position_At (Item : Result; Slot : Positive) return Position;

   --  Inspect final reconciled state and activity totals.
   --  @param Item Completed simulation.
   --  @return Final profit, balances and aggregate counts.
   function Summary (Item : Result) return Statistics;

   --  Measure reserved inline payload, including unused event capacity.
   --  @param Item Completed simulation.
   --  @return Size of the owned record in bytes, excluding allocator and string payloads.
   function Retained_Bytes (Item : Result) return Long_Long_Integer;

   --  Stream length-prefixed ASCII fields without a newline. The first field is
   --  market-portfolio-minute-v1 for Run and Run_With_Account, and
   --  market-portfolio-minute-segmented-v1 for Run_Segmented.
   --  @param Item Completed run; remains reusable after sink failure.
   --  @param Write Synchronous borrowed sink. Exceptions propagate after a possible prefix.
   procedure Write_Trace (Item : Result; Write : not null access procedure (Bytes : String));

private
   --  The derived strategy owns all mutable rule state.
   type Account_Strategy is abstract limited new Strategies.Intraday.Strategy with null record;

   --  Owned canonical holdings, shared representation with the engine.
   type Positions is array (Positive range <>) of Position;

   --  Copy provenance rather than indexes into a result. Zero price means
   --  absence; identity lives only in the corresponding position.
   --  @field Price Released close or zero.
   --  @field Origin Original timing, ignored when absent.
   type Mark_View is record
      Price : Bars.Price;
      Origin : Minute_Timing;
   end record;

   --  One entry per selected series, including gaps.
   type Mark_Views is array (Positive range <>) of Mark_View;

   --  One cash-refusal flag per canonical slot, scoped to its pending origin.
   type Deferral_Flags is array (Positive range <>) of Boolean;

   --  @field Keys Width of this release.
   --  @field Info Completed minute timing.
   --  @field Config Admitted financial inputs.
   --  @field Ledger Balances after completed marks.
   --  @field Holdings Settled positions and earlier intentions.
   --  @field Deferred Processed cash refusals for those unresolved intentions.
   --  @field Marks Completed price history reduced to the last close per slot.
   type Account_Snapshot (Keys : Positive) is record
      Info : Minute_Timing;
      Config : Configuration;
      Ledger : Balances;
      Holdings : Positions (1 .. Keys);
      Deferred : Deferral_Flags (1 .. Keys);
      Marks : Mark_Views (1 .. Keys);
   end record;

   --  Variable-size payload defined in the body.
   type Result_Data;
   --  Sole ownership during construction and after success.
   type Result_Pointer is access Result_Data;

   --  @field Data The run's data, or null.
   type Result is limited new Ada.Finalization.Limited_Controlled with record
      Data : Result_Pointer;
   end record;

   --  Frees the run's data.
   --  @param Item Result being finalized.
   overriding procedure Finalize (Item : in out Result);
end Market.Backtest.Intraday.Portfolios;
