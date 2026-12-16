--  SPDX-License-Identifier: Apache-2.0
--  Offline qualification: minute_probe MODE DB CONFIG SNAPSHOT. Read fake
--  transport steps on stdin. Exit nonzero on invalid input or failed checks.
--  See docs/tasks/ALPACA-005.md. No production network transport is linked.

with Ada.Calendar.Formatting;
with Ada.Command_Line; use Ada.Command_Line;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Alpaca.Collector; use Alpaca.Collector;
with Alpaca.Sync; use Alpaca.Sync;
with Alpaca.Test_Transport; use Alpaca.Test_Transport;
with Market.Storage.SQLite;

procedure Minute_Probe is
   Mode : constant String := Argument (1);
   Config : constant Settings := Load (Argument (3));
   Snapshot : constant Planning.Timestamp := Argument (4);
   DB : Market.Storage.SQLite.Connection;
   Start : Time;
   procedure Measure (Name : String) is
   begin
      Put_Line (Name & To_Duration (Ada.Real_Time.Clock - Start)'Image);
   end Measure;

   procedure Inspect is
      P : Alpaca.Sync.Minutes.Minute_Plan;
      Total : Natural := 0;
   begin
      Start := Ada.Real_Time.Clock;
      P := Plan_Minutes (DB, Config, Snapshot);
      Measure ("plan");
      Put_Line ("counts" & P.Totals.Expected'Image & P.Totals.Existing'Image & P.Totals.Missing'Image &
                P.Totals.Deferred'Image & P.Windows.Last_Index'Image & P.Queries'Image & P.Rows'Image);
      Put_Line ("gap_bytes" & Integer'Image (Alpaca.Sync.Minutes.Gap'Size / 8));
      if Mode = "bench" then
         Start := Ada.Real_Time.Clock;
         for Item of P.Windows loop
            Total := Total + Alpaca.Sync.Minutes.Count_Missing (DB, Item, Config.Minute_Bounds.Query_Rows);
         end loop;
         Measure ("recheck");
         pragma Assert (Total = P.Totals.Missing);
      end if;
      if Mode = "plan" then
         for Item of P.Windows loop
            Put_Line ("gap " & To_String (Item.Key.Symbol) & " " & Item.First & " " & Item.Last &
                      Item.Minutes'Image & " " & Item.Eligible_At);
         end loop;
      end if;
   end Inspect;

   procedure Execute is
      use Ada.Calendar;
      Count : constant Natural := Natural'Value (Get_Line);
      Steps : aliased Script := (1 .. Count => (At_Seconds => 0.0, others => <>));
      Watch : aliased Fake_Clock;
      procedure During (Call : Positive) is
      begin
         if Call = 1 and then Mode = "close" then
            DB.Close;
         elsif Call = 1 and then Mode = "pause" then
            Put_Line ("transport");
            Flush;
            Skip_Line;
         end if;
      end During;
      Client : Fake_HTTP (Watch'Access, Steps'Access, During'Access);
      procedure Before (Provenance, Archive : String) is
         pragma Unreferenced (Provenance, Archive);
      begin
         if Mode = "rewind" then
            Watch.Wall_Start := Watch.Wall_Start - 1.0;
         end if;
      end Before;
   begin
      Watch.Wall_Start := Formatting.Value (Snapshot (1 .. 10) & ' ' & Snapshot (12 .. 19), Time_Zone => 0);
      for Step of Steps loop
         Step.At_Seconds := Duration'Value (Get_Line);
         Step.Elapsed := Duration'Value (Get_Line);
         Step.Token := To_Unbounded_String (Get_Line);
         Step.Reply.Result := Received;
         Step.Reply.Status := Natural'Value (Get_Line);
         Step.Reply.Content := To_Unbounded_String (Get_Line);
      end loop;
      Start := Ada.Real_Time.Clock;
      declare
         R : constant Result := Synchronize (DB, Config, Client, Watch, Before'Access);
      begin
         Measure ("sync");
         Put_Line ("result " & R.Status'Image & " " & R.Failure'Image & R.Completed_Archives'Image &
                   R.Imported_Datasets'Image & R.Empty_Archives'Image & R.HTTP_Attempts'Image & R.New_Bars'Image &
                   R.Remaining'Image & " " & R.Remaining_Known'Image & Client.Calls'Image);
         pragma Assert (not Client.Bad_Query, "unexpected HTTP query");
         pragma Assert (not Client.Bad_Time, "unexpected HTTP spacing");
      end;
   end Execute;

   --  Advance past the global deadline at the first planning checkpoint.
   type Expiring is new Fake_Clock with null record;
   Reads : Natural := 0;
   overriding function Monotonic (Timer : Expiring) return Time is
   begin
      Reads := Reads + 1;
      return Timer.Current + Seconds (if Reads > 1 then 3601 else 0);
   end Monotonic;
begin
   DB.Open (Argument (2), (if Mode in "plan" | "bench" | "readonly" then Storage.Read_Only else Storage.Read_Write));
   if Mode in "plan" | "bench" then
      begin
         Inspect;
      exception
         when Planning.Limit_Exceeded => Measure ("reject");
      end;
   elsif Mode = "expire" then
      declare
         Watch : Expiring;
         Timer : aliased Fake_Clock;
         Steps : aliased constant Script := (1 .. 0 => <>);
         Client : Fake_HTTP (Timer'Access, Steps'Access, null);
         R : constant Result := Synchronize (DB, Config, Client, Watch);
      begin
         pragma Assert (R.Failure = Budget_Exhausted and not R.Remaining_Known and Client.Calls = 0);
      end;
   else
      Execute;
   end if;
   DB.Close;
   if Mode = "bench" then
      declare
         Proc : File_Type;
      begin
         Open (Proc, In_File, "/proc/self/status");
         while not End_Of_File (Proc) loop
            declare
               Line : constant String := Get_Line (Proc);
            begin
               if Line'Length >= 6 and then Line (1 .. 6) = "VmHWM:" then
                  Put_Line (Line);
               end if;
            end;
         end loop;
         Close (Proc);
      end;
   end if;
exception
   when Planning.Limit_Exceeded => Put_Line ("rejected");
end Minute_Probe;
