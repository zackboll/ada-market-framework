--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar.Formatting;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Alpaca.Collector; use Alpaca.Collector;

package Alpaca.Test_Transport is
   Secret : constant String := "synthetic-never-save-secret";
   Epoch : constant Ada.Calendar.Time := Ada.Calendar.Formatting.Time_Of
     (2024, 1, 2, 5, 0, 0, Time_Zone => 0);
   type Fake_Clock is new Collector.Clock with record
      Current : Time := Time_First;
      Wall_Start : Ada.Calendar.Time := Epoch;
   end record;
   overriding function Monotonic (Timer : Fake_Clock) return Time is (Timer.Current);
   overriding function Wall (Timer : Fake_Clock) return Ada.Calendar.Time;
   overriding procedure Sleep_Until (Timer : in out Fake_Clock; Until_Time : Time);

   type Step is record
      Reply : Response;
      Token : Unbounded_String;
      At_Seconds : Duration;
      Elapsed : Duration := 0.0;
   end record;
   type Script is array (Positive range <>) of Step;
   type Fake_HTTP (Timer : access Fake_Clock; Steps : access constant Script;
                   Before_Reply : access procedure (Call : Positive)) is new Transport with record
      Calls : Natural := 0;
      Base_Query : Unbounded_String;
      Last_Timeout : Duration := 0.0;
      Cap : Natural := 0;
      Bad_Query, Bad_Time, Extra_Call : Boolean := False;
   end record;
   overriding procedure Get
     (Client : in out Fake_HTTP; Query : String; Timeout : Duration;
      Max_Bytes : Positive; Reply : out Response);
end Alpaca.Test_Transport;