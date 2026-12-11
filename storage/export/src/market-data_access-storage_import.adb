--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Bars;

package body Market.Data_Access.Storage_Import is
   function Import_Dataset
     (DB : in out Storage.Database'Class; Item : Exports.Dataset) return Storage.Import_Result is
      Source : constant Exports.Acquisition := Exports.Source (Item);
      Metadata : constant Storage.Dataset_Metadata :=
        (Provider => Bars.Alpaca, Run_ID => To_Unbounded_String ("run-") & Source.Run_ID,
         Parser => To_Unbounded_String (Exports.Parser), Build => Source.Build,
         Schema_Version => Exports.Schema_Version, Started_At => Source.Started_At,
         Retrieved_At => Source.Retrieved_At, Pages => Source.Pages, Rows => Source.Observations,
         Manifest => Exports.Provenance (Item));
   begin
      return DB.Import_Dataset (Metadata, Bars.SIP, Bars.Raw, "1Day", "USD", To_String (Source.Asof),
                                Exports.Rows (Item));
   end Import_Dataset;
end Market.Data_Access.Storage_Import;