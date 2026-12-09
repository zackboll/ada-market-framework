--  SPDX-License-Identifier: Apache-2.0

with Market.Storage;

package Alpaca.Storage_Import is
   Invalid_Dataset : exception;

   type Result is record
      Storage : Market.Storage.Import_Result;
      Rows, Pages : Positive;
      Missing_Symbols : Natural;
   end record;

   --  Offline only. The operator must keep the run directory unchanged
   --  during import. No files are created or changed in the run directory.
   function Import_Run (DB : in out Market.Storage.Database'Class; Directory : String) return Result;
end Alpaca.Storage_Import;