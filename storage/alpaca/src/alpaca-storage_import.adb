--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Directories;
with Ada.Finalization;
with Ada.Streams.Stream_IO;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with Alpaca.Datasets;
with Alpaca.JSON;
with Alpaca.Pages;
with Alpaca.Requests;
with GNAT.OS_Lib;
with GNAT.SHA256;
with Market.Bars;
with Market.Filesystem.Privacy;
with Market.Fixtures;
with Sparrow.Buffers;
with Sparrow.Json.Builders;

package body Alpaca.Storage_Import is
   use Alpaca.JSON;
   use type J.Kind, Node, Market.Bars.Bar;
   package D renames Ada.Directories;
   package IO renames Ada.Streams.Stream_IO;
   package Names is new Ada.Containers.Indefinite_Ordered_Sets (String);

   type Document_Access is access Document;
   procedure Free is new Ada.Unchecked_Deallocation (Document, Document_Access);

   --  Sparrow's node table is much larger than the manifest text. Own it
   --  on the heap, including when validation or the database import fails.
   type Manifest_Document (Bytes : Positive) is new Ada.Finalization.Limited_Controlled with record
      Data : Document_Access := new Document (Nodes_For (Bytes), Bytes);
   end record;

   overriding procedure Finalize (Owner : in out Manifest_Document) is
   begin
      Free (Owner.Data);
   end Finalize;

   procedure Expect (OK : Boolean; Category : String) is
   begin
      if not OK then
         raise Invalid_Dataset with Category;
      end if;
   end Expect;

   procedure Inventory (Path : String; Expected : Names.Set) is
      use type D.File_Kind;
      Search : D.Search_Type;
      Entry_Item : D.Directory_Entry_Type;
      Seen : Names.Set;
   begin
      Expect (not GNAT.OS_Lib.Is_Symbolic_Link (Path) and then D.Kind (Path) = D.Directory,
              "invalid_run_layout");
      D.Start_Search (Search, Path, "");
      while D.More_Entries (Search) loop
         D.Get_Next_Entry (Search, Entry_Item);
         declare
            Name : constant String := D.Simple_Name (Entry_Item);
         begin
            if Name not in "." | ".." then
               Expect (Expected.Contains (Name), "unexpected_run_entry");
               Seen.Insert (Name);
            end if;
         end;
      end loop;
      D.End_Search (Search);
      Expect (Names."=" (Seen, Expected), "missing_run_entry");
   end Inventory;

   function Read (Path : String; Cap : Positive) return String is
      use Ada.Streams;
      use type IO.Count;
      File : IO.File_Type;
      Chunk : Stream_Element_Array (1 .. 16_384);
      Last : Stream_Element_Offset;
   begin
      Expect (not GNAT.OS_Lib.Is_Symbolic_Link (Path) and then
              GNAT.OS_Lib.Is_Regular_File (Path), "invalid_run_file");
      IO.Open (File, IO.In_File, Path);
      declare
         Size : constant IO.Count := IO.Size (File);
         Offset : Natural := 0;
      begin
         Expect (Size in 1 .. IO.Count (Cap), "invalid_dataset_file_size");
         return Bytes : String (1 .. Natural (Size)) do
            while Offset < Bytes'Length loop
               IO.Read (File, Chunk (1 .. Stream_Element_Offset'Min
                 (Chunk'Length, Stream_Element_Offset (Bytes'Length - Offset))), Last);
               Expect (Last > 0, "dataset_file_changed");
               for I in 1 .. Last loop
                  Bytes (Offset + Integer (I)) := Character'Val (Chunk (I));
               end loop;
               Offset := Offset + Integer (Last);
            end loop;
            Expect (IO.End_Of_File (File) and then IO.Size (File) = Size, "dataset_file_changed");
            IO.Close (File);
         end return;
      end;
   exception
      when others =>
         if IO.Is_Open (File) then
            IO.Close (File);
         end if;
         raise;
   end Read;

   --  Re-encode only configuration to reuse the collector's request validator.
   --  Preserve number lexemes/types; never convert through floating point.
   function Configuration (Doc : Document; Config : Node) return String is
      Buffer : aliased Sparrow.Buffers.Buffer;
      Writer : Sparrow.Json.Builders.Builder (Buffer'Access);

      procedure Emit (Item : Node) is
         Child : Node;
      begin
         case Kind (Doc, Item) is
            when J.Object_Kind | J.Array_Kind =>
               if Kind (Doc, Item) = J.Object_Kind then
                  Writer.Begin_Object;
               else
                  Writer.Begin_Array;
               end if;
               Child := First (Doc, Item);
               while Child /= J.No_Node loop
                  if Kind (Doc, Item) = J.Object_Kind then
                     Writer.Key (Sparrow.UTF8_String (Name (Doc, Child)));
                  end if;
                  Emit (Child);
                  Child := Next (Doc, Child);
               end loop;
               if Kind (Doc, Item) = J.Object_Kind then
                  Writer.End_Object;
               else
                  Writer.End_Array;
               end if;
            when J.String_Kind => Writer.Value (Sparrow.UTF8_String (Text (Doc, Item)));
            when J.Number_Kind => Writer.Raw_Value (Sparrow.UTF8_String (Number (Doc, Item)));
            when J.Null_Kind => Writer.Null_Value;
            when J.True_Kind => Writer.Value (True);
            when J.False_Kind => Writer.Value (False);
         end case;
      end Emit;
   begin
      Emit (Config);
      Expect (Writer.Complete, "invalid_request_configuration");
      return Bytes : constant String := Sparrow.Buffers.Content (Buffer) do
         Sparrow.Buffers.Free (Buffer);
      end return;
   exception
      when others =>
         Sparrow.Buffers.Free (Buffer);
         raise;
   end Configuration;

   --  The single verifier behind import, verification and export. Nothing
   --  in the archive is trusted on its own: the directory must contain
   --  exactly the expected entries; every file must match its manifest
   --  SHA-256; the request is re-validated by the collector's own
   --  validator; the raw provider pages are decoded again, with a fresh,
   --  unique continuation token on every page but the last; and the
   --  normalized `bars.csv` must equal, row for row, the bars rebuilt from
   --  those pages. Manifest counts and symbol summaries must equal the
   --  recomputed values. Only then are the rows imported (or passed to the
   --  callback). An export view (`Export_View`) also requires owner-only
   --  directories and files. The whole manifest is kept as provenance.
   function Inspect_Run
     (DB : access Market.Storage.Database'Class; Directory : String;
      Check : access procedure (Config : Requests.Request; Rows : Market.Fixtures.Bar_Vectors.Vector);
      Export_View : access procedure (Config : Requests.Request; Source : Acquisition; CSV : String) := null;
      Not_Before : String := "")
      return Result
   is
      use Market.Bars;
      use Pages.Symbol_Bars;
      package Privacy renames Market.Filesystem.Privacy;
      use type Privacy.File_Status;

      function Run_Path return String is
         Last : Natural := Directory'Last;
      begin
         Expect ((for all Ch of Directory => Ch /= ASCII.NUL), "invalid_run_layout");
         while Last >= Directory'First and then Directory (Last) = '/' loop
            Last := Last - 1;
         end loop;
         Expect (Last >= Directory'First, "invalid_run_layout");
         return Directory (Directory'First .. Last);
      end Run_Path;

      Root : constant String := Run_Path;
      Run_ID : constant String := D.Simple_Name (Root);
      Raw_Dir : constant String := Root & "/raw";

      function Read_File (Relative : String; Cap : Positive) return String is
         Path : constant String := Root & '/' & Relative;
      begin
         if Export_View /= null then
            Expect (Privacy.Inspect_File (Path) = Privacy.Owner_Only_Regular, "invalid_run_file");
         end if;
         return Read (Path, Cap);
      end Read_File;

      function Manifest_Bytes return String is
         Expected : Names.Set;
      begin
         if Export_View /= null then
            Privacy.Require_Private_Directory (Root);
         end if;
         Expect (Run_ID'Length = 10 and then Run_ID (1 .. 4) = "run-" and then
                 (for all Ch of Run_ID (5 .. 10) => Ch in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9'),
                 "invalid_run_name");
         Expected.Insert ("manifest.json");
         Expected.Insert ("bars.csv");
         Expected.Insert ("raw");
         Inventory (Root, Expected);
         return Read_File ("manifest.json", Datasets.Max_Manifest_Bytes);
      end Manifest_Bytes;

      Bytes : constant String := Manifest_Bytes;
      Owner : Manifest_Document (Bytes'Length);
      Doc : Document renames Owner.Data.all;
      Rows : Map;
      Returned, Missing : Strings.Vector;
      Tokens : Names.Set;
      Total : Natural := 0;
      Saw_Currency : Boolean := False;

      function Member (Key : String) return Node is (Field (Doc, J.Root, Key));
      function String_Field (Key : String) return String is (Text (Doc, Member (Key)));

      function Match (Item : Node; Expected : Strings.Vector) return Boolean is
         Child : Node := First (Doc, Item);
      begin
         if Kind (Doc, Item) /= J.Array_Kind or else Size (Doc, Item) /= Natural (Expected.Length) then
            return False;
         end if;
         for Value of Expected loop
            if Text (Doc, Child) /= Value then
               return False;
            end if;
            Child := Next (Doc, Child);
         end loop;
         return True;
      end Match;

      function Checked_File (Relative : String; Cap : Positive) return String is
         Data : constant String := Read_File (Relative, Cap);
      begin
         Expect (GNAT.SHA256.Digest (Data) = Text (Doc, Field (Doc, Member ("sha256"), Relative)),
                 "sha256_mismatch");
         return Data;
      end Checked_File;

      procedure Check_Summary (Requested : Strings.Vector) is
         Per_Symbol : constant Node := Member ("per_symbol");
      begin
         Expect (Kind (Doc, Per_Symbol) = J.Object_Kind and then
                 Size (Doc, Per_Symbol) = Natural (Requested.Length), "invalid_symbol_summary");
         for P in Rows.Iterate loop
            declare
               Series : constant Constant_Reference_Type := Rows.Constant_Reference (P);
               Symbol : constant String := Key (P);
               Report : constant Node := Field (Doc, Per_Symbol, Symbol);
               From_Node : constant Node := Field (Doc, Report, "first_timestamp");
               To_Node : constant Node := Field (Doc, Report, "last_timestamp");
            begin
               Expect (Kind (Doc, Report) = J.Object_Kind and then Size (Doc, Report) = 3 and then
                       Integer_64 (Doc, Field (Doc, Report, "row_count")) = Long_Long_Integer (Series.Length),
                       "invalid_symbol_summary");
               if Series.Is_Empty then
                  Expect (From_Node /= J.No_Node and then Kind (Doc, From_Node) = J.Null_Kind and then
                          To_Node /= J.No_Node and then Kind (Doc, To_Node) = J.Null_Kind,
                          "invalid_symbol_summary");
                  Missing.Append (Symbol);
               else
                  Expect (Text (Doc, From_Node) = Timestamp (Series.First_Element) and then
                          Text (Doc, To_Node) = Timestamp (Series.Last_Element), "invalid_symbol_summary");
                  Returned.Append (Symbol);
               end if;
            end;
         end loop;
         Expect (Match (Member ("requested_symbols"), Requested) and then
                 Match (Member ("returned_symbols"), Returned) and then
                 Match (Member ("missing_symbols"), Missing), "invalid_symbol_inventory");
      end Check_Summary;

      function Check_CSV (Content : String) return Market.Fixtures.Bar_Vectors.Vector is
         Offset : Positive := Content'First;

         function Line return String is
            Stop : Natural;
         begin
            Expect (Offset <= Content'Last, "missing_csv_rows");
            Stop := Ada.Strings.Fixed.Index (Content, (1 => ASCII.LF), From => Offset);
            Expect (Stop > Offset and then Stop - Offset <= 256, "invalid_csv_line");
            return Value : constant String := Content (Offset .. Stop - 1) do
               Offset := Stop + 1;
            end return;
         end Line;
      begin
         Expect (Line = CSV_Header, "invalid_csv_header");
         return Verified : Market.Fixtures.Bar_Vectors.Vector do
            Verified.Reserve_Capacity (Ada.Containers.Count_Type (Total));
            for P in Rows.Iterate loop
               declare
                  Series : constant Constant_Reference_Type := Rows.Constant_Reference (P);
               begin
                  for Raw_Bar of Series loop
                     declare
                        CSV_Bar : constant Bar := Parse_CSV_Row (Line);
                     begin
                        Expect (CSV_Bar = Raw_Bar, "raw_csv_mismatch");
                        Verified.Append (CSV_Bar);
                     end;
                  end loop;
               end;
            end loop;
            Expect (Offset > Content'Last, "unexpected_csv_rows");
         end return;
      end Check_CSV;
   begin
      Parse (Doc, Bytes);
      Expect (Kind (Doc, J.Root) = J.Object_Kind and then Size (Doc, J.Root) = 15 and then
              String_Field ("run_id") = Run_ID and then String_Field ("build")'Length in 1 .. 256 and then
              (for all Ch of String_Field ("build") => Ch in '!' .. '~'), "invalid_manifest_identity");
      declare
         Config : constant Requests.Request := Requests.Parse (Configuration (Doc, Member ("configuration")));
         Profile : constant Requests.Bar_Timeframe := Requests.Timeframe (Config);
         Version : constant Positive := Requests.Schema_Version (Profile);
         Caps : constant Requests.Limits := Requests.Bounds (Config);
         Requested : constant Strings.Vector := Requests.Symbols (Config);
         Started : constant String := String_Field ("started_at");
         Retrieved : constant String := String_Field ("retrieved_at");
         Page_Count : constant Long_Long_Integer := Integer_64 (Doc, Member ("page_count"));
         Expected_Files : Names.Set;
      begin
         Expect (Integer_64 (Doc, Member ("schema_version")) = Long_Long_Integer (Version) and then
                 String_Field ("parser") = Datasets.Parser_Identity (Profile), "invalid_manifest_identity");
         Validate_Timestamp (Started);
         Validate_Timestamp (Retrieved);
         Expect (Started <= Retrieved, "invalid_retrieval_time");
         Expect (Started >= Not_Before, "ineligible_archive_start");
         Requests.Check_Completed (Config, Started);
         Expect (Page_Count in 1 .. Long_Long_Integer (Caps.Pages), "invalid_page_count");
         Expect (Kind (Doc, Member ("sha256")) = J.Object_Kind and then
                 Size (Doc, Member ("sha256")) = Natural (Page_Count) + 1, "invalid_hash_inventory");
         for I in 1 .. Natural (Page_Count) loop
            Expected_Files.Insert (D.Simple_Name (Datasets.Page_Path (I)));
         end loop;
         if Export_View /= null then
            Privacy.Require_Private_Directory (Raw_Dir);
         end if;
         Inventory (Raw_Dir, Expected_Files);
         for Symbol of Requested loop
            Rows.Insert (Symbol, Market.Fixtures.Bar_Vectors.Empty_Vector);
         end loop;
         for I in 1 .. Natural (Page_Count) loop
            declare
               Raw : constant String := Checked_File (Datasets.Page_Path (I), Caps.Response_Bytes);
               Token : Unbounded_String;
               Has_Currency : Boolean;
            begin
               Pages.Decode (Raw, Config, Rows, Total, Token, Has_Currency);
               Saw_Currency := Saw_Currency or Has_Currency;
               if I = Natural (Page_Count) then
                  Expect (Length (Token) = 0, "unterminated_pagination");
               else
                  Expect (Length (Token) > 0 and then not Tokens.Contains (To_String (Token)),
                          "invalid_continuation_sequence");
                  Tokens.Insert (To_String (Token));
               end if;
            end;
         end loop;
         Expect (Integer_64 (Doc, Member ("row_count")) = Long_Long_Integer (Total),
                 "invalid_row_count");
         Expect (Member ("returned_currency") /= J.No_Node and then
                 (if Saw_Currency then String_Field ("returned_currency") = "USD"
                  else Kind (Doc, Member ("returned_currency")) = J.Null_Kind), "invalid_returned_currency");
         Check_Summary (Requested);
         declare
            CSV : constant String := Checked_File ("bars.csv", 256 * Caps.Bars + 128);
            Verified : constant Market.Fixtures.Bar_Vectors.Vector := Check_CSV (CSV);
         begin
            if Check /= null then
               Check (Config, Verified);
            end if;
            if Export_View /= null then
               Export_View (Config, (GNAT.SHA256.Digest (Bytes), Version,
                 To_Unbounded_String (String_Field ("parser")), To_Unbounded_String (String_Field ("build")),
                 Started, Retrieved, Positive (Page_Count), Total), CSV);
            end if;
            if Total = 0 or else DB = null then
               return (False, Total, Positive (Page_Count), Natural (Missing.Length));
            end if;
            declare
               Metadata : constant Market.Storage.Dataset_Metadata :=
                 (Market.Bars.Alpaca, To_Unbounded_String (Run_ID), To_Unbounded_String (String_Field ("parser")),
                   To_Unbounded_String (String_Field ("build")), Version, To_Unbounded_String (Started),
                  To_Unbounded_String (Retrieved), Positive (Page_Count), Total, To_Unbounded_String (Bytes));
            begin
               return (True, Total, Positive (Page_Count), Natural (Missing.Length),
                        DB.Import_Dataset (Metadata, SIP, Raw, Requests.Timeframe_Image (Profile), "USD",
                                           Requests.Mapping_Date (Config), Verified));
            end;
         end;
      end;
   exception
      when Alpaca.Error | Market.Bars.Invalid_Bar => raise Invalid_Dataset with "invalid_dataset_content";
      when D.Name_Error | D.Use_Error | IO.Device_Error | IO.End_Error =>
         raise Invalid_Dataset with "run_unreadable";
   end Inspect_Run;

   function Import_Run
     (DB : in out Market.Storage.Database'Class; Directory : String;
      Check : access procedure (Config : Requests.Request; Rows : Market.Fixtures.Bar_Vectors.Vector) := null;
      Not_Before : String := "")
      return Result is
     (Inspect_Run (DB'Access, Directory, Check, Not_Before => Not_Before));

   procedure Verify_Run
     (Directory : String;
      Visit : not null access procedure
        (Config : Requests.Request; Rows : Market.Fixtures.Bar_Vectors.Vector)) is
      Checked : constant Result := Inspect_Run (null, Directory, Visit);
      pragma Unreferenced (Checked);
   begin
      null;
   end Verify_Run;

   procedure Verify_Private_Run
     (Directory : String;
      Visit : not null access procedure
        (Config : Requests.Request; Source : Acquisition; CSV : String)) is
      Checked : constant Result := Inspect_Run (null, Directory, null, Visit);
      pragma Unreferenced (Checked);
   begin
      null;
   end Verify_Private_Run;
end Alpaca.Storage_Import;