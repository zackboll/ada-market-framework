--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded;
with Alpaca.Requests;
with Market.Fixtures;
with Market.Storage;

package Alpaca.Storage_Import is
   Invalid_Dataset : exception;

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
   function Import_Run
     (DB : in out Market.Storage.Database'Class; Directory : String;
      Check : access procedure (Config : Requests.Request; Rows : Market.Fixtures.Bar_Vectors.Vector) := null)
      return Result;

   --  Run the same offline verification without storage or returning the
   --  manifest. Visit receives only the validated request and normalized bars.
   procedure Verify_Run
     (Directory : String;
      Visit : not null access procedure
        (Config : Requests.Request; Rows : Market.Fixtures.Bar_Vectors.Vector));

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
   procedure Verify_Private_Run
     (Directory : String;
      Visit : not null access procedure
        (Config : Requests.Request; Source : Acquisition; CSV : String));
end Alpaca.Storage_Import;