--  SPDX-License-Identifier: Apache-2.0
with Ada.Text_IO;
with GNATCOLL.OS; use GNATCOLL.OS;
with GNATCOLL.OS.FS; use GNATCOLL.OS.FS;
with GNATCOLL.OS.FSUtil;
with GNATCOLL.OS.Stat;
with GNATCOLL.OS.Libc; use GNATCOLL.OS.Libc;
with GNATCOLL.OS.Libc.Stat;

procedure Probe is
   package Attr renames GNATCOLL.OS.Stat;
   package Low renames GNATCOLL.OS.Libc.Stat;
   Original : aliased constant String := "original" & ASCII.NUL;
   New_File : aliased constant String := "gnatcoll-exclusive" & ASCII.NUL;
   Private_Dir : aliased constant String := "gnatcoll-private" & ASCII.NUL;
   Missing : aliased constant String := "missing" & ASCII.NUL;
   Blocked : aliased constant String := "blocked/hidden" & ASCII.NUL;
   Info : Low.Stat_Info;
   FD : File_Descriptor;
   Missing_Error, Blocked_Error : Integer;
begin
   pragma Assert (Attr.Is_Symbolic_Link (Attr.Stat ("dangling", Follow_Symlinks => False)));
   pragma Assert (not Attr.Exists (Attr.Stat ("dangling")));
   pragma Assert (not Attr.Exists (Attr.Stat ("blocked/hidden")));
   pragma Assert (Attr.Exists (Attr.Stat ("missing/../original")));
   pragma Assert (Low.Lstat (C_String (Original'Address), Info) = Success);
   pragma Assert (Info.Nlink = 2 and then (Info.Mode and 8#777#) = 8#600#);
   Ada.Text_IO.Put_Line ("owner=" & Uint_32'Image (Info.Uid));
   pragma Assert (Low.Lstat (C_String (Missing'Address), Info) = Error);
   Missing_Error := Errno;
   pragma Assert (Low.Lstat (C_String (Blocked'Address), Info) = Error);
   Blocked_Error := Errno;
   pragma Assert (Missing_Error /= Blocked_Error);
   pragma Assert (GNATCOLL.OS.FSUtil.Create_Directory ("gnatcoll-dir"));
   pragma Assert (Mkdir (C_String (Private_Dir'Address), 8#700#) = Success);
   FD := Open (C_String (New_File'Address), O_WRONLY or O_CREAT or O_EXCL or O_CLOEXEC, 8#600#);
   pragma Assert (FD /= Invalid_FD);
   Close (FD);
   FD := Open (C_String (New_File'Address), O_WRONLY or O_CREAT or O_EXCL or O_CLOEXEC, 8#600#);
   pragma Assert (FD = Invalid_FD);
end Probe;