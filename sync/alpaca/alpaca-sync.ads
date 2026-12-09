--  SPDX-License-Identifier: Apache-2.0

with Alpaca.Collector;
with Alpaca.Requests;
with Market.Collection;
with Market.Storage;

package Alpaca.Sync is
   package Planning renames Market.Collection;
   package Storage renames Market.Storage;

   Invalid_Configuration : exception;
   Max_HTTP_Attempts : constant := 10_000;
   Max_Seconds : constant := 3_600;

   type Settings is record
      Calendar : Planning.Session_Calendar;
      Targets : Planning.Series_Lists.Vector;
      From_Date, Through_Date : Planning.Date;
      Archive : Storage.Text;
      Plan_Bounds : Planning.Bounds;
      Request_Bounds : Requests.Limits;
      Page_Limit : Positive;
      Total_Attempts, Total_Seconds : Positive;
   end record;

   function Load (Path : String) return Settings;
   function Plan
     (DB : Storage.Database'Class; Config : Settings; Now_UTC : Planning.Timestamp) return Planning.Plan;
   --  Item must be a window from Plan for this configuration.
   function Request_For (Config : Settings; Item : Planning.Window) return Requests.Request;

   type Disposition is (Complete, No_Work, Incomplete, Failed);
   type Failure_Kind is
     (None, Environment_Rejected, Collection_Failed, Unexpected_Observations,
      Invalid_Archive, Import_Conflict, Storage_Failure, Budget_Exhausted, Local_Failure);
   type Result is record
      Status : Disposition := Failed;
      Failure : Failure_Kind := None;
      Initial : Planning.Coverage;
      Windows, Completed_Archives, Imported_Datasets, Empty_Archives, HTTP_Attempts : Natural := 0;
      New_Bars : Storage.Count := 0;
      Remaining : Natural := 0;
      Remaining_Known : Boolean := True;
   end record;

   --  Replan using one wall-clock snapshot. Each archive is independently
   --  imported; a failed window stops further collection. Before_Collect is
   --  optional production preflight (e.g. credential/TLS environment checks).
   function Synchronize
     (DB : in out Storage.Database'Class; Config : Settings; Client : in out Collector.Transport'Class;
      Timer : in out Collector.Clock'Class;
      Before_Collect : access procedure (Provenance, Archive : String) := null) return Result;
end Alpaca.Sync;