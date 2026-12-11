--  SPDX-License-Identifier: Apache-2.0

with Interfaces.C;
with Market.Filesystem.Native;
with System;

package body Market.Filesystem.Privacy is
   use Native;

   procedure Require_Private_Directory (Path : String) is
      Data : constant Attributes := Inspect (Path);
   begin
      if Data.Entry_Kind /= Directory or else not Data.Owned or else Data.Permissions /= 8#700# then
         raise Unsafe_Path with "directory_not_private";
      end if;
   end Require_Private_Directory;

   function Inspect_File (Path : String) return File_Status is
      Data : constant Attributes := Inspect (Path);
   begin
      if Data.Entry_Kind = Native.Missing then
         return Missing;
      elsif Data.Entry_Kind = Regular and then Data.Owned and then Data.Single_Link and then
        (Data.Permissions and 8#077#) = 0
      then
         return Owner_Only_Regular;
      else
         return Unsafe;
      end if;
   end Inspect_File;

   procedure Read_Private_File (Path : String; Buffer : out String; Last : out Natural) is
      use type Interfaces.C.int;
      function Read (Name, Data : System.Address; Capacity : Interfaces.C.size_t) return Interfaces.C.int
        with Import, Convention => C, External_Name => "market_fs_read_private";
      Name : aliased constant String := Path & ASCII.NUL;
      Result : Interfaces.C.int;
   begin
      Validate (Path);
      if Inspect_File (Path) /= Owner_Only_Regular then
         raise Unsafe_Path with "file_not_private";
      end if;
      Buffer := (others => ASCII.NUL);
      Result := Read (Name'Address, Buffer'Address, Interfaces.C.size_t (Buffer'Length));
      if Result = -2 then
         raise Unsafe_Path with "invalid_private_file";
      elsif Result < 0 then
         raise Unavailable with "private_file_unavailable";
      end if;
      Last := Natural (Result);
   end Read_Private_File;

   procedure Create_Private_Directory (Path : String) renames Native.Make_Directory;

   function Create_Temporary_Directory (Template : String) return String is
   begin
      if Template'Length < 6 or else Template (Template'Last - 5 .. Template'Last) /= "XXXXXX" then
         raise Unsafe_Path with "invalid_temporary_template";
      end if;
      return Native.Temporary_Directory (Template);
   end Create_Temporary_Directory;

   function Reserve_Private_File (Path : String) return Boolean renames Native.Reserve;
   procedure Rename_No_Replace (Source, Destination : String) renames Native.Rename;
end Market.Filesystem.Privacy;