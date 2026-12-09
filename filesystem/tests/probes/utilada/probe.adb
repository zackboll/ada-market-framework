--  SPDX-License-Identifier: Apache-2.0
with Ada.Directories;
with Ada.Text_IO;
with Interfaces.C;
with Interfaces.C.Strings; use Interfaces.C.Strings;
with Util.Files;
with Util.Systems.Constants;
with Util.Systems.OS; use Util.Systems.OS;
with Util.Systems.Types; use Util.Systems.Types;

procedure Probe is
   package Constants renames Util.Systems.Constants;
   use type Interfaces.C.int, Interfaces.C.unsigned;
   Info : aliased Stat_Type;
   Name : chars_ptr := New_String ("utilada-exclusive");
   FD : Util.Systems.OS.File_Type;
   Missing_Error, Blocked_Error : Integer;
begin
   pragma Assert (Util.Files.Realpath ("alias") = Ada.Directories.Current_Directory & "/private");
   begin
      Ada.Text_IO.Put_Line (Util.Files.Realpath ("missing/../original"));
      raise Program_Error;
   exception
      when Ada.Directories.Use_Error => null;
   end;
   pragma Assert (Sys_Lstat ("dangling" & ASCII.NUL, Info'Access) = 0);
   pragma Assert ((Info.st_mode and S_IFMT) = S_IFLNK);
   pragma Assert (Sys_Lstat ("original" & ASCII.NUL, Info'Access) = 0);
   pragma Assert (Info.st_nlink = 2 and then (Info.st_mode and 8#777#) = 8#600#);
   Ada.Text_IO.Put_Line ("owner=" & uid_t'Image (Info.st_uid));
   pragma Assert (Sys_Lstat ("missing" & ASCII.NUL, Info'Access) /= 0);
   Missing_Error := Errno;
   pragma Assert (Sys_Lstat ("blocked/hidden" & ASCII.NUL, Info'Access) /= 0);
   Blocked_Error := Errno;
   pragma Assert (Missing_Error = Constants.ENOENT and then Blocked_Error = Constants.EACCES);
   FD := Sys_Open (Name, O_WRONLY + O_CREAT + O_EXCL + Constants.O_CLOEXEC, 8#600#);
   pragma Assert (FD >= 0);
   pragma Assert (Sys_Fchmod (FD, 8#600#) = 0);
   pragma Assert (Sys_Close (FD) = 0);
   FD := Sys_Open (Name, O_WRONLY + O_CREAT + O_EXCL + Constants.O_CLOEXEC, 8#600#);
   pragma Assert (FD < 0 and then Errno = Constants.EEXIST);
   Free (Name);
   Util.Files.Rename ("source", "target");
   pragma Assert (not Ada.Directories.Exists ("source"));
end Probe;