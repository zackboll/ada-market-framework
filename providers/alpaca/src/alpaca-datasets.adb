--  SPDX-License-Identifier: Apache-2.0

with Ada.Directories;
with Ada.Streams.Stream_IO;
with GNAT.SHA256;
with Interfaces.C;
with Market.Bars;
with Sparrow.Buffers;
with Sparrow.Json.Builders;
with System;

package body Alpaca.Datasets is
   package C renames Interfaces.C;
   use type C.int;

   function Begin_Run (Output, Temporary : System.Address; Capacity : C.size_t) return C.int
     with Import, Convention => C, External_Name => "market_begin_run";
   function Publish_Run (Temporary, Final : System.Address) return C.int
     with Import, Convention => C, External_Name => "market_publish_run";

   procedure Start (Writer : in out Run; Output_Dir : String) is
      Path : constant C.char_array := C.To_C (Output_Dir);
      Temp : C.char_array (0 .. 4095) := (others => C.nul);
   begin
      Require (Output_Dir /= "" and then (for all Ch of Output_Dir => Ch /= ASCII.NUL),
               "invalid output directory");
      Require (Begin_Run (Path'Address, Temp'Address, Temp'Length) = 1,
               "cannot create private run directory outside a Git checkout");
      Writer.Temporary := To_Unbounded_String (C.To_Ada (Temp));
      declare
         T : constant String := To_String (Writer.Temporary);
      begin
         Writer.Final_Name := To_Unbounded_String
           (T (T'First .. T'Last - 18) & "run-" & T (T'Last - 5 .. T'Last));
      end;
      Ada.Directories.Create_Directory (To_String (Writer.Temporary) & "/raw");
   exception
      when Ada.Directories.Use_Error | Ada.Directories.Name_Error =>
         raise Error with "cannot create raw page directory";
   end Start;

   function Page_Path (N : Positive) return String is
      Label_Text : constant String := Image (N);
      Template : constant String := "000000";
   begin
      return "raw/page-" & Template (1 .. Template'Length - Label_Text'Length) & Label_Text & ".json";
   end Page_Path;

   package IO renames Ada.Streams.Stream_IO;
   procedure Write (File : IO.File_Type; Content : String) is
      use Ada.Streams;
      --  Keep I/O binary, with a small buffer even for a large raw page.
      Chunk : Stream_Element_Array (1 .. 16_384);
      Pos : Integer := Content'First;
      Count : Stream_Element_Offset;
   begin
      while Pos <= Content'Last loop
         Count := Stream_Element_Offset (Integer'Min (Content'Last - Pos + 1, Chunk'Length));
         for I in 1 .. Count loop
            Chunk (I) := Character'Pos (Content (Pos + Integer (I) - 1));
         end loop;
         IO.Write (File, Chunk (1 .. Count));
         Pos := Pos + Integer (Count);
      end loop;
   end Write;

   procedure Create (Writer : Run; File : in out IO.File_Type; Relative_Path : String) is
      Path : constant String := To_String (Writer.Temporary) & '/' & Relative_Path;
   begin
      if Writer.Before_Write /= null then
         Writer.Before_Write (Path);
      end if;
      IO.Create (File, IO.Out_File, Path);
   end Create;

   procedure Save (Writer : Run; Relative_Path, Content : String) is
      File : IO.File_Type;
   begin
      Create (Writer, File, Relative_Path);
      Write (File, Content);
      IO.Close (File);
   end Save;

   procedure Page (Writer : in out Run; Content : String) is
   begin
      Save (Writer, Page_Path (Natural (Writer.Hashes.Length) + 1), Content);
      Writer.Hashes.Append (GNAT.SHA256.Digest (Content));
   exception
      when IO.Name_Error | IO.Use_Error | IO.Device_Error =>
         raise Error with "cannot write raw response page";
   end Page;

   procedure Finish
     (Writer : in out Run; Config : Requests.Request; Rows : Pages.Symbol_Bars.Map;
      Total : Positive; Started, Retrieved : String; Currency_Reported : Boolean;
      Missing : out Strings.Vector)
   is
      use Pages.Symbol_Bars;
      File : IO.File_Type;
      Hash : GNAT.SHA256.Context;
      Buffer : aliased Sparrow.Buffers.Buffer;
      M : Sparrow.Json.Builders.Builder (Buffer'Access);
      Returned : Strings.Vector;

      procedure Line (Content : String) is
         Bytes : constant String := Content & ASCII.LF;
      begin
         Write (File, Bytes);
         GNAT.SHA256.Update (Hash, Bytes);
      end Line;

      procedure Symbol_List (Key : Sparrow.UTF8_String; List : Strings.Vector) is
      begin
         M.Key (Key);
         M.Begin_Array;
         for Symbol of List loop
            M.Value (Sparrow.UTF8_String (Symbol));
         end loop;
         M.End_Array;
      end Symbol_List;
   begin
      Create (Writer, File, "bars.csv");
      Line (Market.Bars.CSV_Header);
      for Position in Rows.Iterate loop
         declare
            Series : constant Constant_Reference_Type := Rows.Constant_Reference (Position);
         begin
            if Series.Is_Empty then
               Missing.Append (Key (Position));
            else
               Returned.Append (Key (Position));
               for Item of Series loop
                  Line (Market.Bars.To_CSV (Item));
               end loop;
            end if;
         end;
      end loop;
      IO.Close (File);

      M.Begin_Object;
      M.Member ("schema_version", Long_Long_Integer'(1));
      M.Member ("parser", "alpaca-stock-bars/1+sparrow_json/1.0.0");
      M.Member ("build", "market-alpaca/0.1.0-dev");
      M.Member ("run_id", Sparrow.UTF8_String (Ada.Directories.Simple_Name (Final_Path (Writer))));
      M.Member ("started_at", Sparrow.UTF8_String (Started));
      M.Member ("retrieved_at", Sparrow.UTF8_String (Retrieved));
      M.Key ("configuration");
      M.Raw_Value (Sparrow.UTF8_String (Requests.Provenance (Config)));
      if Currency_Reported then
         M.Member ("returned_currency", "USD");
      else
         M.Null_Member ("returned_currency");
      end if;
      M.Member ("page_count", Long_Long_Integer (Writer.Hashes.Length));
      M.Member ("row_count", Long_Long_Integer (Total));
      Symbol_List ("requested_symbols", Requests.Symbols (Config));
      Symbol_List ("returned_symbols", Returned);
      Symbol_List ("missing_symbols", Missing);
      M.Key ("per_symbol");
      M.Begin_Object;
      for Position in Rows.Iterate loop
         declare
            Series : constant Constant_Reference_Type := Rows.Constant_Reference (Position);
         begin
            M.Key (Sparrow.UTF8_String (Key (Position)));
            M.Begin_Object;
            M.Member ("row_count", Long_Long_Integer (Series.Length));
            if Series.Is_Empty then
               M.Null_Member ("first_timestamp");
               M.Null_Member ("last_timestamp");
            else
               M.Member ("first_timestamp", Sparrow.UTF8_String (Market.Bars.Timestamp (Series.First_Element)));
               M.Member ("last_timestamp", Sparrow.UTF8_String (Market.Bars.Timestamp (Series.Last_Element)));
            end if;
            M.End_Object;
         end;
      end loop;
      M.End_Object;
      M.Key ("sha256");
      M.Begin_Object;
      M.Member ("bars.csv", Sparrow.UTF8_String (String'(GNAT.SHA256.Digest (Hash))));
      for I in Writer.Hashes.First_Index .. Writer.Hashes.Last_Index loop
         M.Member (Sparrow.UTF8_String (Page_Path (I)), Sparrow.UTF8_String (Writer.Hashes.Element (I)));
      end loop;
      M.End_Object;
      M.End_Object;
      Require (M.Complete, "cannot serialize manifest");
      Require (Buffer.Length < Max_Manifest_Bytes, "manifest exceeds v1 byte limit");
      Save (Writer, "manifest.json", Sparrow.Buffers.Content (Buffer) & ASCII.LF);
      Sparrow.Buffers.Free (Buffer);
   exception
      when IO.Name_Error | IO.Use_Error | IO.Device_Error =>
         Sparrow.Buffers.Free (Buffer);
         raise Error with "cannot write normalized dataset or manifest";
      when others =>
         Sparrow.Buffers.Free (Buffer);
         raise;
   end Finish;

   function Final_Path (Writer : Run) return String is (To_String (Writer.Final_Name));

   procedure Publish (Writer : in out Run) is
      Temporary : constant C.char_array := C.To_C (To_String (Writer.Temporary));
      Final : constant C.char_array := C.To_C (Final_Path (Writer));
   begin
      Require (Publish_Run (Temporary'Address, Final'Address) = 1,
               "cannot publish completed run without replacing an existing path");
      Writer.Temporary := Null_Unbounded_String;
   end Publish;

   overriding procedure Finalize (Writer : in out Run) is
   begin
      if Length (Writer.Temporary) > 0 then
         Ada.Directories.Delete_Tree (To_String (Writer.Temporary));
      end if;
   exception
      when Ada.Directories.Use_Error | Ada.Directories.Name_Error =>
         null; --  Best effort; the remaining name still marks it incomplete.
   end Finalize;
end Alpaca.Datasets;