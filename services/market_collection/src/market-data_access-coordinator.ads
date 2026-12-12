--  SPDX-License-Identifier: Apache-2.0

with Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Collection.Calendars;
with Market.Data_Access.Protocol;

package Market.Data_Access.Coordinator is
   Max_Days : constant := 366;
   Max_Attempts : constant := 10;
   Deadline_Seconds : constant := 120;
   Admission_Capacity : constant := 128;

   type Submission is private;
   function Decode_Submission (Text : String) return Submission;
   function Decode_Job_Reference (Text : String) return String;

   package Planning renames Market.Collection;
   Batch_Windows : constant := 64;
   Batch_Seconds : constant := 3_600;
   Batch_Attempts : constant := Batch_Windows * Max_Attempts;
   Page_Size : constant := 16;
   type Sync_Phase is (No_Plan, Planning_Queued, Building, Review, Batch_Queued,
                       Rechecking, Fetching, Exporting, Writing, More_Batches,
                       Completed, Unresolved_Gaps, Operator_Stopped, Budget_Exhausted,
                       Service_Rejected, Export_Required, Import_Error, Outcome_Unknown,
                       Coverage_Unknown, Planning_Failed, Retry_Queued);
   function Active (State : Sync_Phase) return Boolean;
   type Reference is record
      ID : Unbounded_String;
      Operation : Natural := 0;
   end record;
   type Batch_Reference is record
      Operation : Reference;
      First, Last : Positive;
   end record;
   function Decode_Plan_Request (Text : String) return Submission;
   function Decode_Reference (Text : String) return Reference;
   function Decode_Batch (Text : String) return Batch_Reference;
   type Sync_View is record
      ID : Unbounded_String;
      Operation : Natural := 0;
      Scope : Protocol.Request (Protocol.Collect);
      Snapshot_UTC : Planning.Timestamp := (others => ' ');
      State : Sync_Phase := No_Plan;
      Category : Unbounded_String;
      Totals : Planning.Coverage;
      By_Series : Planning.Coverage_Lists.Vector;
      Windows, Completed_Windows, Skipped, New_Bars, Attempts, Batch_Attempts, Elapsed_MS : Natural := 0;
      Current_Window, Batch_First, Batch_Last, Remaining_Gaps : Natural := 0;
      Stop_Requested, Can_Import, Gaps_Known : Boolean := False;
   end record;
   type Window_Page is record
      ID : Unbounded_String;
      Total : Natural := 0;
      Items : Planning.Window_Lists.Vector;
   end record;

   type Phase is (Idle, Accepted, Collecting, Collection_Completed,
                  Collection_Failed, Collection_Outcome_Unknown, Import_Accepted,
                  Importing, Awaiting_Export_Authorization, Import_Completed, Import_Failed);
   type Service_State is (Unchecked, Available, Busy, Unavailable);
   type Export_State is (Unchecked, Enabled, Disabled);
   type Job is record
      ID : Unbounded_String;
      State : Phase := Idle;
      Requested, Received, Missing, Observations, Attempts, Elapsed_MS, New_Bars : Natural := 0;
      Category : Unbounded_String;
      Already_Imported : Boolean := False;
   end record;
   type Snapshot is record
      Current : Job;
      Service : Service_State := Unchecked;
      Export_Policy : Export_State := Unchecked;
      Probing : Boolean := False;
   end record;

   type Decision is (Admitted, Duplicate, Retired, Identifier_Conflict, Occupied,
                     Capacity, Wrong_Job, Wrong_Phase, Stopping, Outside_Calendar);
   type Action is (Collect, Import_Data, Probe, Stop, Plan_Sync, Run_Batch, Retry_Sync_Import);
   type Work_Item is private;
   type Ledger is private;

   subtype Seconds_Limit is Positive range 1 .. Batch_Seconds;
   subtype Attempt_Limit is Positive range Max_Attempts .. Batch_Attempts;
   protected type Coordinator is
      --  Trusted startup only, before the worker/listener start.
      procedure Configure (Seconds : Seconds_Limit; Attempts : Attempt_Limit);
      function Attempt_Budget (Windows : Natural) return Natural;
      function Time_Budget return Seconds_Limit;
      procedure Submit (Item : Submission; Result : out Decision);
      procedure Import_Current (ID : String; Result : out Decision);
      procedure Acknowledge (ID : String; Result : out Decision);
      procedure Check_Service (Result : out Decision);
      function View return Snapshot;
      procedure Shutdown;

      procedure Plan (Item : Submission; First, Last : Planning.Date; Result : out Decision);
      procedure Execute (Ref : Batch_Reference; Result : out Decision);
      procedure Stop_Batch (Ref : Reference; Result : out Decision);
      procedure Retry_Import (Ref : Reference; Result : out Decision);
      procedure Retire_Plan (Ref : Reference; Result : out Decision);
      function Synchronization return Sync_View;
      function Windows (ID : String; Offset : Natural) return Window_Page;

      --  Worker-only operations. Exactly one caller of Work, owned by the composition.
      entry Take (Item : out Work_Item);
      procedure Finish (Item : Work_Item; Next : Job; Run_ID : Unbounded_String;
                        Service : Service_State := Unchecked; Policy : Export_State := Unchecked);
      procedure Publish_Plan (Result : in out Planning.Plan; At_UTC : Planning.Timestamp; Category : String);
      function Next_Window return Planning.Window;
      procedure Admit_Stage (Stage : Sync_Phase; Server_Stopping : not null access function return Boolean;
                             Admitted : out Boolean);
      procedure Record_Collection (Result : Job; Run_ID : Unbounded_String);
      procedure Record_Recheck (Gaps : Natural);
      procedure Record_Import (New_Bars : Natural);
      procedure Record_Window (Gaps : Natural; Skipped : Boolean);
      procedure End_Batch (State : Sync_Phase; Category : String := "");
   private
      Data : Snapshot;
      Records : Ledger;
      Current_Slot : Natural := 0;
      Run : Unbounded_String;
      Started : Ada.Real_Time.Time := Ada.Real_Time.Time_First;
      Halt : Boolean := False;
      Sync : Sync_View;
      Planned : Planning.Window_Lists.Vector;
      Sync_Run : Unbounded_String;
      Collected : Job;
      Sync_Records : Ledger;
      Last_Action : Action := Stop;
      Stale_Coverage : Boolean := False;
      Prior_Window_Gaps, Reserved_Attempts : Natural := 0;
      Last_Batch_First, Last_Batch_Last : Natural := 0;
      Time_Limit : Seconds_Limit := Batch_Seconds;
      Work_Limit : Attempt_Limit := Batch_Attempts;
      Sync_Started : Ada.Real_Time.Time := Ada.Real_Time.Time_First;
      Sync_Deadline : Ada.Real_Time.Time := Ada.Real_Time.Time_First;
   end Coordinator;

   --  Blocks on the coordinator, performs one IPC or import stage at a time,
   --  then exits on Shutdown. No locks are held across IPC or database work.
   procedure Work (This : in out Coordinator; Socket_Path, Database_Path : String;
                   Calendar : Planning.Calendars.Snapshot;
                   Server_Stopping : not null access function return Boolean);

private
   type Submission is record
      ID : Unbounded_String;
      Request : Protocol.Request (Protocol.Collect);
      Canonical : Unbounded_String;
   end record;
   type Work_Item is record
      Kind : Action := Stop;
      Input : Submission;
      Current : Job;
      Run_ID : Unbounded_String;
      Sync_UTC : Planning.Timestamp := (others => ' ');
      Batch_Last : Natural := 0;
   end record;
   type Slots is array (1 .. Admission_Capacity) of Submission;
   type Ledger is record
      Items : Slots;
      Used : Natural := 0;
   end record;
end Market.Data_Access.Coordinator;