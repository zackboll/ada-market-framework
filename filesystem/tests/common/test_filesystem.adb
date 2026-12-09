--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Filesystem.Paths; use Market.Filesystem.Paths;
with Market.Filesystem.Privacy; use Market.Filesystem.Privacy;

procedure Test_Filesystem is
   Op : constant String := Argument (1);
   Path : constant String := Argument (2);
begin
   if Op = "resolve" then
      Put_Line (Outside_Git_Directory (Path));
   elsif Op = "mkdirs" then
      Put_Line (Outside_Git_Directory (Path, Create => True, Additional_Bytes => 40));
   elsif Op = "private" then
      Require_Private_Directory (Path);
   elsif Op = "inspect" then
      Put_Line (Inspect_File (Path)'Image);
   elsif Op = "reserve" then
      Put_Line (Reserve_Private_File (Path)'Image);
   elsif Op = "temporary" then
      Put_Line (Create_Temporary_Directory (Path));
   elsif Op = "rename" or else Op = "race" then
      if Op = "race" then
         Put_Line ("ready");
         Flush;
         pragma Assert (Get_Line = "go");
      end if;
      Rename_No_Replace (Path, Argument (3));
   elsif Op = "nul" then
      Put_Line (Outside_Git_Directory (Path & ASCII.NUL & "/unwritten", Create => True));
   else
      raise Program_Error;
   end if;
exception
   when Market.Filesystem.Unsafe_Path => Set_Exit_Status (2);
   when Market.Filesystem.Unavailable => Set_Exit_Status (3);
   when Market.Filesystem.Destination_Exists => Set_Exit_Status (4);
end Test_Filesystem;