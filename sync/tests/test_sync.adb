--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar.Formatting;
with Ada.Command_Line;
with Ada.Directories; use Ada.Directories;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Alpaca.Collector; use Alpaca.Collector;
with Alpaca.Requests;
with Alpaca.Storage_Import;
with Alpaca.Sync; use Alpaca.Sync;
with Alpaca.Test_Transport; use Alpaca.Test_Transport;
with Interfaces;
with Market.Bars; use Market.Bars;
with Market.Collection; use Market.Collection;
with Market.Fixtures;
with Market.Storage.SQLite; use Market.Storage;

procedure Test_Sync is
   use type Interfaces.Integer_64;
   use type Alpaca.Requests.Limits;
   use type Window_Lists.Vector;
   package Importer renames Alpaca.Storage_Import;
   package Sync renames Alpaca.Sync;
   subtype Timestamp is Planning.Timestamp;

   Root : constant String := Ada.Command_Line.Argument (1);
   function U (S : String) return Unbounded_String renames To_Unbounded_String;
   Asof : constant String := "2024-07-05";
   Key : constant Series := (Market.Bars.Alpaca, U ("SYNTHA"), SIP, Raw, U ("1Day"), U ("USD"), U (Asof));
   Winter : constant Timestamp := "2024-01-02T05:00:00Z";
   Mon : constant Timestamp := "2024-07-01T04:00:00Z";
   Tue : constant Timestamp := "2024-07-02T04:00:00Z";
   Wed : constant Timestamp := "2024-07-03T04:00:00Z";
   Holiday : constant Timestamp := "2024-07-04T04:00:00Z";
   Fri : constant Timestamp := "2024-07-05T04:00:00Z";
   Future : constant Timestamp := "2024-07-08T04:00:00Z";
   Now_UTC : constant Timestamp := "2024-07-05T21:00:00Z";
   Wall_Start : constant Ada.Calendar.Time := Ada.Calendar.Formatting.Time_Of
     (2024, 7, 5, 21, 0, 0, Time_Zone => 0);
   Empty : constant Script (1 .. 0) := (others => <>);
   Cases, Checks : Natural := 0;

   procedure Check (Condition : Boolean; Label_Text : String) is
   begin
      if not Condition then
         raise Program_Error with Label_Text;
      end if;
      Checks := Checks + 1;
   end Check;

   function Q (S : String) return String is ('"' & S & '"');

   function JSON_Bar (Stamp : String) return String is
     ("{""t"":" & Q (Stamp) & ",""o"":17,""h"":19,""l"":16,""c"":18,""v"":42,""n"":3,""vw"":18}");

   function Reply
     (First, Last : Timestamp; Rows : String; At_Seconds : Duration := 0.0;
      Symbol : String := "SYNTHA"; Status : Natural := 200; Token : String := "";
      Next_Token : String := "null"; Elapsed : Duration := 0.0) return Step
   is
      function Encoded (Stamp : Timestamp) return String is
        (Stamp (1 .. 13) & "%3A" & Stamp (15 .. 16) & "%3A" & Stamp (18 .. 20));
   begin
      return (Reply => (Received, Status,
                U ("{""bars"":{" & (if Rows = "" then "" else Q (Symbol) & ":[" & Rows & ']') &
                   "},""next_page_token"":" & Next_Token & '}'), Null_Unbounded_String, Null_Unbounded_String),
              Token => U ("symbols=" & Symbol & "&timeframe=1Day&start=" & Encoded (First) & "&end=" & Encoded (Last) &
                          "&feed=sip&adjustment=raw&asof=" & Asof & "&currency=USD&sort=asc&limit=1000" & Token),
              At_Seconds => At_Seconds, Elapsed => Elapsed);
   end Reply;

   function Config_For (Name : String) return Settings is
      Config : Settings := Load ("examples/sync-config.json");
      Sessions : Session_Lists.Vector;
   begin
      Sessions.Append (Session'("2024-01-02", Winter, "2024-01-02T22:00:00Z"));
      Sessions.Append (Session'("2024-07-01", Mon, "2024-07-01T21:00:00Z"));
      Sessions.Append (Session'("2024-07-02", Tue, "2024-07-02T21:00:00Z"));
      Sessions.Append (Session'("2024-07-03", Wed, "2024-07-03T18:00:00Z"));
      Sessions.Append (Session'("2024-07-05", Fri, Now_UTC));
      Sessions.Append (Session'("2024-07-08", Future, "2024-07-08T21:00:00Z"));
      Config.Calendar := Create_Calendar ("synthetic-test", "America/New_York",
                                         "2024-01-02", "2024-07-08", Sessions, 6);
      Config.Through_Date := "2024-07-08";
      Config.Archive := U (Root & "/archives-" & Name);
      return Config;
   end Config_For;

   procedure Seed (DB : in out SQLite.Connection; Series_Key : Series; Stamp : Timestamp) is
      Rows : Market.Fixtures.Bar_Vectors.Vector;
      Meta : Dataset_Metadata :=
        (Series_Key.Provider, U ("test-seed"), U ("test"), U ("test"), 1, U (Winter), U (Winter), 1, 1,
         U ("invented seed " & Alpaca.Image (Checks)));
      Imported : Import_Result;
   begin
      Rows.Append (Create (To_String (Series_Key.Symbol), Stamp, 1.0, 1.0, 1.0, 1.0, 1.0,
                           Series_Key.Provider, Series_Key.Feed, Series_Key.Adjustment));
      Imported := DB.Import_Dataset (Meta, Series_Key.Feed, Series_Key.Adjustment,
                                      To_String (Series_Key.Timeframe), To_String (Series_Key.Currency),
                                      To_String (Series_Key.Asof), Rows);
      Check (Imported = (Storage.Imported, 1), "seed did not insert");
   end Seed;

   procedure Reject_Preflight (Provenance, Archive : String) is
      pragma Unreferenced (Provenance, Archive);
   begin
      raise Alpaca.Error with Secret;
   end Reject_Preflight;

   function Run
     (DB : in out SQLite.Connection; Config : Settings; Steps : Script;
      Hook : access procedure (Provenance, Archive : String) := null;
      Before_Reply : access procedure (Call : Positive) := null;
      Timeout : Duration := 0.0; Start_Wall : Ada.Calendar.Time := Wall_Start) return Sync.Result
   is
      Watch : aliased Fake_Clock;
      Expected : aliased constant Script := Steps;
      Client : Fake_HTTP (Watch'Access, Expected'Access, Before_Reply);
   begin
      Watch.Wall_Start := Start_Wall;
      return Report : constant Sync.Result := Synchronize (DB, Config, Client, Watch, Hook) do
         Check (not Client.Bad_Query and then not Client.Bad_Time, "incorrect query or request time");
         Check (Client.Calls = Steps'Length and then Report.HTTP_Attempts = Steps'Length and then
                not Client.Extra_Call, "incorrect number of attempts: " & To_String (Config.Archive) &
                  " got" & Client.Calls'Image & " expected" & Steps'Length'Image & " failure " & Report.Failure'Image);
         if Timeout > 0.0 then
            Check (Client.Last_Timeout = Timeout, "attempt timeout not clipped to sync deadline");
         end if;
      end return;
   end Run;

   function Only_Archive (Config : Settings) return String is
      Search : Search_Type;
      Item : Directory_Entry_Type;
      Path : Unbounded_String;
   begin
      Start_Search (Search, To_String (Config.Archive), "run-*");
      Check (More_Entries (Search), "completed archive missing");
      Get_Next_Entry (Search, Item);
      Path := U (Full_Name (Item));
      Check (not More_Entries (Search), "unexpected additional completed archive");
      End_Search (Search);
      return To_String (Path);
   end Only_Archive;

   procedure Backfill_And_Extend is
      DB : SQLite.Connection;
      Config : Settings := Config_For ("backfill");
      Original : constant String := Root & "/backfill.db";
      Report : Sync.Result;
   begin
      DB.Open (Original, Initialize);
      Config.From_Date := "2024-01-02";
      Config.Through_Date := "2024-07-02";
      declare
         P : constant Planning.Plan := Sync.Plan (DB, Config, Now_UTC);
         R : constant Alpaca.Requests.Request := Request_For (Config, P.Windows.First_Element);
      begin
         Check (P.Totals = (3, 0, 3, 0) and then Natural (P.Windows.Length) = 1, "empty DB backfill plan");
         Check (Alpaca.Requests.Start_At (R) = Winter and then Alpaca.Requests.End_At (R) = Tue and then
                Alpaca.Requests.Bounds (R) = Config.Request_Bounds, "winter/summer or request caps changed");
      end;
      Report := Run (DB, Config, [Reply (Winter, Tue, JSON_Bar ("2024-01-02T00:00:00-05:00"),
                                        Next_Token => Q ("page+2")),
                                 Reply (Winter, Tue, JSON_Bar (Mon) & ',' & JSON_Bar (Tue), 0.5,
                                        Token => "&page_token=page%2B2")]);
      Check (Report.Status = Complete and then Report.New_Bars = 3 and then Report.Remaining = 0 and then
             Report.Imported_Datasets = 1, "backfill did not commit");
      Config.Through_Date := "2024-07-08";
      Report := Run (DB, Config, [Reply (Wed, Fri, JSON_Bar (Wed) & ',' & JSON_Bar ("2024-07-05T00:00:00-04:00"))]);
      Check (Report.Status = Complete and then Report.Initial = (5, 3, 2, 1) and then Report.New_Bars = 2 and then
             Report.Windows = 1 and then DB.Statistics (Key, Winter, Future).Rows = 5, "holiday/extension coverage");
      Report := Run (DB, Config, Empty, Reject_Preflight'Access);
      Check (Report.Status = No_Work and then Report.Initial = (5, 5, 0, 1) and then
             Report.New_Bars = 0 and then Report.Remaining = 0, "fully covered range performed work");
      Cases := Cases + 1;
   end Backfill_And_Extend;

   procedure Gaps_And_Recovery is
      DB : SQLite.Connection;
      Config : Settings := Config_For ("partial");
      Report : Sync.Result;
   begin
      DB.Open (Root & "/partial.db", Initialize);
      Seed (DB, Key, Tue);
      Seed (DB, Key, Fri);
      Seed (DB, Key, Holiday); --  An off-calendar stored bar is not coverage.
      Config.From_Date := "2024-01-02";
      declare
         P : constant Planning.Plan := Sync.Plan (DB, Config, Now_UTC);
      begin
         Check (P.Totals = (5, 2, 3, 1) and then Natural (P.Windows.Length) = 2 and then
                P.Windows (1) = (Key, 1, 2) and then P.Windows (2) = (Key, 4, 4), "leading and internal gaps");
      end;
      Report := Run (DB, Config, [Reply (Winter, Mon, JSON_Bar (Winter) & ',' & JSON_Bar (Mon)),
                                 Reply (Wed, Wed, "", 0.5, Status => 403)]);
      Check (Report.Status = Failed and then Report.Failure = Collection_Failed and then
             Report.Completed_Archives = 1 and then Report.New_Bars = 2 and then Report.Remaining = 1 and then
             DB.Statistics (Key, Wed, Wed).Rows = 0, "later collection lost progress or filled failed window");
      Config.Archive := U (Root & "/archives-recovery");
      --  Force import failure against the real backend, after publishing.
      DB.Close;
      DB.Open (Root & "/partial.db", Read_Only);
      Report := Run (DB, Config, [Reply (Wed, Wed, JSON_Bar (Wed))]);
      Check (Report.Status = Failed and then Report.Failure = Storage_Failure and then Report.Remaining = 1 and then
             Report.Completed_Archives = 1 and then Report.New_Bars = 0, "failed import discarded its archive");
      DB.Close;
      DB.Open (Root & "/partial.db", Read_Write);
      declare
         Archive : constant String := Only_Archive (Config);
         Imported : constant Importer.Result := Importer.Import_Run (DB, Archive);
         Again : constant Importer.Result := Importer.Import_Run (DB, Archive);
      begin
         Check (Imported.Has_Observations and then Imported.Storage = (Storage.Imported, 1) and then
                Again.Storage = (Already_Imported, 0), "offline recovery/idempotence");
      end;
      Report := Run (DB, Config, Empty, Reject_Preflight'Access);
      Check (Report.Status = No_Work and then Report.Remaining = 0 and then DB.Summary.Rows = 6,
             "replan ignored actual coverage");
      Cases := Cases + 1;
   end Gaps_And_Recovery;

   procedure Empty_And_Unexpected is
      DB : SQLite.Connection;
      Config : Settings := Config_For ("empty");
      Report : Sync.Result;
      Missing : Series := Key;
   begin
      DB.Open (Root & "/empty.db", Initialize);
      Missing.Symbol := U ("SYNTHZ");
      Config.Targets.Prepend (Missing);
      Report := Run (DB, Config, [Reply (Mon, Fri, JSON_Bar (Mon) & ',' & JSON_Bar (Tue) & ',' &
                                                     JSON_Bar (Wed) & ',' & JSON_Bar (Fri)),
                                 Reply (Mon, Fri, "", 0.5, Symbol => "SYNTHZ")]);
      Check (Report.Status = Incomplete and then Report.Failure = None and then Report.Initial = (8, 0, 8, 2) and then
             Report.Completed_Archives = 2 and then Report.Imported_Datasets = 1 and then
             Report.Empty_Archives = 1 and then Report.New_Bars = 4 and then Report.Remaining = 4 and then
             DB.Statistics (Missing, Mon, Fri).Rows = 0 and then DB.Summary.Datasets = 1,
             "empty result treated as a bar/transaction or wrong symbol order");
      Config.Archive := U (Root & "/archives-unexpected");
      Report := Run (DB, Config, [Reply (Mon, Fri, JSON_Bar (Mon) & ',' & JSON_Bar (Holiday), Symbol => "SYNTHZ")]);
      Check (Report.Status = Failed and then Report.Failure = Unexpected_Observations and then
             Report.Completed_Archives = 1 and then Report.Remaining = 4 and then DB.Summary.Rows = 4 and then
             DB.Summary.Datasets = 1 and then Exists (Only_Archive (Config) & "/manifest.json"),
             "off-calendar bar bypassed atomic validation");
      Config.Archive := U (Root & "/archives-outside");
      Config.From_Date := "2024-07-05";
      Report := Run (DB, Config, [Reply (Fri, Fri, JSON_Bar (Holiday), Symbol => "SYNTHZ")]);
      Check (Report.Status = Failed and then Report.Failure = Collection_Failed and then
             Report.Completed_Archives = 0 and then Report.Remaining = 1, "out-of-range provider timestamp accepted");
      Cases := Cases + 1;
   end Empty_And_Unexpected;

   procedure Conflict_And_Retry is
      DB : SQLite.Connection;
      Config : Settings := Config_For ("conflict");
      Report : Sync.Result;

      --  Inject a conflicting committed observation after planning, before
      --  import. Same connection also demonstrates no open write transaction.
      procedure Insert_Conflict (Call : Positive) is
      begin
         Check (Call = 1, "unexpected conflict injection");
         Seed (DB, Key, Fri);
      end Insert_Conflict;
   begin
      DB.Open (Root & "/conflict.db", Initialize);
      Config.From_Date := "2024-07-03";
      Report := Run (DB, Config, [Reply (Wed, Fri, JSON_Bar (Wed) & ',' & JSON_Bar (Fri))],
                     Before_Reply => Insert_Conflict'Access);
      Check (Report.Status = Failed and then Report.Failure = Import_Conflict and then Report.Completed_Archives = 1
             and then Report.New_Bars = 0 and then Report.Remaining = 1 and then DB.Summary = (1, 1, 1, 1)
             and then DB.Statistics (Key, Wed, Wed).Rows = 0 and then Exists (Only_Archive (Config) & "/bars.csv"),
             "conflict did not roll back the entire archive");
      Report := Run (DB, Config, [Reply (Wed, Wed, JSON_Bar (Wed))]);
      Check (Report.Status = Complete and then Report.Initial = (2, 1, 1, 1) and then Report.New_Bars = 1 and then
             DB.Summary = (2, 2, 1, 1), "rerun did not narrow to actual gap");
      Cases := Cases + 1;
   end Conflict_And_Retry;

   procedure Partial_Response is
      DB : SQLite.Connection;
      Config : constant Settings := Config_For ("short-response");
      Report : Sync.Result;
   begin
      DB.Open (Root & "/short-response.db", Initialize);
      Report := Run (DB, Config, [Reply (Mon, Fri, JSON_Bar (Tue) & ',' & JSON_Bar (Fri))]);
      Check (Report.Status = Incomplete and then Report.New_Bars = 2 and then Report.Remaining = 2 and then
             Report.Windows = 1 and then Report.Imported_Datasets = 1, "short response retried or lost valid rows");
      Report := Run (DB, Config, [Reply (Mon, Mon, JSON_Bar (Mon)), Reply (Wed, Wed, JSON_Bar (Wed), 0.5)]);
      Check (Report.Status = Complete and then Report.Initial = (4, 2, 2, 1) and then Report.Remaining = 0 and then
             DB.Summary = (3, 4, 1, 1), "short-response rerun did not target exact gaps");
      Cases := Cases + 1;
   end Partial_Response;

   procedure Limits_And_Eligibility is
      DB : SQLite.Connection;
      Config : Settings := Config_For ("bounds");
      Report : Sync.Result;
   begin
      DB.Open (Root & "/bounds.db", Initialize);
      Config.From_Date := "2024-07-05";
      Report := Run (DB, Config, Empty, Reject_Preflight'Access,
                     Start_Wall => Ada.Calendar.Formatting.Time_Of (2024, 7, 5, 20, 59, 59, Time_Zone => 0));
      Check (Report.Status = No_Work and then Report.Initial = (0, 0, 0, 2), "not-yet-eligible sessions collected");
      Config.From_Date := "2024-07-03";
      Config.Plan_Bounds.Sessions_Per_Window := 1;
      Config.Plan_Bounds.Window_Limit := 1;
      begin
         Report := Run (DB, Config, Empty);
         Check (False, "excess windows allowed");
      exception
         when Limit_Exceeded => null;
      end;
      Config.Plan_Bounds.Window_Limit := 2;
      Config.Total_Attempts := 1;
      Report := Run (DB, Config, [Reply (Wed, Wed, "", Status => 429)]);
      Check (Report.Status = Failed and then Report.Failure = Budget_Exhausted and then
             Report.Remaining = 2 and then Report.Completed_Archives = 0, "retry did not count toward sync limit");
      Report := Run (DB, Config, [Reply (Wed, Wed, JSON_Bar (Wed))]);
      Check (Report.Status = Failed and then Report.Failure = Budget_Exhausted and then Report.New_Bars = 1 and then
             Report.Remaining = 1 and then Report.Completed_Archives = 1, "attempt cap reset on second window");
      Config.Total_Attempts := 20;
      Config.Total_Seconds := 1;
      Report := Run (DB, Config, [Reply (Fri, Fri, JSON_Bar (Fri), Elapsed => 1.0)], Timeout => 1.0);
      Check (Report.Status = Failed and then Report.Failure = Budget_Exhausted and then Report.Remaining = 1 and then
             Report.Completed_Archives = 0 and then DB.Summary.Rows = 1, "late response committed after deadline");
      Report := Run (DB, Config, Empty, Reject_Preflight'Access);
      Check (Report.Status = Failed and then Report.Failure = Environment_Rejected and then Report.Remaining = 1,
             "preflight error was not classified");
      Cases := Cases + 1;
   end Limits_And_Eligibility;

   procedure Series_Separation is
      DB : SQLite.Connection;
      Config : constant Settings := Config_For ("identity");
      Others_Keys : constant array (Positive range <>) of Series :=
        [(Key with delta Provider => Synthetic, Feed => Synthetic_Feed), (Key with delta Feed => IEX),
         (Key with delta Adjustment => Split), (Key with delta Timeframe => U ("1Hour")),
         (Key with delta Currency => U ("CAD")), (Key with delta Asof => U ("2024-07-04"))];
      Targets : Series_Lists.Vector := Config.Targets;
   begin
      DB.Open (Root & "/identity.db", Initialize);
      for Other_Key of Others_Keys loop
         Seed (DB, Other_Key, Fri);
         Targets.Prepend (Other_Key);
      end loop;
      declare
         P : constant Planning.Plan := Build (DB, Config.Calendar, Targets, "2024-07-05", "2024-07-05",
                                              Now_UTC, (10, 10, 1));
         Reversed : Series_Lists.Vector := Targets;
      begin
         Reversed.Reverse_Elements;
         Check (P.Totals = (7, 6, 1, 0) and then Natural (P.Windows.Length) = 1 and then
                P.Windows.First_Element.Key = Key and then P.Windows = Build
                  (DB, Config.Calendar, Reversed, "2024-07-05", "2024-07-05", Now_UTC, (10, 10, 1)).Windows,
                "planner conflated series keys");
      end;
      Cases := Cases + 1;
   end Series_Separation;

   procedure Calendar_Day_Partition is
      DB : SQLite.Connection;
      Config : constant Settings := Config_For ("calendar-days");
      Sessions : Session_Lists.Vector;
      function Session_On (Day : Planning.Date) return Session is
        (Day, Day & "T05:00:00Z", Day & "T22:00:00Z");
   begin
      DB.Open (Root & "/calendar-days.db", Initialize);
      Sessions.Append (Session_On ("2016-02-29"));
      Sessions.Append (Session_On ("2017-02-28")); -- 366 inclusive days from start
      Sessions.Append (Session_On ("2017-03-01")); -- 367 inclusive days
      Sessions.Append (Session_On ("2024-07-05")); -- a long exchange-calendar gap
      declare
         Calendar : constant Session_Calendar :=
           Create_Calendar ("invented-ten-years/v1", "UTC", "2015-01-01", "2024-12-31", Sessions, Max_Sessions);
         P : constant Planning.Plan := Build (DB, Calendar, Config.Targets, "2015-01-01", "2024-12-31",
                                              Now_UTC, (10, 10, 3_000), Days_Per_Window => 366);
      begin
         Check (P.Totals = (3, 0, 3, 1) and then Natural (P.Windows.Length) = 2 and then
                P.Windows (1) = (Key, 1, 2) and then P.Windows (2) = (Key, 3, 3), "inclusive leap-day partition");
         Check (P.By_Series.First_Element.Counts = P.Totals and then P.By_Series.First_Element.Windows = 2,
                "per-series partition coverage");
         Check (Includes (Calendar, P.Windows (1), "2017-02-28T05:00:00Z", Now_UTC) and then
                not Includes (Calendar, P.Windows (1), "2017-02-28T06:00:00Z", Now_UTC) and then
                not Includes (Calendar, (Key, 4, 4), "2024-07-05T05:00:00Z", Now_UTC),
                "exact eligible label matching");
         Check (Count_Missing (DB, Calendar, P.Windows (1)) = 2, "empty-window recheck");
         Seed (DB, Key, "2017-02-28T05:00:00Z");
         Check (Count_Missing (DB, Calendar, P.Windows (1)) = 1, "partially covered recheck");
      end;
      Cases := Cases + 1;
   end Calendar_Day_Partition;
begin
   Backfill_And_Extend;
   Gaps_And_Recovery;
   Empty_And_Unexpected;
   Conflict_And_Retry;
   Partial_Response;
   Limits_And_Eligibility;
   Series_Separation;
   Calendar_Day_Partition;
   Put_Line ("PASS: " & Alpaca.Image (Checks) & " Ada sync checks across " & Alpaca.Image (Cases) & " scenarios");
end Test_Sync;