--  SPDX-License-Identifier: Apache-2.0

package Market.Replay.SQLite is
   --  SQLite source for `Market.Replay`: fills a snapshot from a schema v1
   --  database of `Market.Storage.SQLite` (`market_replay_sqlite.gpr`). It
   --  only reads: the database is never written, and nothing refers to it
   --  once `Capture` returns. The admission rules are those of
   --  `Market.Replay.Admit`; the storage rules, including the private file
   --  policy, are those of `Market.Storage.SQLite`. The guide is the "SQLite
   --  capture" section of `docs/replay.md`.

   --  Capture through one read-only SQLite v1 snapshot. Releases the
   --  transaction and connection before publishing Target. No DB retained.
   --  Checks that Target is empty, then opens Path with
   --  `Market.Storage.SQLite.With_Read_Snapshot` and calls `Admit` with a
   --  reader that runs one bounded `Query` per key, all in the same read
   --  transaction, so every series comes from one committed state. Target
   --  is filled only after admission succeeds and the connection is
   --  closed; any other failure leaves it empty.
   --  @param Target Empty snapshot to fill.
   --  @param Path Existing SQLite v1 database file, under the private file
   --  policy.
   --  @param Request Replay dates, cutoff and missing-bar policy.
   --  @param Calendar Session calendar whose sessions are the scheduled
   --  releases, for example from `Market.Collection.Calendars`.
   --  @param Keys One or more distinct daily series to replay.
   --  @param Limits Ceilings; by default the `Market.Replay` maxima.
   --  @exception Already_Admitted Target is already filled; the database is
   --  not opened.
   --  @exception Invalid_Request The request, calendar or keys are invalid,
   --  as for `Admit` (including `Market.Storage.Invalid_Input` from a
   --  read).
   --  @exception Limit_Exceeded A limit is exceeded, as for `Admit`.
   --  @exception Invalid_Observation A stored bar does not fit the schedule.
   --  @exception Incomplete_Coverage A bar is missing under
   --  `Require_Complete`.
   --  @exception Unsafe_Path (`Market.Storage.Unsafe_Path`) Path breaks the
   --  private file policy.
   --  @exception Invalid_Database (`Market.Storage.Invalid_Database`) The
   --  file is not a valid v1 database or holds an invalid bar.
   --  @exception Database_Failure (`Market.Storage.Database_Failure`) The
   --  file is missing or SQLite fails.
   --  @exception Busy (`Market.Storage.Busy`) A lock was not acquired in
   --  time; the capture is not retried.
   procedure Capture
     (Target : in out Snapshot; Path : String; Request : Scope;
      Calendar : Collection.Session_Calendar; Keys : Series_List;
      Limits : Bounds := (others => <>));
end Market.Replay.SQLite;