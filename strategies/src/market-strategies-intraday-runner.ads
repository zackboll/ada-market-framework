--  SPDX-License-Identifier: Apache-2.0

package Market.Strategies.Intraday.Runner is
   --  Runs an entire replay session synchronously against a strategy. Delivers
   --  validated evaluation batches to the caller without executing targets.

   --  Desired position for one exact replay key. Multiple keys for one symbol
   --  do not imply multiple economic instruments. Reconciliation with actual
   --  holdings and pending orders is outside this API.
   type Intention is record
      --  Complete replay series identity, not an economic instrument mapping.
      Key    : Storage.Series;
      --  Exact nonnegative share quantity; zero requests flat.
      Target : Target_Quantity;
   end record;

   --  Runner-produced evaluation-only value. Owns its release metadata and
   --  accepted intentions; it may be copied and retained independently.
   type Decision_Batch (<>) is private;

   --  Originating release, including its sequence and modeled availability.
   --  @param Batch Validated batch to inspect.
   --  @return Occurred evaluation release; availability is canonical UTC.
   function Information (Batch : Decision_Batch) return Replay.Intraday.Release;

   --  Number of intentions, possibly zero. Omissions are not flat targets.
   --  @param Batch Validated batch to inspect.
   --  @return Count in 0 .. Max_Intentions.
   function Intention_Count (Batch : Decision_Batch) return Natural;

   --  Read an accepted intention in the canonical series order of Replay.Intraday.Batch.
   --  @param Batch Validated batch to inspect.
   --  @param Index One-based intention index, not necessarily its series slot.
   --  @return The exact key and target quantity at Index.
   --  @exception Constraint_Error Index is outside 1 .. Intention_Count (Batch).
   function Intention_At (Batch : Decision_Batch; Index : Positive) return Intention;

   --  Length-prefixed market-decisions-minute-v1: sequence, trading day,
   --  interval ordinal, UTC label, modeled UTC availability, phase and count,
   --  then seven series fields and exact shares (eight decimals) per target.
   --  Empty batches end at the zero count. No replay or configuration hash.
   --  Not a backtest manifest or a strategy/configuration identity.
   --  @param Batch Validated batch to encode.
   --  @return Canonical v1 byte string without a terminating newline.
   function Canonical_Image (Batch : Decision_Batch) return String;

   --  Run requires a new or explicitly reset replay session.
   Session_Not_Fresh : exception;

   --  Dispatch Start once, then On_Release once per whole release. Publish
   --  each validated evaluation batch (including empty ones) synchronously to
   --  Consume, never a warm-up batch. Stop at EOF or the first exception.
   --  Dispatch Finish once after any attempted Start, with Completed on EOF or
   --  Failed on an earlier exception. Propagate the first exception unchanged
   --  even if failure cleanup raises. If only Finish raises, propagate it.
   --  No partial publication for invalid decisions. Earlier consumer calls
   --  stand; a failing consumer may have side effects. The replay cursor stays
   --  at its last successful advance. No retry, implicit reset or rollback.
   --  Reset the session or create a fresh one before a new run; Run explicitly
   --  calls Start again, not a resume. Do not reenter or access Self or Session
   --  during Run. Distinct instances and sessions can run independently.
   --  @param Self Strategy instance to initialize, advance and finish.
   --  @param Session Admitted replay session before its first advance.
   --  @param Ceiling Inclusive per-intention share ceiling, including zero.
   --  @param Consume Synchronous callback, borrowed only for this invocation.
   --  @exception Session_Not_Fresh Session already advanced; no hooks run.
   --  @exception Invalid_Decision A proposal was rejected and no part of its
   --  batch is delivered.
   procedure Run
     (Self : in out Strategy'Class; Session : in out Replay.Intraday.Session;
      Ceiling : Target_Quantity;
      Consume : not null access procedure (Batch : Decision_Batch));

private
   --  Accepted intentions of one batch.
   type Intention_List is array (Positive range <>) of Intention;
   --  A copy made by Run after the decision set passed its final check, so
   --  it owns its data and does not refer to the replay batch.
   --  @field Count Number of targets set in the decision set.
   --  @field Info Evaluation release the decisions were made at.
   --  @field Items Intentions in canonical slot order, without the slots
   --    that have no target.
   type Decision_Batch (Count : Natural) is record
      Info  : Replay.Intraday.Release (Occurred => True);
      Items : Intention_List (1 .. Count);
   end record;
end Market.Strategies.Intraday.Runner;
