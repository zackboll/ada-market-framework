--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar;
with Ada.Characters.Handling;
with Ada.Command_Line; use Ada.Command_Line;
with Ada.Real_Time;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Alpaca.Collector;
with Alpaca.HTTPS;
with Alpaca.Requests;
with Alpaca.Sync;
with Alpaca.Times;
with Market.Bars;
with Market.Collection;
with Market.Storage; use Market.Storage;
with Market.Storage.SQLite;

--  `market-sync` (`gpr/market_sync_cli.gpr`): calendar-based incremental
--  collection from Alpaca into the SQLite database. See
--  `docs/incremental-collection.md`.
--
--  Usage: `market-sync plan --db DATABASE --config CONFIG.json [--details]`
--  opens the database read-only and reports the coverage plan without
--  contacting the provider; `market-sync sync
--  --db DATABASE --config CONFIG.json` collects and imports the missing
--  windows (`Alpaca.Sync.Synchronize`). Results are `key=value` lines.
--
--  Exit status: 0 complete or planned; 1 failed (`failure=CATEGORY` on
--  standard error); 2 invalid arguments; 3 no work; 4 gaps remain.
procedure Market_Sync_CLI is
   use type Alpaca.Requests.Bar_Timeframe;
   package Sync renames Alpaca.Sync;
   package Planning renames Market.Collection;
   package Bars renames Market.Bars;
   use type Sync.Failure_Kind;

   type System_Clock is new Alpaca.Collector.Clock with null record;
   overriding function Monotonic (Timer : System_Clock) return Ada.Real_Time.Time is (Ada.Real_Time.Clock);
   overriding function Wall (Timer : System_Clock) return Ada.Calendar.Time is (Ada.Calendar.Clock);
   overriding procedure Sleep_Until (Timer : in out System_Clock; Until_Time : Ada.Real_Time.Time) is
   begin
      delay until Until_Time;
   end Sleep_Until;

   Syntax_Error : exception;
   procedure Usage (File : File_Type) is
   begin
      Put_Line (File, "Usage: market-sync plan --db DATABASE --config CONFIG.json [--details]");
      Put_Line (File, "       market-sync sync --db DATABASE --config CONFIG.json");
      Put_Line (File, "Exit: 0 complete/plan, 1 failed, 2 syntax, 3 no work, 4 unresolved.");
   end Usage;

   procedure Metric (Name : String; Value : Natural) is
   begin
      Put_Line (Name & "=" & Alpaca.Image (Value));
   end Metric;

   procedure Summary (Totals : Planning.Coverage; Windows : Natural; Intraday : Boolean := False) is
   begin
      if Intraday then
         Metric ("scheduled", Totals.Expected + Totals.Deferred);
         Metric ("eligible", Totals.Expected);
      else
         Metric ("expected", Totals.Expected);
      end if;
      Metric ("existing", Totals.Existing);
      Metric ("missing", Totals.Missing);
      Metric ("deferred", Totals.Deferred);
      Metric ("windows", Windows);
   end Summary;

   procedure Reject (Category : String) is
   begin
      Put_Line (Standard_Error, "failure=" & Category);
      Set_Exit_Status (Failure);
   end Reject;

   DB_Path, Config_Path : Unbounded_String;
   Is_Plan, Details : Boolean := False;
   Position : Positive := 2;
begin
   if Argument_Count = 1 and then Argument (1) = "--help" then
      Usage (Standard_Output);
      return;
   end if;
   if Argument_Count not in 5 .. 6 or else Argument (1) not in "plan" | "sync" then
      raise Syntax_Error;
   end if;
   Is_Plan := Argument (1) = "plan";
   while Position <= Argument_Count loop
      declare
         Flag : constant String := Argument (Position);
      begin
         if Flag = "--details" and then Is_Plan and then not Details then
            Details := True;
            Position := Position + 1;
         elsif Position < Argument_Count and then Argument (Position + 1)'Length > 0 then
            if Flag = "--db" and then Length (DB_Path) = 0 then
               DB_Path := To_Unbounded_String (Argument (Position + 1));
            elsif Flag = "--config" and then Length (Config_Path) = 0 then
               Config_Path := To_Unbounded_String (Argument (Position + 1));
            else
               raise Syntax_Error;
            end if;
            Position := Position + 2;
         else
            raise Syntax_Error;
         end if;
      end;
   end loop;
   if Length (DB_Path) = 0 or else Length (Config_Path) = 0 then
      raise Syntax_Error;
   end if;

   declare
      Config : constant Sync.Settings := Sync.Load (To_String (Config_Path));
      DB : SQLite.Connection;
      Intraday : constant Boolean := Config.Profile = Alpaca.Requests.One_Minute;
   begin
      DB.Open (To_String (DB_Path), (if Is_Plan then Read_Only else Read_Write));
      if Is_Plan and then Intraday then
         declare
            package M renames Sync.Minutes;
            Snapshot : constant Planning.Timestamp := Alpaca.Times.UTC_Image (Ada.Calendar.Clock);
            Plan : constant M.Minute_Plan := Sync.Plan_Minutes (DB, Config, Snapshot);
         begin
            Summary (Plan.Totals, Plan.Windows.Last_Index, True);
            if Details then
               Put_Line ("calendar=" & M.Identity (Config.Schedule) & " timezone=" & M.Timezone (Config.Schedule) &
                         " sha256=" & M.Exact_Byte_Digest (Config.Schedule));
               Put_Line ("snapshot=" & Snapshot & " eligibility_delay_seconds=" & Alpaca.Image (Config.Lag));
               for Detail of Plan.By_Series loop
                  Put_Line ("series symbol=" & To_String (Detail.Key.Symbol) &
                            " provider=alpaca feed=sip adjustment=raw timeframe=1Min currency=USD asof=" &
                            To_String (Detail.Key.Asof));
               end loop;
               for Item of Plan.Windows loop
                  Put_Line ("window symbol=" & To_String (Item.Key.Symbol) & " start=" & Item.First &
                            " end=" & Item.Last & " minutes=" & Alpaca.Image (Item.Minutes));
               end loop;
            end if;
         end;
      elsif Is_Plan then
         declare
            Plan : constant Planning.Plan := Sync.Plan (DB, Config, Alpaca.Times.UTC_Image (Ada.Calendar.Clock));
         begin
            Summary (Plan.Totals, Natural (Plan.Windows.Length));
            if Details then
               Put_Line ("calendar=" & Planning.Identity (Config.Calendar) &
                         " timezone=" & Planning.Timezone (Config.Calendar));
               for Item of Plan.Windows loop
                  Put_Line ("window symbol=" & To_String (Item.Key.Symbol) &
                            " provider=" & Bars.Image (Item.Key.Provider) & " feed=" & Bars.Image (Item.Key.Feed) &
                            " adjustment=" & Bars.Image (Item.Key.Adjustment) &
                            " timeframe=" & To_String (Item.Key.Timeframe) & " currency=" & To_String (Item.Key.Currency) &
                            " asof=" & To_String (Item.Key.Asof) &
                            " start=" & Planning.Session_At (Config.Calendar, Item.First).Label_UTC &
                            " end=" & Planning.Session_At (Config.Calendar, Item.Last).Label_UTC &
                            " sessions=" & Alpaca.Image (Item.Last - Item.First + 1));
               end loop;
            end if;
         end;
      else
         declare
            Client : Alpaca.HTTPS.Client;
            Timer : System_Clock;
            procedure Check_Environment (Provenance, Archive : String) is
            begin
               Alpaca.HTTPS.Check_Environment (Client, Provenance, Archive);
            end Check_Environment;
            Result : constant Sync.Result := Sync.Synchronize
              (DB, Config, Client, Timer, Check_Environment'Access);
         begin
            Summary (Result.Initial, Result.Windows, Intraday);
            Metric ("completed_archives", Result.Completed_Archives);
            Metric ("imported_datasets", Result.Imported_Datasets);
            Metric ("empty_archives", Result.Empty_Archives);
            Metric ("http_attempts", Result.HTTP_Attempts);
            Put_Line ("new_bars=" & Ada.Strings.Fixed.Trim (Market.Storage.Count'Image (Result.New_Bars), Ada.Strings.Left));
            if Result.Remaining_Known then
               Metric ("remaining", Result.Remaining);
            else
               Put_Line ("remaining=unknown");
            end if;
            Put_Line ("disposition=" & Ada.Characters.Handling.To_Lower (Result.Status'Image));
            case Result.Status is
               when Sync.Complete => null;
               when Sync.No_Work => Set_Exit_Status (3);
               when Sync.Incomplete => Set_Exit_Status (4);
               when Sync.Failed => Reject (Ada.Characters.Handling.To_Lower (Result.Failure'Image));
            end case;
         end;
      end if;
   end;
exception
   when Syntax_Error =>
      Usage (Standard_Error);
      Set_Exit_Status (2);
   when Sync.Invalid_Configuration | Planning.Invalid_Input => Reject ("invalid_configuration");
   when Planning.Limit_Exceeded => Reject ("planning_limit_exceeded");
   when Unsafe_Path | Invalid_Input | Invalid_Database | Busy | Database_Failure => Reject ("storage_failure");
   when others => Reject ("local_failure");
end Market_Sync_CLI;