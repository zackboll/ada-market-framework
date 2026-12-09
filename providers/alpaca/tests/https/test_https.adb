--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar;
with Ada.Command_Line; use Ada.Command_Line;
with Ada.Environment_Variables;
with Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Alpaca;
with Alpaca.Collector; use Alpaca.Collector;
with Alpaca.HTTPS; use Alpaca.HTTPS;
with Alpaca.Requests;

procedure Test_HTTPS is
   Timeout : constant Duration := Duration'Value (Argument (4));
   Cap : constant Positive := Positive'Value (Argument (5));
   Mode : constant String := Argument (6);
   Connection : Client;
   Reply : Response;

   procedure Emit (Value : Response) is
   begin
      Put_Line ("result=" & Value.Result'Image & " status=" & Alpaca.Image (Value.Status) &
                " bytes=" & Alpaca.Image (Length (Value.Content)));
      Put_Line ("retry=" & To_String (Value.Retry_After));
      Put_Line ("reset=" & To_String (Value.Rate_Reset));
      Put_Line ("binary=" & Boolean'Image (Value.Content = "a" & ASCII.NUL & "bc"));
   end Emit;

   procedure Concurrent_Transfers is
      protected Results is
         procedure Record_Result (OK : Boolean);
         function Passed return Natural;
      private
         Count : Natural := 0;
      end Results;
      protected body Results is
         procedure Record_Result (OK : Boolean) is
         begin
            if OK then
               Count := Count + 1;
            end if;
         end Record_Result;
         function Passed return Natural is (Count);
      end Results;
      task type Worker;
      task body Worker is
         Local : Client;
         Answer : Response;
         OK : Boolean := True;
      begin
         for Cycle in 1 .. 4 loop
            Local.Get ("case=partial", Timeout, Cap, Answer);
            OK := OK and Answer.Result = Transient and Length (Answer.Content) = 0;
            Local.Get ("case=parallel", Timeout, Cap, Answer);
            OK := OK and Answer.Result = Received and Answer.Status = 200 and
              Answer.Content = "a" & ASCII.NUL & "bc";
         end loop;
         Results.Record_Result (OK);
      end Worker;
   begin
      declare
         Workers : array (1 .. 4) of Worker;
      begin
         null;
      end; --  Await termination before checking results.
      if Results.Passed /= 4 then
         raise Program_Error with "concurrent transfer checks failed";
      end if;
      Put_Line ("concurrent=OK");
   end Concurrent_Transfers;

   procedure Collect_Synthetic is
      use Ada.Real_Time;
      type Test_Clock is new Alpaca.Collector.Clock with record
         Offset : Time_Span := Time_Span_Zero;
      end record;
      overriding function Monotonic (Timer : Test_Clock) return Time is (Ada.Real_Time.Clock + Timer.Offset);
      overriding function Wall (Timer : Test_Clock) return Ada.Calendar.Time is (Ada.Calendar.Clock);
      overriding procedure Sleep_Until (Timer : in out Test_Clock; Until_Time : Time) is
      begin
         Timer.Offset := Timer.Offset + (Until_Time - Monotonic (Timer));
      end Sleep_Until;
      Timer : Test_Clock;
      Config : constant Alpaca.Requests.Request := Alpaca.Requests.Load (Argument (7));
      Archive : constant String := Argument (8);
   begin
      Check_Environment (Connection, Alpaca.Requests.Provenance (Config), Archive);
      declare
         Run : constant Completed_Run := Collect (Config, Archive, Connection, Timer);
      begin
         Put_Line ("bars=" & Alpaca.Image (Run.Bars));
      end;
   end Collect_Synthetic;
begin
   if Mode = "preflight" then
      Check_Environment (Connection, Argument (7), Argument (8));
      Check_Environment (Argument (7), Argument (8));
      Put_Line ("preflight=OK");
   elsif Mode = "snapshot" then
      Check_Environment (Connection, "synthetic", ".");
      --  Deliberate serial, test-only rotation after the operation is bound.
      Ada.Environment_Variables.Set ("APCA_API_KEY_ID", "rotated-not-the-snapshot");
      Ada.Environment_Variables.Set ("APCA_API_SECRET_KEY", "rotated-secret-not-the-snapshot");
      Connection.Get ("case=ok", Timeout, Cap, Reply);
      Emit (Reply);
      Connection.Get ("case=echo", Timeout, Cap, Reply);
      Emit (Reply);
      Ada.Environment_Variables.Set ("SSLKEYLOGFILE", "should-not-be-created");
      Connection.Get ("case=ok", Timeout, Cap, Reply);
      Emit (Reply);
   elsif Mode = "concurrent" then
      Concurrent_Transfers;
   elsif Mode = "collect" then
      Collect_Synthetic;
   else
      Connection.Get (Argument (7), Timeout, Cap, Reply);
      Emit (Reply);
   end if;
exception
   when Alpaca.Error => Put_Line ("preflight=REJECTED");
end Test_HTTPS;