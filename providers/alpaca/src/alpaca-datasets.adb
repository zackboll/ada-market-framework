--  SPDX-License-Identifier: Apache-2.0

with Ada.Directories;
with Ada.Streams.Stream_IO;
with GNAT.SHA256;
with Market.Bars;
with Market.Filesystem.Paths;
with Market.Filesystem.Privacy;
with Sparrow.Buffers;
with Sparrow.Json.Builders;

package body Alpaca.Datasets is
   package FS renames Market.Filesystem;
   use type Requests.Bar_Timeframe;

   function Parser_Identity (Profile : Requests.Bar_Timeframe) return String is
     (case Profile is
         when Requests.One_Day    => "alpaca-stock-bars/1+sparrow_json/1.0.0",
         when Requests.One_Minute => "alpaca-stock-bars/2+sparrow_json/1.0.0");

   procedure Remove_Unpublished (Path : String) is
   begin
      Ada.Directories.Delete_Tree (Path);
   exception
      when Ada.Directories.Use_Error | Ada.Directories.Name_Error =>
         null; --  Best effort; the remaining name still marks it incomplete.
   end Remove_Unpublished;

   procedure Start (Writer : in out Run; Output_Dir : String) is
   begin
      Require (Length (Writer.Final_Name) = 0 and then Length (Writer.Temporary) = 0,
               "dataset writer already started");
      --  The length check covers every file of the run before anything is
      --  created: page names have a fixed width, so the first page's path
      --  is the longest. `run-` is shorter than `.incomplete-`.
      declare
         Run_Template : constant String := ".incomplete-XXXXXX";
         Longest_Entry : constant String := "/raw/page-000001.json";
         Base : constant String := FS.Paths.Outside_Git_Directory
           (Output_Dir, Create => True, Additional_Bytes => 1 + Run_Template'Length + Longest_Entry'Length);
         Prefix : constant String := Base & (if Base = "/" then "" else "/");
         Template : constant String := Prefix & Run_Template;
      begin
         declare
            Temp : constant String := FS.Privacy.Create_Temporary_Directory (Template);
         begin
            --  Finalize removes only a directory recorded in Writer, so a
            --  failure to record it removes the directory here.
            begin
               Writer.Temporary := To_Unbounded_String (Temp);
            exception
               when others =>
                  Remove_Unpublished (Temp);
                  raise;
            end;
            --  The final name reuses the six random characters mkdtemp chose,
            --  the shape the archive importer accepts; Publish refuses to
            --  replace an existing path.
            Writer.Final_Name := To_Unbounded_String (Prefix & "run-" & Temp (Temp'Last - 5 .. Temp'Last));
         end;
      end;
      FS.Privacy.Create_Private_Directory (To_String (Writer.Temporary) & "/raw");
   exception
      when FS.Unsafe_Path | FS.Unavailable | FS.Destination_Exists =>
         raise Error with "cannot create private run directory outside a Git checkout";
   end Start;

   function Page_Path (N : Positive) return String is
      Label_Text : constant String := Image (N);
      Template : constant String := "000000";
   begin
      return "raw/page-" & Template (1 .. Template'Length - Label_Text'Length) & Label_Text & ".json";
   end Page_Path;

   package IO renames Ada.Streams.Stream_IO;

   procedure Close_After_Failure (File : in out IO.File_Type) is
   begin
      if IO.Is_Open (File) then
         IO.Close (File);
      end if;
   exception
      when IO.Device_Error | IO.Use_Error => null; --  Preserve the original failure.
   end Close_After_Failure;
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
   exception
      when others =>
         Close_After_Failure (File);
         raise;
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
      Total : Natural; Started, Retrieved : String; Currency_Reported : Boolean;
      Missing : out Strings.Vector)
   is
      use Pages.Symbol_Bars;
      Profile : constant Requests.Bar_Timeframe := Requests.Timeframe (Config);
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
      Require (Profile = Requests.One_Day or else Started <= Retrieved, "intraday retrieval precedes start");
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
      M.Member ("schema_version", Long_Long_Integer (Requests.Schema_Version (Profile)));
      M.Member ("parser", Sparrow.UTF8_String (Parser_Identity (Profile)));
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
      Require (Buffer.Length < Max_Manifest_Bytes, "manifest exceeds byte limit");
      Save (Writer, "manifest.json", Sparrow.Buffers.Content (Buffer) & ASCII.LF);
      Sparrow.Buffers.Free (Buffer);
   exception
      when IO.Name_Error | IO.Use_Error | IO.Device_Error =>
         Close_After_Failure (File);
         Sparrow.Buffers.Free (Buffer);
         raise Error with "cannot write normalized dataset or manifest";
      when others =>
         Close_After_Failure (File);
         Sparrow.Buffers.Free (Buffer);
         raise;
   end Finish;

   function Final_Path (Writer : Run) return String is (To_String (Writer.Final_Name));

   procedure Publish (Writer : in out Run) is
   begin
      FS.Privacy.Rename_No_Replace (To_String (Writer.Temporary), Final_Path (Writer));
      Writer.Temporary := Null_Unbounded_String;
   exception
      when FS.Unsafe_Path | FS.Unavailable | FS.Destination_Exists =>
         raise Error with "cannot publish completed run without replacing an existing path";
   end Publish;

   overriding procedure Finalize (Writer : in out Run) is
   begin
      if Length (Writer.Temporary) > 0 then
         Remove_Unpublished (To_String (Writer.Temporary));
      end if;
   end Finalize;
end Alpaca.Datasets;