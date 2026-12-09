--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar;
with Ada.Real_Time;
with Ada.Strings.Unbounded;
with Alpaca.Requests;

package Alpaca.Collector is
   use Ada.Strings.Unbounded;

   type Outcome is (Received, Transient, Permanent, Too_Large, Unsafe_Response);
   type Response is record
      Result : Outcome := Permanent;
      Status : Natural := 0;
      Content, Retry_After, Rate_Reset : Unbounded_String;
   end record;

   type Transport is limited interface;
   --  One request only, with no automatic retry or redirect. Implementations
   --  must bound receipt and honor the monotonic timeout passed by Collect.
   procedure Get
     (Client : in out Transport; Query : String; Timeout : Duration;
      Max_Bytes : Positive; Reply : out Response) is abstract;

   type Clock is limited interface;
   function Monotonic (Timer : Clock) return Ada.Real_Time.Time is abstract;
   function Wall (Timer : Clock) return Ada.Calendar.Time is abstract;
   procedure Sleep_Until (Timer : in out Clock; Until_Time : Ada.Real_Time.Time) is abstract;

   Work_Limit : exception;
   type Work_Budget is limited private;
   function Start_Budget (Timer : Clock'Class; Attempts, Seconds : Positive) return Work_Budget;
   function Attempts_Used (Budget : Work_Budget) return Natural;
   procedure Check_Budget (Budget : Work_Budget; Timer : Clock'Class);

   type Completed_Run is record
      Directory : Unbounded_String;
      Missing : Strings.Vector;
      Bars : Natural;
   end record;

   --  The optional hook is for offline fault injection. It runs immediately
   --  before a file is created, with its temporary path, never on publication.
   --  A shared budget uses the same clock across runs and retains the previous
   --  attempt's spacing. Allow_Empty publishes valid zero-row responses.
   function Collect
     (Config : Requests.Request; Output_Dir : String; Client : in out Transport'Class;
      Timer : in out Clock'Class; Before_Write : access procedure (Path : String) := null;
      Budget : access Work_Budget := null; Allow_Empty : Boolean := False)
      return Completed_Run;

private
   type Work_Budget is limited record
      Deadline, Next_Request : Ada.Real_Time.Time;
      Limit : Positive := 1;
      Used : Natural := 0;
   end record;
end Alpaca.Collector;