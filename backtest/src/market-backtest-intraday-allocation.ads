--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Allocation;
with Market.Backtest.Money;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Sizing;

package Market.Backtest.Intraday.Allocation is
   --  Read-only, long-only planning at a completed minute release. This package
   --  neither stages decisions nor reserves actual cash. All monetary fields
   --  are in USD quanta. Independent calls share no mutable planner state.

   --  Explicit limits. Costs and slippage always come from Settings_Of.
   type Configuration is record
      --  Maximum per-instrument exposure in basis points of marked equity.
      Individual : Sizing.Allocation_Rate;
      --  Maximum aggregate long exposure in basis points of marked equity.
      Aggregate : Sizing.Allocation_Rate;
      --  Minimum settled cash in basis points of marked equity.
      Cash_Reserve : Sizing.Allocation_Rate;
      --  Maximum target shares; the lower of this and the run ceiling applies.
      Ceiling : Strategies.Target_Quantity;
   end record;

   --  Lowest numerical rank first, then canonical slot.
   subtype Priority is Backtest.Allocation.Priority;
   --  Canonical slot, complete key, absolute nonnegative shares and rank.
   subtype Request is Backtest.Allocation.Request;
   --  Any positive lower bound, including null arrays, one request per slot.
   subtype Request_List is Backtest.Allocation.Request_List;
   --  Mismatched callback evidence or malformed request list.
   Invalid_Request : exception renames Backtest.Allocation.Invalid_Request;

   --  Usability of the completed close.
   subtype Mark_Quality is Backtest.Allocation.Mark_Quality;
   --  No usable positive price.
   Unmarked : constant Mark_Quality := Backtest.Allocation.Unmarked;
   --  The completed close belongs to this release.
   Current : constant Mark_Quality := Backtest.Allocation.Current;
   --  The last usable close belongs to an earlier release.
   Stale : constant Mark_Quality := Backtest.Allocation.Stale;

   --  Whole basis points, rounded down; undefined for zero equity or unknown value.
   subtype Concentration is Backtest.Allocation.Concentration;
   --  Optional eight-place quantity; present zero is distinct from omission.
   subtype Target_View is Backtest.Allocation.Target_View;

   --  Actual and prospective risk for one canonical slot before planning.
   type Position_Risk is record
      --  One-based canonical slot. Mark.Key carries all seven identity fields even if absent.
      Slot : Positive;
      --  Settled acquisition cost including unreleased fees.
      Basis : Money.Amount;
      --  Original unresolved target and acceptance sequence, label and availability.
      Unresolved : Pending_Target;
      --  At least one actual cash refusal for this unresolved origin only.
      Cash_Deferred : Boolean;
      --  Shares still to sell, without any anticipated cash or exposure credit.
      Pending_Sell : Strategies.Target_Quantity;
      --  Settled shares.
      Held : Strategies.Target_Quantity;
      --  Ledger market value, distinct from the conservative cap comparison.
      Market_Value : Money.Amount;
      --  Actual concentration, using the ledger valuation convention.
      Weight : Concentration;
      --  Latest completed close, with original availability, if any.
      Mark : Portfolios.Closing_Mark;
      --  Usability and age of Mark, even for a flat slot.
      Quality : Mark_Quality;
      --  Previously accepted target, including fulfilled targets.
      Desired : Target_Intent;
      --  Outstanding increase above Held, or zero.
      Pending_Buy : Strategies.Target_Quantity;
      --  Rounded-up exposure of Held, or zero if unavailable.
      Held_Exposure : Money.Amount;
      --  Exposure of Held plus Pending_Buy, or zero if unavailable.
      Committed_Exposure : Money.Amount;
      --  Estimated cost of the pending delta (no fee if no buy). If unknown,
      --  this is zero and Pending_Cost_Known is False.
      Pending_Cost : Money.Amount;
      --  False for a pending purchase without a usable execution-price estimate.
      Pending_Cost_Known : Boolean;
      --  Actual exposure exceeds the individual cap, if valued.
      Individual_Breach : Boolean;
      --  Actual plus outstanding purchases exceed the individual cap, if valued.
      Committed_Breach : Boolean;
      --  Actual shares exceed the effective ceiling.
      Share_Breach : Boolean;
      --  Actual shares plus pending purchases exceed the effective ceiling.
      Committed_Share_Breach : Boolean;
   end record;

   --  Exposure and estimated purchase costs, knowledge, staleness and breach flags.
   --  Unknown amounts sum known terms only. Sales never reduce these estimates.
   subtype Commitments is Backtest.Allocation.Commitments;
   --  Settled balances, caps rounded down, reserve rounded up, effective ceiling,
   --  conservative headroom and original commitments in ledger quanta.
   subtype Totals is Backtest.Allocation.Totals;

   --  Owned, copyable assessment of at most Replay.Max_Series slots.
   type Assessment (<>) is private;

   --  Assess actual holdings and all outstanding purchases. Retained marks
   --  are estimates, not new observations. Cap comparisons sum per-position
   --  products rounded up; ledger values and buy costs round as in settlement.
   --  @param Account Causal pre-decision snapshot from the portfolio runner.
   --  @param Settings Explicit limits; use admitted costs and the lower share ceiling.
   --  @return Independent assessment with canonical slot indexing.
   function Assess (Account : Portfolios.Account_Snapshot; Settings : Configuration) return Assessment;

   --  Read aggregate assessment values.
   --  @param Item Assessment to inspect.
   --  @return Copy of the release totals.
   function Summary (Item : Assessment) return Totals;

   --  Read the assessment for one slot of the original account.
   --  @param Item Assessment to inspect.
   --  @param Slot One-based canonical account slot.
   --  @return Actual and prospective position information.
   --  @exception Constraint_Error Slot exceeds the account's instrument count.
   function Risk_At (Item : Assessment; Slot : Positive) return Position_Risk;

   --  Recover the original UTC label, availability, sequence, day, interval and phase.
   --  @param Item Owned risk assessment.
   --  @return Completed minute metadata, not the most recent opening.
   function Information (Item : Assessment) return Minute_Timing;

   --  Count canonical positions, including absent slots.
   --  @param Item Assessment to inspect.
   --  @return Width from one through Replay.Max_Series.
   function Instrument_Count (Item : Assessment) return Positive;

   --  How a request became a prospective target.
   subtype Disposition is Backtest.Allocation.Disposition;
   --  Omitted; the previous target, if any, remains in effect.
   Retained : constant Disposition := Backtest.Allocation.Retained;
   --  An eligible request is published at its requested quantity.
   Accepted : constant Disposition := Backtest.Allocation.Accepted;
   --  An eligible request is published at a smaller quantity.
   Reduced : constant Disposition := Backtest.Allocation.Reduced;
   --  No replacement is published; see the diagnostic reasons.
   Blocked : constant Disposition := Backtest.Allocation.Blocked;

   --  Independent explanations; several may apply at once.
   --  A completed mark suffices for the individual test; the aggregate
   --  test also needs known projected exposure. Neither requires a usable
   --  execution price or known purchase cost. Cash reasons require both.
   subtype Reason is Backtest.Allocation.Reason;
   --  The requested target can be published without reduction.
   Fully_Accepted : constant Reason := Backtest.Allocation.Fully_Accepted;
   --  Individual exposure headroom is insufficient or exhausted.
   Individual_Limit : constant Reason := Backtest.Allocation.Individual_Limit;
   --  Aggregate exposure headroom is insufficient or exhausted.
   Aggregate_Limit : constant Reason := Backtest.Allocation.Aggregate_Limit;
   --  Ring-fencing the required reserve decreases the cash-only allowance.
   Cash_Reserve_Limit : constant Reason := Backtest.Allocation.Cash_Reserve_Limit;
   --  Estimated cost is unaffordable even before ring-fencing the reserve.
   Purchase_Budget : constant Reason := Backtest.Allocation.Purchase_Budget;
   --  The desired increase exceeds the effective target ceiling.
   Share_Ceiling : constant Reason := Backtest.Allocation.Share_Ceiling;
   --  Retained buys consume capacity in an exposure or cash dimension
   --  that constrains this request, or their cost/valuation is unknown.
   Pending_Commitments : constant Reason := Backtest.Allocation.Pending_Commitments;
   --  No current observation for the requested slot.
   Missing_Observation : constant Reason := Backtest.Allocation.Missing_Observation;
   --  A usable mark is missing for the requested buy or a committed position.
   Missing_Valuation : constant Reason := Backtest.Allocation.Missing_Valuation;
   --  Slippage-adjusted buy price cannot be represented for this request or
   --  for a retained buy; new buys cannot spend an unknown budget.
   Unusable_Execution_Price : constant Reason := Backtest.Allocation.Unusable_Execution_Price;
   --  Actual position or portfolio breaches a configured limit.
   Existing_Breach : constant Reason := Backtest.Allocation.Existing_Breach;
   --  A cap or cost estimate uses retained marks for holdings or purchases.
   Stale_Valuation : constant Reason := Backtest.Allocation.Stale_Valuation;
   --  The strategy runner does not accept targets during warm-up.
   Warm_Up : constant Reason := Backtest.Allocation.Warm_Up;

   --  All applicable reasons indexed by the shared reason type.
   subtype Reason_Set is Backtest.Allocation.Reason_Set;

   --  Decision and diagnostics for one canonical slot in a plan.
   type Allocation_Row is record
      --  Original position, including actual shares, target origins and deferral evidence.
      Original : Position_Risk;
      --  Requested priority, meaningful only when Requested.Present; zero otherwise.
      Rank : Priority;
      --  Original request, absent if omitted.
      Requested : Target_View;
      --  Outcome of this slot's request or omission.
      Outcome : Disposition;
      --  Target to pass to Set_Target, absent if no decision is to be published.
      Publish : Target_View;
      --  Publish if present, otherwise the previous desired target (if any).
      Final_Target : Target_View;
      --  Estimated cost of the final positive buy delta (including retained buys).
      --  When its estimate is unavailable this is zero; see Projected.Cost_Known.
      Estimated_Cost : Money.Amount;
      --  Explanatory flags; not a ranking of constraints.
      Reasons : Reason_Set;
   end record;

   --  Owned, copyable results for one release; retains no input reference.
   type Allocation_Plan (<>) is private;

   --  Compare complete owned plans independent of request insertion order.
   --  @param Left First allocation result.
   --  @param Right Second allocation result.
   --  @return True for equal release evidence, assessments, priorities, rows and projections.
   function "=" (Left, Right : Allocation_Plan) return Boolean;

   --  Validate and allocate against a single release. Process eligible
   --  replacements before reserving cash and exposure for retained buys, then
   --  allocate new buys by rank and slot. Never credit unexecuted sales.
   --  Zero cap or exhausted headroom forbids increases even on the minimum grids.
   --  Nothing is published to the runner; keep or discard the value as needed.
   --  @param Account Pre-decision state supplied by On_Account_Release.
   --  @param Batch Corresponding batch from that callback. Metadata, keys,
   --  current mark presence, provenance and prices must agree with Account.
   --  This checks observable correspondence only, not replay identity or earlier bars.
   --  @param Settings Explicit limits; use admitted costs and the lower share ceiling.
   --  @param Requests Selected replacements; omission never cancels or sells.
   --  @return Independent plan, with one row per canonical slot.
   --  @exception Invalid_Request Mismatched batch or invalid/duplicate request.
   function Plan
     (Account : Portfolios.Account_Snapshot; Batch : Replay.Intraday.Batch;
      Settings : Configuration; Requests : Request_List) return Allocation_Plan;

   --  Read the plan's originating release.
   --  @param Item Plan to inspect.
   --  @return Completed release metadata; the plan does not expire or update.
   function Information (Item : Allocation_Plan) return Minute_Timing;

   --  Count rows, including omitted requests and absent instruments.
   --  @param Item Plan to inspect.
   --  @return Number of canonical slots, from 1 through Replay.Max_Series.
   function Instrument_Count (Item : Allocation_Plan) return Positive;

   --  Read the before-planning assessment, including replaced pending buys.
   --  @param Item Plan to inspect.
   --  @return Owned assessment from the same snapshot and settings.
   function Before (Item : Allocation_Plan) return Assessment;

   --  Read actual exposure plus final estimated purchases, after planning.
   --  @param Item Plan to inspect.
   --  @return Estimated commitments, including retained pending buys once.
   function Projected (Item : Allocation_Plan) return Commitments;

   --  Read one allocation in canonical slot order.
   --  @param Item Plan to inspect.
   --  @param Slot One-based canonical slot in the originating account.
   --  @return Owned decision and diagnostic flags.
   --  @exception Constraint_Error Slot is outside the plan.
   function Allocation_At (Item : Allocation_Plan; Slot : Positive) return Allocation_Row;

private
   --  Bounding the discriminants by `Replay.Max_Series` keeps the largest
   --  object of each discriminated type bounded.
   subtype Slot_Number is Positive range 1 .. Replay.Max_Series;
   --  Risk of each slot.
   type Position_Risks is array (Slot_Number range <>) of Position_Risk;
   --  Built by `Assess` from one account snapshot.
   --  @field Count Number of slots.
   --  @field Release_Info Complete originating release.
   --  @field Portfolio Account totals, limits and breaches.
   --  @field Positions Risk of each slot, in canonical order.
   type Assessment (Count : Slot_Number) is record
      Release_Info : Minute_Timing;
      Portfolio : Totals;
      Positions : Position_Risks (1 .. Count);
   end record;
   --  Outcome of each slot.
   type Allocation_Rows is array (Slot_Number range <>) of Backtest.Allocation.Allocation_Row;
   --  Priorities indexed by slot, zero for omissions.
   type Ranks is array (Slot_Number range <>) of Priority;
   --  Built by `Plan`; holds copies only, not the snapshot or the batch.
   --  @field Count Number of slots.
   --  @field Priorities Caller ranks by canonical slot.
   --  @field Initial Assessment before planning.
   --  @field After_Planning Projected commitments of retained and approved buys.
   --  @field Rows Outcome of each slot, in canonical order.
   type Allocation_Plan (Count : Slot_Number) is record
      Priorities : Ranks (1 .. Count);
      Initial : Assessment (Count);
      After_Planning : Commitments;
      Rows : Allocation_Rows (1 .. Count);
   end record;
end Market.Backtest.Intraday.Allocation;
