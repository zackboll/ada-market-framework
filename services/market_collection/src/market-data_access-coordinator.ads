--  SPDX-License-Identifier: Apache-2.0

with Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Collection.Calendars;
with Market.Data_Access.Protocol;

package Market.Data_Access.Coordinator is
   --  Admission and execution state of the collection terminal
   --  (`market-collection-terminal`): one collection job at a time (collect
   --  a run through the local market-data service, then import its
   --  exported dataset into the SQLite database) and calendar-based
   --  synchronization plans executed in reviewed batches. Internal to that
   --  executable; not a supported library interface. See
   --  `docs/collection-terminal.md` and `docs/synchronization-terminal.md`.
   --
   --  The protected `Coordinator` holds all shared state. HTTP handlers on
   --  the reactor call its nonblocking operations; one work task runs
   --  `Work`, which takes admitted work and performs service requests and
   --  database work without holding the protected object. Admission records
   --  live in the process only: up to `Admission_Capacity` collection and
   --  as many plan identifiers, each bound to its canonical request. A
   --  collection job and a synchronization plan exclude each other.

   --  Most inclusive days in one collection request, and per planned
   --  synchronization window.
   Max_Days : constant := 366;
   --  Most HTTP attempts the service may report for one collection; a
   --  batch reserves this many before each window's collection.
   Max_Attempts : constant := 10;
   --  The service's collection deadline, reported in the synchronization
   --  status.
   Deadline_Seconds : constant := 120;
   --  Identifiers retained per process, separately for collection jobs and
   --  synchronization plans. `Retry_Import` also refuses operation numbers
   --  above it.
   Admission_Capacity : constant := 128;

   --  A validated collection or plan request with its submission
   --  identifier.
   type Submission is private;
   --  Decodes a collection request: exactly `schema_version` (1),
   --  `submission_id` (1 to 64 ASCII letters, digits, `-` or `_`),
   --  `symbols` (1 to `Max_Symbols` distinct valid symbols), and `start`,
   --  `end` and `asof` (`YYYY-MM-DD` dates in 1901 to 2399), with `start`
   --  not after `end` and at most `Max_Days` days inclusive.
   --  @param Text Request body.
   --  @return The submission.
   --  @exception Invalid_Message The body is not such a request.
   function Decode_Submission (Text : String) return Submission;
   --  Decodes `{"schema_version":1,"submission_id":...}`.
   --  @param Text Request body.
   --  @return The submission identifier.
   --  @exception Invalid_Message The body is not such a reference.
   function Decode_Job_Reference (Text : String) return String;

   --  Calendar-based synchronization planning.
   package Planning renames Market.Collection;
   --  Most planned windows in one batch.
   Batch_Windows : constant := 64;
   --  Largest time budget of one batch, in seconds.
   Batch_Seconds : constant := 3_600;
   --  Largest attempt budget of one batch.
   Batch_Attempts : constant := Batch_Windows * Max_Attempts;
   --  Windows per page of `Coordinator.Windows`.
   Page_Size : constant := 16;
   --  State of the synchronization plan.
   --  @enum No_Plan No plan is retained.
   --  @enum Planning_Queued A plan was admitted; the work task will build it.
   --  @enum Building The work task is building the plan.
   --  @enum Review The plan is built; the first batch awaits confirmation.
   --  @enum Batch_Queued A confirmed batch awaits the work task.
   --  @enum Rechecking A window's missing sessions are being recounted.
   --  @enum Fetching A window is being collected through the service.
   --  @enum Exporting The collected run is being exported and validated.
   --  @enum Writing The validated run is being imported.
   --  @enum More_Batches The batch ended; later windows await another
   --    confirmed batch.
   --  @enum Completed Every window was processed and no gaps remain, or
   --    the plan had no windows.
   --  @enum Unresolved_Gaps Every window was processed but gaps remain.
   --  @enum Operator_Stopped The batch stopped on request, server stop or
   --    shutdown.
   --  @enum Budget_Exhausted The batch's time or attempt budget ran out.
   --  @enum Service_Rejected The service reported a failed collection.
   --  @enum Export_Required The service does not allow exports.
   --  @enum Import_Error The export or import failed.
   --  @enum Outcome_Unknown A collection response could not be verified;
   --    an archive may exist.
   --  @enum Coverage_Unknown A coverage recheck, or the batch itself,
   --    failed unexpectedly.
   --  @enum Planning_Failed The plan could not be built.
   --  @enum Retry_Queued An import-only retry awaits the work task.
   type Sync_Phase is (No_Plan, Planning_Queued, Building, Review, Batch_Queued,
                       Rechecking, Fetching, Exporting, Writing, More_Batches,
                       Completed, Unresolved_Gaps, Operator_Stopped, Budget_Exhausted,
                       Service_Rejected, Export_Required, Import_Error, Outcome_Unknown,
                       Coverage_Unknown, Planning_Failed, Retry_Queued);
   --  Reports whether plan work is queued or running.
   --  @param State Plan state.
   --  @return True for the queued states and the batch stages.
   function Active (State : Sync_Phase) return Boolean;
   --  Identifies one operation on the retained plan.
   --  @field ID Submission identifier of the plan.
   --  @field Operation Operation number: each execute or retry uses the
   --    next one.
   type Reference is record
      ID : Unbounded_String;
      Operation : Natural := 0;
   end record;
   --  Confirms one batch for execution.
   --  @field Operation The plan and the next operation number.
   --  @field First First window of the batch under review (1-based).
   --  @field Last Last window of the batch under review.
   type Batch_Reference is record
      Operation : Reference;
      First, Last : Positive;
   end record;
   --  Decodes a plan request: like `Decode_Submission`, but the date range
   --  is not limited to `Max_Days`.
   --  @param Text Request body.
   --  @return The submission.
   --  @exception Invalid_Message The body is not such a request.
   function Decode_Plan_Request (Text : String) return Submission;
   --  Decodes exactly `schema_version` (1), `submission_id` and
   --  `operation` (a nonnegative integer).
   --  @param Text Request body.
   --  @return The reference.
   --  @exception Invalid_Message The body is not such a reference.
   function Decode_Reference (Text : String) return Reference;
   --  Decodes a reference plus `batch_first` and `batch_last`, with
   --  1 <= first <= last <= `Market.Collection.Max_Windows`.
   --  @param Text Request body.
   --  @return The batch reference.
   --  @exception Invalid_Message The body is not such a reference.
   function Decode_Batch (Text : String) return Batch_Reference;
   --  Snapshot of the retained plan for the status route.
   --  @field ID Submission identifier of the plan.
   --  @field Operation Number of the last admitted operation.
   --  @field Scope Requested symbols, dates and mapping date.
   --  @field Snapshot_UTC When the plan was built.
   --  @field State Plan state.
   --  @field Category Fixed diagnostic of the last failure, or empty.
   --  @field Totals Coverage counts of the whole plan.
   --  @field By_Series Coverage counts per series.
   --  @field Windows Number of planned windows.
   --  @field Completed_Windows Windows imported so far.
   --  @field Skipped Windows found complete when rechecked.
   --  @field New_Bars Bars added by the imports.
   --  @field Attempts HTTP attempts across all batches.
   --  @field Batch_Attempts HTTP attempts in the current batch.
   --  @field Elapsed_MS Time since the plan, batch or retry was admitted.
   --  @field Current_Window Next window to process (1-based).
   --  @field Batch_First First window of the current or proposed batch.
   --  @field Batch_Last Last window of the current or proposed batch.
   --  @field Remaining_Gaps Missing sessions still known in the plan.
   --  @field Stop_Requested A stop of the running batch was requested.
   --  @field Can_Import A collected run awaits import, so an import-only
   --    retry is possible.
   --  @field Gaps_Known Remaining_Gaps is current (false after an import
   --    until the window is rechecked).
   type Sync_View is record
      ID : Unbounded_String;
      Operation : Natural := 0;
      Scope : Protocol.Request (Protocol.Collect);
      Snapshot_UTC : Planning.Timestamp := (others => ' ');
      State : Sync_Phase := No_Plan;
      Category : Unbounded_String;
      Totals : Planning.Coverage;
      By_Series : Planning.Coverage_Lists.Vector;
      Windows, Completed_Windows, Skipped, New_Bars, Attempts, Batch_Attempts, Elapsed_MS : Natural := 0;
      Current_Window, Batch_First, Batch_Last, Remaining_Gaps : Natural := 0;
      Stop_Requested, Can_Import, Gaps_Known : Boolean := False;
   end record;
   --  One page of planned windows.
   --  @field ID Plan identifier; empty if the requested plan is not the
   --    retained one.
   --  @field Total Number of planned windows.
   --  @field Items Up to `Page_Size` windows from the requested offset.
   type Window_Page is record
      ID : Unbounded_String;
      Total : Natural := 0;
      Items : Planning.Window_Lists.Vector;
   end record;

   --  Phase of the current collection job.
   --  @enum Idle No job (none admitted, or the last one acknowledged).
   --  @enum Accepted Admitted; awaiting the work task.
   --  @enum Collecting The service is collecting the run.
   --  @enum Collection_Completed A run is ready for import.
   --  @enum Collection_Failed The service reported a failure.
   --  @enum Collection_Outcome_Unknown The response could not be verified;
   --    an archive may have been published.
   --  @enum Import_Accepted Import admitted; awaiting the work task.
   --  @enum Importing The run is being exported and imported.
   --  @enum Awaiting_Export_Authorization The service does not allow
   --    exports; import can be retried after the operator enables them.
   --  @enum Import_Completed The run was imported (or already present).
   --  @enum Import_Failed The export or import failed; it can be retried.
   type Phase is (Idle, Accepted, Collecting, Collection_Completed,
                  Collection_Failed, Collection_Outcome_Unknown, Import_Accepted,
                  Importing, Awaiting_Export_Authorization, Import_Completed, Import_Failed);
   --  Last known state of the market-data service.
   --  @enum Unchecked Not known yet.
   --  @enum Available The service answered.
   --  @enum Busy The service reported another job in progress.
   --  @enum Unavailable The service could not be reached or answered
   --    unexpectedly.
   type Service_State is (Unchecked, Available, Busy, Unavailable);
   --  Last known export policy of the service.
   --  @enum Unchecked Not known yet.
   --  @enum Enabled Exports are allowed.
   --  @enum Disabled Exports are refused.
   type Export_State is (Unchecked, Enabled, Disabled);
   --  The current collection job.
   --  @field ID Submission identifier.
   --  @field State Job phase.
   --  @field Requested Requested symbols.
   --  @field Received Symbols with bars.
   --  @field Missing Symbols without bars.
   --  @field Observations Bars collected.
   --  @field Attempts HTTP attempts used.
   --  @field Elapsed_MS Time since admission of the current step.
   --  @field New_Bars Bars added by the import.
   --  @field Category Fixed diagnostic of a failure, or empty.
   --  @field Already_Imported The dataset was already in the database.
   type Job is record
      ID : Unbounded_String;
      State : Phase := Idle;
      Requested, Received, Missing, Observations, Attempts, Elapsed_MS, New_Bars : Natural := 0;
      Category : Unbounded_String;
      Already_Imported : Boolean := False;
   end record;
   --  State for the collection status route.
   --  @field Current The current job.
   --  @field Service Last known service state.
   --  @field Export_Policy Last known export policy.
   --  @field Probing A service check is queued or running.
   type Snapshot is record
      Current : Job;
      Service : Service_State := Unchecked;
      Export_Policy : Export_State := Unchecked;
      Probing : Boolean := False;
   end record;

   --  Outcome of a request to the coordinator.
   --  @enum Admitted The work was admitted or the action done.
   --  @enum Duplicate The same request is already current; nothing new
   --    started.
   --  @enum Retired The identifier was used by an earlier, acknowledged
   --    job or plan; nothing started.
   --  @enum Identifier_Conflict The identifier is bound to a different
   --    request (or, for a batch, a different range).
   --  @enum Occupied Another job, plan or service check is in progress.
   --  @enum Capacity The process-local identifier ledger is full.
   --  @enum Wrong_Job The identifier or operation number is not the
   --    current one.
   --  @enum Wrong_Phase The action is not allowed in the current state.
   --  @enum Stopping The terminal is shutting down.
   --  @enum Outside_Calendar The plan's dates are outside the calendar.
   type Decision is (Admitted, Duplicate, Retired, Identifier_Conflict, Occupied,
                     Capacity, Wrong_Job, Wrong_Phase, Stopping, Outside_Calendar);
   --  Kinds of work handed to the work task.
   --  @enum Collect Collect the current job's run.
   --  @enum Import_Data Export and import the current job's run.
   --  @enum Probe Ask the service for its status.
   --  @enum Stop Leave `Work`.
   --  @enum Plan_Sync Build the admitted plan.
   --  @enum Run_Batch Execute the confirmed batch.
   --  @enum Retry_Sync_Import Import the retained run of the plan again.
   type Action is (Collect, Import_Data, Probe, Stop, Plan_Sync, Run_Batch, Retry_Sync_Import);
   --  One unit of work for the work task.
   type Work_Item is private;
   --  Process-local record of admitted submissions.
   type Ledger is private;

   --  Allowed batch time budgets.
   subtype Seconds_Limit is Positive range 1 .. Batch_Seconds;
   --  Allowed batch attempt budgets.
   subtype Attempt_Limit is Positive range Max_Attempts .. Batch_Attempts;
   --  The shared state of the terminal. Every operation is short and
   --  nonblocking except the entry `Take`.
   protected type Coordinator is
      --  Trusted startup only, before the worker/listener start.
      --  @param Seconds Time budget of each batch.
      --  @param Attempts Attempt budget of each batch.
      procedure Configure (Seconds : Seconds_Limit; Attempts : Attempt_Limit);
      --  Attempt budget of a batch.
      --  @param Windows Windows in the batch.
      --  @return The configured budget, or `Max_Attempts` per window if
      --    that is lower.
      function Attempt_Budget (Windows : Natural) return Natural;
      --  @return The configured time budget of a batch.
      function Time_Budget return Seconds_Limit;
      --  Admits a collection job, unless a job awaits acknowledgement, a
      --  service check runs or a plan is retained (`Occupied`). A known
      --  identifier gives `Duplicate` (the current job), `Retired` (an
      --  earlier one) or `Identifier_Conflict` (another request).
      --  @param Item Decoded request.
      --  @param Result Outcome.
      procedure Submit (Item : Submission; Result : out Decision);
      --  Admits the import of the current job's run after a completed
      --  collection, a refused export or a failed import.
      --  @param ID Identifier of the current job.
      --  @param Result Outcome.
      procedure Import_Current (ID : String; Result : out Decision);
      --  Clears the current job once it is settled (not queued or
      --  running), so another job or plan can start. Allowed during
      --  shutdown.
      --  @param ID Identifier of the current job.
      --  @param Result Outcome.
      procedure Acknowledge (ID : String; Result : out Decision);
      --  Queues a status request to the service, unless a job step, plan
      --  work or another check is queued or running.
      --  @param Result Outcome.
      procedure Check_Service (Result : out Decision);
      --  @return The job and service state, with the elapsed time of a
      --    queued or running step.
      function View return Snapshot;
      --  Stops admitting work. The work task finishes its current step;
      --  a collection or import that was already admitted is still handed
      --  out, but checks and plan work are not, and `Take` then returns
      --  `Stop`.
      procedure Shutdown;

      --  Admits a synchronization plan whose dates lie within the
      --  calendar coverage, unless a plan is retained, a job awaits
      --  acknowledgement or a check runs (`Occupied`). Identifiers follow
      --  the rules of `Submit`, with a separate ledger.
      --  @param Item Decoded plan request.
      --  @param First First date the calendar covers.
      --  @param Last Last date the calendar covers.
      --  @param Result Outcome.
      procedure Plan (Item : Submission; First, Last : Planning.Date; Result : out Decision);
      --  Confirms the batch under review (`Review` or `More_Batches`). Ref
      --  must carry the next operation number and exactly the proposed
      --  window range. Repeating the last confirmation gives `Duplicate`,
      --  and its operation number with another range `Identifier_Conflict`.
      --  Starts the batch's time budget.
      --  @param Ref Batch confirmation.
      --  @param Result Outcome.
      procedure Execute (Ref : Batch_Reference; Result : out Decision);
      --  Requests that the running batch stop before its next stage.
      --  @param Ref The plan and the current operation number.
      --  @param Result Outcome; `Wrong_Phase` while planning or when no
      --    batch runs.
      procedure Stop_Batch (Ref : Reference; Result : out Decision);
      --  Admits an import-only retry of the plan's retained run, when no
      --  work is active and a run awaits import. The operation number may
      --  not exceed `Admission_Capacity`.
      --  @param Ref The plan and the next operation number.
      --  @param Result Outcome.
      procedure Retry_Import (Ref : Reference; Result : out Decision);
      --  Discards the settled plan, so another plan or job can start.
      --  @param Ref The plan and the current operation number.
      --  @param Result Outcome.
      procedure Retire_Plan (Ref : Reference; Result : out Decision);
      --  @return The plan state, with the elapsed time of active work.
      function Synchronization return Sync_View;
      --  Lists planned windows.
      --  @param ID Plan identifier.
      --  @param Offset Number of windows to skip.
      --  @return Up to `Page_Size` windows; an empty ID if ID is not the
      --    retained plan.
      function Windows (ID : String; Offset : Natural) return Window_Page;

      --  Worker-only operations. Exactly one caller of Work, owned by the composition.
      --  Waits for admitted work or shutdown and marks the work as started.
      --  @param Item The work, or `Stop`.
      entry Take (Item : out Work_Item);
      --  Records the result of a collection, import or service check.
      --  @param Item The finished work.
      --  @param Next New job state (ignored for a check).
      --  @param Run_ID Collected run, if any.
      --  @param Service Observed service state; `Unchecked` keeps the last.
      --  @param Policy Observed export policy; `Unchecked` keeps the last,
      --    except after a check.
      procedure Finish (Item : Work_Item; Next : Job; Run_ID : Unbounded_String;
                        Service : Service_State := Unchecked; Policy : Export_State := Unchecked);
      --  Stores a built plan (its windows are moved out of Result) and
      --  proposes the first batch, or records a planning failure.
      --  @param Result Built plan.
      --  @param At_UTC Time of the coverage snapshot.
      --  @param Category Empty on success, else the failure diagnostic.
      procedure Publish_Plan (Result : in out Planning.Plan; At_UTC : Planning.Timestamp; Category : String);
      --  @return The window at `Current_Window`.
      function Next_Window return Planning.Window;
      --  Gates each stage of a batch. Ends the batch as
      --  `Operator_Stopped` on a stop request, server stop or shutdown, and
      --  as `Budget_Exhausted` after the deadline or when a fetch would
      --  exceed the attempt budget (counting `Max_Attempts` for it).
      --  @param Stage Stage to enter.
      --  @param Server_Stopping Reports whether the HTTP server is stopping.
      --  @param Admitted True if the stage was entered.
      procedure Admit_Stage (Stage : Sync_Phase; Server_Stopping : not null access function return Boolean;
                             Admitted : out Boolean);
      --  Counts a window's collection attempts and retains its run.
      --  @param Result Collection result.
      --  @param Run_ID Collected run, or empty.
      procedure Record_Collection (Result : Job; Run_ID : Unbounded_String);
      --  Updates the remaining gaps from a recheck of the current window.
      --  @param Gaps Missing sessions now counted in the window.
      procedure Record_Recheck (Gaps : Natural);
      --  Counts an imported window; the coverage is stale until rechecked.
      --  @param New_Bars Bars added.
      procedure Record_Import (New_Bars : Natural);
      --  Finishes the current window and moves to the next.
      --  @param Gaps Missing sessions left in the window.
      --  @param Skipped The window was already complete.
      procedure Record_Window (Gaps : Natural; Skipped : Boolean);
      --  Ends the batch. For `More_Batches`, proposes the next range of up
      --  to `Batch_Windows` windows.
      --  @param State Final state.
      --  @param Category Failure diagnostic, or empty.
      procedure End_Batch (State : Sync_Phase; Category : String := "");
   private
      --  Job and service state.
      Data : Snapshot;
      --  Admitted collection submissions.
      Records : Ledger;
      --  Ledger index of the current job, or 0.
      Current_Slot : Natural := 0;
      --  Run collected for the current job.
      Run : Unbounded_String;
      --  Admission time of the current job step.
      Started : Ada.Real_Time.Time := Ada.Real_Time.Time_First;
      --  Set by `Shutdown`.
      Halt : Boolean := False;
      --  The retained plan.
      Sync : Sync_View;
      --  The plan's windows.
      Planned : Planning.Window_Lists.Vector;
      --  Run collected for the current window, awaiting import.
      Sync_Run : Unbounded_String;
      --  Result of that collection.
      Collected : Job;
      --  Admitted plan submissions.
      Sync_Records : Ledger;
      --  Last admitted plan operation, to recognize repeats.
      Last_Action : Action := Stop;
      --  An import happened since the last recheck.
      Stale_Coverage : Boolean := False;
      --  Gaps last counted in the current window, and attempts reserved
      --  for a collection in progress.
      Prior_Window_Gaps, Reserved_Attempts : Natural := 0;
      --  Range of the last confirmed batch.
      Last_Batch_First, Last_Batch_Last : Natural := 0;
      --  Configured batch time budget.
      Time_Limit : Seconds_Limit := Batch_Seconds;
      --  Configured batch attempt budget.
      Work_Limit : Attempt_Limit := Batch_Attempts;
      --  Admission time of the plan, batch or retry.
      Sync_Started : Ada.Real_Time.Time := Ada.Real_Time.Time_First;
      --  End of the running batch's time budget.
      Sync_Deadline : Ada.Real_Time.Time := Ada.Real_Time.Time_First;
   end Coordinator;

   --  Blocks on the coordinator, performs one IPC or import stage at a time,
   --  then exits on Shutdown. No locks are held across IPC or database work.
   --  For a collection, a verified failure reply sets `Collection_Failed`
   --  with the service's category; a failed exchange or a reply that cannot
   --  be verified sets `Collection_Outcome_Unknown`, because an archive may
   --  exist. An import
   --  requests `export_dataset`, checks it against the request and the
   --  collection, and imports it with `Market.Data_Access.Storage_Import`.
   --  A batch handles one window at a time: waits at least one second
   --  after the previous collection, rechecks the window (skipping it if
   --  complete), collects it, exports it, checks every bar against the
   --  calendar window and the plan snapshot, imports it, and rechecks it.
   --  @param This The coordinator.
   --  @param Socket_Path Local market-data service socket.
   --  @param Database_Path SQLite database (read-only for planning and
   --    rechecks, read-write for imports).
   --  @param Calendar Session calendar for planning.
   --  @param Server_Stopping Reports whether the HTTP server is stopping.
   procedure Work (This : in out Coordinator; Socket_Path, Database_Path : String;
                   Calendar : Planning.Calendars.Snapshot;
                   Server_Stopping : not null access function return Boolean);

private
   --  @field ID Submission identifier.
   --  @field Request The validated collect request.
   --  @field Canonical Its canonical encoding, compared to detect identifier
   --    conflicts.
   type Submission is record
      ID : Unbounded_String;
      Request : Protocol.Request (Protocol.Collect);
      Canonical : Unbounded_String;
   end record;
   --  @field Kind What to do.
   --  @field Input Admitted submission (collection and plan work).
   --  @field Current Job state when handed out.
   --  @field Run_ID Run to import.
   --  @field Sync_UTC Plan snapshot time, for the label checks.
   --  @field Batch_Last Last window of the batch.
   type Work_Item is record
      Kind : Action := Stop;
      Input : Submission;
      Current : Job;
      Run_ID : Unbounded_String;
      Sync_UTC : Planning.Timestamp := (others => ' ');
      Batch_Last : Natural := 0;
   end record;
   --  Retained submissions.
   type Slots is array (1 .. Admission_Capacity) of Submission;
   --  @field Items Retained submissions.
   --  @field Used Number of retained submissions.
   type Ledger is record
      Items : Slots;
      Used : Natural := 0;
   end record;
end Market.Data_Access.Coordinator;