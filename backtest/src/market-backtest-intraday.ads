--  SPDX-License-Identifier: Apache-2.0

with Market.Replay.Intraday;
with Market.Strategies.Intraday;

package Market.Backtest.Intraday is
   --  Offline completed-minute execution. Scheduled UTC openings precede
   --  releases at the same second. Only strictly earlier decisions can fill;
   --  no orders, cash accounting, liquidity model or final liquidation.
   --  Uses Market.Backtest sides, dispositions and execution exceptions.

   --  Available minute reconciliation models.
   type Execution_Model is (
      --  Reconcile in full at the next present, strictly later scheduled open.
      Next_Eligible_Minute_Open);

   --  Version of the execution assumptions, independent of daily execution.
   Model_Version : constant := 1;

   --  Origin of an accepted evaluation decision; sequence is local to this run.
   type Decision_Origin is record
      --  One-based originating completed-bar release sequence.
      Sequence : Positive;
      --  UTC opening label of the originating completed minute.
      Label : Collection.Timestamp;
      --  Modeled availability in whole-second canonical UTC, not the bar label.
      Available_At : Collection.Timestamp;
   end record;

   --  Optional accepted target with provenance. Absent is distinct from zero.
   type Target_Intent
     ( --  True when an accepted target and its origin are available.
      Present : Boolean := False)
   is record
      case Present is
         when True =>
            --  Completed release that accepted the intention.
            Origin : Decision_Origin;
            --  Exact nonnegative shares on the eight-place grid.
            Target : Strategies.Target_Quantity;
         when False => null;
      end case;
   end record;

   --  An accepted intention still requiring reconciliation, or absent.
   subtype Pending_Target is Target_Intent;

   --  Independently owned position and final desired target for one full key.
   type Simulated_Position is record
      --  Complete selected series identity.
      Key : Storage.Series;
      --  Initial shares, always zero in version 1.
      Initial : Strategies.Target_Quantity;
      --  Shares after the last modeled opening; never forcibly liquidated.
      Final : Strategies.Target_Quantity;
      --  Latest accepted target even if satisfied, or absent if none was accepted.
      Desired : Target_Intent;
   end record;

   --  Report an unsatisfied final target without inventing an execution event.
   --  @param Position Completed position to inspect.
   --  @return Latest accepted target if different from Final; otherwise absent.
   function Unfulfilled (Position : Simulated_Position) return Pending_Target;

   --  Copyable opening outcome. A recorded fill always has positive quantity.
   type Opening_Event
     ( --  Whether the event filled a target or lacked a stored opening.
      Disposition : Opening_Disposition := Missing_Opening)
   is record
      --  Complete selected series identity.
      Key : Storage.Series;
      --  Sequence of the completed release belonging to this opening.
      Minute_Sequence : Positive;
      --  One-based canonical series slot.
      Slot : Positive;
      --  Original calendar interval ordinal, even after clipping.
      Interval_Index : Positive;
      --  Original trading day, even if the bar is absent.
      Day : Collection.Date;
      --  Modeled opening time in whole-second canonical UTC.
      Opens_At : Collection.Timestamp;
      case Disposition is
         when Filled =>
            --  Decision from a strictly earlier availability time.
            Origin : Decision_Origin;
            --  Buy or sell, separate from the positive magnitude.
            Direction : Side;
            --  Exact positive shares filled in full.
            Quantity : Strategies.Quantity;
            --  Exact admitted minute open in USD, not a modeled exchange quote.
            Price : Bars.Price;
            --  Exact long position immediately before the fill.
            Before : Strategies.Target_Quantity;
            --  Exact long position after the fill, equal to the desired target.
            After : Strategies.Target_Quantity;
            --  Accepted desired target causing the fill.
            Desired : Strategies.Target_Quantity;
         when Missing_Opening =>
            --  Unsatisfied target at this opening, if one was outstanding.
            Pending : Pending_Target;
      end case;
   end record;

   --  An opening event known to have produced a fill.
   subtype Simulated_Fill is Opening_Event (Filled);

   --  Occurred release: sequence, original trading day and interval ordinal,
   --  UTC opening label, completed-bar availability and strategy phase.
   subtype Minute_Timing is Replay.Intraday.Release (True);

   --  Independently owned immutable evidence. Not default-constructible or
   --  copyable. Finalization releases the heap log. Do not finalize during use.
   type Result (<>) is limited private;

   --  Validate and allocate before Start. Use one runner lifecycle: Finish
   --  receives Failed after any earlier hook, validation or execution error,
   --  Completed on exhaustion. Propagate the original exception even if
   --  cleanup fails. No partial result, rollback of strategy effects or retry.
   --  Separate instances can run concurrently over a shared immutable input.
   --  @param Input Admitted raw USD 1Min snapshot; one identity per symbol.
   --  @param Self Borrowed caller strategy; serialize access, do not reenter.
   --  @param Ceiling Inclusive exact per-instrument share limit, including zero.
   --  @param Model Explicit next-eligible-minute-open assumption.
   --  @return Owned result with no cursor, strategy or snapshot references.
   --  @exception Invalid_Configuration Unsupported series, model or geometry.
   --  @exception Not_Admitted Market.Replay snapshot not yet admitted.
   --  @exception Invalid_Decision Market.Strategies rejected a proposal.
   --  @exception Execution_Failure Inconsistent replay or execution state.
   function Run
     (Input : not null access constant Replay.Intraday.Snapshot;
      Self : in out Strategies.Intraday.Strategy'Class;
      Ceiling : Strategies.Target_Quantity; Model : Execution_Model) return Result;

   --  Inspect the exact input identity.
   --  @param Item Completed simulation.
   --  @return Lowercase SHA-256 from Replay.Intraday.Digest.
   function Replay_Digest (Item : Result) return String;

   --  Read the selected model (version is Model_Version).
   --  @param Item Completed simulation.
   --  @return Model used for the opening reconciliation.
   function Model_Of (Item : Result) return Execution_Model;

   --  Count completed releases in a phase, including empty releases.
   --  @param Item Completed simulation.
   --  @param Stage Warm-up or evaluation.
   --  @return Count in 0 .. Replay.Intraday.Max_Releases.
   function Release_Count (Item : Result; Stage : Replay.Phase) return Natural;

   --  Read the validated schedule and release phase.
   --  @param Item Completed simulation.
   --  @param Sequence One-based scheduled release sequence across both phases.
   --  @return Timing of the opening and completion for this minute.
   --  @exception Constraint_Error Sequence is outside the scheduled range.
   function Minute_At (Item : Result; Sequence : Positive) return Minute_Timing;

   --  Count positions, including keys for which no bar was ever present.
   --  @param Item Completed simulation.
   --  @return Selected instrument count in 1 .. Replay.Max_Series.
   function Instrument_Count (Item : Result) return Positive;

   --  Read the initial, final and desired shares for an instrument.
   --  @param Item Completed simulation.
   --  @param Slot One-based slot in canonical replay series order.
   --  @return Owned position value.
   --  @exception Constraint_Error Slot is outside the selected range.
   function Position_At (Item : Result; Slot : Positive) return Simulated_Position;

   --  Read an entry of the accepted decision batch for a scheduled release.
   --  @param Item Completed simulation.
   --  @param Sequence One-based scheduled release sequence across both phases.
   --  @param Slot One-based instrument slot in canonical replay series order.
   --  @return Accepted target, or absent for omission or a warm-up release.
   --  @exception Constraint_Error Sequence or Slot is outside the admitted range.
   function Decision_At (Item : Result; Sequence, Slot : Positive) return Target_Intent;

   --  Count recorded fills and missing openings together.
   --  @param Item Completed simulation.
   --  @return Count in 0 .. Replay.Intraday.Max_Slots.
   function Event_Count (Item : Result) return Natural;

   --  Read an opening outcome in minute order and then canonical series order.
   --  @param Item Completed simulation.
   --  @param Index One-based index through Event_Count (Item).
   --  @return Independently owned opening event.
   --  @exception Constraint_Error Index is outside the recorded range.
   function Event_At (Item : Result; Index : Positive) return Opening_Event;

   --  Stream the versioned canonical trace as consecutive length-framed fields
   --  without a trailing newline. Does not materialize the trace in memory.
   --  @param Item Completed simulation; do not finalize it during this call.
   --  @param Write Synchronous borrowed sink for consecutive byte chunks;
   --  exceptions stop encoding and propagate. A sink may have written a prefix.
   procedure Write_Trace (Item : Result; Write : not null access procedure (Bytes : String));

private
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
end Market.Backtest.Intraday;
