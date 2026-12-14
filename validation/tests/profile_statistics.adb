--  SPDX-License-Identifier: Apache-2.0
--  Benchmark a bounded synthetic case: SOURCE REPLICATES BLOCK PAIRED.
--  Prints monotonic stage timings and identity evidence; nonzero on failure.

with Ada.Calendar; use Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Command_Line; use Ada.Command_Line;
with Ada.Real_Time;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest.Money;
with Market.Collection;
with Market.Validation.Statistics.Bootstrap;

procedure Profile_Statistics is
   package S renames Market.Validation.Statistics;
   package B renames S.Bootstrap;
   package M renames Market.Backtest.Money;
   use type Ada.Real_Time.Time, M.Amount;
   subtype Supported_Count is Positive range 1 .. 1_260;
   subtype Supported_Replicates is Positive range 1 .. 10_000;
   N : constant Supported_Count := Supported_Count'Value (Argument (1));
   R : constant Supported_Replicates := Supported_Replicates'Value (Argument (2));
   Block : constant Supported_Count := Supported_Count'Value (Argument (3));
   Paired : constant Boolean := Boolean'Value (Argument (4));
   Initial : constant M.Amount := 10_000;
   First : constant Time := Ada.Calendar.Formatting.Time_Of (2020, 1, 1);
   Funding : constant Market.Collection.Timestamp := "2020-01-01T14:30:00Z";
   C : constant B.Configuration :=
     (1, 2, 2, (if Block = 1 then B.Independent else B.Circular_Block), R, N, Block, 271_828, 252,
      S.Reject_Stale, 5_000, False, (1 => 9_500), (5_000, 9_500), ((B.Negative_Return, 0), (B.Negative_Excess, 0)));
   Limit : constant B.Budget := (1_260, 10_000, 1_260, 12_600_000, 3, 2, 0, 211_000);
   T : aliased B.Timings;
   function Series (Passive : Boolean) return S.Performance.Observations is
   begin
      return Values : S.Performance.Observations (1 .. N) do
         for I in Values'Range loop
            declare
               Day : constant Market.Collection.Date := Ada.Calendar.Formatting.Image (First + Duration (86_400 * I)) (1 .. 10);
               Cycle : constant Natural := I mod 63;
               Equity : constant M.Amount := Initial + M.Amount (13 * I - 22 * Cycle +
                 (if Passive then I mod 7 else 9 * (I mod 17)));
            begin
               Values (I) := (Day, Day & "T21:00:00Z", Equity, False);
            end;
         end loop;
      end return;
   end Series;
   Data : constant S.Source := (if Paired then S.Capture_Paired (Initial, Initial, Funding, Series (False),
      Series (True), 252, 252, S.Reject_Stale, N) else S.Capture (Initial, Funding, Series (False), 252, S.Reject_Stale, N));
   Begin_Time : constant Ada.Real_Time.Time := Ada.Real_Time.Clock;
   Experiment : constant B.Result := B.Run (Data, C, Limit, T'Access);
   Elapsed : constant Duration := Ada.Real_Time.To_Duration (Ada.Real_Time.Clock - Begin_Time);
   function Peak_RSS return Natural is
      Status : File_Type;
   begin
      Open (Status, In_File, "/proc/self/status");
      while not End_Of_File (Status) loop
         declare
            Line : constant String := Get_Line (Status);
         begin
            if Line'Length >= 6 and then Line (1 .. 6) = "VmHWM:" then
               Close (Status);
               for I in 7 .. Line'Last loop
                  if Line (I) in '0' .. '9' then
                     for J in I + 1 .. Line'Last loop
                        if Line (J) not in '0' .. '9' then
                           return Natural'Value (Line (I .. J - 1));
                        end if;
                     end loop;
                  end if;
               end loop;
               raise Program_Error with "invalid Linux VmHWM";
            end if;
         end;
      end loop;
      Close (Status);
      raise Program_Error with "Linux VmHWM not available";
   end Peak_RSS;
begin
   Put_Line (T.Sampling'Image & T.Analysis'Image & T.Sorting'Image & Elapsed'Image &
             B.Payload_Bytes (Experiment)'Image & Peak_RSS'Image);
   Put_Line (B.Index_Identity (Experiment) & " " & B.Identity (Experiment));
end Profile_Statistics;