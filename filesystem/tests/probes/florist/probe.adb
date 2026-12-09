--  SPDX-License-Identifier: Apache-2.0
with Ada.Text_IO;
with POSIX; use POSIX;
with POSIX.Files;
with POSIX.File_Status; use POSIX.File_Status;
with POSIX.IO;
with POSIX.Permissions; use POSIX.Permissions;
with POSIX.Process_Identification; use POSIX.Process_Identification;

procedure Probe is
   package IO renames POSIX.IO;
   FD : IO.File_Descriptor;
   Owner_RW : constant Permission_Set := (Owner_Read | Owner_Write => True, others => False);
   Original : constant Status := Get_Link_Status ("original");

   procedure Check_Error (Path : Pathname; Code : Error_Code) is
   begin
      Ada.Text_IO.Put_Line (Links'Image (Link_Count_Of (Get_Link_Status (Path))));
      raise Program_Error;
   exception
      when POSIX_Error => pragma Assert (Get_Error_Code = Code);
   end Check_Error;
begin
   pragma Assert (Is_Symbolic_Link (Get_Link_Status ("dangling")));
   pragma Assert (Is_Regular_File (Original));
   pragma Assert (Owner_Of (Original) = Get_Effective_User_ID);
   pragma Assert (Link_Count_Of (Original) = 2 and then Permission_Set_Of (Original) = Owner_RW);
   Ada.Text_IO.Put_Line ("owner=" & Image (Get_Effective_User_ID));
   Check_Error ("missing", No_Such_File_Or_Directory);
   Check_Error ("blocked/hidden", Permission_Denied);
   POSIX.Files.Create_Directory ("florist-private", Owner_Permission_Set);
   FD := IO.Open_Or_Create ("florist-exclusive", IO.Write_Only, Owner_RW, IO.Exclusive);
   IO.Change_Permissions (FD, Owner_RW);
   IO.Close (FD);
   begin
      FD := IO.Open_Or_Create ("florist-exclusive", IO.Write_Only, Owner_RW, IO.Exclusive);
      IO.Close (FD);
      raise Program_Error;
   exception
      when POSIX_Error => pragma Assert (Get_Error_Code = File_Exists);
   end;
   POSIX.Files.Rename ("source", "target");
end Probe;