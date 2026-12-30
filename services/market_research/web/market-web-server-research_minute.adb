--  SPDX-License-Identifier: Apache-2.0

with Ada.Unchecked_Deallocation;
with Market.Backtest.Intraday;
with Market.Backtest.Money;
with Market.Bars;
with Market.Collection;
with Market.Indicators;
with Market.Storage;
with Market.Web.API; use Market.Web.API;
with Market.Web.Queries;
with Market.Web.Server.Research_Host;
with Market.Web.Server.Research_Json; use Market.Web.Server.Research_Json;
with Research_Config.Minute; use Research_Config.Minute;
with Research_Jobs;
with Research_Report.Minute;
with Research_Results.Minute;
with Sparrow.Http; use Sparrow.Http;
with Sparrow.Http.Responses; use Sparrow.Http.Responses;
with Sparrow.Json.Builders; use Sparrow.Json.Builders;

package body Market.Web.Server.Research_Minute is
   package Config renames Research_Config.Minute;
   package Results renames Research_Results.Minute;
   package R renames Research_Config.R;
   package BT renames Research_Config.BT;
   package M renames BT.Money;
   use type Market.Storage.Series, R.Missing_Policy, R.Phase, BT.Side, MP.Disposition, MF.Ratio;
   use Research_Config.U;

   type Settings_Access is access Config.Configuration;
   procedure Free is new Ada.Unchecked_Deallocation (Config.Configuration, Settings_Access);
   Approved : Settings_Access;
   Calendar : MC.Schedule;

   --  The optional `benchmark` member, with the startup ID of its series.
   procedure Write_Benchmark (Json : in out Builder; Choice : MB.Definition) is
      procedure Write_ID (Key : Market.Storage.Series) is
      begin
         for ID in Approved.Keys'Range loop
            if Approved.Keys (ID) = Key then
               Count (Json, "series", ID);
            end if;
         end loop;
      end Write_ID;
   begin
      Json.Key ("benchmark");
      Json.Begin_Object;
      case Choice.Mode is
         when MB.Cash => Text (Json, "mode", "cash");
         when MB.Fixed_Shares =>
            Text (Json, "mode", "fixed_shares");
            Write_ID (Choice.Key);
            Text (Json, "shares", Research_Report.Shares (Choice.Shares));
         when MB.Allocated_Capital =>
            Text (Json, "mode", "allocated_capital");
            Write_ID (Choice.Key);
            Count (Json, "allocation_bps", Choice.Allocation);
      end case;
      Json.End_Object;
   end Write_Benchmark;

   procedure Write_Settings (Json : in out Builder; Settings : Config.Configuration) is
   begin
      Json.Key ("settings");
      Json.Begin_Object;
      Count (Json, "schema_version", 2);
      Text (Json, "replay_start", Settings.Scope.First);
      Text (Json, "evaluation_start", Settings.Scope.Evaluation_Start);
      Text (Json, "replay_end", Settings.Scope.Last);
      Text (Json, "missing_policy", (if Settings.Scope.Missing = R.Allow_Missing then "allow-missing" else "complete"));
      Text (Json, "starting_capital", M.Image (Settings.Finance.Starting_Capital));
      Text (Json, "maximum_target_quantity", Research_Report.Shares (Settings.Finance.Ceiling));
      Text (Json, "fixed_commission", M.Image (Settings.Finance.Commission.Fixed));
      Count (Json, "commission_bps", Settings.Finance.Commission.Rate);
      Count (Json, "slippage_bps", Settings.Finance.Slippage);
      Count (Json, "sessions_per_year", Settings.Frequency);
      Write_Strategy (Json, Settings.Strategy);
      Write_Selection (Json, Approved.Keys, Settings.Keys);
      if Settings.Benchmark.Enabled then
         Write_Benchmark (Json, Settings.Benchmark.Choice);
      end if;
      Json.End_Object;
   end Write_Settings;

   --  Scheduled size of a selection, including one too large to run.
   procedure Write_Size (Json : in out Builder; Settings : Config.Configuration) is
      Size : constant Geometry := Measure (Settings.Scope, Calendar);
   begin
      Json.Key ("size");
      Json.Begin_Object;
      Count (Json, "releases", Size.Releases);
      Count (Json, "warmup_releases", Size.Warm_Up);
      Json.Member ("slots", Long_Long_Integer (Size.Releases) * Long_Long_Integer (Settings.Series));
      Json.Member ("runnable", Fits (Size, Settings.Series));
      Json.End_Object;
   end Write_Size;

   procedure Write_Applied (Json : in out Builder; Item : Config.Configuration) is
   begin
      Json.Begin_Object;
      Count (Json, "schema_version", 2);
      Write_Settings (Json, Item);
      Write_Size (Json, Item);
      Json.End_Object;
   end Write_Applied;

   procedure Write_Configuration (Json : in out Builder; Instance : String) is
   begin
      Json.Begin_Object;
      Count (Json, "schema_version", 2);
      Text (Json, "mode", "minute");
      Text (Json, "instance", Instance);
      Json.Key ("approved_series");
      Json.Begin_Array;
      for Value of Approved.Keys loop
         Write_Key (Json, Value);
      end loop;
      Json.End_Array;
      Json.Key ("calendar");
      Json.Begin_Object;
      Text (Json, "calendar_id", MC.Identity (Calendar));
      Text (Json, "timezone", MC.Timezone (Calendar));
      Text (Json, "from_date", MC.First_Date (Calendar));
      Text (Json, "through_date", MC.Last_Date (Calendar));
      Count (Json, "intervals", MC.Interval_Count (Calendar));
      Text (Json, "sha256", MC.Exact_Byte_Digest (Calendar));
      Json.End_Object;
      Count (Json, "availability_lag_seconds", Approved.Scope.Lag);
      Text (Json, "availability_cutoff", Approved.Scope.Availability_Cutoff);
      Json.Key ("limits");
      Json.Begin_Object;
      Count (Json, "series", R.Max_Series);
      Count (Json, "releases", Max_Releases);
      Count (Json, "slots", Max_Slots);
      Json.End_Object;
      Write_Settings (Json, Approved.all);
      Write_Size (Json, Approved.all);
      Json.End_Object;
   end Write_Configuration;

   function Identity (Item : Results.Result) return String is (Item.Identity);

   --  Observational stage times of the comparison, as measured natively.
   procedure Write_Times (Json : in out Builder; Item : Results.Result) is
      procedure Time (Name : Sparrow.UTF8_String; Value : Duration) is
      begin
         Json.Member (Name, Long_Long_Integer (Value * 1_000));
      end Time;
      use type Results.Comparison_Access;
   begin
      if Item.Comparison /= null then
         Time ("benchmark_admission", Item.Profile.Admission);
         Time ("benchmark_simulation", Item.Profile.Execution);
         Time ("benchmark_analysis", Item.Profile.Analysis.Construction + Item.Profile.Analysis.Analytics);
         Time ("benchmark_identity", Item.Profile.Analysis.Identity);
      end if;
   end Write_Times;

   function Execute
     (Item : Config.Configuration;
      Progress : not null access procedure (Current : Research_Jobs.Phase)) return Results.Result_Access is
     (Results.Execute (Item, Calendar, Progress));

   function Select_Browser (JSON : String) return Config.Configuration is
     (Config.Select_Scope (Approved.all, Calendar, JSON));

   procedure Serve_Result
     (Route : Research_Route; Query : String; Data : Results.Result_Access;
      Check : not null access procedure (ID : String); Reply : in out Response) is separate;

   package Host is new Market.Web.Server.Research_Host
     (Settings => Config.Configuration, Result => Results.Result, Result_Access => Results.Result_Access,
      Version => 2, Identity => Identity, Free => Results.Free, Execute => Execute,
      Select_Scope => Select_Browser, Write_Configuration => Write_Configuration,
      Write_Applied => Write_Applied, Serve_Result => Serve_Result,
      Write_Times => Write_Times);

   procedure Run (Config_Path, Token_Path : String; Port : Listening_Port := 8081) is
   begin
      Approved := new Config.Configuration'(Config.Read_Private (Config_Path));
      Calendar := Read_Calendar (To_String (Approved.Calendar_Path));
      if Measure (Approved.Scope, Calendar).Releases = 0 then
         raise Startup_Failure;
      end if;
      Host.Run (Token_Path, To_String (Approved.Database), Port, Minute => True);
      Free (Approved);
   exception
      when others =>
         Free (Approved);
         raise Startup_Failure;
   end Run;
end Market.Web.Server.Research_Minute;
