--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Fixtures;

package Market.Data_Access.Exports is
   --  Normalized dataset export, schema 1 (`export_dataset`): the worker
   --  encodes the CSV of a verified archive with its acquisition
   --  provenance, and a client verifies the whole reply in memory before
   --  anything uses it. `docs/data-access.md` describes the format, the
   --  identity digest and the limits.

   --  Export schema version.
   Schema_Version : constant := 1;
   --  Export format identifier; it becomes the dataset's parser on import.
   Parser : constant String := "market-normalized-export/1+sparrow_json/1.0.0";

   --  Failures that `Decode` reports: `Unsupported_Export`, an unsupported
   --  protocol or export schema version, or a request the service called
   --  invalid (an older service); `Export_Denied`, export is disabled by
   --  the administrator; `Service_Busy`, the service is busy;
   --  `Export_Failed`, the run is unavailable or the worker failed or ran
   --  out of time.
   Unsupported_Export, Export_Denied, Service_Busy, Export_Failed : exception;

   --  Provenance of an exported dataset.
   --  @field Run_ID Source run ID, six ASCII letters or digits, without
   --  the `run-` prefix.
   --  @field Manifest_SHA256 Lowercase hexadecimal SHA-256 of the source
   --  manifest.
   --  @field Source_Parser Parser of the source manifest,
   --  `alpaca-stock-bars/1+sparrow_json/1.0.0`.
   --  @field Build Build of the source collector: `market-alpaca/` then 1
   --  or more ASCII letters, digits, `.`, `_`, `+` or `-`, at most 256
   --  characters in all.
   --  @field Manifest_Schema Schema version of the source manifest, 1.
   --  @field Started_At Collection start, canonical UTC.
   --  @field Retrieved_At Retrieval time, canonical UTC, not before
   --  Started_At.
   --  @field Asof Symbol-mapping date, years 1901 to 2399.
   --  @field Pages Source response pages, 1 to 10.
   --  @field Observations Bars, 1 to `Max_Bars`.
   type Acquisition is record
      Run_ID, Manifest_SHA256, Source_Parser, Build : Unbounded_String;
      Manifest_Schema : Positive;
      Started_At, Retrieved_At, Asof : Unbounded_String;
      Pages, Observations : Positive;
   end record;

   --  Encode a worker response body after archive verification. The listener
   --  adds the protocol envelope. CSV is the exact checked archive buffer.
   --  Source and CSV are validated again: the CSV must hold exactly
   --  `Observations` Alpaca, SIP, raw bars of at most `Max_Symbols`
   --  symbols, in symbol order. The body has the members `ok`,
   --  `disposition`, `verified_at`, `dataset_sha256`, `dataset` (the
   --  canonical provenance document) and `csv`.
   --  @param Source Provenance of the verified archive.
   --  @param CSV Exact `bars.csv` bytes of the archive.
   --  @param Verified_At Verification time, canonical UTC.
   --  @return The response body, without `v` and `request_id`.
   --  @exception Invalid_Message Source, CSV or Verified_At is invalid, or
   --  the body would exceed the response budget.
   function Encode (Source : Acquisition; CSV, Verified_At : String) return String;

   --  A fully verified export: its provenance, its canonical provenance
   --  document and its bars.
   type Dataset (<>) is private;
   --  Verify the envelope, provenance document and entire CSV in memory.
   --  Invalid, unsupported, and failed responses do not yield a Dataset.
   --  A success reply needs exactly its eight members and the 19 members
   --  of `dataset` with their fixed values; the run ID must be the one
   --  requested, `dataset_sha256` must be the SHA-256 of the canonical
   --  document rebuilt from the decoded fields, and the CSV must match
   --  `normalized_csv_sha256` and `observation_count`. A failure reply's
   --  `category`
   --  selects the exception.
   --  @param Reply Response from `Client.Exchange`.
   --  @param Requested_ID Run ID that was requested.
   --  @return The verified export.
   --  @exception Invalid_Message The reply is malformed or inconsistent, or
   --  Requested_ID is not a run ID.
   --  @exception Unsupported_Export The protocol or export schema version
   --  is not 1, or the service rejected the request as invalid.
   --  @exception Export_Denied Export is disabled.
   --  @exception Service_Busy The service is busy.
   --  @exception Export_Failed The run is unavailable or the worker failed
   --  or timed out.
   function Decode (Reply, Requested_ID : String) return Dataset;
   --  Provenance of an export.
   --  @param Item Verified export.
   --  @return Its acquisition fields.
   function Source (Item : Dataset) return Acquisition;
   --  Canonical provenance document of an export: compact JSON whose
   --  SHA-256 is the dataset identity.
   --  @param Item Verified export.
   --  @return The document.
   function Provenance (Item : Dataset) return Unbounded_String;
   --  Bars of an export.
   --  @param Item Verified export.
   --  @return The bars, in CSV order.
   function Rows (Item : Dataset) return Fixtures.Bar_Vectors.Vector;

private
   --  Only `Decode` builds a dataset, after verifying the document and the
   --  CSV against each other.
   --  @field Origin Acquisition fields.
   --  @field Document Canonical provenance document.
   --  @field Observations Validated bars, in CSV order.
   type Dataset is record
      Origin : Acquisition;
      Document : Unbounded_String;
      Observations : Fixtures.Bar_Vectors.Vector;
   end record;
end Market.Data_Access.Exports;