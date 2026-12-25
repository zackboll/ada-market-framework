--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Costs;
with Market.Backtest.Money;
with Market.Backtest.Performance;
private with Market.Strategies.Runner;

package Market.Backtest.Portfolios is
   --  Cash-constrained next-open execution and weighted-average USD accounting
   --  over immutable daily replay. Targets reconcile in full or remain pending;
   --  no margin, shorting or brokerage access. Strategies may opt into
   --  read-only feedback after valuation and before proposing new targets.

   --  Maximum starting capital in monetary units (10**27 USD).
   Max_Starting_Capital : constant := 10 ** 35;

   --  Version of cash-constrained execution semantics.
   Execution_Version : constant := 1;

   --  Version of weighted-average accounting and mark conventions.
   Accounting_Version : constant := 1;

   --  Financial execution assumptions, distinct from the idealized API.
   type Execution_Model is
     ( --  Full fills only, sells then buys in canonical series order.
      Cash_Constrained_Next_Open);

   --  Explicit per-run configuration; the engine supplies no defaults.
   type Configuration is record
      --  Initial cash, in 1 .. Max_Starting_Capital monetary quanta.
      Starting_Capital : Money.Amount;
      --  Maximum nonnegative target shares per selected instrument.
      Ceiling : Strategies.Target_Quantity;
      --  Fixed and proportional commission, charged on actual fills only.
      Commission : Costs.Commission;
      --  Adverse slippage rate applied to the opening price grid.
      Slippage : Costs.Slippage_Rate;
      --  Model for ordering and funding opening executions.
      Model : Execution_Model;
      --  Explicit annualization factor for risk metrics (not for ACT/365 CAGR).
      Periods : Performance.Periods_Per_Year;
   end record;

   --  Latest closing mark, timed by modeled availability, not execution.
   type Closing_Mark
     ( --  True if a completed observation has supplied a close.
      Present : Boolean := False)
   is record
      case Present is
         when True =>
            --  Exact stored close of that observation.
            Price : Bars.Price;
            --  Release when the close first became available.
            At_Time : Collection.Timestamp;
            --  True if this is not from the inspected release.
            Stale : Boolean;
         when False => null;
      end case;
   end record;

   --  Owned holdings, target provenance, mark and accounting for a slot.
   type Position is record
      --  Complete selected replay key.
      Key : Storage.Series;
      --  Actual long holdings; initially zero.
      Shares : Strategies.Target_Quantity;
      --  Unreleased acquisition cost, including buy fees.
      Basis : Money.Amount;
      --  Cumulative net sale proceeds minus released cost.
      Realized : Money.Amount;
      --  Current value at the latest completed close, zero when flat.
      Market_Value : Money.Amount;
      --  Market_Value minus Basis.
      Unrealized : Money.Amount;
      --  Latest known completed close, including for flat positions.
      Mark : Closing_Mark;
       --  Most recently accepted active target, even if fulfilled. A segmented
       --  run can retire this state without removing historical decisions.
      Desired : Target_Intent;
      --  Latest target if not equal to Shares; otherwise absent.
      Unresolved : Pending_Target;
   end record;

   --  Owned, copyable pre-decision state for one release and at most
   --  Replay.Max_Series positions. Cannot be default constructed outside
   --  this package. No ledger, cursor or I/O reference is retained.
   type Account_Snapshot (<>) is private;

   --  Read the callback's completed release metadata.
   --  @param Snapshot Account state supplied by the portfolio runner.
   --  @return Occurred release with one-based sequence, phase and UTC availability.
   function Information (Snapshot : Account_Snapshot) return Replay.Release;

   --  Read the original USD funding.
   --  @param Snapshot Account state supplied by the portfolio runner.
   --  @return Starting equity in monetary quanta, unchanged throughout the run.
   function Starting_Capital (Snapshot : Account_Snapshot) return Money.Amount;

   --  Read the inclusive per-instrument target limit for this run.
   --  @param Snapshot Account state supplied by the portfolio runner.
   --  @return Maximum target on the exact share grid, possibly zero.
   function Target_Ceiling (Snapshot : Account_Snapshot) return Strategies.Target_Quantity;

   --  Count selected instruments, whether marked, held or absent.
   --  @param Snapshot Account state supplied by the portfolio runner.
   --  @return Number of canonical replay series slots.
   function Instrument_Count (Snapshot : Account_Snapshot) return Positive;

   --  Read one position before accepting any proposals for this release.
   --  @param Snapshot Account state supplied by the portfolio runner.
   --  @param Slot One-based slot in the same full-key order as Replay.Batch.
   --  @return Owned position including actual shares, available mark and the
   --  latest previously accepted target even if already filled. Unresolved is
   --  present only when that target differs from actual shares.
   --  @exception Constraint_Error Slot exceeds Instrument_Count (Snapshot).
   function Position_At (Snapshot : Account_Snapshot; Slot : Positive) return Position;

   --  Opt in to portfolio feedback; implement Start, On_Account_Release and
   --  Finish, then call Run_With_Account. Serialize use of each instance and
   --  do not reenter it. Plain runners do not supply an account snapshot.
   type Account_Strategy is abstract limited new Strategies.Strategy with private;

   --  The default plain release callback was reached without account feedback.
   Account_Feedback_Required : exception;

   --  Default fallback when run without Run_With_Account. The account runner
   --  does not call this primitive.
   --  @param Self Instance requiring portfolio feedback.
   --  @param Batch Current replay batch; ignored by the default implementation.
   --  @param Decisions Decision scratch space; not modified.
   --  @exception Account_Feedback_Required Always raised by this implementation.
   overriding procedure On_Release
     (Self : in out Account_Strategy; Batch : Replay.Batch; Decisions : in out Strategies.Decision_Set);

   --  Receive the current completed release and its read-only account state.
   --  Runs once per release, even when all bars are missing. Warm-up shows
   --  starting balances, no holdings or targets, and causal marks only.
   --  @param Self Caller-owned instance and strategy state.
   --  @param Batch Current completed replay batch, with matching canonical slots.
   --  @param Account Pre-decision snapshot, unaffected by any proposals made
   --  here. The formal is read-only; an owned copy can outlive the callback/run.
   --  @param Decisions Empty callback-scoped set; Set_Target rules still apply,
   --  including the prohibition on warm-up and absent-observation targets.
   procedure On_Account_Release
     (Self : in out Account_Strategy; Batch : Replay.Batch; Account : Account_Snapshot;
      Decisions : in out Strategies.Decision_Set) is abstract;

   --  Retained opening outcomes; a present opening without a delta is omitted.
   type Disposition is
     ( --  Full quantity executed, settled and charged.
      Filled,
      --  Absent admitted opening; no execution attempted.
      Missing_Opening,
      --  Full delta could not be funded; no fees, cash or share change.
      Insufficient_Cash);

   --  Owned opening event. Nonmissing executions always have present intent.
   type Opening_Event
     ( --  Whether the opening filled, was absent, or could not be afforded.
      Outcome : Disposition := Missing_Opening)
   is record
      --  One-based scheduled release associated with this opening.
      Sequence : Positive;
      --  One-based canonical series index (resolve via Position_At).
      Slot : Positive;
      --  Outstanding target and its origin, if any.
      Intent : Target_Intent;
      case Outcome is
         when Filled | Insufficient_Cash =>
            --  Side of the proposed change from actual holdings.
            Direction : Side;
            --  Positive share magnitude of the full proposed change.
            Quantity : Strategies.Target_Quantity;
            --  Actual shares before the attempt.
            Before : Strategies.Target_Quantity;
            --  Actual shares after the attempt (unchanged on deferral).
            After : Strategies.Target_Quantity;
            --  Admitted stored open before slippage.
            Open_Price : Bars.Price;
            --  Adjusted grid price, including adverse rounding.
            Execution_Price : Bars.Price;
            --  Proposed rounded notional, executed only on Filled.
            Notional : Money.Amount;
            --  Proposed commission, charged only on Filled.
            Commission : Money.Amount;
            --  Cash available just after the attempt.
            Cash_After : Money.Amount;
            --  Actual remaining acquisition basis after the attempt.
            Basis_After : Money.Amount;
            --  Basis released by this sale, zero for buys and deferrals.
            Released_Basis : Money.Amount;
            --  This execution's realized P&L, zero for buys and deferrals.
            Realized : Money.Amount;
            --  Absolute difference between the rounded notional at the
            --  slipped execution price and at the stored open; commission is
            --  excluded. Extra cost for a buy, lost proceeds for a sale;
            --  zero on deferral.
            Slippage : Money.Amount;
         when Missing_Opening => null;
      end case;
   end record;

   --  Exact account balances and cumulative execution totals at a release.
   type Balances is record
      --  Nonnegative USD cash.
      Cash : Money.Amount := 0;
      --  Sum of the remaining acquisition cost of all positions.
      Basis : Money.Amount := 0;
      --  Aggregate cumulative realized P&L.
      Realized : Money.Amount := 0;
      --  Aggregate unrealized P&L using completed closes.
      Unrealized : Money.Amount := 0;
      --  Aggregate marked position value.
      Market_Value : Money.Amount := 0;
      --  Cash plus Market_Value, including any retained marks.
      Equity : Money.Amount := 0;
      --  Total commission charged, already included in cash changes.
      Commissions : Money.Amount := 0;
      --  Total modeled slippage, already included in execution prices.
      Slippage : Money.Amount := 0;
      --  Gross actual executed buy notional.
      Buy_Notional : Money.Amount := 0;
      --  Gross actual executed sell notional.
      Sell_Notional : Money.Amount := 0;
   end record;

   --  Read the exact account after opening fills and completed closing marks.
   --  @param Snapshot Account state supplied by the portfolio runner.
   --  @return Owned balances. Cash is not reserved for unresolved targets.
   function Balances_Of (Snapshot : Account_Snapshot) return Balances;

   --  One valuation per evaluation release, including all-missing sessions.
   type Valuation is record
      --  One-based release sequence including any warm-up offset.
      Sequence : Positive;
      --  Session date, not necessarily the availability date.
      Day : Collection.Date;
      --  Exact modeled availability of the completed release.
      At_Time : Collection.Timestamp;
      --  Ledger after the opening and after applying all available closes.
      Account : Balances;
      --  Count of held instruments marked at earlier completions. Nonzero
      --  means the valuation contains stale marks.
      Stale_Holdings : Natural;
   end record;

   --  Final exact totals and approximate analytics for a successful run.
   type Report is record
      --  Final marked balances, or starting cash alone with no valuations.
      Final : Balances;
      --  Accepted targets, counting repeats and explicit zeroes.
      Intentions : Natural := 0;
      --  Count of fully executed buy fills.
      Buys : Natural := 0;
      --  Count of fully executed sell fills.
      Sells : Natural := 0;
      --  Sum of executed buy and sell notionals before fees.
      Total_Notional : Money.Amount := 0;
      --  Count of unfunded opening attempts, including repeat attempts.
      Cash_Deferrals : Natural := 0;
      --  Count of missing openings, including those without pending targets.
      Missing_Openings : Natural := 0;
      --  Count of unsatisfied latest targets at EOF.
      Unresolved_Targets : Natural := 0;
      --  Return and risk summary, which flags any stale valuation inputs.
      Metrics : Performance.Summary;
   end record;

   --  Owned immutable successful simulation; cannot be copied or default
   --  constructed. Finalization frees logs without accessing the input.
   type Result (<>) is limited private;

   --  Check the shared portfolio preconditions without running a strategy or
   --  allocating a ledger. Both portfolio runners perform the same checks.
   --  @param Input Admitted immutable snapshot with unique raw USD daily symbols.
   --  @param Schedule One modeled opening per scoped release in exact order.
   --  @param Settings Explicit capital, target ceiling, costs and annualization.
   --  @exception Invalid_Configuration Bad starting capital, key or schedule.
   --  @exception Invalid_Commission (Market.Backtest.Costs) Invalid fixed commission.
   --  @exception Not_Admitted (Market.Replay) Input has not been admitted.
   procedure Check_Configuration
     (Input : Replay.Snapshot; Schedule : Execution_Schedule; Settings : Configuration);

   --  Validate configuration and run once with a fresh replay cursor. Return
   --  only after accounting, summary and Finish succeed. A processing failure
   --  stops the run, calls Finish (Failed) and publishes no partial result.
   --  Dispatch the original On_Release without constructing a snapshot.
   --  @param Input Admitted immutable snapshot with unique raw USD daily symbols.
   --  @param Self Caller-owned strategy; serialize its use during the run.
   --  @param Schedule One modeled opening per scoped release in exact order.
   --  @param Settings Explicit capital, target ceiling, costs and annualization.
   --  @return Independent result with no reference to Input or Self.
   --  @exception Invalid_Configuration Bad starting capital, key or schedule.
   --  @exception Invalid_Commission (Market.Backtest.Costs) Invalid fixed commission.
   --  @exception Invalid_Execution_Price (Market.Backtest.Costs) Invalid adjusted opening price.
   --  @exception Execution_Failure Ledger, chronology or result check failed.
   --  @exception Not_Admitted (Market.Replay) Input has not been admitted.
   --  @exception Invalid_Decision (Market.Strategies) Invalid proposal; no part
   --  of its batch is staged. Callback exceptions propagate unchanged.
   function Run
     (Input : not null access constant Replay.Snapshot; Self : in out Strategies.Strategy'Class;
      Schedule : Execution_Schedule; Settings : Configuration) return Result;

   --  Use the same cash settlement, lifecycle, validation and result as Run,
   --  but dispatch On_Account_Release with causal pre-decision state instead
   --  of On_Release. The engine retains no snapshot history.
   --  @param Input Admitted immutable snapshot with unique raw USD daily symbols.
   --  @param Self Caller-owned account strategy; serialize use during the run.
   --  @param Schedule One modeled opening per scoped release in exact order.
   --  @param Settings Explicit capital, target ceiling, costs and annualization.
   --  @return Independent result with no reference to Input or Self.
   --  @exception Invalid_Configuration Bad starting capital, key or schedule.
   --  @exception Invalid_Commission (Market.Backtest.Costs) Invalid fixed commission.
   --  @exception Invalid_Execution_Price (Market.Backtest.Costs) Invalid adjusted opening price.
   --  @exception Execution_Failure Ledger, chronology or result check failed.
   --  @exception Not_Admitted (Market.Replay) Input has not been admitted.
   --  @exception Invalid_Decision (Market.Strategies) Invalid proposal; no part
   --  of its batch is staged. Callback exceptions propagate unchanged.
   function Run_With_Account
     (Input : not null access constant Replay.Snapshot; Self : in out Account_Strategy'Class;
      Schedule : Execution_Schedule; Settings : Configuration) return Result;

   --  Read the exact replay content identity.
   --  @param Item Successful result.
   --  @return Lowercase SHA-256 replay digest.
   function Replay_Digest (Item : Result) return String;

   --  Read the original financial assumptions.
   --  @param Item Successful result.
   --  @return Copy of the run configuration.
   function Settings_Of (Item : Result) return Configuration;

   --  Count scoped releases, including warm-up when requested.
   --  @param Item Successful result.
   --  @param Stage Warm-up or evaluation.
   --  @return Number of scheduled releases in Stage.
   function Release_Count (Item : Result; Stage : Replay.Phase) return Natural;

   --  Read retained execution UTC and replay label/availability metadata.
   --  @param Item Successful result.
   --  @param Sequence One-based scoped release sequence across both phases.
   --  @return Validated session timing and strategy phase.
   --  @exception Constraint_Error Sequence outside the schedule.
   function Session_At (Item : Result; Sequence : Positive) return Session_Timing;

   --  Count selected instruments, including those with no observations.
   --  @param Item Successful result.
   --  @return Number of canonical slots.
   function Instrument_Count (Item : Result) return Positive;

   --  Read final marked accounting and desired intent for one instrument.
   --  @param Item Successful result.
   --  @param Slot One-based canonical series slot.
   --  @return Owned final position.
   --  @exception Constraint_Error Slot outside the selected range.
   function Position_At (Item : Result; Slot : Positive) return Position;

   --  Read an accepted decision or explicit absence (omission or warm-up).
   --  @param Item Successful result.
   --  @param Sequence One-based scoped release sequence across both phases.
   --  @param Slot One-based canonical series slot.
   --  @return Accepted target with origin, if present.
   --  @exception Constraint_Error Sequence or Slot is outside its range.
   function Decision_At (Item : Result; Sequence, Slot : Positive) return Target_Intent;

   --  Count retained dispositions, including fills, missing and unfunded opens.
   --  @param Item Successful result.
   --  @return Count in 0 .. Replay.Max_Observations.
   function Event_Count (Item : Result) return Natural;

   --  Read events in session order, then missing slots, sells and buys, each
   --  group in canonical slot order. Fill order is actual cash settlement order.
   --  @param Item Successful result.
   --  @param Index One-based index through Event_Count.
   --  @return Copy of the opening outcome.
   --  @exception Constraint_Error Index is outside the event log.
   function Event_At (Item : Result; Index : Positive) return Opening_Event;

   --  Read the initial equity baseline, separate from the evaluation curve.
   --  @param Item Successful result.
   --  @return Cash and equity equal to starting capital, all other totals zero.
   function Initial_Balances (Item : Result) return Balances;

   --  Read a completed evaluation valuation in chronological order.
   --  @param Item Successful result.
   --  @param Index One-based evaluation ordinal; never a warm-up or baseline.
   --  @return Exact account balances with modeled release metadata.
   --  @exception Constraint_Error Index is outside the evaluation curve.
   function Valuation_At (Item : Result; Index : Positive) return Valuation;

   --  Read the mark known at a specific evaluation release, even when flat.
   --  @param Item Successful result.
   --  @param Index One-based evaluation ordinal, as for Valuation_At.
   --  @param Slot One-based canonical series slot.
   --  @return Known close with original availability and staleness, or absent.
   --  @exception Constraint_Error Index or Slot is outside its range.
   function Mark_At (Item : Result; Index, Slot : Positive) return Closing_Mark;

   --  Read final portfolio totals and associated return and risk statistics.
   --  @param Item Successful result.
   --  @return Owned final report.
   function Summary (Item : Result) return Report;

   --  Stream exact, versioned financial trace fields without a newline.
   --  Segmented ledgers use a different version marker from standalone runs;
   --  their owning validation report separately encodes boundary evidence.
   --  @param Item Successful result; do not finalize it during encoding.
   --  @param Write Synchronous borrowed sink; an exception stops encoding and
   --  propagates, possibly leaving a prefix with the sink.
   procedure Write_Trace (Item : Result; Write : not null access procedure (Bytes : String));

private
   --  No state of its own. Run_With_Account dispatches On_Account_Release
   --  instead of On_Release; the inherited On_Release only raises.
   type Account_Strategy is abstract limited new Strategies.Strategy with null record;

   --  Public position views of one snapshot, in canonical slot order.
   type Position_Views is array (Series_Slot range <>) of Position;

   --  A copy, not a view: built by the runner after the opening of this
   --  release has settled and its closes have been marked, and before the
   --  strategy proposes anything, so it can outlive the callback.
   --  @field Keys Number of selected series.
   --  @field Info The completed release the strategy is deciding at.
   --  @field Capital Starting capital of the run.
   --  @field Ceiling Run-wide target ceiling.
   --  @field Account Balances after the opening and the marks.
   --  @field Positions Each slot's position, with staleness judged against
   --    this release.
   type Account_Snapshot (Keys : Series_Slot) is record
      Info : Replay.Release (Occurred => True);
      Capital : Money.Amount;
      Ceiling : Strategies.Target_Quantity;
      Account : Balances;
      Positions : Position_Views (1 .. Keys);
   end record;

   --  Ledger state of one slot. The latest target is not copied here; it is
   --  the `Decision_Grid` cell at (`Origin`, slot), written once and never
   --  changed, so events and positions refer to the same value.
   --  @field Shares Actual holdings.
   --  @field Basis Remaining acquisition cost, including buy commissions;
   --    reduced by the weighted-average share of each sale, and zero
   --    whenever Shares is zero (`Held_Value` checks this).
   --  @field Realized Cumulative realized profit and loss of all sales.
   --  @field Value Market value at the latest mark (0 when flat).
   --  @field Unrealized Value minus Basis.
   --  @field Mark Latest completed close; meaningful only when
   --    Mark_Sequence is not 0.
   --  @field Mark_Sequence Release whose close is Mark; 0 before the first
   --    close. Every holding has a mark, because a buy fills only at an
   --    opening whose bar is present and that bar's close is marked in the
   --    same release.
   --  @field Origin Release of the latest accepted target; 0 if none. A
   --    newer target replaces an unexecuted one, and Origin stays set after
   --    the target is filled.
   type Position_State is record
      Shares : Strategies.Target_Quantity := 0.0;
      Basis, Realized, Value, Unrealized : Money.Amount := 0;
      Mark : Bars.Price := 0.0;
      Mark_Sequence, Origin : Natural range 0 .. Replay.Max_Sessions := 0;
   end record;

   --  Ledger state of every slot.
   type Position_List is array (Series_Slot range <>) of Position_State;

   --  Compact form of `Opening_Event`. The intent, direction, quantity and
   --  shares after the attempt are derived by `Event_At` from Origin and
   --  Before, so they cannot disagree with the decision grid.
   --  @field Outcome Fill, missing opening or unfunded attempt.
   --  @field Sequence Release of the opening.
   --  @field Slot Series slot.
   --  @field Origin Release of the target being executed; 0 for a missing
   --    opening with no outstanding target.
   --  @field Before Shares before the attempt.
   --  @field Open Stored opening price.
   --  @field Price Execution price after slippage.
   --  @field Notional Rounded notional at Price.
   --  @field Fee Commission on Notional.
   --  @field Cash Cash after the attempt (unchanged when unfunded).
   --  @field Basis Slot basis after the attempt.
   --  @field Released Basis released by a sale; 0 otherwise.
   --  @field Realized Profit and loss of a sale; 0 otherwise.
   --  @field Slippage Settlement difference caused by slippage; 0 when unfunded.
   type Event_Row (Outcome : Disposition := Missing_Opening) is record
      Sequence : Schedule_Index;
      Slot : Series_Slot;
      Origin : Natural range 0 .. Replay.Max_Sessions;
      case Outcome is
         when Filled | Insufficient_Cash =>
            Before : Strategies.Target_Quantity;
            Open, Price : Bars.Price;
            Notional, Fee, Cash, Basis, Released, Realized, Slippage : Money.Amount;
         when Missing_Opening => null;
      end case;
   end record;
   --  The opening log. Each release logs at most one row per slot (a missing
   --  opening or one attempt), so a capacity of slots times releases is
   --  never exceeded and the vector never reallocates.
   package Opening_Log is new Ada.Containers.Bounded_Vectors (Positive, Event_Row);

   --  Balances by release; only evaluation releases are written.
   type Curve is array (Schedule_Index range <>) of Balances;

   --  Held slots valued with an earlier close, by release.
   type Stale_Counts is array (Schedule_Index range <>) of Natural range 0 .. Replay.Max_Series;

   --  Release number stored in 16 bits (at most `Replay.Max_Sessions`,
   --  4,096), which keeps the releases-by-slots mark grid small.
   type Mark_Sequence is range 0 .. Replay.Max_Sessions with Size => 16;

   --  For each release and slot, the release whose close was the known mark
   --  then; 0 if none. It always names a release where `Close_Grid` was
   --  written.
   type Mark_References is array (Schedule_Index range <>, Series_Slot range <>) of Mark_Sequence;

   --  Close of each release and slot, written only where the bar was present.
   type Close_Grid is array (Schedule_Index range <>, Series_Slot range <>) of Bars.Price;

   --  Everything a run produced, allocated once with its final sizes and
   --  filled during the run; it holds no reference to the replay, the
   --  strategy or the schedule.
   --  @field Keys Number of series.
   --  @field Sessions Number of scheduled releases, warm-up included.
   --  @field Capacity Log capacity, Keys times Sessions.
   --  @field Digest Replay digest, copied at the start of the run.
   --  @field Segmented True if lifecycle boundaries are encoded separately.
   --  @field Settings Run configuration.
   --  @field Series Keys in canonical slot order.
   --  @field Times Opening, completed bar and phase of each release; the
   --    phase starts as warm-up and is set when the release is processed.
   --  @field Positions Ledger state, final once the run ends.
   --  @field Decisions Accepted targets by release and slot.
   --  @field Counts Releases processed per phase.
   --  @field Log Opening events in release order; within a release, missing
   --    openings, then sales, then purchases, each in slot order.
   --  @field Values Evaluation curve.
   --  @field Stale Stale holdings per evaluation release.
   --  @field Marks Mark references for every release.
   --  @field Closes Closes where present.
   --  @field Totals Report; its counters grow during the run, and the end-of-run
   --    hook adds the final balances, total notional, unresolved targets and
   --    metrics.
   type Result_Data (Keys : Positive; Sessions : Natural; Capacity : Ada.Containers.Count_Type) is record
      Digest : String (1 .. 64);
      Segmented : Boolean := False;
      Settings : Configuration;
      Series : Replay.Series_List (1 .. Keys);
      Times : Timings (1 .. Sessions);
      Positions : Position_List (1 .. Keys);
      Decisions : Decision_Grid (1 .. Sessions, 1 .. Keys);
      Counts : Phase_Counts := (others => 0);
      Log : Opening_Log.Vector (Capacity);
      Values : Curve (1 .. Sessions);
      Stale : Stale_Counts (1 .. Sessions);
      Marks : Mark_References (1 .. Sessions, 1 .. Keys);
      Closes : Close_Grid (1 .. Sessions, 1 .. Keys);
      Totals : Report;
   end record;
   --  Owning pointer of a result.
   type Result_Pointer is access Result_Data;
   --  A result owns its data. Because it is built in place in the return
   --  object, a run that fails finalizes the partial data, and no result
   --  escapes.
   --  @field Data Owned data, or null.
   type Result is limited new Ada.Finalization.Limited_Controlled with record
      Data : Result_Pointer;
   end record;
   --  Frees the result's data.
   --  @param Item Result being finalized.
   overriding procedure Finalize (Item : in out Result);

   --  Market value of one slot at its mark, after checking two ledger
   --  invariants: a flat slot has no basis, and a holding has a known
   --  positive mark. Either failure is an engine defect.
   --  @param Shares Actual holdings.
   --  @param Basis Remaining acquisition cost.
   --  @param Known Whether any close has been marked.
   --  @param Mark Latest close.
   --  @return Notional of Shares at Mark, rounded as in settlement; 0 when flat.
   --  @exception Execution_Failure An invariant does not hold.
   function Held_Value (Shares : Strategies.Target_Quantity; Basis : Money.Amount;
                        Known : Boolean; Mark : Bars.Price) return Money.Amount;
   --  Checks the accounting identities after every valuation: cash is not
   --  negative, equity is cash plus market value, and equity is starting
   --  capital plus realized and unrealized profit and loss. All amounts are
   --  exact integers on the monetary grid, so the identities hold exactly;
   --  any difference is an engine defect.
   --  @param Capital Starting capital.
   --  @param Account Aggregated balances.
   --  @exception Execution_Failure An identity does not hold.
   procedure Verify_Identity (Capital : Money.Amount; Account : Balances);

   --  Cumulative counters exposed to the segmented driver without allowing it
   --  to see or edit the mutable ledger.
   --  @field Intentions Count of accepted evaluation targets.
   --  @field Buys Count of fully funded buy executions.
   --  @field Sells Count of fully funded sell executions.
   --  @field Cash_Deferrals Count of unfunded opening attempts.
   --  @field Missing_Openings Count of absent opening slots.
   type Ledger_Counts is record
      Intentions, Buys, Sells, Cash_Deferrals, Missing_Openings : Natural := 0;
   end record;

   --  Private policy interface for standalone and segmented lifecycle drivers.
   type Ledger_Driver is abstract tagged limited null record;

   --  Drive the private ledger using synchronous hooks; none may escape.
   --  @param Driver Supplies replay and lifetime policy; never edits ledger data.
   --  @param Process_Release Settle and mark the next scheduled live batch.
   --  @param Stage_Targets Accept the validated decisions for the current release.
   --  @param Snapshot_Of Copy account feedback with local lifecycle metadata.
   --  @param Complete Final accounting; call once inside the final lifecycle.
   --  @param Inspect Copy boundary holdings, balances and counters.
   --  @param Retire Clear active targets without modifying history or balances.
   procedure Drive
     (Driver : in out Ledger_Driver;
      Process_Release : not null access procedure (Batch : Replay.Batch);
      Stage_Targets : not null access procedure (Batch : Strategies.Runner.Decision_Batch);
      Snapshot_Of : not null access function (Info : Replay.Release) return Account_Snapshot;
      Complete : not null access procedure;
      Inspect : not null access procedure
        (Account : out Balances; Positions : out Position_Views; Counts : out Ledger_Counts);
      Retire : not null access procedure) is abstract;

   --  Allocate, fund and validate the single authoritative ledger.
   --  @param Input Admitted replay defining the ledger scope and slots.
   --  @param Schedule One modeled opening per ledger release.
   --  @param Settings Explicit original funding and execution assumptions.
   --  @param Segmented Allow lifecycle-local event sequences; use a new trace marker.
   --  @param Driver Synchronous owner of replay progression and lifecycle.
   --  @return Owned final ledger; a failed run publishes nothing.
   function Execute_Run
     (Input : not null access constant Replay.Snapshot;
      Schedule : Execution_Schedule; Settings : Configuration; Segmented : Boolean;
      Driver : in out Ledger_Driver'Class) return Result;
end Market.Backtest.Portfolios;