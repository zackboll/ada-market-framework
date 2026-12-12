--  SPDX-License-Identifier: Apache-2.0

package Market.Replay.SQLite is
   --  Capture through one read-only SQLite v1 snapshot. Releases the
   --  transaction and connection before publishing Target. No DB retained.
   procedure Capture
     (Target : in out Snapshot; Path : String; Request : Scope;
      Calendar : Collection.Session_Calendar; Keys : Series_List;
      Limits : Bounds := (others => <>));
end Market.Replay.SQLite;