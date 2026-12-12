--  SPDX-License-Identifier: Apache-2.0

with Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Data_Access.Protocol;

package Market.Data_Access.Coordinator is
   Max_Days : constant := 366;
   Max_Attempts : constant := 10;
   Deadline_Seconds : constant := 120;
   Admission_Capacity : constant := 128;

   type Submission is private;
   function Decode_Submission (Text : String) return Submission;
   function Decode_Job_Reference (Text : String) return String;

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
                     Capacity, Wrong_Job, Wrong_Phase, Stopping);
   type Action is (Collect, Import_Data, Probe, Stop);
   type Work_Item is private;
   type Ledger is private;

   protected type Coordinator is
      procedure Submit (Item : Submission; Result : out Decision);
      procedure Import_Current (ID : String; Result : out Decision);
      procedure Acknowledge (ID : String; Result : out Decision);
      procedure Check_Service (Result : out Decision);
      function View return Snapshot;
      procedure Shutdown;

      --  Worker-only operations. Exactly one caller of Work, owned by the composition.
      entry Take (Item : out Work_Item);
      procedure Finish (Item : Work_Item; Next : Job; Run_ID : Unbounded_String;
                        Service : Service_State := Unchecked; Policy : Export_State := Unchecked);
   private
      Data : Snapshot;
      Records : Ledger;
      Current_Slot : Natural := 0;
      Run : Unbounded_String;
      Started : Ada.Real_Time.Time := Ada.Real_Time.Time_First;
      Halt : Boolean := False;
   end Coordinator;

   --  Blocks on the coordinator, performs one IPC or import stage at a time,
   --  then exits on Shutdown. No locks are held across IPC or database work.
   procedure Work (This : in out Coordinator; Socket_Path, Database_Path : String);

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
   end record;
   type Slots is array (1 .. Admission_Capacity) of Submission;
   type Ledger is record
      Items : Slots;
      Used : Natural := 0;
   end record;
end Market.Data_Access.Coordinator;