--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Text_IO;
with Market.Backtest.Costs;
with Market.Bars;
with Market.Collection.Calendars;
with Market.Reference.Buy_Hold;
with Market.Reference.Cash;
with Market.Reference.Dual_SMA;
with Market.Reference.RSI;
with Market.Replay.SQLite;
with Market.Storage;
with Market.Strategies;
with Research_Config;
with Research_Report;

procedure Market_Backtest_Main is
   use Ada.Command_Line;
   use Ada.Text_IO;
   use Research_Config;
   use U;
   package B renames Market.Bars;
   package C renames Market.Collection;
   package Out_Report renames Research_Report;
   Mode : Out_Report.Format := Out_Report.Readable;

   procedure Fail (Code : String) is
   begin
      Put_Line (Standard_Error, "market-backtest: " & Code);
      Set_Exit_Status (Failure);
   end Fail;

   procedure Simulate (Input : not null access constant R.Snapshot; Settings : Configuration) is
      procedure Execute (Self : in out Market.Strategies.Strategy'Class) is
         Result : constant P.Result := P.Run (Input, Self, Settings.Schedule, Settings.Finance);
      begin
         Out_Report.Write (Result, Settings, Mode);
      end Execute;
   begin
      case Settings.Strategy.Kind is
         when Cash =>
            declare
               Self : Market.Reference.Cash.Instance;
            begin
               Execute (Self);
            end;
         when Buy_Hold =>
            declare
               Self : Market.Reference.Buy_Hold.Instance;
            begin
               Market.Reference.Buy_Hold.Configure (Self, Settings.Strategy.Buy);
               Execute (Self);
            end;
         when Dual_SMA =>
            declare
               Self : Market.Reference.Dual_SMA.Instance;
            begin
               Market.Reference.Dual_SMA.Configure (Self, Settings.Strategy.SMA);
               Execute (Self);
            end;
         when RSI =>
            declare
               Self : Market.Reference.RSI.Instance;
            begin
               Market.Reference.RSI.Configure (Self, Settings.Strategy.RSI_Settings);
               Execute (Self);
            end;
      end case;
   end Simulate;

   procedure Demo is
      Settings : Configuration (1, 6);
      Input : aliased R.Snapshot;
      Sessions : C.Session_Lists.Vector;
      Days : constant array (1 .. 6) of C.Date :=
        ("2000-01-03", "2000-01-04", "2000-01-05", "2000-01-06", "2000-01-07", "2000-01-10");
      Prices : constant array (Days'Range) of B.Price := (12.0, 11.0, 10.0, 8.25, 15.5, 13.0);

      procedure Read
        (Key : Market.Storage.Series; First, Last : C.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : Market.Storage.Series; Item : B.Bar))
      is
         Read_Count : Natural := 0;
      begin
         for Index in Days'Range loop
            declare
               Stamp : constant C.Timestamp := Days (Index) & "T05:00:00Z";
               Price : constant B.Price := Prices (Index);
            begin
               if Stamp >= First and then Stamp <= Last then
                  Visit (Key, B.Create (To_String (Key.Symbol), Stamp, Price, Price, Price, Price,
                                        0.0, Key.Provider, Key.Feed, Key.Adjustment));
                  Read_Count := Read_Count + 1;
                  exit when Read_Count = Limit;
               end if;
            end;
         end loop;
      end Read;
   begin
      Settings.Keys (1) := (B.Synthetic, To_Unbounded_String ("INVENTED"), B.Synthetic_Feed, B.Raw,
                            To_Unbounded_String ("1Day"), To_Unbounded_String ("USD"), To_Unbounded_String ("2000-01-01"));
      Settings.Scope := (Days (1), Days (3), Days (6), Days (6) & "T23:59:59Z", R.Require_Complete);
      Settings.Finance := (10_000_000_000, 2.0, (25_000_000, 10), 15, P.Cash_Constrained_Next_Open, 252);
      Settings.Strategy := (RSI, (2, 30.0, 70.0, 1.25));
      for Index in Days'Range loop
         Sessions.Append (C.Session'(Days (Index), Days (Index) & "T05:00:00Z", Days (Index) & "T21:10:00Z"));
         Settings.Schedule (Index) := (Days (Index), Days (Index) & "T14:30:00Z");
      end loop;
      R.Admit (Input, Settings.Scope, C.Create_Calendar ("invented-research-demo-v1", "UTC", Days (1), Days (6),
                                                         Sessions, Days'Length), Settings.Keys, Read'Access);
      Simulate (Input'Access, Settings);
   end Demo;

   procedure Run_Private (Path : String) is
      Settings : constant Configuration := Read_Private (Path);
      Calendar : constant C.Calendars.Snapshot := C.Calendars.Read_Private (To_String (Settings.Calendar_Path));
      Input : aliased R.Snapshot;
   begin
      Validate_Schedule (Settings.Scope, Calendar.Calendar, Settings.Schedule);
      R.SQLite.Capture (Input, To_String (Settings.Database), Settings.Scope, Calendar.Calendar, Settings.Keys);
      Simulate (Input'Access, Settings);
   end Run_Private;

   procedure Help is
   begin
      Put_Line ("Usage: market-backtest --config /absolute/private/research.json [--json | --trace]");
      Put_Line ("       market-backtest --demo [--json | --trace]");
      Put_Line ("       market-backtest --help");
      Put_Line ("Read-only offline daily research. --trace streams canonical bytes instead of a summary.");
   end Help;

   function Select_Format (First_Optional : Positive) return Boolean is
   begin
      if Argument_Count < First_Optional then
         return True;
      elsif Argument_Count = First_Optional and then Argument (First_Optional) = "--json" then
         Mode := Out_Report.JSON;
         return True;
      elsif Argument_Count = First_Optional and then Argument (First_Optional) = "--trace" then
         Mode := Out_Report.Trace;
         return True;
      end if;
      return False;
   end Select_Format;
begin
   if Argument_Count = 1 and then Argument (1) = "--help" then
      Help;
   elsif Argument_Count >= 1 and then Argument (1) = "--demo" and then Select_Format (2) then
      Demo;
   elsif Argument_Count >= 2 and then Argument (1) = "--config" and then Select_Format (3) then
      Run_Private (Argument (2));
   else
      Fail ("invalid_arguments (see --help)");
   end if;
exception
   when Invalid_Config => Fail ("invalid_research_configuration");
   when E : Invalid_Schedule =>
      --  Only application-owned constant messages can reach this handler.
      Fail ("invalid_opening_schedule " & Ada.Exceptions.Exception_Message (E));
   when C.Calendars.Invalid_Calendar => Fail ("invalid_private_calendar");
   when Market.Storage.Unsafe_Path | Market.Storage.Invalid_Database | Market.Storage.Database_Failure |
        Market.Storage.Busy => Fail ("sqlite_capture_failed");
   when R.Incomplete_Coverage => Fail ("incomplete_replay_coverage");
   when R.Invalid_Request | R.Invalid_Observation | R.Limit_Exceeded => Fail ("replay_admission_failed");
   when BT.Costs.Invalid_Execution_Price => Fail ("invalid_simulated_execution_price");
   when others => Fail ("research_run_failed");
end Market_Backtest_Main;