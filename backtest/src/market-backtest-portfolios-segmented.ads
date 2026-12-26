--  SPDX-License-Identifier: Apache-2.0

package Market.Backtest.Portfolios.Segmented is
   --  Execution adapter for chronological validation drivers. It runs fresh
   --  strategy lifecycles on one ledger without lending mutable account data.

   --  A lifecycle's replay bounds in the original source snapshot.
   type Segment is record
      --  Inclusive warm-up start, or First if no warm-up is requested.
      History : Positive;
      --  Inclusive first evaluation release.
      First : Positive;
      --  Inclusive last evaluation release.
      Last : Positive;
   end record;

   --  Nonempty list of ordered, adjacent evaluation intervals, indexed from one.
   type Segments is array (Positive range <>) of Segment;

   --  Owned position copies in canonical slot order.
   type Positions is array (Positive range <>) of Position;

   --  Balances, positions and cumulative counts at a lifecycle boundary.
   --  @field Slots Number of canonical instrument slots.
   type Boundary_State (Slots : Positive) is record
      --  Last marked balances or original cash baseline.
      Account : Balances;
      --  Positions at the same mark time as Account.
      Holdings : Positions (1 .. Slots);
      --  Accepted targets, including repeated and zero targets.
      Intentions : Natural;
      --  Full buy fills.
      Buys : Natural;
      --  Full sell fills.
      Sells : Natural;
      --  Unfunded attempts.
      Cash_Deferrals : Natural;
      --  Missing opening slots, regardless of whether a target existed.
      Missing_Openings : Natural;
   end record;

   --  Fund one ledger and drive each segment to completion before preparing
   --  the next one. Retire all desired targets before the next Start; only
   --  unresolved intents in the preceding Exit count as cancellations.
   --  Warm-up observes isolated cash and its own marks. Callbacks see local
   --  replay sequences; ledger records and target origins use the global,
   --  evaluation-only sequence starting at one. No strategy can see the ledger
   --  or source by reference. Callbacks run synchronously on the caller task.
   --  @param Input Immutable admitted history, borrowed for this call.
   --  @param Schedule Opening for every source release in order.
   --  @param Plan Evaluation and warm-up bounds in source coordinates.
   --  @param Settings Original capital and common financial assumptions.
   --  @param Prepare Called before retirement and construction for each segment,
   --    with its one-based ordinal. Does not receive account state.
   --  @param Create Constructs a fresh owned instance and calls Execute exactly
   --    once synchronously. Pass a synchronous account callback or null for
   --    plain releases. The instance must outlive Execute.
   --  @param Observe Receives entry after retirement and exit after Finish, with
   --    replay digest including the segment's warm-up. Both states are copies.
   --  @return Owned evaluation-only result; no forced liquidation.
   --  @exception Invalid_Configuration Invalid geometry, schedule, key or capital.
   --  @exception Invalid_Commission (Market.Backtest.Costs) Invalid fixed commission.
   --  @exception Invalid_Execution_Price (Market.Backtest.Costs) Invalid adjusted opening price.
   --  @exception Invalid_Decision (Market.Strategies) Invalid proposal; its batch is not staged.
   --  @exception Not_Admitted (Market.Replay) Input is not admitted.
   --  @exception Execution_Failure (Market.Backtest) A ledger check failed, or Create did
   --    not call Execute exactly once to completion. Callback and replay exceptions
   --    propagate; nothing is returned after a failure.
   function Run
     (Input : Replay.Snapshot; Schedule : Execution_Schedule; Plan : Segments;
      Settings : Configuration;
      Prepare : not null access procedure (Ordinal : Positive);
      Create : not null access procedure
        (Ordinal : Positive; Execute : not null access procedure
           (Self : in out Strategies.Strategy'Class;
            Notify : access procedure
              (Batch : Replay.Batch; Account : Account_Snapshot; Decisions : in out Strategies.Decision_Set)));
      Observe : not null access procedure
        (Ordinal : Positive; Entry_State, Exit_State : Boundary_State; Replay_ID : String)) return Result;
end Market.Backtest.Portfolios.Segmented;