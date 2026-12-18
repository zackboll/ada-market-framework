--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Allocation; use Market.Backtest.Allocation;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;

private package Market.Backtest.Planning is
   --  Clock-independent calculation for both portfolio adapters. No replay
   --  references or target origins: the adapters own and check provenance.

   --  Canonical, one-based index.
   subtype Slot_Number is Positive range 1 .. Replay.Max_Series;

   --  Inputs in exact shares, ledger ticks and completed USD prices.
   type Holding is record
      --  Settled shares, never the desired quantity.
      Shares : Strategies.Target_Quantity;
      --  Ledger value, rounded half even.
      Market_Value : Money.Amount;
      --  Last completed close, zero for no mark.
      Price : Bars.Price;
      --  True for a retained close.
      Stale : Boolean;
      --  Whether there is a bar in this release.
      Available : Boolean;
      --  Last accepted absolute target.
      Desired : Target_View;
      --  Unsatisfied target, if any.
      Unresolved : Target_View;
   end record;

   --  One entry per admitted series.
   type Holdings is array (Slot_Number range <>) of Holding;

   --  Actual and prospective risk for one canonical slot before planning.
   type Risk_Data is record
      --  Settled shares.
      Held : Strategies.Target_Quantity;
      --  Ledger market value, distinct from the conservative cap comparison.
      Market_Value : Money.Amount;
      --  Actual concentration, using the ledger valuation convention.
      Weight : Concentration;
      --  Completed close or zero if absent.
      Price : Bars.Price;
      --  Usability and age of Price, even for a flat slot.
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

   --  Financial part of a position assessment, without calendar fields.
   type Risk_List is array (Slot_Number range <>) of Risk_Data;
   --  Recommendations indexed in canonical order.
   type Row_List is array (Slot_Number range <>) of Allocation_Row;

   --  Caller-local calculation, bounded by the replay width.
   --  @field Count Admitted series count.
   type Calculation (Count : Slot_Number) is record
      --  Account before any replacements.
      Portfolio : Totals;
      --  Per-slot risk including previous purchases.
      Positions : Risk_List (1 .. Count);
      --  Projected commitments, set by Allocate only.
      After_Planning : Commitments;
      --  Decisions and diagnostics, set by Allocate only.
      Rows : Row_List (1 .. Count);
   end record;

   --  Fill the pre-decision portion of Item.
   --  @param Item Workspace with one entry per slot.
   --  @param Ledger Completed account in USD ticks.
   --  @param Ceiling Execution share limit.
   --  @param Positions Actuals in canonical order, indexed from one.
   --  @param Settings Explicit limits and cost policy.
   --  @exception Invalid_Commission Invalid fixed fee.
   procedure Assess
     (Item : out Calculation; Ledger : Portfolios.Balances; Ceiling : Strategies.Target_Quantity;
      Positions : Holdings; Settings : Configuration);

   --  Validate requests before assessing and allocating.
   --  @param Result Workspace with one entry per slot.
   --  @param Ledger Completed account in USD ticks.
   --  @param Ceiling Execution share limit.
   --  @param Positions Canonically indexed portfolio from this release.
   --  @param Stage Current replay phase.
   --  @param Settings Explicit limits and cost policy.
   --  @param Requests Absolute replacements, in arbitrary order.
   --  @param Key_At Full identity at a valid slot.
   --  @exception Invalid_Request Bad count, slot, key or quantity.
   --  @exception Invalid_Commission Invalid fixed fee.
   procedure Allocate
     (Result : out Calculation; Ledger : Portfolios.Balances; Ceiling : Strategies.Target_Quantity;
      Positions : Holdings; Stage : Replay.Phase; Settings : Configuration; Requests : Request_List;
      Key_At : not null access function (Slot : Positive) return Storage.Series);
end Market.Backtest.Planning;
