--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Costs;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Backtest.Sizing;

package Market.Backtest.Allocation is
   --  Read-only, long-only planning at a completed release. This package
   --  neither stages decisions nor reserves actual cash. All monetary fields
   --  are in USD quanta. Independent calls share no mutable planner state.

   --  Explicit limits and cost estimates; no trading defaults are supplied.
   type Configuration is record
      --  Maximum per-instrument exposure in basis points of marked equity.
      Individual : Sizing.Allocation_Rate;
      --  Maximum aggregate long exposure in basis points of marked equity.
      Aggregate : Sizing.Allocation_Rate;
      --  Minimum settled cash in basis points of marked equity.
      Cash_Reserve : Sizing.Allocation_Rate;
      --  Maximum target shares; the lower of this and the run ceiling applies.
      Ceiling : Strategies.Target_Quantity;
      --  Estimated fee on each positive purchase delta, including pending buys.
      Commission : Costs.Commission;
      --  Estimated adverse buy slippage, applied to the last completed close.
      Slippage : Costs.Slippage_Rate;
   end record;

   --  Smaller ranks receive purchase capacity first; ties use canonical slots.
   subtype Priority is Natural;

   --  An explicit replacement of an instrument's desired target.
   type Request is record
      --  One-based canonical slot within the account and batch.
      Slot : Integer;
      --  Exact seven-field identity of Slot.
      Key : Storage.Series;
      --  Desired shares, before clamping; zero explicitly requests flat.
      Target : Strategies.Quantity;
      --  Purchase priority; does not affect execution order.
      Rank : Priority;
   end record;

   --  Any order or lower bound; at most Replay.Max_Series distinct requests.
   --  A null array requests no replacements.
   type Request_List is array (Positive range <>) of Request;

   --  Invalid batch correspondence, request count, slot, key or negative target.
   Invalid_Request : exception;

   --  Age or absence of the price available for a slot.
   type Mark_Quality is (
      --  No usable positive price.
      Unmarked,
      --  The completed close belongs to this release.
      Current,
      --  The last usable close belongs to an earlier release.
      Stale);

   --  Optional concentration in whole basis points, rounded down.
   --  @field Defined False by default and when equity or position value is unknown,
   --  or equity is zero.
   type Concentration (Defined : Boolean := False) is record
      case Defined is
         when True =>
            --  Ledger market value divided by marked equity, in basis points.
            Rate : Sizing.Allocation_Rate;
         when False => null;
      end case;
   end record;

   --  Optional desired target, independent of actual shares. By default absent.
   --  @field Present Whether a target exists.
   type Target_View (Present : Boolean := False) is record
      case Present is
         when True =>
            --  Exact target shares, including zero.
            Shares : Strategies.Target_Quantity;
         when False => null;
      end case;
   end record;

   --  Actual and prospective risk for one canonical slot before planning.
   type Position_Risk is record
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
      Desired : Target_View;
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

   --  Sum of actual exposure and projected additional purchases, without any
   --  credit for unresolved or newly requested sales.
   type Commitments is record
      --  Sum of each conservatively rounded position with its proposed buy.
      Exposure : Money.Amount;
      --  Sum of estimated costs of positive purchase deltas only.
      Purchase_Cost : Money.Amount;
      --  False if any positive holding or buy lacks a usable mark.
      Exposure_Known : Boolean;
      --  False if any positive buy lacks a usable execution-price estimate.
      Cost_Known : Boolean;
      --  Positive holdings or buys depend on an older completed close.
      Uses_Stale_Marks : Boolean;
      --  Known exposure exceeds the cap. A false flag is inconclusive when
      --  Exposure_Known is False; the amounts sum only the known terms.
      Aggregate_Breach : Boolean;
      --  Known costs exceed settled cash less required reserve (or cash is
      --  already below reserve). A false flag is inconclusive if cost is unknown.
      Cash_Breach : Boolean;
   end record;

   --  Read-only release totals with both actual and outstanding-target views.
   type Totals is record
      --  Ledger equity (cash plus marked holdings), before prospective trades.
      Equity : Money.Amount;
      --  Settled cash, not net of outstanding targets.
      Cash : Money.Amount;
      --  Ledger gross invested value, rounded as in portfolio accounting.
      Market_Value : Money.Amount;
      --  Required reserve, rounded up to a USD quantum.
      Required_Reserve : Money.Amount;
      --  Maximum individual exposure, rounded down to a USD quantum.
      Individual_Cap : Money.Amount;
      --  Maximum aggregate exposure, rounded down to a USD quantum.
      Aggregate_Cap : Money.Amount;
      --  Effective per-slot share ceiling.
      Effective_Ceiling : Strategies.Target_Quantity;
      --  Sum of conservatively rounded values of actual holdings (known terms).
      Held_Exposure : Money.Amount;
      --  False if a positive holding has no usable mark.
      Held_Exposure_Known : Boolean;
      --  Remaining aggregate capacity before outstanding targets; zero when
      --  valuation of actual holdings is incomplete or capacity is exhausted.
      Exposure_Headroom : Money.Amount;
      --  Remaining aggregate capacity after outstanding buys; zero if unknown
      --  or exhausted. Individual and cash limits may be tighter.
      Committed_Headroom : Money.Amount;
      --  Actual conservative exposure exceeds Aggregate_Cap (known terms).
      Aggregate_Breach : Boolean;
      --  Actual cash is below Required_Reserve.
      Reserve_Breach : Boolean;
      --  Actual plus all currently unresolved buys before any replacements.
      Outstanding : Commitments;
   end record;

   --  Owned, copyable assessment of at most Replay.Max_Series slots.
   type Assessment (<>) is private;

   --  Assess actual holdings and all outstanding purchases. Retained marks
   --  are estimates, not new observations. Cap comparisons sum per-position
   --  products rounded up; ledger values and buy costs round as in settlement.
   --  @param Account Causal pre-decision snapshot from the portfolio runner.
   --  @param Settings Explicit limits and estimated cost assumptions.
   --  @return Independent assessment with canonical slot indexing.
   --  @exception Invalid_Commission (Market.Backtest.Costs) Invalid fixed fee.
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

   --  Whether and how a request became a target.
   type Disposition is (
      --  Omitted; the previous target, if any, remains in effect.
      Retained,
      --  An eligible request is published at its requested quantity.
      Accepted,
      --  An eligible request is published at a smaller quantity.
      Reduced,
      --  No replacement is published; see the diagnostic reasons.
      Blocked);

   --  Reasons can coexist. Limit flags identify constraints that reject the
   --  desired increase in isolation, not just the tightest constraint.
   --  A completed mark suffices for the individual test; the aggregate
   --  test also needs known projected exposure. Neither requires a usable
   --  execution price or known purchase cost. Cash reasons require both.
   type Reason is (
      --  The requested target can be published without reduction.
      Fully_Accepted,
      --  Individual exposure headroom is insufficient or exhausted.
      Individual_Limit,
      --  Aggregate exposure headroom is insufficient or exhausted.
      Aggregate_Limit,
      --  Ring-fencing the required reserve decreases the cash-only allowance.
      Cash_Reserve_Limit,
      --  Estimated cost is unaffordable even before ring-fencing the reserve.
      Purchase_Budget,
      --  The desired increase exceeds the effective target ceiling.
      Share_Ceiling,
      --  Retained buys consume capacity in an exposure or cash dimension
      --  that constrains this request, or their cost/valuation is unknown.
      Pending_Commitments,
      --  No current observation for the requested slot.
      Missing_Observation,
      --  A usable mark is missing for the requested buy or a committed position.
      Missing_Valuation,
      --  Slippage-adjusted buy price cannot be represented for this request or
      --  for a retained buy; new buys cannot spend an unknown budget.
      Unusable_Execution_Price,
      --  Actual position or portfolio breaches a configured limit.
      Existing_Breach,
      --  A cap or cost estimate uses retained marks for holdings or purchases.
      Stale_Valuation,
      --  The strategy runner does not accept targets during warm-up.
      Warm_Up);

   --  Set of typed flags indexed by Reason.
   type Reason_Set is array (Reason) of Boolean;

   --  Decision and diagnostics for one canonical slot in a plan.
   type Allocation_Row is record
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

   --  Validate and allocate against a single release. Process eligible
   --  replacements before reserving cash and exposure for retained buys, then
   --  allocate new buys by rank and slot. Never credit unexecuted sales.
   --  Zero cap or exhausted headroom forbids increases even on the minimum grids.
   --  Nothing is published to the runner; keep or discard the value as needed.
   --  @param Account Pre-decision state supplied by On_Account_Release.
   --  @param Batch Corresponding batch from that callback. Metadata, keys,
   --  current mark presence and prices must agree with Account.
   --  @param Settings Explicit limits and estimated cost assumptions.
   --  @param Requests Selected replacements; omission never cancels or sells.
   --  @return Independent plan, with one row per canonical slot.
   --  @exception Invalid_Request Mismatched batch or invalid/duplicate request.
   --  @exception Invalid_Commission (Market.Backtest.Costs) Invalid fixed fee.
   function Plan
     (Account : Portfolios.Account_Snapshot; Batch : Replay.Batch;
      Settings : Configuration; Requests : Request_List) return Allocation_Plan;

   --  Read the plan's originating release.
   --  @param Item Plan to inspect.
   --  @return Completed release metadata; the plan does not expire or update.
   function Information (Item : Allocation_Plan) return Replay.Release;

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
   --  @field Portfolio Account totals, limits and breaches.
   --  @field Positions Risk of each slot, in canonical order.
   type Assessment (Count : Slot_Number) is record
      Portfolio : Totals;
      Positions : Position_Risks (1 .. Count);
   end record;
   --  Outcome of each slot.
   type Allocation_Rows is array (Slot_Number range <>) of Allocation_Row;
   --  Built by `Plan`; holds copies only, not the snapshot or the batch.
   --  @field Count Number of slots.
   --  @field Release_Info Release of the snapshot.
   --  @field Initial Assessment before planning.
   --  @field After_Planning Projected commitments of retained and approved buys.
   --  @field Rows Outcome of each slot, in canonical order.
   type Allocation_Plan (Count : Slot_Number) is record
      Release_Info : Replay.Release (Occurred => True);
      Initial : Assessment (Count);
      After_Planning : Commitments;
      Rows : Allocation_Rows (1 .. Count);
   end record;
end Market.Backtest.Allocation;