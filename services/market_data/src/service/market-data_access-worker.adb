--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar;
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Alpaca.Collector;
with Alpaca.HTTPS;
with Alpaca.Requests;
with Alpaca.Storage_Import;
with Alpaca.Times;
with Interfaces;
with Market.Bars;
with Market.Data_Access.Exports;
with Market.Data_Access.Files;
with Market.Data_Access.Native;
with Market.Data_Access.Protocol; use Market.Data_Access.Protocol;
with Market.Data_Access.Rate;
with Market.Filesystem.Privacy;
with Market.Fixtures;

package body Market.Data_Access.Worker is
   use type Interfaces.Integer_64;
   use type Native.C.int;
   use type Alpaca.Requests.Bar_Timeframe;
   package AC renames Alpaca.Collector;

   procedure Load (Client : in out Alpaca.HTTPS.Client) is
      Dir : constant String := Ada.Environment_Variables.Value ("CREDENTIALS_DIRECTORY", "");
   begin
      if Dir'Length < 2 or else Dir (Dir'First) /= '/' then
         raise Invalid_Message;
      end if;
      Alpaca.HTTPS.Load_Files (Client, Dir & "/alpaca-key", Dir & "/alpaca-secret");
   end Load;

   procedure Check_Credentials is
      Client : Alpaca.HTTPS.Client;
   begin
      Load (Client);
   end Check_Credentials;

   type System_Clock is new AC.Clock with null record;
   overriding function Monotonic (Timer : System_Clock) return Time is (Clock);
   overriding function Wall (Timer : System_Clock) return Ada.Calendar.Time is (Ada.Calendar.Clock);
   overriding procedure Sleep_Until (Timer : in out System_Clock; Until_Time : Time) is
   begin
      delay until Until_Time;
   end Sleep_Until;

   type Limited_Transport is limited new AC.Transport with record
      Client : Alpaca.HTTPS.Client;
      State : Unbounded_String;
      Limit : Positive;
      Hard_End : Rate.Tick;
      Used : Natural := 0;
      Refused, Ledger_Failure : Boolean := False;
   end record;

   overriding procedure Get
     (Client : in out Limited_Transport; Query : String; Timeout : Duration;
      Max_Bytes : Positive; Reply : out AC.Response) is
      Started : constant Time := Clock;
      State : constant String := To_String (Client.State);
   begin
      begin
         Rate.Reserve (State, Client.Limit, Client.Hard_End);
      exception
         when Rate.Limited_Rate =>
            Client.Refused := True;
            raise;
         when others =>
            Client.Ledger_Failure := True;
            raise;
      end;
      --  The durable reservation can use part of Timeout. With less than
      --  1 ms left the request is not sent and is reported as transient,
      --  so the collector's retry budget decides; the reservation still
      --  counts against the rate limit.
      declare
         Remaining : constant Duration := Timeout - To_Duration (Clock - Started);
      begin
         if Remaining >= 0.001 then
            Client.Used := Client.Used + 1;
            Client.Client.Get (Query, Remaining, Max_Bytes, Reply);
         else
            Reply := (Result => AC.Transient, others => <>);
         end if;
      end;
      --  If killed or interrupted before this commit the durable, more
      --  conservative reservation remains in force through Hard_End + 60s.
      begin
         Rate.Finish (State);
      exception
         when others =>
            Client.Ledger_Failure := True;
            raise;
      end;
   end Get;

   --  Hard_End, the provisional stamp of every rate reservation, is taken
   --  when Run is entered, just before the watchdog is armed for
   --  Collection_Seconds; it lies 1 ms beyond that lifetime.
   procedure Run (Config : Policy.Configuration) is
      Started : constant Time := Clock;
      Hard_End : constant Rate.Tick := Rate.Now + Rate.Tick (Config.Caps.Collection_Seconds) * 1_000 + 1;
      Stage : constant String := Policy.Work (Config);
      Result_Path : constant String := Stage & "/reply";
      procedure Reply (JSON : String; ID : String := "-") is
      begin
         if JSON'Length > Max_Response - 128 then
            raise Invalid_Message;
         end if;
         Files.Write (Result_Path, ID & ASCII.LF & JSON);
      end Reply;

       procedure Require_Daily (Request : Alpaca.Requests.Request) is
       begin
          --  The worker's wire operations deliberately have narrower
          --  contracts than the offline request and archive readers.
          if Alpaca.Requests.Timeframe (Request) /= Alpaca.Requests.One_Day then
             raise Invalid_Message;
          end if;
       end Require_Daily;

      procedure Collect (Request : Alpaca.Requests.Request) is
         Timer : System_Clock;
         Budget : aliased AC.Work_Budget := AC.Start_Budget
           (Timer, Config.Caps.Attempts, Config.Caps.Collection_Seconds);
         Transport : Limited_Transport;
         Symbols : constant Natural := Natural (Alpaca.Requests.Symbols (Request).Length);
         function Summary (Received, Missing, Observations : Natural) return String is
           (",""requested_symbols"":" & Image (Symbols) & ",""received_symbols"":" & Image (Received) &
            ",""missing_symbols"":" & Image (Missing) & ",""observations"":" & Image (Observations) &
            ",""http_attempts"":" & Image (Transport.Used) & ",""elapsed_ms"":" &
            Image (Natural (To_Duration (Clock - Started) * 1_000)));
         procedure Failed (Category : String) is
         begin
            Reply ("{""ok"":false,""disposition"":""failed"",""category"":" & Quote (Category) &
                   Summary (0, Symbols, 0) & "}");
         end Failed;
      begin
          Require_Daily (Request);
         Transport.State := Config.State;
         Transport.Limit := Config.Caps.Per_Minute;
         Transport.Hard_End := Hard_End;
         begin
            Load (Transport.Client);
            Alpaca.HTTPS.Check_Environment (Transport.Client, Alpaca.Requests.Provenance (Request), Stage);
         exception
            when Alpaca.Error | Invalid_Message =>
               Failed ("credentials_or_unsafe_request");
               return;
         end;
         declare
            Result : constant AC.Completed_Run := AC.Collect
              (Request, Stage, Transport, Timer, Budget => Budget'Access);
            Name : constant String := Ada.Directories.Simple_Name (To_String (Result.Directory));
            Missing : constant Natural := Natural (Result.Missing.Length);
            ID : constant String := Name (5 .. Name'Last);
         begin
            if not Valid_Run_ID (ID) then
               raise Invalid_Message;
            end if;
            Reply ("{""ok"":true,""disposition"":""completed"",""run_id"":" & Quote (ID) &
                   Summary (Symbols - Missing, Missing, Result.Bars) & "}", ID);
         end;
      exception
         when AC.Work_Limit => Failed ("work_limit");
         when Alpaca.Error =>
            Failed ((if Transport.Refused then "rate_limited"
                     elsif Transport.Ledger_Failure then "rate_unavailable" else "collection_failed"));
      end Collect;

       procedure Export (ID : String; Versioned : Boolean) is
         Client : Alpaca.HTTPS.Client;
         JSON : Unbounded_String;
         procedure Visit (Request : Alpaca.Requests.Request; Rows : Market.Fixtures.Bar_Vectors.Vector) is
            CSV : Unbounded_String := To_Unbounded_String (Market.Bars.CSV_Header & ASCII.LF);
         begin
             Require_Daily (Request);
            if Rows.Length not in 1 .. Max_Bars then
               raise Invalid_Message;
            end if;
            for Bar of Rows loop
               Append (CSV, Market.Bars.To_CSV (Bar) & ASCII.LF);
            end loop;
            JSON := To_Unbounded_String
              ("{""ok"":true,""disposition"":""exported"",""run_id"":" & Quote (ID) &
               ",""provider"":""alpaca"",""feed"":""sip"",""adjustment"":""raw"",""timeframe"":""1Day""," &
               """currency"":""USD"",""asof"":" & Quote (Alpaca.Requests.Mapping_Date (Request)) &
               ",""observations"":" & Image (Natural (Rows.Length)) & ",""csv"":" & Quote (To_String (CSV)) & "}");
         end Visit;
          procedure Dataset_View
            (Request : Alpaca.Requests.Request; Source : Alpaca.Storage_Import.Acquisition; CSV : String) is
          begin
              Require_Daily (Request);
             if Source.Observations not in 1 .. Max_Bars then
                raise Invalid_Message;
             end if;
             JSON := To_Unbounded_String (Exports.Encode
               ((Run_ID          => To_Unbounded_String (ID),
                 Manifest_SHA256 => To_Unbounded_String (Source.Manifest_SHA256),
                 Source_Parser   => Source.Parser,
                 Build           => Source.Build,
                 Manifest_Schema => Source.Manifest_Schema_Version,
                 Started_At      => To_Unbounded_String (Source.Started_At),
                 Retrieved_At    => To_Unbounded_String (Source.Retrieved_At),
                 Asof            => To_Unbounded_String (Alpaca.Requests.Mapping_Date (Request)),
                 Pages           => Source.Pages,
                 Observations    => Source.Observations),
                CSV, Alpaca.Times.UTC_Image (Ada.Calendar.Clock)));
          end Dataset_View;
         Path : constant String := Policy.Archives (Config) & "/run-" & ID;
      begin
          if Versioned then
             Alpaca.Storage_Import.Verify_Private_Run (Path, Dataset_View'Access);
          else
             Market.Filesystem.Privacy.Require_Private_Directory (Path);
             Alpaca.Storage_Import.Verify_Run (Path, Visit'Access);
          end if;
         Load (Client);
         Alpaca.HTTPS.Check_Environment (Client, To_String (JSON), Path);
         Reply (To_String (JSON));
      exception
         when others => Reply ("{""ok"":false,""disposition"":""failed"",""category"":""run_unavailable""}");
      end Export;
   begin
      if Native.Timer (Native.C.int (Config.Caps.Collection_Seconds)) /= 1 then
         raise Invalid_Message;
      end if;
      Market.Filesystem.Privacy.Require_Private_Directory (Stage);
      declare
         Text : constant String := Files.Read (Stage & "/input", Max_Request);
      begin
         if Text (1) = 'C' then
            Collect (Alpaca.Requests.Parse (Text (2 .. Text'Last)));
          elsif Text (1) in 'E' | 'D' and then Config.Export_Enabled and then Valid_Run_ID (Text (2 .. Text'Last)) then
             Export (Text (2 .. Text'Last), Text (1) = 'D');
         else
            raise Invalid_Message;
         end if;
      end;
   end Run;
end Market.Data_Access.Worker;