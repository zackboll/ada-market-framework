--  SPDX-License-Identifier: Apache-2.0

with Ada.Directories; use Ada.Directories;
with Ada.Streams; use Ada.Streams;
with Ada.Streams.Stream_IO;
with Ada.Text_IO; use Ada.Text_IO;
with GNAT.OS_Lib; use GNAT.OS_Lib;

procedure Probe is
   package IO renames Ada.Streams.Stream_IO;
   File : IO.File_Type;
   FD, Duplicate : File_Descriptor;
   Content : constant Stream_Element_Array := [0, 10, 255];
   Data : Stream_Element_Array (Content'Range);
   Last : Stream_Element_Offset;
   Renamed : Boolean;
begin
   pragma Assert (Current_Directory (Current_Directory'First) = '/');
   pragma Assert (Normalize_Pathname ("alias") = Current_Directory & "/private");
   pragma Assert (Normalize_Pathname ("missing/../original") = Current_Directory & "/original");
   pragma Assert (Is_Symbolic_Link ("dangling") and then not Exists ("dangling"));
   Create_Directory ("ada-dir");
   IO.Create (File, IO.Out_File, "binary");
   IO.Write (File, Content);
   IO.Close (File);
   IO.Open (File, IO.In_File, "binary");
   IO.Read (File, Data, Last);
   IO.Close (File);
   pragma Assert (Last = Data'Last and then Data = Content);
   FD := Create_New_File ("gnat-exclusive", Binary);
   pragma Assert (FD /= Invalid_FD);
   Close (FD);
   Duplicate := Create_New_File ("gnat-exclusive", Binary);
   pragma Assert (Duplicate = Invalid_FD);
   Rename_File ("source", "target", Renamed);
   pragma Assert (Renamed and then not Exists ("source"));
   Delete_Tree ("cleanup");
   pragma Assert (Exists ("original"));
   Put_Line ("Standard Ada / GNAT probe passed");
end Probe;