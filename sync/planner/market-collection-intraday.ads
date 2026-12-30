--  SPDX-License-Identifier: Apache-2.0

package Market.Collection.Intraday is
   --  Offline one-minute coverage. Calendars and plans own their values;
   --  serialize mutations and database access. No cross-query snapshot is
   --  implied. Times are canonical UTC, 1901..2399. Eligibility models
   --  completion plus delay, not publication or corrections.

   --  Maximum authorized intervals in the whole calendar.
   Max_Intervals : constant := 16_384;
   --  Maximum scheduled labels across all targets, including deferred ones.
   Max_Minutes : constant := 10_000_000;
   --  Maximum retained gaps (each becomes one request).
   Max_Gaps : constant := 10_000;
   --  Maximum inclusive labels in one window.
   Max_Length : constant := 1_440;
   --  Whole seconds after completion, zero through seven days.
   subtype Delay_Seconds is Natural range 0 .. 604_800;

   --  Explicit continuous authorization, no timezone inference.
   type Interval is record
      --  Exchange session date, not necessarily the UTC close date.
      Day : Date;
      --  Inclusive first whole minute.
      Open_UTC : Timestamp;
      --  Exclusive whole-minute boundary.
      Close_UTC : Timestamp;
   end record;
   --  Chronological intervals, grouped by increasing session date.
   package Interval_Lists is new Ada.Containers.Vectors (Positive, Interval);

   --  Validated schedule; default is invalid until constructed or decoded.
   type Schedule is private;
   --  Copies intervals; each opens on Day and lasts at most 24 hours.
   --  @param Identity Operator ID, same alphabet as daily calendars.
   --  @param Timezone Exchange timezone metadata, same alphabet as Identity.
   --  @param From_Date First covered exchange date, inclusive.
   --  @param Through_Date Last covered exchange date, inclusive.
   --  @param Intervals Ordered disjoint spans; empty for closed coverage.
   --  @return Validated schedule without input digest.
   --  @exception Invalid_Input Invalid metadata, range, alignment, order,
   --  overlap, or more than Max_Sessions dates or Max_Intervals spans.
   function Create (Identity, Timezone : String; From_Date, Through_Date : Date;
                    Intervals : Interval_Lists.Vector) return Schedule;
   --  Reads the calendar name.
   --  @param Calendar Valid schedule.
   --  @return Operator identifier.
   function Identity (Calendar : Schedule) return String;
   --  Reads the zone without applying timezone rules.
   --  @param Calendar Valid schedule.
   --  @return Exchange zone metadata.
   function Timezone (Calendar : Schedule) return String;
   --  Identifies the original serialized input, not a re-encoding.
   --  @param Calendar Valid schedule.
   --  @return Lowercase SHA-256 of decoded bytes, empty for Create.
   function Exact_Byte_Digest (Calendar : Schedule) return String;
   --  Tests containment of an exchange-date range.
   --  @param Calendar Schedule to check.
   --  @param From_Date Inclusive first session date.
   --  @param Through_Date Inclusive last session date.
   --  @return False for malformed, impossible, reversed or uncovered dates;
   --  otherwise True, even if no intervals are scheduled in the range.
   function Covers (Calendar : Schedule; From_Date, Through_Date : Date) return Boolean;

   --  Read Calendar's inclusive lower coverage date, including closed days.
   --  @param Calendar Validated schedule.
   --  @return First exchange date of a validated Calendar.
   function First_Date (Calendar : Schedule) return Date;
   --  Read Calendar's inclusive upper coverage date, including closed days.
   --  @param Calendar Validated schedule.
   --  @return Last exchange date of a validated Calendar.
   function Last_Date (Calendar : Schedule) return Date;
   --  Count all authorized spans in Calendar.
   --  @param Calendar Schedule to inspect.
   --  @return Zero for a closed or default schedule.
   function Interval_Count (Calendar : Schedule) return Natural;
   --  Copy one span from Calendar without expanding its minutes.
   --  @param Calendar Validated schedule.
   --  @param Index One-based chronological ordinal across all sessions.
   --  @return Original half-open UTC interval and session date.
   --  @exception Constraint_Error Index exceeds Interval_Count.
   function Interval_At (Calendar : Schedule; Index : Positive) return Interval;
   --  Compute modeled availability without testing calendar membership.
   --  @param Label Canonical whole-minute UTC start.
   --  @param Lag Whole seconds after completion.
   --  @return Label plus 60 seconds plus Lag, in UTC.
   --  @exception Invalid_Input Bad Label or result outside 1901..2399.
   function Release_At (Label : Timestamp; Lag : Delay_Seconds) return Timestamp;

   --  Admission ceilings. Values above the hard limits are invalid.
   type Bounds is record
      --  Distinct series, at most Max_Series.
      Series_Limit : Positive := Max_Series;
      --  Scheduled labels, at most Max_Minutes.
      Minute_Limit : Positive := Max_Minutes;
      --  Output windows, at most Max_Gaps.
      Window_Limit : Positive := Max_Gaps;
      --  Labels per request, at most Max_Length.
      Minutes_Per_Window : Positive := Max_Length;
      --  Rows per storage call, at most Max_Query_Rows.
      Query_Rows : Positive := Max_Query_Rows;
   end record;
   --  One contiguous run inside one interval, inclusive UTC endpoints.
   type Gap is record
      --  Complete series identity.
      Key : Storage.Series;
      --  Earliest missing label.
      First : Timestamp;
      --  Latest missing label.
      Last : Timestamp;
      --  Earliest permitted acquisition of the entire window.
      Eligible_At : Timestamp;
      --  Number of minute labels including both endpoints.
      Minutes : Positive;
   end record;
   --  Ordered by symbol, remaining key fields and first minute.
   package Gap_Lists is new Ada.Containers.Vectors (Positive, Gap);
   --  Coverage.Expected counts eligible labels; add Deferred for scheduled.
   type Minute_Plan is record
      --  Aggregate counts, initially zero.
      Totals : Coverage;
      --  Counts and window totals per ordered key.
      By_Series : Coverage_Lists.Vector;
      --  Only missing eligible minutes, each exactly once.
      Windows : Gap_Lists.Vector;
      --  Number of bounded timestamp scans.
      Queries : Natural := 0;
      --  Rows delivered by those scans, including off-grid rows.
      Rows : Natural := 0;
   end record;
   --  Streams one interval at a time with constant scan workspace. DB and
   --  callback errors propagate. No partial plan is returned.
   --  @param DB Open timestamp reader, borrowed synchronously.
   --  @param Calendar Validated schedule.
   --  @param Targets Nonempty distinct valid 1Min keys.
   --  @param From_Date First included session date.
   --  @param Through_Date Last included session date.
   --  @param Now_UTC One fixed eligibility snapshot.
   --  @param Lag Seconds after each minute completes before it is eligible.
   --  @param Limits Resource ceilings.
   --  @param Checkpoint Optional synchronous cancellation check; do not reenter DB.
   --  @return Owned ordered windows, counts and scan statistics.
   --  @exception Invalid_Input Bad calendar, time arithmetic, keys or limits.
   --  @exception Limit_Exceeded Scheduled minutes or windows exceed admission.
   function Build
     (DB : Storage.Timestamp_Reader'Class; Calendar : Schedule; Targets : Series_Lists.Vector;
      From_Date, Through_Date : Date; Now_UTC : Timestamp; Lag : Delay_Seconds; Limits : Bounds;
      Checkpoint : access procedure := null) return Minute_Plan;
   --  Recounts stored whole minutes in a gap returned by Build. Reader and
   --  checkpoint exceptions propagate; the caller must serialize access.
   --  @param DB Open timestamp reader.
   --  @param Item Unmodified planned window.
   --  @param Query_Rows Row ceiling per scan.
   --  @param Checkpoint Optional synchronous non-reentrant cancellation check.
   --  @return Number still absent.
   --  @exception Invalid_Input Invalid query ceiling or malformed endpoints.
   function Count_Missing
     (DB : Storage.Timestamp_Reader'Class; Item : Gap; Query_Rows : Positive;
      Checkpoint : access procedure := null) return Natural;
private
   --  Metadata uses the same validator as v1, with no daily sessions.
   type Schedule is record
      --  Identity and coverage only.
      Header : Session_Calendar;
      --  All authorized intervals in UTC order.
      Spans : Interval_Lists.Vector;
   end record;
end Market.Collection.Intraday;
