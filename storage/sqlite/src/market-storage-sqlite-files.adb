--  SPDX-License-Identifier: Apache-2.0

with Ada.Directories;
with Interfaces.C;
with Market.Filesystem.Paths;
with Market.Filesystem.Privacy;
with System;

package body Market.Storage.SQLite.Files is
   package C renames Interfaces.C;
   package FS renames Market.Filesystem;
   package Privacy renames FS.Privacy;
   use type Privacy.File_Status;

   function Check_Header (Path : System.Address) return C.int
     with Import, Convention => C, External_Name => "market_sqlite_check_header";

   function Prepare_Path (Path : String; Create : Boolean; Created : out Boolean) return String is
      Resolved : constant String := FS.Paths.Outside_Git_File (Path);
      function Sidecars return Boolean is
         Journal : constant Privacy.File_Status := Privacy.Inspect_File (Resolved & "-journal");
      begin
         if Journal = Privacy.Unsafe or else Privacy.Inspect_File (Resolved & "-wal") /= Privacy.Missing
           or else Privacy.Inspect_File (Resolved & "-shm") /= Privacy.Missing
         then
            raise Unsafe_Path with "unsafe_database_path";
         end if;
         return Journal /= Privacy.Missing;
      end Sidecars;
      Journal_Present : Boolean;
   begin
      Created := False;
      Privacy.Require_Private_Directory (Ada.Directories.Containing_Directory (Resolved));
      Journal_Present := Sidecars;
      case Privacy.Inspect_File (Resolved) is
         when Privacy.Unsafe => raise Unsafe_Path with "unsafe_database_path";
         when Privacy.Owner_Only_Regular => null;
         when Privacy.Missing =>
            if not Create then
               raise Database_Failure with "database_path_unavailable";
            elsif Journal_Present then
               raise Unsafe_Path with "unsafe_database_path";
            elsif Privacy.Reserve_Private_File (Resolved) then
               Created := True;
               return Resolved;
            end if;
            --  Another creator won O_EXCL. Revalidate as an existing DB;
            --  never initialize or clean up the other process's file.
            return Prepare_Path (Path, Create => False, Created => Created);
      end case;
      declare
         Name : constant C.char_array := C.To_C (Resolved);
      begin
         case Check_Header (Name'Address) is
            when 0 => return Resolved;
            when 1 => raise Invalid_Database with "unsupported_journal_mode";
            when others => raise Database_Failure with "database_path_unavailable";
         end case;
      end;
   end Prepare_Path;

   function Prepare (Path : String; Create : Boolean; Created : out Boolean) return String is
   begin
      return Prepare_Path (Path, Create, Created);
   exception
      when FS.Unsafe_Path => raise Unsafe_Path with "unsafe_database_path";
      when FS.Unavailable => raise Database_Failure with "database_path_unavailable";
   end Prepare;
end Market.Storage.SQLite.Files;