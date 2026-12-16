--  SPDX-License-Identifier: Apache-2.0

with Ada.Finalization;
with Ada.Strings.Unbounded;
with Alpaca.Pages;
with Alpaca.Requests;

package Alpaca.Datasets is
   --  Writer of a private `run-XXXXXX` archive: `raw/page-NNNNNN.json` with
   --  the exact response bytes, the normalized `bars.csv`, and
   --  `manifest.json` with the request, counts and SHA-256 digests. It is
   --  written in a private `.incomplete-XXXXXX` directory and renamed to its
   --  final name only by `Publish`. `docs/storage.md` describes how the
   --  importer checks the archive.

   --  UTF-8 manifest file bytes (either version), including the trailing LF.
   --  Largest manifest, 49,152 bytes. The compile-time check below keeps
   --  the worst-case budget of a valid request within it.
   Max_Manifest_Bytes : constant := 48 * 1024;
   --  Reserve room for three symbol lists, per-symbol summaries, and all
   --  hashes plus the fixed envelope, even when the original request is full.
   pragma Compile_Time_Error
     (Requests.Max_Request_Bytes + Requests.Max_Symbols *
        (3 * (Requests.Max_Symbol_Length + 3) + Requests.Max_Symbol_Length + 112) +
        (Requests.Max_Pages + 1) * 96 + 1024 >
        Max_Manifest_Bytes,
      "manifest byte budget exceeds the collector/importer limit");

   --  Identifies the decoder and its versioned validation rules.
   --  @param Profile Admitted request timeframe.
   --  @return The exact parser identifier required by its archive schema.
   function Parser_Identity (Profile : Requests.Bar_Timeframe) return String;

   --  One archive being written. Finalization removes a directory that was
   --  started but not published (best effort). The discriminant
   --  Before_Write is a test hook called with the path of each file just
   --  before it is created, or null.
   type Run (Before_Write : access procedure (Path : String)) is
     limited new Ada.Finalization.Limited_Controlled with private;
   --  Creates the private temporary directory and its `raw` subdirectory.
   --  @param Writer Writer that has not been started.
   --  @param Output_Dir Parent directory; it is resolved, and created if
   --  needed, outside any Git checkout.
   --  @exception Error Writer was already started, or the directory is
   --  unsafe or cannot be created.
   procedure Start (Writer : in out Run; Output_Dir : String);
   --  Saves the next raw page exactly and records its SHA-256.
   --  @param Writer Started writer.
   --  @param Content Response body as received.
   --  @exception Error The file cannot be written.
   procedure Page (Writer : in out Run; Content : String);
   --  Relative path of a raw page in an archive.
   --  @param N Page number, from 1.
   --  @return `raw/page-NNNNNN.json`, with six digits.
   function Page_Path (N : Positive) return String;
   --  Writes `bars.csv` (the `Market.Bars` CSV header, then each symbol's
   --  bars, symbols in ascending order) and `manifest.json` (compact JSON
   --  and a final LF): the request's schema, parser and build names, the run ID, both
   --  times, the request text verbatim, the reported currency or null,
   --  page and row counts, the requested, returned and missing symbols,
   --  each symbol's count and first and last timestamps, and the SHA-256
   --  of `bars.csv` and of every page.
   --  @param Writer Started writer with all pages saved.
   --  @param Config Request of the run.
   --  @param Rows Decoded bars by symbol.
   --  @param Total Number of bars in Rows.
   --  @param Started Canonical UTC time the run started.
   --  @param Retrieved Canonical UTC time the last page arrived.
   --  @param Currency_Reported Whether any page reported its currency.
   --  @param Missing Receives the requested symbols without bars.
   --  @exception Error A file cannot be written, the manifest would exceed
   --  `Max_Manifest_Bytes`, or an intraday retrieval precedes its start.
   procedure Finish
     (Writer : in out Run; Config : Requests.Request; Rows : Pages.Symbol_Bars.Map;
      Total : Natural; Started, Retrieved : String; Currency_Reported : Boolean;
      Missing : out Strings.Vector);
   --  Path the archive will have once published.
   --  @param Writer Started writer.
   --  @return `run-XXXXXX` in the resolved output directory, with the
   --  temporary directory's suffix.
   function Final_Path (Writer : Run) return String;
   --  Renames the temporary directory to `Final_Path`, never replacing an
   --  existing path.
   --  @param Writer Finished writer.
   --  @exception Error The final path exists or the rename fails; the
   --  temporary directory is then removed at finalization.
   procedure Publish (Writer : in out Run);

private
   use Ada.Strings.Unbounded;

   --  @field Before_Write Test hook called before each file write, or null.
   --  @field Temporary Private `.incomplete-XXXXXX` directory being
   --    written; empty before `Start` and after publication.
   --  @field Final_Name Directory name the run is published under.
   --  @field Hashes SHA-256 digests of the raw pages written so far, for
   --    the manifest.
   type Run (Before_Write : access procedure (Path : String)) is
     limited new Ada.Finalization.Limited_Controlled with record
      Temporary, Final_Name : Unbounded_String;
      Hashes : Strings.Vector;
   end record;

   --  Deletes an unpublished temporary directory, best effort, so an
   --  abandoned or failed run leaves no partial dataset. If deletion
   --  fails, the `.incomplete-` name still marks it incomplete. A
   --  published run is never touched.
   --  @param Writer Writer being finalized.
   overriding procedure Finalize (Writer : in out Run);
end Alpaca.Datasets;