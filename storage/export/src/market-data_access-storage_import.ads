--  SPDX-License-Identifier: Apache-2.0

with Market.Data_Access.Exports;
with Market.Storage;

package Market.Data_Access.Storage_Import is
   --  Import of a normalized export from the local market-data service
   --  (`market_storage_export.gpr`), used by `market-storage import-export`
   --  and the collection terminal. It maps a verified
   --  `Market.Data_Access.Exports.Dataset` to one
   --  `Market.Storage` dataset. The export format is described in
   --  `docs/data-access.md` and the command in `docs/storage.md`. This is
   --  an internal component, not a supported library API.

   --  The opaque Dataset can only be obtained by fully validating a response.
   --  Imports the export's bars as one dataset: provider `Alpaca`, feed
   --  `SIP`, adjustment `Raw`, timeframe `1Day`, currency `USD` and the
   --  export's `asof`. The dataset's run ID is `run-` followed by the
   --  export's run ID; its parser and schema version are those of the
   --  export format, its build, times and counts those of the source
   --  archive, and its manifest is the export's provenance document, so an
   --  export and its original archive are different datasets of the same
   --  bars.
   --  @param DB Destination database.
   --  @param Item Verified export.
   --  @return The disposition and the number of bars not stored before.
   --  @exception Conflict (Market.Storage.Conflict) A bar differs from a
   --  stored one; nothing was imported. The other exceptions of
   --  `Import_Dataset` propagate as well.
   function Import_Dataset
     (DB : in out Storage.Database'Class; Item : Exports.Dataset) return Storage.Import_Result;
end Market.Data_Access.Storage_Import;