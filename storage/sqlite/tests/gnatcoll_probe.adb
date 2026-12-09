--  SPDX-License-Identifier: Apache-2.0
--  Standalone dependency evaluation; not linked to the storage library.

with Ada.Directories;
with Ada.Text_IO;
with GNATCOLL.SQL.Exec; use GNATCOLL.SQL.Exec;
with GNATCOLL.SQL.SQLite;
with GNATCOLL.SQL.SQLite.Gnade;
with Interfaces.C;

procedure Gnatcoll_Probe is
   package G renames GNATCOLL.SQL.SQLite.Gnade;
   use type G.Result_Codes;
   Path : constant String := "gnatcoll-probe.sqlite";
   V : constant Long_Long_Integer := 999_999_999_999_999_999;
   Desc : Database_Description;
   DB : Database_Connection;
   Low : G.Database;
   Stmt : G.Statement;
   Status : G.Result_Codes;
begin
   pragma Assert (not Ada.Directories.Exists (Path));
   G.Open (Low, Path, G.Open_Readonly, Status);
   pragma Assert (Status = G.Sqlite_Cantopen and then not Ada.Directories.Exists (Path));
   Desc := GNATCOLL.SQL.SQLite.Setup (Path);
   DB := Desc.Build_Connection;
   DB.Execute ("CREATE TABLE sample(v INTEGER NOT NULL) STRICT");
   pragma Assert (DB.Success);
   DB.Commit;
   declare
      Insert_Row : constant Prepared_Statement := Prepare ("INSERT INTO sample VALUES(?1)", On_Server => True);
      Q : Forward_Cursor;
   begin
      DB.Execute (Insert_Row, (1 => As_Bigint (V)));
      pragma Assert (DB.Success);
      DB.Commit;
      Q.Fetch (DB, "SELECT v FROM sample");
      pragma Assert (Q.Has_Row and then Q.Bigint_Value (0) = V);
   end;
   Free (DB);
   Free (Desc);
   G.Open (Low, Path, G.Open_Readonly, Status);
   pragma Assert (Status = G.Sqlite_OK);
   G.Prepare (Low, "SELECT ?1 IS NULL, v, typeof(?2) FROM sample", Stmt, Status);
   pragma Assert (Status = G.Sqlite_OK);
   --  sqlite3_bind_int64 would return SQLITE_RANGE for this slot; the
   --  wrapper silently discards it. ?1 is left NULL and stepping succeeds.
   G.Bind_Int64 (Stmt, 3, Interfaces.C.long (V));
   G.Bind_Int64 (Stmt, 2, Interfaces.C.long (V));
   G.Step (Stmt, Status);
   pragma Assert (Status = G.Sqlite_Row and then G.Column_Int (Stmt, 0) = 1);
   pragma Assert (Long_Long_Integer (G.Column_Int (Stmt, 1)) /= V and then
                  Long_Long_Integer'Value (G.Column_Text (Stmt, 1)) = V);
   pragma Assert (G.Column_Text (Stmt, 2) = "integer");
   G.Finalize (Stmt);
   G.Close (Low);
   Ada.Directories.Delete_File (Path);
   Ada.Text_IO.Put_Line ("GNATCOLL probe: exact Bigint via text; Column_Int narrows; invalid bind undetected");
end Gnatcoll_Probe;