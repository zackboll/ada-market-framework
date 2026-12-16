--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Alpaca.Storage_Import;
with Alpaca.Times;
with Interfaces;
with Market.Bars;
with Market.Fixtures;

package body Alpaca.Sync is
   use Market.Bars;
   use type Interfaces.Integer_64;
   use type Requests.Limits;
   use type Requests.Bar_Timeframe;

   procedure Require_Config (Condition : Boolean) is
   begin
      if not Condition then
         raise Invalid_Configuration;
      end if;
   end Require_Config;

   function Make_Request
     (Config : Settings; Key : Storage.Series; First, Last : Planning.Timestamp) return Requests.Request
   is
      Caps : Requests.Limits renames Config.Request_Bounds;
      Asof : constant String := To_String (Key.Asof);
      Symbol : constant String := To_String (Key.Symbol);
   begin
      Require_Config (Key.Provider = Market.Bars.Alpaca and then Key.Feed = SIP and then Key.Adjustment = Raw
                      and then Key.Timeframe = Requests.Timeframe_Image (Config.Profile)
                      and then Key.Currency = "USD" and then Asof'Length = 10);
      Validate_Symbol (Symbol);
      Validate_Timestamp (Asof & "T00:00:00Z");
      Validate_Timestamp (First);
      Validate_Timestamp (Last);
      --  Only validated symbols/dates and integers are interpolated. Parse
      --  with the existing model to enforce all limits and encode the query.
      return Requests.Parse
        ("{""schema_version"":" & Image (Requests.Schema_Version (Config.Profile)) &
         ",""provider"":""alpaca"",""endpoint"":""" & Endpoint &
         """,""request"":{""symbols"":[""" & Symbol & """],""timeframe"":""" & To_String (Key.Timeframe) & """," &
         """start"":""" & First & """,""end"":""" & Last & """,""feed"":""sip""," &
         """adjustment"":""raw"",""currency"":""USD"",""sort"":""asc"",""asof"":""" & Asof &
         """,""limit"":" & Image (Config.Page_Limit) & "},""bounds"":{" &
         """max_pages"":" & Image (Caps.Pages) & ",""max_bars"":" & Image (Caps.Bars) &
         ",""max_response_bytes_per_page"":" & Image (Caps.Response_Bytes) &
         ",""max_attempts_per_page"":" & Image (Caps.Attempts) &
         ",""request_timeout_seconds"":" & Image (Caps.Timeout_Seconds) &
         ",""run_timeout_seconds"":" & Image (Caps.Run_Seconds) &
         ",""min_request_interval_milliseconds"":" & Image (Caps.Interval_MS) & "}}");
   exception
      when Market.Bars.Invalid_Bar | Error => raise Invalid_Configuration;
   end Make_Request;

   procedure Validate (Config : Settings) is
      Width : constant Positive := (if Config.Profile = Requests.One_Minute then
        Config.Minute_Bounds.Minutes_Per_Window else Config.Plan_Bounds.Sessions_Per_Window);
   begin
      Require_Config (Config.Total_Attempts <= Max_HTTP_Attempts and then Config.Total_Seconds <= Max_Seconds
                      and then Length (Config.Archive) in 1 .. 4_095
                      and then (for all C of To_String (Config.Archive) => C >= ' ' and then C /= ASCII.DEL)
                      and then Natural (Config.Targets.Length) in 1 .. Planning.Max_Series);
      Require_Config (Width <= Config.Request_Bounds.Bars and then
                      Long_Long_Integer (Width) <=
                        Long_Long_Integer (Config.Page_Limit) *
                        Long_Long_Integer'Min (Long_Long_Integer (Config.Request_Bounds.Pages), Requests.Max_Pages));
      for Key of Config.Targets loop
         Require_Config (Key.Asof = Config.Targets.First_Element.Asof);
         --  Validate even for a fully covered or deferred-only range.
         declare
            Probe : constant Requests.Request := Make_Request
              (Config, Key, Config.From_Date & "T00:00:00Z", Config.Through_Date & "T00:00:00Z");
            pragma Unreferenced (Probe);
         begin
            null;
         end;
      end loop;
   end Validate;

   function Load (Path : String) return Settings is separate;

   function Build_Plan
     (DB : Storage.Database'Class; Config : Settings; Now_UTC : Planning.Timestamp;
      Checkpoint : access procedure) return Planning.Plan is
   begin
      Validate (Config);
      Require_Config (Config.Profile = Requests.One_Day);
      return Planning.Build (DB, Config.Calendar, Config.Targets, Config.From_Date,
                             Config.Through_Date, Now_UTC, Config.Plan_Bounds, Checkpoint);
   end Build_Plan;

   function Plan
     (DB : Storage.Database'Class; Config : Settings; Now_UTC : Planning.Timestamp) return Planning.Plan is
     (Build_Plan (DB, Config, Now_UTC, null));

   function Plan_Minutes
     (DB : Storage.Database'Class; Config : Settings; Now_UTC : Planning.Timestamp;
      Checkpoint : access procedure := null) return Minutes.Minute_Plan
   is
   begin
      Require_Config (Config.Profile = Requests.One_Minute and then DB in Storage.Timestamp_Reader'Class);
      Validate (Config);
      return Proposed : constant Minutes.Minute_Plan := Minutes.Build
        (Storage.Timestamp_Reader'Class (DB), Config.Schedule, Config.Targets, Config.From_Date,
         Config.Through_Date, Now_UTC, Config.Lag, Config.Minute_Bounds, Checkpoint)
      do
         --  Every nonempty window costs at least one attempt even when the
         --  response is empty. Pagination and retries spend the balance.
         --  Even instantaneous replies cannot meet a deadline at or
         --  before the earliest possible start of the final window.
         if Proposed.Windows.Last_Index > Config.Total_Attempts or else
           (Proposed.Windows.Last_Index > 1 and then
            (Proposed.Windows.Last_Index - 1) * Config.Request_Bounds.Interval_MS >= Config.Total_Seconds * 1_000)
         then
            raise Planning.Limit_Exceeded;
         end if;
      end return;
   end Plan_Minutes;

   function Request_For (Config : Settings; Item : Planning.Window) return Requests.Request is
   begin
      Require_Config (Config.Profile = Requests.One_Day and then Item.First <= Item.Last and then Item.Last - Item.First < Config.Plan_Bounds.Sessions_Per_Window
                      and then Config.Targets.Contains (Item.Key));
      return Make_Request (Config, Item.Key, Planning.Session_At (Config.Calendar, Item.First).Label_UTC,
                           Planning.Session_At (Config.Calendar, Item.Last).Label_UTC);
   end Request_For;

   function Synchronize
     (DB : in out Storage.Database'Class; Config : Settings; Client : in out Collector.Transport'Class;
      Timer : in out Collector.Clock'Class;
      Before_Collect : access procedure (Provenance, Archive : String) := null) return Result
   is
      use Collector;
      Unexpected : exception;
      Budget : aliased Work_Budget := Start_Budget (Timer, Config.Total_Attempts, Config.Total_Seconds);
      Intraday : constant Boolean := Config.Profile = Requests.One_Minute;
      Snapshot : constant Planning.Timestamp := Times.UTC_Image (Timer.Wall);
      Daily : Planning.Plan;
      Proposed : Minutes.Minute_Plan;
      Report : Result;

      procedure Checkpoint is
      begin
         Check_Budget (Budget, Timer);
      end Checkpoint;
   begin
      begin
         if Intraday then
            Proposed := Plan_Minutes (DB, Config, Snapshot, Checkpoint'Access);
            Report.Initial := Proposed.Totals;
            Report.Windows := Proposed.Windows.Last_Index;
         else
            Daily := Build_Plan (DB, Config, Snapshot, Checkpoint'Access);
            Report.Initial := Daily.Totals;
            Report.Windows := Daily.Windows.Last_Index;
         end if;
         Report.Remaining := Report.Initial.Missing;
         Checkpoint;
      exception
         when Work_Limit =>
            Report.Failure := Budget_Exhausted;
            Report.Remaining_Known := False;
            return Report;
      end;
      if Report.Windows = 0 then
         Report.Status := No_Work;
         return Report;
      end if;

      --  Both profiles share the same publication, transaction, deadline
      --  and recovery path. Only window translation and coverage differ.
      for Index in 1 .. Report.Windows loop
         declare
            function Translate return Requests.Request is
            begin
               if Intraday then
                  declare
                     Item : Minutes.Gap renames Proposed.Windows (Index);
                  begin
                     return Make_Request (Config, Item.Key, Item.First, Item.Last);
                  end;
               end if;
               return Request_For (Config, Daily.Windows (Index));
            end Translate;
            Request : constant Requests.Request := Translate;
            Floor : constant String := (if Intraday then Proposed.Windows (Index).Eligible_At else "");
            Archive : constant String := To_String (Config.Archive);
            --  The step reached: an Alpaca.Error is reported as the failure
            --  of the step that raised it (the environment check, collection
            --  or reading the archive back).
            Stage : Failure_Kind := Environment_Rejected;
            Published : Boolean := False;

            --  Import_Run calls this after verifying the archive and before
            --  its transaction, so a mismatch stores nothing.
            procedure Check_Window (Actual : Requests.Request; Rows : Market.Fixtures.Bar_Vectors.Vector) is
            begin
               Checkpoint;
               if Requests.Timeframe (Actual) /= Config.Profile or else
                 Requests.Query (Actual, "") /= Requests.Query (Request, "") or else
                 Requests.Bounds (Actual) /= Requests.Bounds (Request)
               then
                  raise Unexpected;
               end if;
               for Row of Rows loop
                  if Intraday then
                     declare
                        Stamp : constant Planning.Timestamp := Timestamp (Row);
                        Item : Minutes.Gap renames Proposed.Windows (Index);
                     begin
                        if Symbol (Row) /= To_String (Item.Key.Symbol) or else Stamp < Item.First or else
                          Stamp > Item.Last or else Stamp (18 .. 19) /= "00" or else Item.Eligible_At > Snapshot
                        then
                           raise Unexpected;
                        end if;
                     end;
                  elsif not Planning.Includes (Config.Calendar, Daily.Windows (Index), Timestamp (Row)) then
                     raise Unexpected;
                  end if;
               end loop;
               Checkpoint;
            end Check_Window;

            --  After an archive is published, the window is counted again in
            --  the database, whether or not its import succeeded. A window
            --  covers only sessions missing when it was planned, so its size
            --  is replaced by its current missing count.
            procedure Recheck is
            begin
               if Intraday then
                  declare
                     Item : Minutes.Gap renames Proposed.Windows (Index);
                  begin
                     Report.Remaining := Report.Remaining - Item.Minutes + Minutes.Count_Missing
                       (Storage.Timestamp_Reader'Class (DB), Item, Config.Minute_Bounds.Query_Rows, Checkpoint'Access);
                  end;
               else
                  declare
                     Item : Planning.Window renames Daily.Windows (Index);
                  begin
                     Report.Remaining := Report.Remaining - (Item.Last - Item.First + 1) +
                       Planning.Count_Missing (DB, Config.Calendar, Item, Checkpoint'Access);
                  end;
               end if;
            exception
               when others =>
                  Report.Remaining_Known := False;
                  raise;
            end Recheck;
         begin
            begin
               Checkpoint;
               if Before_Collect /= null then
                  Before_Collect (Requests.Provenance (Request), Archive);
               end if;
               Stage := Collection_Failed;
               declare
                  Run : constant Completed_Run := Collect (Request, Archive, Client, Timer,
                                                           Budget => Budget'Access, Allow_Empty => True,
                                                           Not_Before => Floor);
               begin
                  Published := True;
                  Report.Completed_Archives := Report.Completed_Archives + 1;
                  if Run.Bars = 0 then
                     Report.Empty_Archives := Report.Empty_Archives + 1;
                  end if;
                  Stage := Invalid_Archive;
                  Checkpoint;
                  declare
                     Imported : constant Storage_Import.Result :=
                       Storage_Import.Import_Run (DB, To_String (Run.Directory), Check_Window'Access, Floor);
                     use type Storage.Import_Disposition;
                  begin
                     if Imported.Has_Observations then
                        Report.New_Bars := Report.New_Bars + Imported.Storage.New_Bars;
                        if Imported.Storage.Disposition = Storage.Imported then
                           Report.Imported_Datasets := Report.Imported_Datasets + 1;
                        end if;
                     end if;
                  end;
               end;
            exception
               when Work_Limit => Report.Failure := Budget_Exhausted;
               when Unexpected => Report.Failure := Unexpected_Observations;
               when Storage.Conflict => Report.Failure := Import_Conflict;
               when Storage.Invalid_Database | Storage.Invalid_Input | Storage.Busy | Storage.Database_Failure =>
                  Report.Failure := Storage_Failure;
               when Storage_Import.Invalid_Dataset => Report.Failure := Invalid_Archive;
               when Error => Report.Failure := Stage;
               when others => Report.Failure := Local_Failure;
            end;
            if Published then
               Recheck;
            end if;
            if Report.Failure = None then
               Checkpoint;
            end if;
         exception
            when Work_Limit => Report.Failure := Budget_Exhausted;
            when others =>
               if Report.Failure = None then
                  Report.Failure := Storage_Failure;
               end if;
         end;
         exit when Report.Failure /= None;
      end loop;
      Report.HTTP_Attempts := Attempts_Used (Budget);
      Report.Status := (if Report.Failure /= None then Failed elsif Report.Remaining /= 0 then Incomplete else Complete);
      return Report;
   end Synchronize;
end Alpaca.Sync;