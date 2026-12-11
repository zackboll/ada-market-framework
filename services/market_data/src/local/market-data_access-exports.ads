--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Fixtures;

package Market.Data_Access.Exports is
   Schema_Version : constant := 1;
   Parser : constant String := "market-normalized-export/1+sparrow_json/1.0.0";

   Unsupported_Export, Export_Denied, Service_Busy, Export_Failed : exception;

   type Acquisition is record
      Run_ID, Manifest_SHA256, Source_Parser, Build : Unbounded_String;
      Manifest_Schema : Positive;
      Started_At, Retrieved_At, Asof : Unbounded_String;
      Pages, Observations : Positive;
   end record;

   --  Encode a worker response body after archive verification. The listener
   --  adds the protocol envelope. CSV is the exact checked archive buffer.
   function Encode (Source : Acquisition; CSV, Verified_At : String) return String;

   type Dataset (<>) is private;
   --  Verify the envelope, provenance document and entire CSV in memory.
   --  Invalid, unsupported, and failed responses do not yield a Dataset.
   function Decode (Reply, Requested_ID : String) return Dataset;
   function Source (Item : Dataset) return Acquisition;
   function Provenance (Item : Dataset) return Unbounded_String;
   function Rows (Item : Dataset) return Fixtures.Bar_Vectors.Vector;

private
   type Dataset is record
      Origin : Acquisition;
      Document : Unbounded_String;
      Observations : Fixtures.Bar_Vectors.Vector;
   end record;
end Market.Data_Access.Exports;