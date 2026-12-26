--  SPDX-License-Identifier: Apache-2.0

with Ada.Finalization;
with Market.Bars;
with Market.Collection;
with Market.Fixtures;
with Market.Storage;

package Market.Replay is
   --  Deterministic, in-memory replay of completed daily bars in the order
   --  of a caller-supplied session calendar. It does no I/O of its own:
   --  `Admit` pulls bars from a caller's callback into an immutable
   --  `Snapshot`, and each `Session` then releases them one scheduled
   --  session at a time. `Market.Replay.SQLite` supplies a SQLite source,
   --  and `Market.Strategies.Runner` drives strategies from a session (see
   --  `docs/replay.md` and `docs/strategies.md`).
   --
   --  Time comes only from the calendar. A release happens at a session's
   --  `Eligible_UTC` (`Available_At`), which the caller chose as the
   --  modeled availability of that session's bars. It is not the bar's
   --  label, its retrieval or import time, or the wall clock, and nothing
   --  checks it against when the data really became available. Release `N`
   --  carries, for each selected series, the bar labeled at session `N` if
   --  one was admitted, and nothing otherwise; missing bars are never
   --  filled, interpolated or carried forward.
   --
   --  What a consumer of a `Session` sees:
   --
   --  1. Before the first `Advance`: no release (`Current` reports none)
   --     and whether a release is pending (`Has_Next`).
   --  2. After the `N`-th `Advance`: the `Batch` of release `N`, with its
   --     `Release` information and, per slot, the series key, its presence
   --     and the bar. Nothing labeled at a later session is reachable through
   --     a `Session` or `Batch`; `Has_Next` tells only whether another
   --     release is scheduled. Earlier batches are not kept; a consumer
   --     keeps what it needs.
   --  3. Warm-up and evaluation: batches dated before `Evaluation_Start` are
   --     `Warm_Up`, the others `Evaluation`. Both carry the same kind of data
   --     with no reset between them, so state built from warm-up batches
   --     carries into evaluation. This package only labels the phase.
   --     `Market.Strategies.Runner` passes every batch to the strategy and
   --     rejects targets proposed in warm-up batches.
   --
   --  This ordering is an API-level boundary for code that holds only a
   --  `Session` or `Batch`. It does not hold for code that also has the
   --  `Snapshot` (whose `Digest` covers every release) or the source. It
   --  does not establish that the replay is free of look-ahead bias: the
   --  admitted values may include later revisions, the calendar and
   --  eligibility times are assumptions, and survivorship and vintage are
   --  not addressed.

   --  Most series in one snapshot, and the most bars in one release.
   Max_Series       : constant := 32;
   --  Most sessions in the calendar given to `Admit`, counting those outside
   --  the replay dates, and the most bars of one series
   --  (`Market.Collection.Max_Sessions`, 4,096).
   Max_Sessions     : constant := Collection.Max_Sessions;
   --  Most bars in one snapshot (131,072).
   Max_Observations : constant := Max_Series * Max_Sessions;

   --  Series keys selected for a replay, in any order; `Admit` sorts them.
   type Series_List is array (Positive range <>) of Storage.Series;
   --  What `Admit` does when a selected series has no bar for a scheduled
   --  session.
   type Missing_Policy is (
      --  Reject the snapshot with `Incomplete_Coverage`.
      Require_Complete,
      --  Accept it; the slot is absent in that release.
      Allow_Missing);
   --  Ceilings for one `Admit`, which the caller may lower; the defaults are
   --  the package maxima. Exceeding one rejects the snapshot with
   --  `Limit_Exceeded` rather than truncating it.
   --  @field Series Most selected series; at most `Max_Series`.
   --  @field Events_Per_Batch Most bars in one release; at most
   --    `Max_Series`.
   --  @field Sessions Most sessions in the whole calendar, including those
   --    outside the replay dates; at most `Max_Sessions`.
   --  @field Per_Series Most bars admitted for one series; at most
   --    `Max_Sessions`.
   type Bounds is record
      Series, Events_Per_Batch : Positive range 1 .. Max_Series := Max_Series;
      Sessions, Per_Series : Positive range 1 .. Max_Sessions := Max_Sessions;
      --  Most bars in the whole snapshot; at most `Max_Observations`.
      Observations : Positive range 1 .. Max_Observations := Max_Observations;
   end record;
   --  Dates, cutoff and missing-bar policy of one replay. The three dates
   --  must be valid, in order (`Replay_Start` <= `Evaluation_Start` <=
   --  `Replay_End`) and within the calendar's declared span.
   --  @field Replay_Start Date of the first scheduled session to release.
   --  @field Evaluation_Start First date of the evaluation phase; sessions
   --    before it are warm-up.
   --  @field Replay_End Date of the last scheduled session, inclusive.
   type Scope is record
      Replay_Start, Evaluation_Start, Replay_End : Collection.Date;
      --  Canonical UTC timestamp that no scheduled release may follow.
      --  `Admit` rejects the request if a session in the replay dates has
      --  `Eligible_UTC` later than this, whether or not its bar exists.
      Availability_Cutoff : Collection.Timestamp;
      --  Treatment of missing bars.
      Missing : Missing_Policy := Require_Complete;
   end record;

   --  Errors of `Admit`, shared by `Market.Replay.Intraday`; `Slice` also
   --  raises `Invalid_Request`. In this package each carries a short code
   --  as its message, such as `invalid_replay_scope`; none contains data.
   --
   --  - `Invalid_Request`: the request or a key is invalid, a scheduled
   --    release is later than the cutoff, or keys repeat.
   --  - `Invalid_Observation`: the source returned a row for another
   --    series, out of order, outside the replay dates, or at a label that is
   --    no scheduled session's.
   --  - `Limit_Exceeded`: a `Bounds` ceiling would be exceeded.
   --  - `Incomplete_Coverage`: under `Require_Complete`, a selected series
   --    lacks a bar for a scheduled session.
   Invalid_Request, Invalid_Observation, Limit_Exceeded, Incomplete_Coverage : exception;
   --  Errors of use:
   --
   --  - `Not_Admitted`: a snapshot operation, or `Initialize`, received an
   --    empty snapshot (one that neither `Admit` nor `Slice` filled).
   --  - `Already_Admitted`: `Admit` received a snapshot that is already
   --    filled; it stays unchanged.
   --  - `End_Of_Replay`: `Advance` was called with no release left.
   --  - `Absent_Observation`: `Observation` was called for an absent slot.
   Not_Admitted, Already_Admitted, End_Of_Replay, Absent_Observation : exception;

   --  Immutable admitted replay input: a copy of the calendar and the
   --  request, the selected keys in slot order, and the admitted bars. A
   --  declared object is empty until `Admit` fills it, and it cannot be
   --  refilled; `Slice` returns an already filled one. Finalization frees its
   --  memory; declare it `aliased` to pass it to `Initialize`.
   type Snapshot is limited private;

   --  Read visits the first Limit rows (or all if fewer) for exactly Key and
   --  the inclusive UTC label range, in timestamp order. Visit is synchronous
   --  and must not be retained. Propagate any visitor exception; do not suppress
   --  it or continue reading. Supply the actual full identity with each row.
   --  The source must remain consistent across all calls to Read. Admit checks
   --  the request before calling it; any failure leaves Target unadmitted.
   --  A successful snapshot cannot be altered, even with a subsequent Admit.
   --
   --  Admit checks, in this order: that Target is empty; that the dates and
   --  cutoff of Request are valid, the dates ordered and within the
   --  calendar's span, and Keys not empty; the number of keys and of
   --  calendar sessions against Limits; that no scheduled session is
   --  eligible after the cutoff; each key; and that no key repeats. Then it
   --  sorts the keys into slots and calls Read
   --  once per key, in slot order, for the whole UTC days from
   --  `Replay_Start` through `Replay_End`. It rejects any row that is not
   --  for exactly that key, is not later than the previous row, or does not
   --  carry a scheduled session's label. It never skips or truncates.
   --  Exceptions raised by Read propagate, except that
   --  `Market.Bars.Invalid_Bar` and `Market.Storage.Invalid_Input` from any
   --  source are reported as `Invalid_Request`.
   --  @param Target Empty snapshot to fill.
   --  @param Request Dates, cutoff and missing-bar policy.
   --  @param Calendar Session calendar; its sessions in the replay dates
   --    are the scheduled releases. It is copied.
   --  @param Keys One to `Limits.Series` distinct daily series: valid keys
   --    (`Market.Storage.Validate`) with timeframe `1Day`.
   --  @param Read Source of bars. Called as `Read (Key, First, Last, Limit,
   --    Visit)` with First `YYYY-MM-DDT00:00:00Z` of `Replay_Start`, Last
   --    `YYYY-MM-DDT23:59:59Z` of `Replay_End`, and Limit one more than the
   --    bars the key may still add, so that an overflow is detected.
   --  @param Limits Ceilings; by default the package maxima.
   --  @exception Already_Admitted Target is already filled.
   --  @exception Invalid_Request A date, the cutoff, the date order or span,
   --    a key or the key set is invalid, or a scheduled release is later
   --    than the cutoff.
   --  @exception Limit_Exceeded Too many keys, calendar sessions, bars per
   --    series, bars in total or bars in one release.
   --  @exception Invalid_Observation Read supplied a row that does not
   --    belong to the requested key and schedule.
   --  @exception Incomplete_Coverage A bar is missing under
   --    `Require_Complete`.
   procedure Admit
     (Target : in out Snapshot; Request : Scope; Calendar : Collection.Session_Calendar;
      Keys : Series_List;
      Read : not null access procedure
        (Key : Storage.Series; First, Last : Collection.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : Storage.Series; Item : Bars.Bar));
      Limits : Bounds := (others => <>));

   --  Full content identity, computed once when Admit or Slice fills the
   --  snapshot. Not part
   --  of the event-consumer clock or an identifier for the acquisition vintage.
   --  It covers the request, the whole calendar, the keys in slot order and
   --  every slot of every release, including releases a session has not
   --  reached. Key order, source order and ceilings that admit the same
   --  content do not change it. The encoding (`market-replay-v1`) is
   --  specified in `docs/replay.md`.
   --  @param Input Admitted snapshot.
   --  @return 64 lowercase hexadecimal digits of a SHA-256.
   --  @exception Not_Admitted Input has not been admitted.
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

   --  Visit one admitted observation, if present, without advancing a cursor.
   --  This is a snapshot-owner operation, not available through a release batch.
   --  @param Input Admitted immutable snapshot.
   --  @param Sequence One-based scheduled release index.
   --  @param Slot One-based canonical series index.
   --  @param Visit Synchronous callback; called exactly once for a present bar.
   --  @exception Not_Admitted Input is empty.
   --  @exception Constraint_Error Sequence or Slot is outside its range.
   procedure Visit_Observation
     (Input : Snapshot; Sequence, Slot : Positive;
      Visit : not null access procedure (Item : Bars.Bar));

   --  Copy a nonempty interval of releases into an independent snapshot.
   --  Copy the selected keys, schedule labels, modeled availability and
   --  present/absent slots unchanged. Restrict the calendar span and cutoff
   --  to the slice; compute the ordinary v1 digest only from that content.
   --  Work and storage are linear in the number of slots in the slice.
   --  @param Input Admitted source snapshot; no callbacks or I/O.
   --  @param First First source release, one-based and inclusive.
   --  @param Evaluation_First First evaluation release in source coordinates.
   --  @param Last Last source release, inclusive.
   --  @return Owned snapshot with local sequences starting at one.
   --  @exception Not_Admitted Input is empty.
   --  @exception Invalid_Request The indexes are unordered or outside Input.
   function Slice (Input : Snapshot; First, Evaluation_First, Last : Positive) return Snapshot;

   --  Phase of a release, from its session date and `Evaluation_Start`. It
   --  labels a release and changes nothing in it.
   type Phase is (
      --  Dated before `Evaluation_Start`: for building state.
      Warm_Up,
      --  Dated on or after `Evaluation_Start`.
      Evaluation);

   --  Inspect the phase of a scheduled release without advancing a cursor.
   --  @param Input Admitted immutable snapshot.
   --  @param Sequence One-based scheduled release index.
   --  @return Warm_Up if its date precedes the scope's evaluation start.
   --  @exception Not_Admitted Input is empty.
   --  @exception Constraint_Error Sequence is outside the scheduled range.
   function Scheduled_Phase (Input : Snapshot; Sequence : Positive) return Phase;
   --  Clock information of one release, or no release. The default has
   --  none.
   --  @field Occurred True for a release; False before the first
   --    `Advance`, after `Reset`, and in a batch that was never filled.
   --  @field Sequence Number of the release since `Initialize` or `Reset`,
   --    from 1; release `N` is the `N`-th scheduled session.
   --  @field Day Date of the scheduled session.
   --  @field Available_At The session's `Eligible_UTC`: the modeled instant
   --    at which its bars become available.
   --  @field Stage `Warm_Up` or `Evaluation`.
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

   --  Cursor over a snapshot, created by `Initialize`. It exposes releases
   --  in order and nothing ahead of the current one; it holds no bars of its
   --  own.
   type Session (<>) is limited private;
   --  The data of one release: its `Release` information and one slot per
   --  selected series, each with the key and the bar if present. A batch owns
   --  copies of its keys and bars: it does not change when the session
   --  advances into another batch object, and it can be copied and kept.
   --  `Advance` overwrites the batch it is given. A default batch has no
   --  release and no slots.
   type Batch is private;

   --  Borrow an immutable snapshot; it must outlive this session. Each session
   --  has its own cursor. Serialize access to each session and each batch;
   --  publish the fully admitted snapshot before sharing across tasks.
   --  @param Input Admitted snapshot.
   --  @return A session before its first release.
   --  @exception Not_Admitted Input has not been admitted.
   function Initialize (Input : not null access constant Snapshot) return Session;
   --  Moves the cursor back before the first release; the next `Advance`
   --  delivers release 1 again, with the same content. The snapshot and the
   --  consumer's own state are not changed.
   --  @param Run Session to reset.
   procedure Reset (Run : in out Session);
   --  Tells whether another release is scheduled. It reveals no bar or
   --  presence.
   --  @param Run Session to inspect.
   --  @return True when `Advance` would deliver a release.
   function Has_Next (Run : Session) return Boolean;
   --  The latest release delivered.
   --  @param Run Session to inspect.
   --  @return The release of the last `Advance`, which stays current after
   --    `End_Of_Replay`; no release before the first `Advance` or after
   --    `Reset`.
   function Current (Run : Session) return Release;
   --  Deliver the entire scheduled release (including empty releases), or
   --  raise End_Of_Replay without advancing the clock. No I/O during delivery.
   --  @param Run Session to advance.
   --  @param Result Batch that receives the release, replacing its previous
   --    content.
   --  @exception End_Of_Replay No release is left; nothing changes.
   procedure Advance (Run : in out Session; Result : out Batch);

   --  Clock information of a batch.
   --  @param Item Batch to inspect.
   --  @return Its release; none for a default batch.
   function Information (Item : Batch) return Release;
   --  Number of slots in a batch.
   --  @param Item Batch to inspect.
   --  @return The number of selected series, or 0 for a default batch.
   function Series_Count (Item : Batch) return Natural;
   --  One slot per requested key, in ASCII order of the seven wire fields.
   --  The slot index for a given key is stable throughout this snapshot.
   --  The fields are compared in the order provider, symbol, feed,
   --  adjustment, timeframe, currency and asof, as text
   --  (`Market.Bars.Image` for the enumerations).
   --  @param Item Batch to inspect.
   --  @param Slot Slot number, from 1 to `Series_Count (Item)`.
   --  @return The full series key of the slot.
   --  @exception Constraint_Error Slot is greater than `Series_Count`.
   function Key_At (Item : Batch; Slot : Positive) return Storage.Series;
   --  Tells whether a slot holds a bar in this release.
   --  @param Item Batch to inspect.
   --  @param Slot Slot number, from 1 to `Series_Count (Item)`.
   --  @return True when the series has a bar for this session.
   --  @exception Constraint_Error Slot is greater than `Series_Count`.
   function Available (Item : Batch; Slot : Positive) return Boolean;
   --  The logical event is the slot's key, the original bar (including its UTC
   --  label), and the batch's modeled release. No payload for an absent slot.
   --  @param Item Batch to inspect.
   --  @param Slot Slot number, from 1 to `Series_Count (Item)`.
   --  @return The bar as admitted; its label is the session's
   --    `Label_UTC`.
   --  @exception Absent_Observation The slot has no bar (`Available` is
   --    False).
   --  @exception Constraint_Error Slot is greater than `Series_Count`.
   function Observation (Item : Batch; Slot : Positive) return Bars.Bar;

private
   --  Encode validated Key for lexical comparison by the seven wire fields.
   --  @param Key Key that `Market.Storage.Validate` accepted, so no field contains NUL.
   --  @return Provider, symbol, feed, adjustment, timeframe, currency and asof as text, in
   --    that order, separated by NUL.
   function Sort_Key (Key : Storage.Series) return String;

   --  Index into `Snapshot_Data.Observations` by scheduled session and
   --  series slot; 0 where the series has no bar for that session.
   type Slot_Map is array (Positive range <>, Positive range <>) of Natural;

   --  Everything a snapshot admitted, immutable after `Admit`.
   --  @field Key_Count Number of series.
   --  @field Scheduled Number of scheduled sessions.
   --  @field Digest Hexadecimal SHA-256 content identity returned by
   --    `Digest`, computed once by `Admit` or `Slice` after every slot is
   --    captured.
   --  @field Keys Series in slot order (sorted, without duplicates).
   --  @field Request Scope the snapshot was admitted for.
   --  @field Calendar Calendar the sessions come from.
   --  @field First_Session Calendar index of the first scheduled session.
   --  @field Slots Where each session's bar of each series is stored.
   --  @field Observations The admitted bars, each stored once.
   type Snapshot_Data (Key_Count : Positive; Scheduled : Natural) is record
      Digest : String (1 .. 64);
      Keys : Series_List (1 .. Key_Count);
      Request : Scope;
      Calendar : Collection.Session_Calendar;
      First_Session : Positive;
      Slots : Slot_Map (1 .. Scheduled, 1 .. Key_Count) := (others => (others => 0));
      Observations : Fixtures.Bar_Vectors.Vector;
   end record;
   --  Owning pointer. `Admit` builds the data completely and attaches it
   --  last, freeing it on any failure; `Slice` fills it inside its extended
   --  return, whose result is finalized on any failure. A snapshot a caller
   --  can see holds either nothing or a fully admitted input.
   type Snapshot_Pointer is access Snapshot_Data;

   --  @field Data Admitted data, or null before admission.
   type Snapshot is limited new Ada.Finalization.Limited_Controlled with record
      Data : Snapshot_Pointer;
   end record;

   --  Frees the admitted data.
   --  @param Input Snapshot being finalized.
   overriding procedure Finalize (Input : in out Snapshot);

   --  A replay over a snapshot, which must outlive it.
   --  @field Input Replayed snapshot.
   --  @field Position Scheduled sessions released so far; 0 before the
   --    first `Advance`.
   type Session (Input : not null access constant Snapshot) is limited record
      Position : Natural := 0;
   end record;

   --  Index into `Batch.Observations` by series slot; 0 if missing.
   type Batch_Slots is array (1 .. Max_Series) of Natural;

   --  One release, holding copies of only that session's bars, so that a
   --  strategy cannot reach later data through it. `Advance` marks the
   --  batch empty before filling it and sets the release last, so a batch
   --  left by a failed `Advance` never looks like a valid release.
   --  @field Info The release, or no release.
   --  @field Keys Series in slot order.
   --  @field Count Number of valid slots.
   --  @field Slots Where each series' bar is stored, or 0.
   --  @field Observations Copies of this session's bars.
   type Batch is record
      Info : Release;
      Keys : Series_List (1 .. Max_Series);
      Count : Natural := 0;
      Slots : Batch_Slots := (others => 0);
      Observations : Fixtures.Bar_Vectors.Vector;
   end record;
end Market.Replay;