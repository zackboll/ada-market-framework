--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Directories;
with Ada.Exceptions;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Text_IO;
with Sparrow.Sqlite; use Sparrow.Sqlite;

procedure Test_SQLite_Dependency is
   Path : constant String := Ada.Command_Line.Argument (1);
   DB, Reader : Database;
   Settings : constant Options := (Create, 100, False, True);
   RO : constant Options := (Settings with delta Mode => Read_Only);
   Payload : constant String := "manifest" & ASCII.NUL & ASCII.LF;
   Values : constant array (Positive range <>) of Long_Long_Integer :=
     [Long_Long_Integer'First, -999_999_999_999_999_999, -2_147_483_649,
      0, 1, 12_345_678_912, 12_550_000_000, 9_007_199_254_740_993,
      999_999_999_999_999_999, Long_Long_Integer'Last];
   Invalid_SQL : constant array (Positive range <>) of String (1 .. 29) :=
     ["INSERT INTO child VALUES(2)  ", "INSERT INTO child VALUES(1.5)"];

   function Scalar (SQL : String) return Long_Long_Integer is
      Q : Statement;
   begin
      Prepare (DB, Q, SQL);
      if not Next_Row (Q) then
         raise Program_Error with "missing dependency probe result";
      end if;
      return Integer_Value (Q, 1);
   end Scalar;
begin
   begin
      Open (Reader, Path, RO);
      raise Program_Error with "read-only opened a missing database";
   exception
      when Database_Error => pragma Assert (not Ada.Directories.Exists (Path) and not Is_Open (Reader));
   end;
   Open (DB, Path, Settings);
   pragma Assert (Scalar ("PRAGMA foreign_keys") = 1 and then Scalar ("PRAGMA busy_timeout") = 100);
   Run_Script (DB, "CREATE TABLE parent(v INTEGER PRIMARY KEY, b BLOB NOT NULL) STRICT;" &
                   "CREATE TABLE child(v INTEGER REFERENCES parent(v)) STRICT;");
   Begin_Transaction (DB);
   declare
      Insert_Row : Statement;
   begin
      Prepare (DB, Insert_Row, "INSERT INTO parent VALUES(?1,?2)");
      for Value of Values loop
         Bind (Insert_Row, 1, Value);
         Bind_Blob (Insert_Row, 2, Payload);
         Run (Insert_Row);
      end loop;
   end;
   Commit (DB);
   Open (Reader, Path, RO);
   declare
      Query : Statement;
   begin
      Prepare (Reader, Query, "SELECT v,b,typeof(v) FROM parent ORDER BY v");
      for Value of Values loop
         pragma Assert (Next_Row (Query));
         pragma Assert (Integer_Value (Query, 1) = Value and then Bytes (Query, 2) = Payload and then
                        String (Text (Query, 3)) = "integer");
      end loop;
      pragma Assert (not Next_Row (Query));
   end;
   begin
      Run_Script (Reader, "DELETE FROM parent");
      raise Program_Error with "read-only permitted a write";
   exception
      when Database_Error => null;
   end;
   Close (Reader);
   Begin_Transaction (DB);
   Run_Script (DB, "INSERT INTO child VALUES(1)");
   Rollback (DB);
   pragma Assert (Scalar ("SELECT count(*) FROM child") = 0);
   for SQL of Invalid_SQL loop
      begin
         Run_Script (DB, SQL);
         raise Program_Error with "foreign key or STRICT violation accepted";
      exception
         when Constraint_Violation => null;
      end;
   end loop;

   declare
      Other : Database;
      Started : Time;
   begin
      Open (Other, Path, (Settings with delta Mode => Read_Write));
      Begin_Transaction (DB);
      Started := Clock;
      begin
         Begin_Transaction (Other);
         raise Program_Error with "competing writer was not blocked";
      exception
         when E : Database_Error =>
            pragma Assert (Ada.Exceptions.Exception_Message (E) = "script: database is locked");
            pragma Assert (Clock - Started >= Milliseconds (75) and then Clock - Started <= Seconds (3));
      end;
      Rollback (DB);
      Begin_Transaction (Other);
      Commit (Other);
   end;
   --  Raise with a live statement and uncommitted write. A new writer must
   --  be able to take the lock and must not see the uncommitted row.
   declare
      Stop : exception;
   begin
      declare
         Owner : Database;
         Q : Statement;
      begin
         Open (Owner, Path, (Settings with delta Mode => Read_Write));
         Begin_Transaction (Owner);
         Run_Script (Owner, "INSERT INTO child VALUES(1)");
         Prepare (Owner, Q, "SELECT v FROM parent");
         pragma Assert (Next_Row (Q));
         raise Stop;
      end;
   exception
      when Stop => null;
   end;
   Begin_Transaction (DB);
   pragma Assert (Scalar ("SELECT count(*) FROM child") = 0);
   Commit (DB);
   Close (DB);
   Close (DB);
   Ada.Text_IO.Put_Line ("Sparrow SQLite dependency qualification passed");
end Test_SQLite_Dependency;