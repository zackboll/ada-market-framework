--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Text_IO; use Ada.Text_IO;
with Interfaces.C;
with Market.Storage.SQLite;
with Sparrow.Sqlite;

procedure Test_Storage_Lock is
   package Storage renames Market.Storage;
   package SQLite renames Sparrow.Sqlite;
   use type Interfaces.C.unsigned;
   use type Storage.Count;

   function Umask (Mask : Interfaces.C.unsigned) return Interfaces.C.unsigned
     with Import, Convention => C, External_Name => "umask";
   Path : constant String := Ada.Command_Line.Argument (1);
   A, B : Storage.SQLite.Connection;
   Writer : SQLite.Database;

   procedure Exchange (Message : String) is
   begin
      Put_Line (Message);
      Flush;
      pragma Assert (Get_Line = "continue");
   end Exchange;

   procedure Execute (SQL : String) is
      Stmt : SQLite.Statement;
   begin
      SQLite.Prepare (Writer, Stmt, SQL);
      pragma Assert (not SQLite.Next_Row (Stmt));
   end Execute;

   Initial : constant Interfaces.C.unsigned := Umask (8#777#);
   Observed : Interfaces.C.unsigned;
begin
   A.Open (Path, Storage.Initialize);
   A.Close;
   Observed := Umask (Initial);
   pragma Assert (Observed = 8#777#);
   --  Reject an unrelated DB, then reuse the same owning connection below.
   begin
      A.Open (Ada.Command_Line.Argument (2), Storage.Read_Only);
      raise Program_Error with "accepted unrelated SQLite file";
   exception
      when Storage.Invalid_Database => null;
   end;
   SQLite.Open (Writer, Path, (Mode => SQLite.Read_Write, Write_Ahead_Log => False, others => <>));
   Execute ("BEGIN IMMEDIATE");
   Exchange ("locked");
   A.Open (Path, Storage.Read_Only);
   pragma Assert (A.Summary.Rows = 0);
   B.Open (Path, Storage.Read_Write);
   pragma Assert (B.Summary.Rows = 0);
   Exchange ("opened");
   A.Close;
   B.Close;
   Exchange ("closed");
   Execute ("ROLLBACK");
   Put_Line ("unlocked");
end Test_Storage_Lock;