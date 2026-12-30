--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Vectors;
with Market.Storage;

package Market.Collection is
   --  Provider-independent planner for incremental collection of bars. From
   --  a store, a session calendar supplied by the caller, target series and
   --  one UTC instant, it counts which expected bars are stored and groups
   --  the missing ones into bounded collection windows. It reads the store
   --  only through `Market.Storage.Database`, writes nothing, and performs
   --  no network access; `Alpaca.Sync` and the collection terminal carry
   --  out its plans (see `docs/incremental-collection.md`).
   --
   --  The calendar is data, not knowledge. The caller supplies every
   --  session: its date, the exact UTC timestamp its bar carries (its
   --  label) and the instant from which that bar may be collected (its
   --  eligibility). The planner adds no sessions, holidays, trading hours,
   --  time zone rules or publication delays, never treats weekdays as
   --  sessions, and cannot detect a session the caller omitted. Coverage is
   --  therefore relative to the calendar and to the exact series key; it
   --  does not establish that a provider's or exchange's data is complete,
   --  final or correct.
   --
   --  For each target series over a requested date range:
   --
   --  - A session in the range is expected when its eligibility is not
   --    later than the plan's `Now_UTC`, and deferred otherwise.
   --  - An expected session exists when the store holds a bar of the series
   --    whose timestamp equals its label exactly, and is missing otherwise.
   --    Stored bars at other timestamps count for nothing.
   --  - A window is a run of missing sessions that are consecutive in the
   --    calendar, so a date the calendar omits does not split it. An
   --    existing session ends a run; the `Sessions_Per_Window` bound and
   --    `Days_Per_Window` split long runs.
   --
   --  Reads follow the callback and tasking rules of `Market.Storage`.
   --  `Build` queries each series separately, and nothing makes those
   --  queries one database snapshot. Exceptions raised by the store or by a
   --  `Checkpoint` procedure propagate to the caller, except that `Build`
   --  reports `Market.Bars.Invalid_Bar` from any source as `Invalid_Input`.

   --  Errors of this package, distinct from the store's exceptions such as
   --  `Market.Storage.Invalid_Input`:
   --
   --  - `Invalid_Input`: an argument fails a check listed for the operation
   --    that received it.
   --  - `Limit_Exceeded`: a storage query would visit more than
   --    `Max_Query_Rows` bars, or `Build` would plan more than
   --    `Window_Limit` windows. The operation returns nothing.
   Invalid_Input, Limit_Exceeded : exception;

   --  Most sessions in one calendar, and the largest `Sessions_Per_Window`
   --  bound.
   Max_Sessions : constant := 4_096;
   --  Largest `Series_Limit` bound: the most target series in one plan.
   Max_Series   : constant := 100;
   --  Largest `Window_Limit` bound: the most windows in one plan.
   Max_Windows  : constant := 1_000;
   --  Most bars that one storage query of `Build` or `Count_Missing` may
   --  visit, including bars at timestamps that are no session's label.
   --  Another bar raises `Limit_Exceeded`.
   Max_Query_Rows : constant := 16_384;

   --  Calendar date, `YYYY-MM-DD`. The subtype fixes only the length; each
   --  operation states whether it checks the value.
   subtype Date is String (1 .. 10);
   --  UTC instant in canonical form, `YYYY-MM-DDTHH:MM:SSZ`. The subtype
   --  fixes only the length; each operation states whether it checks the
   --  value.
   subtype Timestamp is String (1 .. 20);
   --  One session of a caller-supplied calendar.
   --  @field Day Session date. It must also be the UTC date of `Label_UTC`.
   --  @field Label_UTC Exact timestamp that the session's bar carries in
   --    the store, for example `2024-07-05T04:00:00Z` for a daily bar
   --    labeled at midnight New York daylight time.
   --  @field Eligible_UTC Instant from which the planner expects the bar,
   --    strictly later than `Label_UTC`. The caller chooses it, for example
   --    the session's close plus a publication delay; the planner adds
   --    nothing to it.
   type Session is record
      Day : Date;
      Label_UTC, Eligible_UTC : Timestamp;
   end record;
   --  Sessions in calendar order, as `Create_Calendar` takes them.
   package Session_Lists is new Ada.Containers.Vectors (Positive, Session);

   --  Checked list of caller-supplied sessions with an identity, a time
   --  zone name and a declared date span. Obtain one from `Create_Calendar`
   --  or from `Market.Collection.Calendars`, which decodes calendar files.
   --  Sessions are numbered from 1 in date order, and windows refer to them
   --  by number. No operation of this package changes a calendar. A
   --  default-initialized object has no identity and no sessions; `Build`,
   --  `Includes` and `Count_Missing` reject it.
   type Session_Calendar is private;
   --  Checks caller-supplied sessions and returns them as a calendar.
   --  v1 labels use the session's date in UTC. The timezone is schedule
   --  metadata, not an offset rule. No dates are inferred from it.
   --  The checks are structural only: nothing compares the sessions with an
   --  exchange schedule, so a calendar that omits or adds a session is
   --  accepted, and the declared span is the caller's assertion. An empty
   --  session list is valid, for example for a span without sessions.
   --  @param Identity Calendar identifier: 1 to 64 ASCII letters, digits or
   --    `/ _ - . +` characters. A versioned name distinguishes revisions.
   --  @param Timezone Name of the schedule's time zone under the same
   --    character rules, for example `America/New_York`. It is recorded,
   --    not used.
   --  @param From_Date First date of the declared span: a valid date.
   --  @param Through_Date Last date of the span, inclusive: a valid date
   --    not earlier than From_Date.
   --  @param Sessions Sessions with strictly increasing dates and strictly
   --    increasing eligibility instants. Each date lies in the span, both
   --    timestamps are canonical, and the label falls on the session's
   --    date.
   --  @param Session_Limit Most sessions accepted; at most `Max_Sessions`.
   --  @return The calendar, with an empty `Exact_Byte_Digest`.
   --  @exception Invalid_Input A check fails.
   function Create_Calendar
     (Identity, Timezone : String; From_Date, Through_Date : Date;
      Sessions : Session_Lists.Vector; Session_Limit : Positive) return Session_Calendar;
   --  Identifier of a calendar.
   --  @param Calendar Calendar to inspect.
   --  @return The identifier; empty for a default-initialized calendar.
   function Identity (Calendar : Session_Calendar) return String;
   --  Time zone name recorded with a calendar; metadata only.
   --  @param Calendar Calendar to inspect.
   --  @return The name; empty for a default-initialized calendar.
   function Timezone (Calendar : Session_Calendar) return String;
   --  First date of the declared span of a calendar.
   --  @param Calendar Calendar to inspect.
   --  @return The date; blank for a default-initialized calendar.
   function First_Date (Calendar : Session_Calendar) return Date;
   --  Last date, inclusive, of the declared span of a calendar.
   --  @param Calendar Calendar to inspect.
   --  @return The date; blank for a default-initialized calendar.
   function Last_Date (Calendar : Session_Calendar) return Date;
   --  Number of sessions in a calendar.
   --  @param Calendar Calendar to inspect.
   --  @return The number of sessions, possibly 0.
   function Session_Count (Calendar : Session_Calendar) return Natural;
   --  Session by its number in date order.
   --  @param Calendar Calendar to inspect.
   --  @param Index Session number, from 1 to `Session_Count`.
   --  @return The session.
   --  @exception Constraint_Error Index is greater than `Session_Count`.
   function Session_At (Calendar : Session_Calendar; Index : Positive) return Session;
   --  Digest of admitted decoder bytes; empty for a programmatically created calendar.
   --  @param Calendar Calendar to inspect.
   --  @return 64 lowercase hexadecimal digits of the SHA-256 of the bytes
   --    that `Market.Collection.Calendars` decoded, or an empty string.
   function Exact_Byte_Digest (Calendar : Session_Calendar) return String;

   --  Target series of a plan. Two keys are equal only when all seven
   --  `Market.Storage.Series` components are equal.
   package Series_Lists is new Ada.Containers.Vectors
     (Positive, Storage.Series, Storage."=");
   --  Limits that the caller sets for one plan; `Build` checks each
   --  against its maximum.
   --  @field Series_Limit Most target series; at most `Max_Series`.
   --  @field Window_Limit Most windows in the whole plan, across all
   --    series; at most `Max_Windows`.
   --  @field Sessions_Per_Window Most sessions in one window; at most
   --    `Max_Sessions`. Longer runs of missing sessions are split.
   type Bounds is record
      Series_Limit, Window_Limit, Sessions_Per_Window : Positive;
   end record;
   --  Missing sessions of one series to collect together: the sessions
   --  numbered `First` through `Last` in the calendar given to `Build`.
   --  Inclusive indices into the supplied calendar. Each of them was
   --  expected and missing when the plan was built. A window has a meaning
   --  only with that calendar: the operations that take a window check
   --  only that its numbers are in range.
   --  @field Key Series to collect.
   --  @field First Number of the window's first session.
   --  @field Last Number of its last session; not less than `First`.
   type Window is record
      Key : Storage.Series;
      First, Last : Positive;
   end record;
   --  Windows of a plan.
   package Window_Lists is new Ada.Containers.Vectors (Positive, Window);

   --  Session counts of one series, or of a whole plan. `Expected` is
   --  `Existing` plus `Missing`. The default is all zeros.
   --  @field Expected Sessions in the requested range whose eligibility is
   --    not later than `Now_UTC`.
   --  @field Existing Expected sessions with a stored bar at their label.
   --  @field Missing Expected sessions without one.
   --  @field Deferred Sessions in the range that are not yet eligible,
   --    counted even when their bar is already stored.
   type Coverage is record
      Expected, Existing, Missing, Deferred : Natural := 0;
   end record;
   --  Coverage of one target series.
   type Series_Coverage is record
      --  The series.
      Key : Storage.Series;
      --  Its session counts.
      Counts : Coverage;
      --  Number of windows planned for it.
      Windows : Natural := 0;
   end record;
   --  Per-series coverage of a plan.
   package Coverage_Lists is new Ada.Containers.Vectors (Positive, Series_Coverage);
   --  Result of `Build`.
   type Plan is record
      --  Sum of the counts of all target series.
      Totals : Coverage;
      --  One entry per target series, in the order of the windows.
      By_Series : Coverage_Lists.Vector;
      --  Every window, sorted by series and then by session.
      Windows : Window_Lists.Vector;
   end record;

   --  Counts the expected, existing, missing and deferred sessions of each
   --  target series in the dates From_Date through Through_Date, and plans
   --  windows for the missing ones (see the package description).
   --
   --  One injected UTC snapshot for the whole plan. Expected counts eligible
   --  observations only; Deferred is counted separately, even if stored.
   --  `Now_UTC` is that snapshot; the clock is never read.
   --
   --  For each series, `Build` makes one query for the bars between the
   --  labels of the first and last expected sessions, and none when no
   --  session is expected. Windows sort by symbol, then the remaining key
   --  fields, then session. Provider, feed and adjustment sort in the
   --  declaration order of their `Market.Bars` types, the text fields by
   --  character; the order of Targets does not matter.
   --
   --  Checkpoint, if supplied, may cancel bounded work by raising; it must
   --  not access DB (it can run inside a Query callback). It runs before
   --  each query and once for each bar that a query visits.
   --  @param DB Store to read. If it also implements
   --    `Market.Storage.Bounded_Reader`, the bounded `Query` is used, with
   --    a limit of `Max_Query_Rows` + 1.
   --  @param Calendar Calendar created by `Create_Calendar` or decoded,
   --    whose span contains From_Date through Through_Date.
   --  @param Targets 1 to `Series_Limit` distinct series with valid
   --    symbols. Their other components are not checked here; the store
   --    checks a key when it is queried.
   --  @param From_Date First date of the range: a valid date.
   --  @param Through_Date Last date of the range, inclusive: a valid date
   --    not earlier than From_Date.
   --  @param Now_UTC Instant that decides eligibility: a canonical UTC
   --    timestamp.
   --  @param Limits Limits of the plan.
   --  @param Checkpoint Optional procedure for cancellation, or null.
   --  @param Days_Per_Window Most calendar days that one window may span,
   --    counting the dates of both its first and its last session. The
   --    default sets no limit; the collection terminal passes 366.
   --  @return The plan.
   --  @exception Invalid_Input A date, Now_UTC, Calendar, Targets or a
   --    limit fails its check.
   --  @exception Limit_Exceeded A query would visit more than
   --    `Max_Query_Rows` bars, or the plan would need more than
   --    `Window_Limit` windows.
   function Build
     (DB : Storage.Database'Class; Calendar : Session_Calendar; Targets : Series_Lists.Vector;
      From_Date, Through_Date : Date; Now_UTC : Timestamp; Limits : Bounds;
      Checkpoint : access procedure := null; Days_Per_Window : Positive := Positive'Last) return Plan;

   --  Tells whether a timestamp is the label of one of a window's sessions,
   --  for example to check that a collected bar was requested. The window's
   --  key and the sessions' eligibility are ignored.
   --  @param Calendar Calendar the window was planned with.
   --  @param Item Window whose session numbers are searched.
   --  @param Label_UTC Timestamp to look up. It is compared as exact text
   --    and not checked.
   --  @return True when a session from `Item.First` through `Item.Last` has
   --    exactly this label.
   --  @exception Invalid_Input `Item.First` is greater than `Item.Last`, or
   --    `Item.Last` is greater than the number of sessions.
   function Includes
     (Calendar : Session_Calendar; Item : Window; Label_UTC : Timestamp) return Boolean;
   --  Like the other `Includes`, and also requires that the session be
   --  eligible at Now_UTC.
   --  @param Calendar Calendar the window was planned with.
   --  @param Item Window whose session numbers are searched.
   --  @param Label_UTC Timestamp to look up, compared as exact text.
   --  @param Now_UTC Instant to test eligibility at. It is compared as text
   --    and not checked.
   --  @return True when a session from `Item.First` through `Item.Last` has
   --    exactly this label and an eligibility instant not later than
   --    Now_UTC.
   --  @exception Invalid_Input `Item.First` is greater than `Item.Last`, or
   --    `Item.Last` is greater than the number of sessions.
   function Includes
     (Calendar : Session_Calendar; Item : Window; Label_UTC, Now_UTC : Timestamp) return Boolean;
   --  Counts the sessions of a window that have no bar of `Item.Key` stored
   --  at their label, with one query of the store, for example to recheck a
   --  window after collection. Every session of the window counts,
   --  regardless of eligibility. The store checks the key; SQLite raises
   --  `Market.Storage.Invalid_Input` for an invalid one. Checkpoint behaves
   --  as in `Build`.
   --  @param DB Store to read, bounded as in `Build`.
   --  @param Calendar Calendar the window was planned with.
   --  @param Item Window to count.
   --  @param Checkpoint Optional procedure for cancellation, or null.
   --  @return Number of sessions without a bar, from 0 to the number of
   --    sessions in the window.
   --  @exception Invalid_Input `Item.First` is greater than `Item.Last`, or
   --    `Item.Last` is greater than the number of sessions.
   --  @exception Limit_Exceeded The query would visit more than
   --    `Max_Query_Rows` bars.
   function Count_Missing
     (DB : Storage.Database'Class; Calendar : Session_Calendar; Item : Window;
      Checkpoint : access procedure := null) return Natural;

private
   --  Built by `Create_Calendar`, which checks every field; a default object
   --  has an empty ID, which the operations reject.
   --  @field ID Calendar identity.
   --  @field Zone Time zone name.
   --  @field First First date of the declared span.
   --  @field Last Last date of the declared span.
   --  @field Sessions Sessions in strictly increasing date and eligibility
   --    order.
   --  @field Byte_Digest SHA-256 of the decoded file, set only by the
   --    decoders `Market.Collection.Calendars` and
   --    `Market.Collection.Intraday.Calendars`; blank otherwise.
   type Session_Calendar is record
      ID, Zone : Storage.Text;
      First, Last : Date := (others => ' ');
      Sessions : Session_Lists.Vector;
      Byte_Digest : String (1 .. 64) := (others => ' ');
   end record;
   --  Enforces a calendar or planner invariant.
   --  @param Test Required condition.
   --  @exception Invalid_Input Test is false.
   procedure Check (Test : Boolean);
   --  Total order used by both planners.
   --  @param Left First key.
   --  @param Right Second key.
   --  @return Whether Left sorts before Right, symbol first.
   function Earlier (Left, Right : Storage.Series) return Boolean;
   --  Deterministic ordering of complete keys.
   package Sorting is new Series_Lists.Generic_Sorting (Earlier);
end Market.Collection;
