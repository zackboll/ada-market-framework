--  SPDX-License-Identifier: Apache-2.0

with Ada.Finalization;
with Market.Bars;
with Market.Collection;
with Market.Fixtures;
with Market.Storage;

package Market.Replay is
   Max_Series       : constant := 32;
   Max_Sessions     : constant := Collection.Max_Sessions;
   Max_Observations : constant := Max_Series * Max_Sessions;

   type Series_List is array (Positive range <>) of Storage.Series;
   type Missing_Policy is (Require_Complete, Allow_Missing);
   type Bounds is record
      Series, Events_Per_Batch : Positive range 1 .. Max_Series := Max_Series;
      Sessions, Per_Series : Positive range 1 .. Max_Sessions := Max_Sessions;
      Observations : Positive range 1 .. Max_Observations := Max_Observations;
   end record;
   type Scope is record
      Replay_Start, Evaluation_Start, Replay_End : Collection.Date;
      Availability_Cutoff : Collection.Timestamp;
      Missing : Missing_Policy := Require_Complete;
   end record;

   Invalid_Request, Invalid_Observation, Limit_Exceeded, Incomplete_Coverage : exception;
   Not_Admitted, Already_Admitted, End_Of_Replay, Absent_Observation : exception;

   type Snapshot is limited private;

   --  Read visits the first Limit rows (or all if fewer) for exactly Key and
   --  the inclusive UTC label range, in timestamp order. Visit is synchronous
   --  and must not be retained. Propagate any visitor exception; do not suppress
   --  it or continue reading. Supply the actual full identity with each row.
   --  The source must remain consistent across all calls to Read. Admit checks
   --  the request before calling it; any failure leaves Target unadmitted.
   --  A successful snapshot cannot be altered, even with a subsequent Admit.
   procedure Admit
     (Target : in out Snapshot; Request : Scope; Calendar : Collection.Session_Calendar;
      Keys : Series_List;
      Read : not null access procedure
        (Key : Storage.Series; First, Last : Collection.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : Storage.Series; Item : Bars.Bar));
      Limits : Bounds := (others => <>));

   --  Full content identity; computing it reads only admitted memory. Not part
   --  of the event-consumer clock or an identifier for the acquisition vintage.
   function Digest (Input : Snapshot) return String;

   --  Count the selected complete identities, even when no releases are scheduled.
   --  @param Input Admitted immutable snapshot.
   --  @return Number of stable series slots, from 1 through Max_Series.
   --  @exception Not_Admitted Input has not been admitted.
   function Series_Count (Input : Snapshot) return Positive;

   --  Read a selected key in the same canonical slot order as released batches.
   --  @param Input Admitted immutable snapshot.
   --  @param Slot One-based index through Series_Count (Input).
   --  @return Independently owned complete series identity.
   --  @exception Not_Admitted Input has not been admitted.
   --  @exception Constraint_Error Slot is outside the selected range.
   function Key_At (Input : Snapshot; Slot : Positive) return Storage.Series;

   --  Count releases in replay scope, including all-missing releases.
   --  @param Input Admitted immutable snapshot.
   --  @return Number of releases, from 0 through Max_Sessions.
   --  @exception Not_Admitted Input has not been admitted.
   function Release_Count (Input : Snapshot) return Natural;

   --  Read calendar metadata only, without exposing any bar or presence flag.
   --  @param Input Admitted immutable snapshot.
   --  @param Sequence One-based release sequence through Release_Count (Input).
   --  @return Exact date, observation label and completed-bar release timestamp.
   --  @exception Not_Admitted Input has not been admitted.
   --  @exception Constraint_Error Sequence is outside the scheduled range.
   function Scheduled_Session (Input : Snapshot; Sequence : Positive) return Collection.Session;

   type Phase is (Warm_Up, Evaluation);
   type Release (Occurred : Boolean := False) is record
      case Occurred is
         when True =>
            Sequence : Positive;
            Day : Collection.Date;
            Available_At : Collection.Timestamp;
            Stage : Phase;
         when False => null;
      end case;
   end record;

   type Session (<>) is limited private;
   type Batch is private;

   --  Borrow an immutable snapshot; it must outlive this session. Each session
   --  has its own cursor. Serialize access to each session and each batch;
   --  publish the fully admitted snapshot before sharing across tasks.
   function Initialize (Input : not null access constant Snapshot) return Session;
   procedure Reset (Run : in out Session);
   function Has_Next (Run : Session) return Boolean;
   function Current (Run : Session) return Release;
   --  Deliver the entire scheduled release (including empty releases), or
   --  raise End_Of_Replay without advancing the clock. No I/O during delivery.
   procedure Advance (Run : in out Session; Result : out Batch);

   function Information (Item : Batch) return Release;
   function Series_Count (Item : Batch) return Natural;
   --  One slot per requested key, in ASCII order of the seven wire fields.
   --  The slot index for a given key is stable throughout this snapshot.
   function Key_At (Item : Batch; Slot : Positive) return Storage.Series;
   function Available (Item : Batch; Slot : Positive) return Boolean;
   --  The logical event is the slot's key, the original bar (including its UTC
   --  label), and the batch's modeled release. No payload for an absent slot.
   function Observation (Item : Batch; Slot : Positive) return Bars.Bar;

private
   type Slot_Map is array (Positive range <>, Positive range <>) of Natural;
   type Snapshot_Data (Key_Count : Positive; Scheduled : Natural) is record
      Keys : Series_List (1 .. Key_Count);
      Request : Scope;
      Calendar : Collection.Session_Calendar;
      First_Session : Positive;
      Slots : Slot_Map (1 .. Scheduled, 1 .. Key_Count) := (others => (others => 0));
      Observations : Fixtures.Bar_Vectors.Vector;
   end record;
   type Snapshot_Pointer is access Snapshot_Data;
   type Snapshot is limited new Ada.Finalization.Limited_Controlled with record
      Data : Snapshot_Pointer;
   end record;
   overriding procedure Finalize (Input : in out Snapshot);

   type Session (Input : not null access constant Snapshot) is limited record
      Position : Natural := 0;
   end record;

   type Batch_Slots is array (1 .. Max_Series) of Natural;
   type Batch is record
      Info : Release;
      Keys : Series_List (1 .. Max_Series);
      Count : Natural := 0;
      Slots : Batch_Slots := (others => 0);
      Observations : Fixtures.Bar_Vectors.Vector;
   end record;
end Market.Replay;