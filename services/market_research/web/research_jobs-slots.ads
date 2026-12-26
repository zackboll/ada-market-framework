--  SPDX-License-Identifier: Apache-2.0

generic
   --  Settings of one run.
   type Settings (<>) is private;
   --  Published result of one run.
   type Result (<>) is limited private;
   --  Owner of a result, or null.
   type Result_Access is access Result;
package Research_Jobs.Slots is
   --  One protected handoff, one worker, no queue. Result access and retirement
   --  are serialized by the HTTP reactor; close only after the reactor joins.
   --  Internal to the research terminal composition
   --  (`Market.Web.Server.Research_Host`); not a supported library interface.

   --  Settings of one run. Ownership moves from the reactor to the slot in
   --  `Admit` and to the research task in `Take`; free with
   --  `Free_Settings`.
   type Settings_Access is access Settings;

   --  Snapshot of the slot.
   --  @field Current State of the current run.
   --  @field Number Current revision.
   --  @field Diagnostic Failure of the last run.
   --  @field Data Published result, or null.
   --  @field Elapsed Phase timings of the last run.
   type Status is record
      Current : State := Idle;
      Number : Revision := 0;
      Diagnostic : Failure := None;
      Data : Result_Access;
      Elapsed : Timings := (others => Ada.Real_Time.Time_Span_Zero);
   end record;

   --  The handoff between the reactor and the research task.
   protected type Slot is
      --  @return The current state.
      function Inspect return Status;

      --  Admits a run if the slot is idle, open and at revision Expected.
      --  On success the slot takes Settings (set to null) and advances the
      --  revision.
      --  @param Expected Revision the client saw while idle.
      --  @param Settings Settings of the run.
      --  @param Ok True if the run was admitted.
      procedure Admit (Expected : Revision; Settings : in out Settings_Access; Ok : out Boolean);

      --  Waits for an admitted run or `Close`. Even after `Close`, a run
      --  that was already admitted is handed out.
      --  @param Settings The run's settings (now owned by the caller), or
      --    null to stop.
      entry Take (Settings : out Settings_Access);

      --  Records the phase the run entered.
      --  @param Current New phase.
      procedure Advance (Current : Phase);

      --  Publishes the outcome of the run.
      --  @param Data The result, or null after a failure.
      --  @param Diagnostic `None` on success.
      --  @param Elapsed Phase timings.
      procedure Publish (Data : Result_Access; Diagnostic : Failure; Elapsed : Timings);

      --  Retires a finished run at revision Expected and returns to idle.
      --  @param Expected Revision of the run.
      --  @param Data Its result, now owned by the caller (to free), or null.
      --  @param Ok True if the run was retired.
      procedure Acknowledge (Expected : Revision; Data : out Result_Access; Ok : out Boolean);

      --  Stops admitting runs and releases `Take`.
      procedure Close;
   private
      --  Published state.
      Snapshot : Status;
      --  Settings of an admitted run not yet taken.
      Pending : Settings_Access;
      --  Set by `Close`.
      Closing : Boolean := False;
   end Slot;

   --  Frees settings.
   --  @param Settings Settings to free; null afterwards.
   procedure Free_Settings (Settings : in out Settings_Access);
end Research_Jobs.Slots;
