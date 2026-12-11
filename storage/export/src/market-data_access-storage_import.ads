--  SPDX-License-Identifier: Apache-2.0

with Market.Data_Access.Exports;
with Market.Storage;

package Market.Data_Access.Storage_Import is
   --  The opaque Dataset can only be obtained by fully validating a response.
   function Import_Dataset
     (DB : in out Storage.Database'Class; Item : Exports.Dataset) return Storage.Import_Result;
end Market.Data_Access.Storage_Import;