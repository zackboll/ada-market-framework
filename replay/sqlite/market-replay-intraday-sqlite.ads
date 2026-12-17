--  SPDX-License-Identifier: Apache-2.0

package Market.Replay.Intraday.SQLite is
   --  Offline v1 SQLite capture. One read-only transaction spans every
   --  selected interval, series and page; no database survives the call.

   --  Serialize access to Target. Publish only after closing the connection;
   --  on failure an empty target stays reusable. No retries or writes.
   --  As in Admit, read each interval separately in inclusive UTC seconds,
   --  clipped to Request.First .. Request.Last and ending before the close.
   --  @param Target Empty snapshot to admit once.
   --  @param Path Existing database under Market.Storage.SQLite private file policy.
   --  @param Request Inclusive minute labels, lag, cutoff and missing policy.
   --  @param Calendar Validated v2 schedule.
   --  @param Keys Nonempty distinct 1Min series.
   --  @param Limits Admission and query ceilings as for Admit.
   --  @exception Already_Admitted Target already filled.
   --  @exception Invalid_Request Invalid request, keys, schedule or cutoff.
   --  @exception Limit_Exceeded A ceiling would be exceeded.
   --  @exception Invalid_Observation Stored row off the minute grid or wrong identity.
   --  @exception Incomplete_Coverage Required slot missing.
   --  @exception Unsafe_Path Storage file policy violation.
   --  @exception Busy Storage lock timeout.
   --  @exception Invalid_Database Bad storage schema or invalid stored row.
   --  @exception Database_Failure Missing file or SQLite failure.
   procedure Capture
     (Target : in out Snapshot; Path : String; Request : Scope;
      Calendar : Collection.Intraday.Schedule; Keys : Series_List;
      Limits : Bounds := (others => <>));
end Market.Replay.Intraday.SQLite;
