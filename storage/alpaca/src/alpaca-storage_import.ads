--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded;
with Alpaca.Requests;
with Market.Fixtures;
with Market.Storage;

package Alpaca.Storage_Import is
   --  Offline verification and import of a completed collector archive
   --  (`run-XXXXXX`, written by `Alpaca.Datasets`) into a `Market.Storage`
   --  database. Each file is read once and the checked bytes are the bytes
   --  used: the exact directory inventory (`manifest.json`, `bars.csv`,
   --  `raw` and exactly the recorded pages); the manifest's identity,
   --  request, times, counts, symbol summaries and SHA-256 digests; each raw
   --  page through `Alpaca.Pages`, with a null token only on the last page
   --  and no repeated token; and `bars.csv`, whose rows must equal the
   --  decoded bars exactly. Symbolic links and non-regular files are
   --  rejected. The manifest version and parser must match the request's
   --  typed profile. The last requested minute must end no later than
   --  `started_at`, and `started_at` must not follow `retrieved_at`.
   --  Used by `market-storage import`, `Alpaca.Sync` and the
   --  local market-data service; `docs/storage.md` describes the import
   --  policy. This is an internal component, not a supported library API.

   --  The archive is not a valid, readable completed run. The message is
   --  one fixed category, such as `invalid_run_layout`, `sha256_mismatch`,
   --  `raw_csv_mismatch`, `invalid_dataset_content` or `run_unreadable`.
   Invalid_Dataset : exception;

   --  Outcome of a verified run.
   --  @field Has_Observations Whether the run has bars; a run without bars
   --  is verified but not imported.
   --  @field Rows Bars in the run.
   --  @field Pages Raw response pages.
   --  @field Missing_Symbols Requested symbols without bars.
   --  @field Storage Result of `Market.Storage.Database.Import_Dataset`.
   type Result (Has_Observations : Boolean := True) is record
      Rows : Natural;
      Pages : Positive;
      Missing_Symbols : Natural;
      case Has_Observations is
         when True => Storage : Market.Storage.Import_Result;
         when False => null;
      end case;
   end record;

   --  Offline only. The operator must keep the run directory unchanged
   --  during import. No files are created or changed in the run directory.
   --  Check, if supplied, sees the fully verified request and rows before any
   --  DB write. A verified zero-row run never calls Import_Dataset.
   --
   --  Verifies the run, then imports its bars as one dataset (provider
   --  `Alpaca`, feed `SIP`, adjustment `Raw`, currency `USD` and the verified
   --  request's timeframe and `asof`) with the run ID, parser, build,
   --  times, page and row counts, and the exact manifest bytes as its
   --  manifest.
   --  @param DB Destination database.
   --  @param Directory The run directory, named `run-` and six letters or
   --  digits; trailing slashes are ignored.
   --  @param Not_Before Optional canonical UTC lower bound for started_at.
   --  An earlier acquisition raises Invalid_Dataset before any DB write.
   --  @param Check Called with the request and the bars in `bars.csv`
   --  order, or null. An exception it raises stops the import and
   --  propagates, except that `Error` and `Market.Bars.Invalid_Bar` become
   --  `Invalid_Dataset`.
   --  @return The counts, and the storage result when the run has bars.
   --  @exception Invalid_Dataset The run is invalid or cannot be read.
   --  @exception Conflict (Market.Storage.Conflict) A bar differs from a
   --  stored one; nothing was imported. The other exceptions of
   --  `Import_Dataset` propagate as well.
   function Import_Run
     (DB : in out Market.Storage.Database'Class; Directory : String;
      Check : access procedure (Config : Requests.Request; Rows : Market.Fixtures.Bar_Vectors.Vector) := null;
      Not_Before : String := "")
      return Result;

   --  Run the same offline verification without storage or returning the
   --  manifest. Visit receives only the validated request and normalized bars.
   --  @param Directory The `run-XXXXXX` directory.
   --  @param Visit Called once, with the request and the bars in
   --  `bars.csv` order.
   --  @exception Invalid_Dataset The run is invalid or cannot be read.
   procedure Verify_Run
     (Directory : String;
      Visit : not null access procedure
        (Config : Requests.Request; Rows : Market.Fixtures.Bar_Vectors.Vector));

   --  Provenance fields of a verified run, for the service's normalized
   --  export.
   --  @field Manifest_SHA256 Lowercase hexadecimal SHA-256 of the manifest
   --  bytes.
   --  @field Manifest_Schema_Version Verified manifest schema version, 1 or 2.
   --  @field Parser Manifest `parser`.
   --  @field Build Manifest `build`.
   --  @field Started_At Manifest `started_at`, canonical UTC.
   --  @field Retrieved_At Manifest `retrieved_at`, canonical UTC.
   --  @field Pages Raw response pages.
   --  @field Observations Bars in `bars.csv`.
   type Acquisition is record
      Manifest_SHA256 : String (1 .. 64);
      Manifest_Schema_Version : Positive;
      Parser, Build : Ada.Strings.Unbounded.Unbounded_String;
      Started_At, Retrieved_At : String (1 .. 20);
      Pages : Positive;
      Observations : Natural;
   end record;

   --  Service export view: owner-only archive, exact checked CSV bytes, and
   --  selected acquisition fields. Never returns raw pages or manifest bytes.
   --  Verifies the run as `Verify_Run` does. The run and `raw` directories
   --  must also be owned by the user with mode 0700, and every file read
   --  must be a regular file owned by the user, with one link and no group
   --  or other permissions. Daily-only exporters must check the request's
   --  typed timeframe before encoding a daily export.
   --  @param Directory The `run-XXXXXX` directory.
   --  @param Visit Called once, with the request, the acquisition fields
   --  and the exact `bars.csv` bytes.
   --  @exception Invalid_Dataset The run is invalid or cannot be read, or a
   --  file is not private.
   --  @exception Unsafe_Path (Market.Filesystem.Unsafe_Path) The run or
   --  `raw` directory is not private.
   procedure Verify_Private_Run
     (Directory : String;
      Visit : not null access procedure
        (Config : Requests.Request; Source : Acquisition; CSV : String));
end Alpaca.Storage_Import;