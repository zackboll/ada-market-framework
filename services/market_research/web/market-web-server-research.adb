--  SPDX-License-Identifier: Apache-2.0

with Ada.Unchecked_Deallocation;
with Market.Backtest.Money;
with Market.Bars;
with Market.Collection.Calendars;
with Market.Storage;
with Market.Web.API; use Market.Web.API;
with Market.Web.Queries;
with Market.Web.Server.Research_Host;
with Market.Web.Server.Research_Json; use Market.Web.Server.Research_Json;
with Research_Config; use Research_Config;
with Research_Jobs;
with Research_Report;
with Research_Results;
with Sparrow.Http; use Sparrow.Http;
with Sparrow.Http.Responses; use Sparrow.Http.Responses;
with Sparrow.Json.Builders; use Sparrow.Json.Builders;

package body Market.Web.Server.Research is
   package Results renames Research_Results;
   package C renames Market.Collection;
   package M renames BT.Money;
   use type R.Missing_Policy, R.Phase, BT.Side, P.Disposition;
   use U;

   type Settings_Access is access Research_Config.Configuration;
   procedure Free is new Ada.Unchecked_Deallocation (Research_Config.Configuration, Settings_Access);
   Approved : Settings_Access;
   Calendar : C.Session_Calendar;

   procedure Write_Settings (Json : in out Builder; Settings : Research_Config.Configuration) is
   begin
      Json.Begin_Object;
      Count (Json, "schema_version", 1);
      Text (Json, "replay_start", Settings.Scope.Replay_Start);
      Text (Json, "evaluation_start", Settings.Scope.Evaluation_Start);
      Text (Json, "replay_end", Settings.Scope.Replay_End);
      Text (Json, "missing_policy", (if Settings.Scope.Missing = R.Allow_Missing then "allow-missing" else "complete"));
      Text (Json, "starting_capital", M.Image (Settings.Finance.Starting_Capital));
      Text (Json, "maximum_target_quantity", Research_Report.Shares (Settings.Finance.Ceiling));
      Text (Json, "fixed_commission", M.Image (Settings.Finance.Commission.Fixed));
      Count (Json, "commission_bps", Settings.Finance.Commission.Rate);
      Count (Json, "slippage_bps", Settings.Finance.Slippage);
      Count (Json, "periods_per_year", Settings.Finance.Periods);
      Write_Strategy (Json, Settings.Strategy);
      Write_Selection (Json, Approved.Keys, Settings.Keys);
      Json.End_Object;
   end Write_Settings;

   procedure Write_Configuration (Json : in out Builder; Instance : String) is
   begin
      Json.Begin_Object;
      Count (Json, "schema_version", 1);
      Text (Json, "availability_cutoff", Approved.Scope.Availability_Cutoff);
      Text (Json, "instance", Instance);
      Count (Json, "approved_sessions", Approved.Sessions);
      Json.Key ("approved_series");
      Json.Begin_Array;
      for Value of Approved.Keys loop
         Write_Key (Json, Value);
      end loop;
      Json.End_Array;
      Json.Key ("settings");
      Write_Settings (Json, Approved.all);
      Json.End_Object;
   end Write_Configuration;

   function Identity (Item : Results.Result) return String is (Item.Identity);

   function Execute
     (Item : Research_Config.Configuration;
      Progress : not null access procedure (Current : Research_Jobs.Phase)) return Results.Result_Access is
     (Results.Execute (Item, Calendar, Progress));

   function Select_Browser (JSON : String) return Research_Config.Configuration is
     (Select_Scope (Approved.all, JSON));

   procedure Serve_Result
     (Route : Research_Route; Query : String; Data : Results.Result_Access;
      Check : not null access procedure (ID : String); Reply : in out Response) is separate;

   package Host is new Market.Web.Server.Research_Host
     (Settings => Research_Config.Configuration, Result => Results.Result, Result_Access => Results.Result_Access,
      Version => 1, Identity => Identity, Free => Results.Free, Execute => Execute,
      Select_Scope => Select_Browser, Write_Configuration => Write_Configuration,
      Write_Applied => Write_Settings, Serve_Result => Serve_Result);

   procedure Run (Config_Path, Token_Path : String; Port : Listening_Port := 8081) is
   begin
      Approved := new Research_Config.Configuration'(Read_Private (Config_Path));
      Calendar := C.Calendars.Read_Private (To_String (Approved.Calendar_Path)).Calendar;
      Validate_Schedule (Approved.Scope, Calendar, Approved.Schedule);
      Host.Run (Token_Path, To_String (Approved.Database), Port, Minute => False);
      Free (Approved);
   exception
      when others =>
         Free (Approved);
         raise Startup_Failure;
   end Run;
end Market.Web.Server.Research;
