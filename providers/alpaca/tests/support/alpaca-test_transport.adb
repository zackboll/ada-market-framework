--  SPDX-License-Identifier: Apache-2.0

package body Alpaca.Test_Transport is
   use type Ada.Calendar.Time;

   overriding function Wall (Timer : Fake_Clock) return Ada.Calendar.Time is
     (Timer.Wall_Start + To_Duration (Timer.Current - Time_First));

   overriding procedure Sleep_Until (Timer : in out Fake_Clock; Until_Time : Time) is
   begin
      pragma Assert (Until_Time > Timer.Current);
      Timer.Current := Until_Time;
   end Sleep_Until;

   overriding procedure Get
     (Client : in out Fake_HTTP; Query : String; Timeout : Duration;
      Max_Bytes : Positive; Reply : out Response) is
   begin
      Client.Calls := Client.Calls + 1;
      Client.Last_Timeout := Timeout;
      Client.Cap := Max_Bytes;
      if Client.Calls > Client.Steps'Length then
         Client.Extra_Call := True;
         raise Program_Error with Secret;
      end if;
      declare
         Expected : Step renames Client.Steps (Client.Calls);
      begin
         Client.Bad_Query := Client.Bad_Query or else Query /= To_String (Client.Base_Query & Expected.Token);
         Client.Bad_Time := Client.Bad_Time or else
           To_Duration (Client.Timer.Current - Time_First) /= Expected.At_Seconds;
         Client.Timer.Current := Client.Timer.Current + To_Time_Span (Expected.Elapsed);
         if Client.Before_Reply /= null then
            Client.Before_Reply (Client.Calls);
         end if;
         Reply := Expected.Reply;
      end;
   end Get;
end Alpaca.Test_Transport;