--  SPDX-License-Identifier: Apache-2.0

with Market.Storage.SQLite;

package body Market.Replay.Intraday.SQLite is
   procedure Capture
     (Target : in out Snapshot; Path : String; Request : Scope;
      Calendar : Collection.Intraday.Schedule; Keys : Series_List;
      Limits : Bounds := (others => <>))
   is
      Candidate : Snapshot;

      procedure Read_Series (Reader : Storage.Bounded_Reader'Class) is
         procedure Read
           (Key : Storage.Series; First, Last : Collection.Timestamp; Limit : Positive;
            Visit : not null access procedure (Actual : Storage.Series; Item : Bars.Bar))
         is
            procedure Row (Item : Bars.Bar) is
            begin
               --  Query binds all seven identity fields by exact equality.
               Visit (Key, Item);
            end Row;
         begin
            Storage.Query (Reader, Key, First, Last, Limit, Row'Access);
         end Read;
      begin
         Admit (Candidate, Request, Calendar, Keys, Read'Access, Limits);
      end Read_Series;
   begin
      if Target.Data /= null then
         raise Already_Admitted;
      end if;
      Storage.SQLite.With_Read_Snapshot (Path, Read_Series'Access);
      Target.Data := Candidate.Data;
      Candidate.Data := null;
   end Capture;
end Market.Replay.Intraday.SQLite;
