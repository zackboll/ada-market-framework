--  SPDX-License-Identifier: Apache-2.0

package Market.Strategies.Runner is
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
   function Information (Batch : Decision_Batch) return Replay.Release;

   --  Number of intentions, possibly zero. Omissions are not flat targets.
   --  @param Batch Validated batch to inspect.
   --  @return Count in 0 .. Max_Intentions.
   function Intention_Count (Batch : Decision_Batch) return Natural;

   --  Read an accepted intention in the canonical series order of Replay.Batch.
   --  @param Batch Validated batch to inspect.
   --  @param Index One-based intention index, not necessarily its series slot.
   --  @return The exact key and target quantity at Index.
   --  @exception Constraint_Error Index is outside 1 .. Intention_Count (Batch).
   function Intention_At (Batch : Decision_Batch; Index : Positive) return Intention;

   --  Versioned, length-prefixed bytes for trace comparison. Includes sequence,
   --  modeled availability, all seven series fields and exact share quantity.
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
     (Self : in out Strategy'Class; Session : in out Replay.Session;
      Ceiling : Target_Quantity;
      Consume : not null access procedure (Batch : Decision_Batch));

   --  Run with the same lifecycle and validation, but call Before_Release
   --  after advancing replay and before dispatching each strategy release,
   --  including warm-up and all-missing releases. The hook is trusted driver
   --  code, not a strategy callback. It receives the current admitted batch;
   --  it must not leak unreleased information or reenter Self or Session.
   --  @param Self Strategy instance to initialize, advance and finish.
   --  @param Session Admitted replay session before its first advance.
   --  @param Ceiling Inclusive per-intention share ceiling, including zero.
   --  @param Consume Synchronous callback for each accepted evaluation batch.
   --  @param Before_Release Synchronous hook borrowed only for this invocation;
   --  null disables it. If it raises, the strategy does not receive that batch.
   --  @exception Session_Not_Fresh Session already advanced; no hooks run.
   --  @exception Invalid_Decision A proposal was rejected and its batch is not
   --  delivered. Hook and other failures propagate with existing cleanup rules.
   procedure Run
     (Self : in out Strategy'Class; Session : in out Replay.Session;
      Ceiling : Target_Quantity;
      Consume : not null access procedure (Batch : Decision_Batch);
      Before_Release : access procedure (Batch : Replay.Batch));

   --  Run with a trusted final validation hook inside the processing lifecycle.
   --  @param Self Strategy instance to initialize, advance and finish.
   --  @param Session Admitted replay session before its first advance.
   --  @param Ceiling Inclusive per-intention share ceiling, including zero.
   --  @param Consume Synchronous callback for each accepted evaluation batch.
   --  @param Before_Release Optional synchronous trusted pre-release hook.
   --  @param Before_Completion Optional synchronous trusted EOF hook, called
   --  before Finish (Completed), even for empty replay. A hook exception causes
   --  Finish (Failed) and propagates unchanged under the ordinary cleanup rules.
   procedure Run
     (Self : in out Strategy'Class; Session : in out Replay.Session;
      Ceiling : Target_Quantity;
      Consume : not null access procedure (Batch : Decision_Batch);
      Before_Release : access procedure (Batch : Replay.Batch);
      Before_Completion : access procedure);

   --  Run with a trusted driver-supplied release dispatcher. Start, Finish,
   --  target validation and publication are unchanged. A dispatcher exception
   --  has the same effect as an exception from On_Release.
   --  @param Self Strategy instance to initialize, advance and finish.
   --  @param Session Admitted replay session before its first advance.
   --  @param Ceiling Inclusive per-intention share ceiling, including zero.
   --  @param Consume Synchronous callback for each accepted evaluation batch.
   --  @param Before_Release Optional trusted pre-release hook, called first.
   --  @param Before_Completion Optional trusted validation before successful Finish.
   --  @param Dispatch_Release Optional synchronous replacement for On_Release,
   --  including warm-up and all-missing batches. Use only current or earlier
   --  information. Do not retain the decision set, reenter Run, or access the
   --  session. All hooks are borrowed only for this run.
   --  @exception Session_Not_Fresh Session already advanced; no hooks run.
   --  @exception Invalid_Decision Proposal rejected; its batch is not delivered.
   procedure Run
     (Self : in out Strategy'Class; Session : in out Replay.Session;
      Ceiling : Target_Quantity;
      Consume : not null access procedure (Batch : Decision_Batch);
      Before_Release : access procedure (Batch : Replay.Batch);
      Before_Completion : access procedure;
      Dispatch_Release : access procedure
        (Batch : Replay.Batch; Decisions : in out Decision_Set));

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
      Info  : Replay.Release (Occurred => True);
      Items : Intention_List (1 .. Count);
   end record;
end Market.Strategies.Runner;
