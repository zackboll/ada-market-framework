--  SPDX-License-Identifier: Apache-2.0

with Market.Collection.Intraday;

package Market.Replay.Intraday is
   --  Offline replay of completed 1Min bars. All times are canonical UTC
   --  seconds (1901..2399); modeled availability does not exclude revisions.
   --  Admit once, then safely publish the immutable snapshot before sharing.
   --  Serialize admission, each cursor and each batch; never finalize during
   --  use. Exceptions, series lists, phases and policies are Market.Replay's.

   --  Most minute batches in one snapshot, including empty batches.
   Max_Releases : constant := 100_000;
   --  Most logical slots and thus also most admitted bars.
   Max_Slots : constant := 1_000_000;

   --  Inclusive scheduled minute labels, with a single availability gate.
   type Scope is record
      --  First label to deliver.
      First : Collection.Timestamp;
      --  First evaluation label; earlier labels warm up without a reset.
      Evaluation_Start : Collection.Timestamp;
      --  Last label to deliver.
      Last : Collection.Timestamp;
      --  Seconds after completion, applied once to each minute.
      Lag : Collection.Intraday.Delay_Seconds;
      --  Latest permitted release, inclusive, even for absent slots.
      Availability_Cutoff : Collection.Timestamp;
      --  Reject gaps by default; Allow_Missing preserves explicit absence.
      Missing : Missing_Policy := Require_Complete;
   end record;

   --  Positive ceilings, never truncation thresholds.
   type Bounds is record
      --  Distinct seven-field identities.
      Series : Positive range 1 .. Max_Series := Max_Series;
      --  All intervals, including those outside scope.
      Intervals : Positive range 1 .. Collection.Intraday.Max_Intervals := Collection.Intraday.Max_Intervals;
      --  Scheduled minutes across the selected span.
      Releases : Positive range 1 .. Max_Releases := Max_Releases;
      --  Scheduled releases times series count.
      Slots : Positive range 1 .. Max_Slots := Max_Slots;
      --  Actual bars across all keys.
      Observations : Positive range 1 .. Max_Slots := Max_Slots;
      --  Maximum rows per synchronous read.
      Page_Size : Positive range 1 .. Collection.Max_Query_Rows := Collection.Max_Query_Rows;
   end record;

   --  Owner-only counts for the whole snapshot or one series.
   type Coverage is record
      --  Scheduled batches including all-absent releases.
      Releases : Positive;
      --  Key/minute pairs in scope.
      Expected : Positive;
      --  Exact admitted observations.
      Present : Natural;
      --  Expected less Present; no unscheduled times.
      Missing : Natural;
   end record;

   --  Initially empty; owns the admitted timeline, identities and exact
   --  observations until finalization. Declare aliased for Initialize.
   type Snapshot is limited private;

   --  Validate the full clock before any read. Copy the source into Target
   --  atomically. On failure an empty target remains reusable. Source errors
   --  propagate; do not reenter admission or change inputs during the call.
   --  For each selected interval, read from the later of Request.First and
   --  its open through the earlier of Request.Last and one second before
   --  its close, inclusive. Only scheduled whole minutes can supply bars.
   --  @param Target Empty destination, never overwritten after success.
   --  @param Request Ordered scheduled labels, lag, cutoff and gap policy.
   --  @param Calendar Validated v2 schedule; its intervals define the clock.
   --  @param Keys Nonempty distinct valid 1Min series, in any order.
   --  @param Read Synchronously Visit the first Limit bars (all if fewer)
   --    in strictly increasing order for Key within inclusive First..Last.
   --    Supply the actual full key and bar, keep a stable view across calls,
   --    retain nothing and propagate visitor exceptions. First may be one
   --    second past a page boundary, even after the last scheduled minute
   --    in an interval. Short reads mean exhaustion.
   --  @param Limits Caller ceilings, including page size.
   --  @exception Already_Admitted Target already owns a snapshot.
   --  @exception Invalid_Request Invalid keys, labels, calendar, cutoff or
   --    unrepresentable or late release.
   --  @exception Limit_Exceeded A ceiling would be exceeded.
   --  @exception Invalid_Observation Wrong identity, timestamp, order or page.
   --  @exception Incomplete_Coverage A required slot is absent.
   procedure Admit
     (Target : in out Snapshot; Request : Scope; Calendar : Collection.Intraday.Schedule;
      Keys : Series_List;
      Read : not null access procedure
        (Key : Storage.Series; First, Last : Collection.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : Storage.Series; Item : Bars.Bar));
      Limits : Bounds := (others => <>));

   --  Identify admitted input, not acquisition vintage (see docs/replay.md).
   --  @param Input Owner's snapshot.
   --  @return Cached lowercase SHA-256 over minute replay v1 or slice v1.
   --  @exception Not_Admitted Input is empty.
   function Digest (Input : Snapshot) return String;
   --  Inspect aggregate coverage.
   --  @param Input Owner's snapshot.
   --  @return Counts across all selected keys.
   --  @exception Not_Admitted Input is empty.
   function Totals (Input : Snapshot) return Coverage;
   --  Inspect coverage for one identity.
   --  @param Input Owner's snapshot.
   --  @param Slot One-based canonical key ordinal.
   --  @return Counts for that series.
   --  @exception Not_Admitted Input is empty.
   --  @exception Constraint_Error Slot exceeds Series_Count.
   function By_Series (Input : Snapshot; Slot : Positive) return Coverage;
   --  Count selected keys.
   --  @param Input Owner's snapshot.
   --  @return Number of slots in every release.
   --  @exception Not_Admitted Input is empty.
   function Series_Count (Input : Snapshot) return Positive;
   --  Inspect a selected identity.
   --  @param Input Owner's snapshot.
   --  @param Slot One-based ordinal in replay v1 wire-field order.
   --  @return Copy of the full key.
   --  @exception Not_Admitted Input is empty.
   --  @exception Constraint_Error Slot exceeds Series_Count.
   function Key_At (Input : Snapshot; Slot : Positive) return Storage.Series;

   --  Current clock, initially absent.
   --  @field Occurred True after an advance until reset.
   --  @field Sequence One-based chronological release number.
   --  @field Day Session date, unchanged across an overnight span.
   --  @field Interval_Index One-based ordinal in the full calendar.
   --  @field Label Original UTC minute start.
   --  @field Available_At Label plus 60 seconds plus Lag.
   --  @field Stage Warm_Up before Evaluation_Start, Evaluation thereafter.
   type Release (Occurred : Boolean := False) is record
      case Occurred is
         when True =>
            Sequence : Positive;
            Day : Collection.Date;
            Interval_Index : Positive;
            Label, Available_At : Collection.Timestamp;
            Stage : Phase;
         when False => null;
      end case;
   end record;

   --  Inspect the immutable clock without materializing bars.
   --  @param Input Admitted source.
   --  @param Sequence One-based scheduled release, including empty batches.
   --  @return Source timing and phase.
   --  @exception Not_Admitted Input is empty.
   --  @exception Constraint_Error Sequence outside the clock.
   function Scheduled (Input : Snapshot; Sequence : Positive) return Release;

   --  Copy a closed range, preserving series order, missing slots, day,
   --  interval and UTC timing. Rebase sequence to one and reset phases.
   --  The returned owner needs neither source nor storage after return.
   --  @param Input Immutable admitted source, borrowed during the call.
   --  @param First First copied source release.
   --  @param Evaluation_First First evaluated release; earlier copies warm up.
   --  @param Last Final copied source release.
   --  @return Independent immutable snapshot with a slice-local digest.
   --  @exception Not_Admitted Input is empty.
   --  @exception Invalid_Request Reversed or out-of-range coordinates.
   function Slice (Input : Snapshot; First, Evaluation_First, Last : Positive) return Snapshot;

   --  Independent forward cursor. Only Advance delivers observations.
   type Session (<>) is limited private;
   --  Retainable value owning one release only; initially no slots or clock.
   type Batch is private;
   --  Compare only the visible release, ordered keys, presence and exact bars.
   --  @param Left First retained batch.
   --  @param Right Second retained batch.
   --  @return True for identical contents, including two default batches.
   function "=" (Left, Right : Batch) return Boolean;
   --  Borrow an immutable snapshot.
   --  @param Input Admitted snapshot that must outlive the cursor.
   --  @return Independent cursor before its first release.
   --  @exception Not_Admitted Input is empty.
   function Initialize (Input : not null access constant Snapshot) return Session;
   --  Rewind Run without changing retained batches or consumer state.
   --  @param Run Cursor to reset to before sequence one.
   procedure Reset (Run : in out Session);
   --  Check for scheduled work, not presence.
   --  @param Run Cursor to inspect.
   --  @return True if another batch remains.
   function Has_Next (Run : Session) return Boolean;
   --  Inspect the clock without advancing.
   --  @param Run Cursor to inspect.
   --  @return Latest release, absent initially and after reset.
   function Current (Run : Session) return Release;
   --  Deliver all slots together even when every bar is absent.
   --  @param Run Cursor advanced by one release on success.
   --  @param Result Replaced by an owned copy of that release.
   --  @exception End_Of_Replay No batch remains; clock unchanged.
   procedure Advance (Run : in out Session; Result : out Batch);
   --  Inspect one delivered clock.
   --  @param Item Batch to inspect.
   --  @return Release or absent for a default batch.
   function Information (Item : Batch) return Release;
   --  Count slots, including absences.
   --  @param Item Batch to inspect.
   --  @return Number of slots or zero before delivery.
   function Series_Count (Item : Batch) return Natural;
   --  Inspect a stable series identity.
   --  @param Item Delivered batch.
   --  @param Slot One-based ordinal in replay v1 wire-field order.
   --  @return Copy of the full key.
   --  @exception Constraint_Error Slot exceeds Series_Count.
   function Key_At (Item : Batch; Slot : Positive) return Storage.Series;
   --  Inspect presence for this release only.
   --  @param Item Delivered batch.
   --  @param Slot One-based series ordinal.
   --  @return True only for a present observation.
   --  @exception Constraint_Error Slot exceeds Series_Count.
   function Available (Item : Batch; Slot : Positive) return Boolean;
   --  Copy an exact observation without filling gaps.
   --  @param Item Delivered batch.
   --  @param Slot One-based series ordinal.
   --  @return Original completed bar with its UTC label.
   --  @exception Constraint_Error Slot exceeds Series_Count.
   --  @exception Absent_Observation No bar for this key at this label.
   function Observation (Item : Batch; Slot : Positive) return Bars.Bar;

private
   --  Materialized clock, indexed by local sequence.
   type Timeline is array (Positive range <>) of Release (True);
   --  Actual bars per series ordinal.
   type Counts is array (Positive range <>) of Natural;
   --  Fixed dimensions validated before allocation.
   --  @field Width Number of identities.
   --  @field Length Number of scheduled minutes.
   --  @field Keys Canonical identities.
   --  @field Clock Selected schedule.
   --  @field Slots Zero for missing, otherwise index into Rows.
   --  @field Rows Only present bars, owned by the snapshot.
   --  @field Present Counts by key.
   --  @field Hash Final identity, set before publication.
   type Data_Set (Width, Length : Positive) is record
      Keys : Series_List (1 .. Width);
      Clock : Timeline (1 .. Length);
      Slots : Slot_Map (1 .. Length, 1 .. Width) := (others => (others => 0));
      Rows : Fixtures.Bar_Vectors.Vector;
      Present : Counts (1 .. Width) := (others => 0);
      Hash : String (1 .. 64);
   end record;
   --  Sole ownership moves on successful publication.
   type Owner is access Data_Set;
   --  @field Data Null until fully admitted.
   type Snapshot is limited new Ada.Finalization.Limited_Controlled with record
      Data : Owner;
   end record;
   --  Free the timeline and observations owned by Input.
   --  @param Input Snapshot being finalized.
   overriding procedure Finalize (Input : in out Snapshot);
   --  @field Input Borrowed immutable snapshot.
   --  @field Position Last delivered sequence or zero.
   type Session (Input : not null access constant Snapshot) is limited record
      Position : Natural := 0;
   end record;
   --  @field Info Minute clock.
   --  @field Payload Reuse only the daily batch's owned slot storage.
   type Batch is record
      Info : Release;
      Payload : Replay.Batch;
   end record;
end Market.Replay.Intraday;
