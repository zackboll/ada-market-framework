--  SPDX-License-Identifier: Apache-2.0

with Ada.Streams.Stream_IO;

package body Market.Data_Access.Files is
   use Ada.Streams;
   package IO renames Stream_IO;
   use type IO.Count;

   function Read (Path : String; Limit : Positive) return String is
      File : IO.File_Type;
      Size : IO.Count;
      Last : Stream_Element_Offset;
   begin
      IO.Open (File, IO.In_File, Path);
      Size := IO.Size (File);
      if Size not in 1 .. IO.Count (Limit) then
         raise Invalid_Message;
      end if;
      declare
         Bytes : Stream_Element_Array (1 .. Stream_Element_Offset (Size));
      begin
         IO.Read (File, Bytes, Last);
         if Last /= Bytes'Last or else not IO.End_Of_File (File) then
            raise Invalid_Message;
         end if;
         IO.Close (File);
         return Text : String (1 .. Natural (Size)) do
            for I in Text'Range loop
               Text (I) := Character'Val (Bytes (Stream_Element_Offset (I)));
            end loop;
         end return;
      end;
   end Read;

   procedure Write (Path, Content : String) is
      File : IO.File_Type;
      Bytes : Stream_Element_Array (1 .. Stream_Element_Offset (Content'Length));
   begin
      for I in Content'Range loop
         Bytes (Stream_Element_Offset (I - Content'First + 1)) := Character'Pos (Content (I));
      end loop;
      IO.Create (File, IO.Out_File, Path);
      IO.Write (File, Bytes);
      IO.Close (File);
   end Write;
end Market.Data_Access.Files;