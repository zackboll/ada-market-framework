--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Bounded_Vectors;
with Ada.Finalization;
with Market.Bars;
with Market.Collection;
with Market.Replay;
with Market.Storage;
with Market.Strategies;

package Market.Backtest is
   --  Offline, long-only daily-bar simulation over an already admitted replay.
   --  Strategies receive completed releases only. The engine owns a separate
   --  share ledger; there is no cash accounting, market access or order path.

   --  Available opening reconciliation models.
   type Execution_Model is
     ( --  Fill in full at the first subsequent eligible stored daily open.
      Next_Session_Open);

   --  Version of the execution assumptions and canonical trace contract.
   Model_Version : constant := 1;

   --  One caller-configured opening, not derived from a timezone or calendar rule.
   type Session_Opening is record
      --  Exact scheduled replay session date (YYYY-MM-DD).
      Day : Collection.Date;
      --  Whole-second canonical UTC modeled opening on Day.
      Opens_At : Collection.Timestamp;
   end record;

   --  Maximum allowed bounds for indices of an opening schedule.
   subtype Schedule_Index is Positive range 1 .. Replay.Max_Sessions;

   --  Entries in exact replay release order, up to Replay.Max_Sessions;
   --  only a replay with no releases accepts an empty schedule.
   type Execution_Schedule is array (Schedule_Index range <>) of Session_Opening;

   --  Selected data identities are unsupported, or the opening schedule is invalid.
   Invalid_Configuration : exception;

   --  A replay/execution consistency check failed; no result is returned.
   Execution_Failure : exception;

   --  Origin of an accepted evaluation decision; sequence is local to this run.
   type Decision_Origin is record
      --  One-based originating completed-bar release sequence.
      Sequence : Positive;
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

   --  Direction of the share change in a simulated fill.
   type Side is
     ( --  Increase a long position.
      Buy,
      --  Reduce a long position, potentially to zero.
      Sell);

   --  Recorded opening outcomes. Present openings with no delta are not retained.
   type Opening_Disposition is
     ( --  Reconciled in full at the exact admitted open.
      Filled,
      --  No admitted bar; no usable price and no position change.
      Missing_Opening);

   --  Copyable opening outcome. A recorded fill always has positive quantity.
   type Opening_Event
     ( --  Whether the event filled a target or lacked a stored opening.
      Disposition : Opening_Disposition := Missing_Opening)
   is record
      --  Complete selected series identity.
      Key : Storage.Series;
      --  Sequence of the completed release belonging to this opening.
      Session_Sequence : Positive;
      --  Execution session date, even if the bar is absent.
      Day : Collection.Date;
      --  Modeled opening time in whole-second canonical UTC.
      Opens_At : Collection.Timestamp;
      --  Exact bar label for a fill; expected label for a missing observation.
      Observation_Label : Collection.Timestamp;
      case Disposition is
         when Filled =>
            --  Decision from a strictly earlier availability time.
            Origin : Decision_Origin;
            --  Buy or sell, separate from the positive magnitude.
            Direction : Side;
            --  Exact positive shares filled in full.
            Quantity : Strategies.Quantity;
            --  Exact admitted daily open in USD, not a modeled exchange quote.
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

   --  Exact timing and strategy phase for one modeled session.
   type Session_Timing is record
      --  Validated opening configuration.
      Opening : Session_Opening;
      --  Replay date, original observation label and completion availability.
      Completed_Bar : Collection.Session;
      --  Phase delivered to the strategy at completion, not at the opening.
      Stage : Replay.Phase;
   end record;

   --  Independently owned, immutable successful simulation. Cannot be default
   --  constructed or copied. Finalization releases its bounded in-memory log.
   type Result (<>) is limited private;

   --  Validate all configuration, then run a fresh replay cursor and strategy
   --  lifecycle. Return only after successful Finish and execution checks.
   --  Empty replay calls Start and Finish but has no releases or opening events.
   --  Serialize the strategy instance; the immutable snapshot may be shared
   --  across independent runs and is not retained by the result.
   --  @param Input Admitted snapshot with raw USD daily bars and unique symbols.
   --  @param Self Caller-owned strategy state; no rollback on failure.
   --  @param Schedule One explicit opening per scoped release, in order. Each
   --  opening is at or after its label, before its own release, and strictly
   --  after the prior scoped release.
   --  @param Ceiling Inclusive exact maximum target shares per instrument.
   --  @param Model Explicit simulation assumption; only Next_Session_Open.
   --  @return Owned completed simulation with no snapshot or strategy references.
   --  @exception Invalid_Configuration Unsupported key or invalid schedule;
   --  no strategy callback has run.
   --  @exception Not_Admitted (Market.Replay) Input is not admitted; no callback has run.
   --  @exception Execution_Failure Inconsistent execution state or chronology.
   --  Strategy, replay and arithmetic exceptions propagate unchanged, with
   --  Runner cleanup rules. No failed partial result or retry is available.
   function Run
     (Input : not null access constant Replay.Snapshot; Self : in out Strategies.Strategy'Class;
      Schedule : Execution_Schedule; Ceiling : Strategies.Target_Quantity;
      Model : Execution_Model) return Result;

   --  Read the replay content identity without retaining the input snapshot.
   --  @param Item Completed simulation.
   --  @return Lowercase SHA-256 from Replay.Digest.
   function Replay_Digest (Item : Result) return String;

   --  Read the selected model (version is Model_Version).
   --  @param Item Completed simulation.
   --  @return Model used for the opening reconciliation.
   function Model_Of (Item : Result) return Execution_Model;

   --  Count completed releases in a phase, including empty releases.
   --  @param Item Completed simulation.
   --  @param Stage Warm-up or evaluation.
   --  @return Count in 0 .. Replay.Max_Sessions.
   function Release_Count (Item : Result; Stage : Replay.Phase) return Natural;

   --  Read the validated schedule and release phase.
   --  @param Item Completed simulation.
   --  @param Sequence One-based scheduled release sequence across both phases.
   --  @return Timing of the opening and completion for this session.
   --  @exception Constraint_Error Sequence is outside the scheduled range.
   function Session_At (Item : Result; Sequence : Positive) return Session_Timing;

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
   --  @return Count in 0 .. Replay.Max_Observations.
   function Event_Count (Item : Result) return Natural;

   --  Read an opening outcome in session order and then canonical series order.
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
   --  Configuration checks shared by `Run` and `Market.Backtest.Portfolios`,
   --  made before any simulation. Every key must be a raw, `USD`, `1Day`
   --  series with a distinct symbol, and the schedule must have one
   --  opening per release of Input. Each opening must be a valid
   --  timestamp on its session's day, at or after the session label and
   --  before the session's release (`Eligible_UTC`), and strictly after
   --  the previous session's release, so releases and openings alternate.
   --  @param Input Admitted replay snapshot.
   --  @param Schedule Opening of each scheduled session.
   --  @param Keys Series of the run.
   --  @exception Invalid_Configuration A check fails; the message names it,
   --    for example `opening_outside_session_window`.
   procedure Validate (Input : Replay.Snapshot; Schedule : Execution_Schedule; Keys : Replay.Series_List);

   --  The target a strategy set for one series at one session, if any.
   --  @field Present A target was set.
   --  @field Target The target quantity.
   type Decision_Cell (Present : Boolean := False) is record
      case Present is
         when True => Target : Strategies.Target_Quantity;
         when False => null;
      end case;
   end record;
   --  Decisions by session and series slot.
   type Decision_Grid is array (Positive range <>, Positive range <>) of Decision_Cell;

   --  Timing of each session.
   type Timings is array (Positive range <>) of Session_Timing;

   --  Position of each series.
   type Ledger is array (Positive range <>) of Simulated_Position;

   --  Releases per replay phase.
   type Phase_Counts is array (Replay.Phase) of Natural;

   --  A series slot of the run.
   subtype Series_Slot is Positive range 1 .. Replay.Max_Series;

   --  Store numeric references, not repeated copies of session/key metadata.
   --  One opening event of the trace.
   --  @field Disposition Whether the opening filled.
   --  @field Sequence Session of the opening.
   --  @field Slot Series slot.
   --  @field Origin Session whose decision the opening executes; 0 if none.
   --  @field Price Fill price.
   --  @field Before Position before the fill.
   --  @field Change Quantity traded.
   type Event_Row (Disposition : Opening_Disposition := Missing_Opening) is record
      Sequence : Schedule_Index;
      Slot : Series_Slot;
      Origin : Natural range 0 .. Replay.Max_Sessions;
      case Disposition is
         when Filled =>
            Price : Bars.Price;
            Before : Strategies.Target_Quantity;
            Change : Strategies.Quantity;
         when Missing_Opening => null;
      end case;
   end record;
   --  The trace, with a capacity fixed when the result is allocated.
   package Events is new Ada.Containers.Bounded_Vectors (Positive, Event_Row);

   --  Everything a run produced, allocated once with its final sizes.
   --  @field Keys Number of series.
   --  @field Sessions Number of sessions.
   --  @field Capacity Largest number of trace events.
   --  @field Digest Digest of the replay input (`Replay.Digest`).
   --  @field Model Execution model used.
   --  @field Ceiling Largest allowed target.
   --  @field Times Timing of each session.
   --  @field Positions Position of each series, final once the run ends.
   --  @field Decisions Every decision by session and series.
   --  @field Counts Releases per phase.
   --  @field Log Trace of opening events.
   type Result_Data (Keys : Positive; Sessions : Natural; Capacity : Ada.Containers.Count_Type) is record
      Digest : String (1 .. 64);
      Model : Execution_Model;
      Ceiling : Strategies.Target_Quantity;
      Times : Timings (1 .. Sessions);
      Positions : Ledger (1 .. Keys);
      Decisions : Decision_Grid (1 .. Sessions, 1 .. Keys);
      Counts : Phase_Counts := (others => 0);
      Log : Events.Vector (Capacity);
   end record;
   --  Owning pointer to a run's data.
   type Result_Pointer is access Result_Data;

   --  @field Data The run's data, or null.
   type Result is limited new Ada.Finalization.Limited_Controlled with record
      Data : Result_Pointer;
   end record;

   --  Frees the run's data.
   --  @param Item Result being finalized.
   overriding procedure Finalize (Item : in out Result);
end Market.Backtest;