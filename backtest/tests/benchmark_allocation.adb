--  SPDX-License-Identifier: Apache-2.0

with Ada.Real_Time;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest.Allocation;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Bars;
with Market.Strategies;
with Replay_Test_Data;

procedure Benchmark_Allocation is
   package D renames Replay_Test_Data;
   package R renames D.R;
   package C renames D.C;
   package BT renames Market.Backtest;
   package A renames BT.Allocation;
   package M renames BT.Money;
   package P renames BT.Portfolios;
   package S renames Market.Strategies;
   use type M.Amount, Ada.Real_Time.Time;

   Limits : constant A.Configuration := (500, 9_000, 1_000, 2.0, (1, 1), 10);
   type Consumer is limited new P.Account_Strategy with record
      Calls : Natural := 0;
   end record;
   overriding procedure Start (Self : in out Consumer) is null;
   overriding procedure Finish (Self : in out Consumer; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Account_Release
     (Self : in out Consumer; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set);

   overriding procedure On_Account_Release
     (Self : in out Consumer; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set)
   is
      Requests : A.Request_List (1 .. R.Max_Series);
   begin
      Self.Calls := Self.Calls + 1;
      for Slot in Requests'Range loop
         Requests (Slot) := (Slot, R.Key_At (Batch, Slot), (if Self.Calls mod 2 = 1 then 2.0 else 0.0), 0);
      end loop;
      declare
         Plan : constant A.Allocation_Plan := A.Plan (Account, Batch, Limits, Requests);
      begin
         pragma Assert (A.Instrument_Count (Plan) = R.Max_Series);
         pragma Assert (A.Projected (Plan).Cost_Known and A.Projected (Plan).Exposure_Known);
         if Self.Calls = 1 then
            Put_Line ("inline plan bytes=" & Natural'Image (Plan'Size / 8) &
                      " request bytes=" & Natural'Image (Requests'Size / 8));
         end if;
         for Slot in Requests'Range loop
            declare
               Row : constant A.Allocation_Row := A.Allocation_At (Plan, Slot);
            begin
               if Row.Publish.Present then
                  S.Set_Target (Decisions, Slot, Requests (Slot).Key, Row.Publish.Shares);
               end if;
            end;
         end loop;
      end;
   end On_Account_Release;

   Calendar : constant C.Session_Calendar := D.Schedule (R.Max_Sessions);
   Schedule : BT.Execution_Schedule (1 .. R.Max_Sessions);
   Input : aliased R.Snapshot;
   Strategy : Consumer;
begin
   for I in Schedule'Range loop
      declare
         Day : constant C.Date := C.Session_At (Calendar, I).Day;
      begin
         Schedule (I) := (Day, Day & "T14:30:00Z");
      end;
   end loop;
   D.Generate (Input, D.Settings (Calendar), Calendar, D.Keys (R.Max_Series));
   declare
      Start : constant Ada.Real_Time.Time := Ada.Real_Time.Clock;
      Run : constant P.Result := P.Run_With_Account
        (Input'Access, Strategy, Schedule, (M.Parse ("100000"), 2.0, (0, 0), 0, P.Cash_Constrained_Next_Open, 252));
      Elapsed : constant Duration := Ada.Real_Time.To_Duration (Ada.Real_Time.Clock - Start);
   begin
      pragma Assert (Strategy.Calls = R.Max_Sessions);
      pragma Assert (P.Event_Count (Run) = R.Max_Observations - R.Max_Series);
      Put_Line ("plans=" & Strategy.Calls'Image & " fills=" & P.Event_Count (Run)'Image &
                " runner seconds=" & Elapsed'Image);
   end;
end Benchmark_Allocation;