--  SPDX-License-Identifier: Apache-2.0
--  All provider responses below are synthetic, authored for ALPACA-001 from
--  https://docs.alpaca.markets/us/reference/stockbars (not downloaded data).

with Ada.Calendar.Formatting;
with Ada.Command_Line;
with Ada.Directories;
with Ada.Exceptions;
with Ada.Real_Time;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with Alpaca; use Alpaca;
with Alpaca.Collector; use Alpaca.Collector;
with Alpaca.JSON;
with Alpaca.Requests;
with Alpaca.Times;

procedure Test_Alpaca is
   use Ada.Real_Time;
   use Ada.Directories;
   use Ada.Text_IO;
   use Ada.Strings.Fixed;
   use Ada.Strings.Unbounded;
   use type Ada.Calendar.Time;
   use type Requests.Limits;

   Output : constant String := Ada.Command_Line.Argument (1);
   Secret : constant String := "synthetic-never-save-secret";
   Winter : constant String := "2024-01-02T00:00:00.000-05:00";
   Summer : constant String := "2024-07-02t00:00:00-04:00";
   Epoch : constant Ada.Calendar.Time := Ada.Calendar.Formatting.Time_Of
     (2024, 1, 2, 5, 0, 0, Time_Zone => 0);
   Checks : Natural := 0;

   type Fake_Clock is new Alpaca.Collector.Clock with record
      Current : Time := Time_First;
   end record;
   overriding function Monotonic (Timer : Fake_Clock) return Time is (Timer.Current);
   overriding function Wall (Timer : Fake_Clock) return Ada.Calendar.Time is
     (Epoch + To_Duration (Timer.Current - Time_First));
   overriding procedure Sleep_Until (Timer : in out Fake_Clock; Until_Time : Time) is
   begin
      pragma Assert (Until_Time > Timer.Current);
      Timer.Current := Until_Time;
   end Sleep_Until;

   type Step is record
      Reply : Response;
      Token : Unbounded_String;
      At_Seconds : Duration;
      Elapsed : Duration := 0.0;
   end record;
   type Script is array (Positive range <>) of Step;
   type Fake_HTTP (Timer : access Fake_Clock; Steps : access constant Script) is
     new Transport with record
      Calls : Natural := 0;
      Base_Query : Unbounded_String;
      Last_Timeout : Duration := 0.0;
      Cap : Natural := 0;
      Bad_Query, Bad_Time, Extra_Call : Boolean := False;
   end record;
   overriding procedure Get
     (Client : in out Fake_HTTP; Query : String; Timeout : Duration;
      Max_Bytes : Positive; Reply : out Response);

   overriding procedure Get
     (Client : in out Fake_HTTP; Query : String; Timeout : Duration;
      Max_Bytes : Positive; Reply : out Response) is
   begin
      Client.Calls := Client.Calls + 1;
      Client.Last_Timeout := Timeout;
      Client.Cap := Max_Bytes;
      if Client.Calls > Client.Steps'Length then
         Client.Extra_Call := True;
         raise Program_Error with Secret;
      end if;
      declare
         Expected : Step renames Client.Steps (Client.Calls);
      begin
         Client.Bad_Query := Client.Bad_Query or else Query /= To_String (Client.Base_Query & Expected.Token);
         Client.Bad_Time := Client.Bad_Time or else
           To_Duration (Client.Timer.Current - Time_First) /= Expected.At_Seconds;
         Client.Timer.Current := Client.Timer.Current + To_Time_Span (Expected.Elapsed);
         Reply := Expected.Reply;
      end;
   end Get;

   procedure Check (Condition : Boolean; Label_Text : String) is
   begin
      if not Condition then
         raise Program_Error with Label_Text;
      end if;
      Checks := Checks + 1;
   end Check;

   function Quote (S : String) return String is ('"' & S & '"');
   function Sim_Request
     (Pages : Positive := 20; Bars : Positive := 100; Bytes : Positive := 1_048_576;
      Attempts : Positive := 3; Run_Seconds : Positive := 120;
      Limit : Positive := 1000; Feed : String := "sip") return String is
     ("{""schema_version"":1,""provider"":""alpaca"",""endpoint"":" & Quote (Endpoint) &
      ",""request"":{""symbols"":[""SYNTHB"",""SYNTHA"",""SYNTHMISSING""]," &
      """timeframe"":""1Day"",""start"":""2024-01-02T05:00:00Z""," &
      """end"":""2024-07-02T04:00:00Z"",""feed"":" & Quote (Feed) &
      ",""adjustment"":""raw"",""asof"":""2024-07-02"",""currency"":""USD"",""sort"":""asc""," &
      """limit"":" & Image (Limit) & "},""bounds"":{""max_pages"":" & Image (Pages) &
      ",""max_bars"":" & Image (Bars) & ",""max_response_bytes_per_page"":" & Image (Bytes) &
      ",""max_attempts_per_page"":" & Image (Attempts) & ",""request_timeout_seconds"":10," &
      """run_timeout_seconds"":" & Image (Run_Seconds) & ",""min_request_interval_milliseconds"":1000}}");

   Default_Request : constant String := Sim_Request;
   Base : constant String :=
     "symbols=SYNTHB%2CSYNTHA%2CSYNTHMISSING&timeframe=1Day&start=2024-01-02T05%3A00%3A00Z" &
     "&end=2024-07-02T04%3A00%3A00Z&feed=sip&adjustment=raw&asof=2024-07-02&currency=USD&sort=asc&limit=";

   function Bar
     (Stamp : String := Winter; O : String := "1.23456789e2";
      H : String := "124"; L : String := "123"; V : String := "1234567890";
      N : String := "9007199254740993"; VW : String := "123.50";
      Extra : String := "") return String is
     ("{""t"":" & Quote (Stamp) & ",""o"":" & O & ",""h"":" & H & ",""l"":" & L &
      ",""c"":123.5,""v"":" & V & ",""n"":" & N & ",""vw"":" & VW & Extra & "}");

   function Page (Objects : String := ""; Token : String := "null"; Extra : String := "") return String is
     ("{""bars"":{" & Objects & "},""next_page_token"":" & Token & Extra & "}" & ASCII.LF);
   function Series (Rows : String; Symbol : String := "SYNTHA") return String is
     (Quote (Symbol) & ":[" & Rows & ']');
   function Reply
     (Content : String; At_Seconds : Duration := 0.0; Encoded_Token : String := "";
      Status : Natural := 200; Retry_After : String := ""; Rate_Reset : String := "") return Step is
     ((Reply => (Received, Status, To_Unbounded_String (Content), To_Unbounded_String (Retry_After),
                 To_Unbounded_String (Rate_Reset)),
       Token => To_Unbounded_String (Encoded_Token), At_Seconds => At_Seconds, others => <>));

   Valid : constant String := Page (Series (Bar));
   First_Page : constant String := Page (Series (Bar, "SYNTHB"), Quote ("a&+/%?="));
   Empty_Page : constant String := Page (Token => Quote ("second"));
   Last_Page : constant String := Page (Series (Bar & ',' & Bar (Summer)), Extra => ",""currency"":""USD""");
   Pages : aliased constant Script :=
     (Reply (First_Page), Reply (Empty_Page, 1.0, "&page_token=a%26%2B%2F%25%3F%3D"),
      Reply (Last_Page, 2.0, "&page_token=second"));

   procedure Run_Case
     (Steps : Script; Expected_Error : String := ""; Config : String := Default_Request;
      Subdir : String := "failures"; Write_Hook : access procedure (Path : String) := null;
      Page_Limit : Positive := 1000; Last_Timeout : Duration := 0.0;
      Max_Bytes : Natural := 0; Location : String := ""; Query : String := "";
      Expect_Missing : Boolean := True)
   is
      Parsed : constant Requests.Request := Requests.Parse (Config);
      Watch : aliased Fake_Clock;
      Expected : aliased constant Script := Steps;
      Client : Fake_HTTP (Watch'Access, Expected'Access);
      Message : Unbounded_String;
   begin
      Client.Base_Query := To_Unbounded_String (if Query = "" then Base & Image (Page_Limit) else Query);
      begin
         declare
            Run : constant Completed_Run := Collect
              (Parsed, (if Location = "" then Output & '/' & Subdir else Location), Client, Watch, Write_Hook);
         begin
            Check (Expected_Error = "", "unexpected completed dataset: " & Expected_Error);
            Check ((if Expect_Missing then Run.Missing.Contains ("SYNTHMISSING") else Run.Missing.Is_Empty),
                    "wrong missing symbol report");
            Put_Line (To_String (Run.Directory));
         end;
      exception
         when E : Error => Message := To_Unbounded_String (Ada.Exceptions.Exception_Message (E));
      end;
      Check (Index (To_String (Message), Secret) = 0, "secret leaked in diagnostic");
      Check ((if Expected_Error = "" then Length (Message) = 0
              else Index (To_String (Message), Expected_Error) > 0),
             "expected '" & Expected_Error & "', got '" & To_String (Message) & "'");
      Check (Client.Calls = Steps'Length and then not Client.Extra_Call, "wrong request attempt count");
      Check (not Client.Bad_Query, "query changed, feed fallback, or token was not escaped");
      Check (not Client.Bad_Time, "incorrect serial request timing");
      Check (Last_Timeout = 0.0 or else Last_Timeout = Client.Last_Timeout, "incorrect clipped timeout");
      Check (Max_Bytes = 0 or else Client.Cap = Max_Bytes, "response cap not forwarded");
   end Run_Case;

   procedure Reject (Content, Diagnostic : String) is
   begin
      Run_Case ((1 => Reply (Content)), Diagnostic);
   end Reject;

   procedure Reject_Request (Text : String) is
      Rejected : Boolean := False;
   begin
      declare
         Parsed : constant Requests.Request := Requests.Parse (Text);
         pragma Unreferenced (Parsed);
      begin
         null;
      end;
      Check (False, "invalid request accepted");
   exception
      when Error =>
         Rejected := True;
         Check (Rejected, "invalid request accepted");
   end Reject_Request;

   procedure Block_Manifest (Path : String) is
   begin
      if Simple_Name (Path) = "manifest.json" then
         Create_Directory (Path); --  Make opening the completion manifest fail.
      end if;
   end Block_Manifest;

   procedure Collide (Path : String) is
   begin
      if Simple_Name (Path) = "manifest.json" then
         declare
            Temp : constant String := Containing_Directory (Path);
         begin
            Create_Directory (Containing_Directory (Temp) & "/run-" & Temp (Temp'Last - 5 .. Temp'Last));
         end;
      end if;
   end Collide;

   Empty_Script : constant Script (1 .. 0) := (others => <>);

   procedure Collect_Large_Manifest is
      Marker : constant String := "[""SYNTHB"",""SYNTHA"",""SYNTHMISSING""]";
      At_List : constant Positive := Index (Default_Request, Marker);
      Request_Symbols, Encoded_Symbols : Unbounded_String;
      Steps : Script (1 .. Requests.Max_Pages);
      Symbols_Per_Page : constant := Requests.Max_Symbols / Requests.Max_Pages;
   begin
      for P in Steps'Range loop
         declare
            Objects : Unbounded_String;
         begin
            for I in 1 .. Symbols_Per_Page loop
               declare
                  Prefix : constant String := "SYNTH";
                  Suffix : constant String := Image ((P - 1) * Symbols_Per_Page + I);
                  Symbol : constant String :=
                    Prefix & (Requests.Max_Symbol_Length - Prefix'Length - Suffix'Length) * 'X' & Suffix;
               begin
                  if Length (Request_Symbols) > 0 then
                     Append (Request_Symbols, ',');
                     Append (Encoded_Symbols, "%2C");
                  end if;
                  Append (Request_Symbols, Quote (Symbol));
                  Append (Encoded_Symbols, Symbol);
                  if I > 1 then
                     Append (Objects, ',');
                  end if;
                  Append (Objects, Series (Bar & ',' & Bar (Summer), Symbol));
               end;
            end loop;
            Steps (P) := Reply
              (Page (To_String (Objects), (if P = Steps'Last then "null" else Quote ("page-" & Image (P + 1)))),
               Duration (P - 1), (if P = Steps'First then "" else "&page_token=page-" & Image (P)));
         end;
      end loop;
      declare
         Request : constant String := Replace_Slice
           (Sim_Request (Bars => 10_000), At_List, At_List + Marker'Length - 1,
            '[' & To_String (Request_Symbols) & ']');
         --  Preserve original JSON whitespace to reach the supported input cap.
         Padded : constant String := Request (Request'First .. Request'Last - 1) &
           (Requests.Max_Request_Bytes - Request'Length) * ' ' & '}';
      begin
         Run_Case (Steps, Config => Padded, Subdir => "large-manifest", Expect_Missing => False,
                   Query => "symbols=" & To_String (Encoded_Symbols) & Base (Index (Base, "&timeframe=") .. Base'Last) &
                     "1000");
      end;
   end Collect_Large_Manifest;
begin
   if Ada.Command_Line.Argument_Count = 2 and then Ada.Command_Line.Argument (2) = "--large-manifest" then
      Collect_Large_Manifest;
      return;
   end if;
   declare
      Checked_In : constant Requests.Request := Requests.Load ("examples/alpaca-request.json");
      Q : constant String := Requests.Query (Checked_In, "");
      use Alpaca.JSON;
      use type Node;
      Raw : constant String := "[9007199254740993,9999999999.99999999,1e9000]";
      Doc : Document (Nodes_For (Raw'Length), Raw'Length);
      Item : Node;
   begin
      Check (Index (Q, "symbols=AAPL%2CMSFT%2CSPY") = 1 and then Index (Q, "&asof=2024-01-05") > 0 and then
             Requests.Bounds (Checked_In) = Requests.Limits'(20, 10_000, 1_048_576, 3, 10, 120, 1000),
             "example request settings changed");
      Parse (Doc, Raw);
      Item := First (Doc, J.Root);
      Check (Integer_64 (Doc, Item) = 9_007_199_254_740_993, "integer passed through a float");
      Item := Next (Doc, Item);
      Check (Number (Doc, Item) = "9999999999.99999999", "price lexeme changed");
      Check (Number (Doc, Next (Doc, Item)) = "1e9000", "unknown number routed through a float");
      Check (Times.Retry_Wait ("Tuesday, 02-Jan-24 05:00:04 GMT", "", Epoch) = 4.0,
             "RFC 850 retry date was ignored");
      Check (Times.Retry_Wait ("Tue Jan  2 05:00:04 2024", "", Epoch) = 4.0,
             "asctime retry date was ignored");
      Check (Times.Retry_Wait ("Fri, 01 Jan 2100 00:00:00 GMT", "", Epoch) > 120.0,
             "distant retry date exceeded Duration range");
   end;

   Run_Case (Pages, Subdir => "success");
   Run_Case (Pages, Subdir => "success");
   Run_Case ((1 => Reply (Page (Series (Bar (O => "9999999999.99999999", H => "9999999999.99999999"))))),
             Subdir => "boundary");
   Run_Case ((1 => Reply (Page (Series (Bar, "SYNTHB") & ',' & Series (Bar)))), Subdir => "multisymbol");
   Reject_Request (Sim_Request (Feed => "iex"));
   Reject_Request (Sim_Request (Attempts => 4));
   Reject_Request (Sim_Request (Run_Seconds => 121));
   Reject_Request (Default_Request & "{}" );
   Reject (Page (Series (Bar (O => "123.456789123"))), "eight decimal");
   Reject (Page (Series (Bar (H => "1e100000000000"))), "supported range");
   Reject (Page (Series (Bar (V => "9223372036854775808"))), "64-bit");
   Reject (Page (Series (Bar (N => "9223372036854775808"))), "64-bit");
   Reject (Page (Series (Bar (V => "9007199254740993"))), "volume exceeds");
   Reject (Page (Series (Bar (V => "1.0"))), "64-bit");
   Reject (Page (Series (Bar (V => "-1"))), "volume exceeds");
   Reject (Page (Series (Bar (N => "-1"))), "trade count");
   Reject (Page (Series (Bar (H => "123.49"))), "OHLC");
   Reject (Page (Series (Bar (VW => "0"))), "positive");
   --  Invented VWAP: the current parser applies core precision even though
   --  VWAP is retained only in the raw page. Do not change that on speculation.
   Reject (Page (Series (Bar (VW => "123.500000001"))), "eight decimal");
   Reject (Page (Series (Bar (Extra => ",""\u006e"":1"))), "duplicate JSON");
   Reject (Page (Series (Bar), Extra => ",""unknown"":{""x"":1,""x"":2}"), "duplicate JSON");
   Reject (Page (Series (Bar (O => "NaN"))), "invalid JSON");
   Reject (Page (Series (Bar (O => Quote ("123.45")))), "JSON number");
   Reject (Page (Series ("{""t"":" & Quote (Winter) & '}')), "JSON integer");
   Reject ("{""bars"":{},""next_page_token"":null} trailing", "invalid JSON");
   Reject ("{""bars"":[],""next_page_token"":null}", "symbol object");
   Reject ("{""bars"":{}}", "missing next_page_token");
   Reject (Page (Series (Bar ("2024-02-30T00:00:00Z"))), "RFC3339");
   Reject (Page (Series (Bar ("2024-01-02T05:00:00.00001Z"))), "fractional timestamp");
   Reject (Page (Series (Bar ("2024-01-02T05:00:60Z"))), "RFC3339");
   Reject (Page (Series (Bar ("2024-01-02T04:59:59Z"))), "outside request window");
   Reject (Page (Series (Bar ("2024-07-02T04:00:01Z"))), "outside request window");
   Reject (Page (Series (Bar, "WRONG")), "unrequested symbol");
   Reject (Page (Series (Bar & ',' & Bar ("2024-01-02T05:00:00Z"))), "duplicate or non-increasing");
   Reject (Page (Extra => ",""currency"":""EUR"""), "currency");
   Reject (Page (Token => Quote ("")), "empty continuation");
   Reject (Page, "no bars");

   Run_Case ((Reply (Page (Series (Bar (Summer)), Quote ("a"))), Reply (Valid, 1.0, "&page_token=a")),
             "non-increasing");
   Run_Case ((Reply (Page (Series (Bar), Quote ("a"))), Reply (Valid, 1.0, "&page_token=a")),
             "duplicate");
   Run_Case ((Reply (Page (Token => Quote ("a"))), Reply (Page (Token => Quote ("b")), 1.0, "&page_token=a"),
             Reply (Page (Token => Quote ("a")), 2.0, "&page_token=b")), "repeated continuation");
   Run_Case ((1 => Reply (First_Page)), "page limit", Config => Sim_Request (Pages => 1));
   Run_Case (Pages, "run bar limit", Config => Sim_Request (Bars => 1));
   Run_Case ((1 => Reply (Page (Series (Bar & ',' & Bar (Summer))))), "page bar limit",
             Config => Sim_Request (Limit => 1), Page_Limit => 1);
   Run_Case ((1 => Reply (First_Page)), "response byte", Config => Sim_Request (Bytes => 32), Max_Bytes => 32);
   Run_Case ((1 => Reply (First_Page)), "run deadline", Config => Sim_Request (Run_Seconds => 1),
             Last_Timeout => 1.0);
   Run_Case ((1 => Reply (Secret, Status => 429, Retry_After => "99999999999999999999")),
             "run deadline");
   Run_Case ((1 => Reply (Secret, Status => 401)), "401");
   Run_Case ((1 => Reply (Secret, Status => 403)), "403");
   Run_Case ((1 => Reply (Secret, Status => 302)), "redirect rejected");
   Run_Case ((1 => Reply (Secret, Status => 400)), "400");
   Run_Case ((1 => ((Result => Permanent, Content => To_Unbounded_String (Secret), others => <>),
                    Null_Unbounded_String, 0.0, 0.0)), "permanent HTTPS");
   Run_Case ((1 => ((Result => Unsafe_Response, Content => To_Unbounded_String (Secret), others => <>),
                    Null_Unbounded_String, 0.0, 0.0)), "unsafe response");
   Run_Case ((1 => ((Result => Too_Large, others => <>), Null_Unbounded_String, 0.0, 0.0)), "response byte");
   Run_Case ((Reply (First_Page), Reply (Secret, 1.0, "&page_token=a%26%2B%2F%25%3F%3D", 403)), "403");
   Run_Case ((Reply (Secret, Status => 429, Retry_After => "3", Rate_Reset => "1704171604"),
             Reply (Secret, 4.0, Status => 503, Retry_After => "0"), Reply (Valid, 6.0)), Subdir => "retry");
   Run_Case ((Reply (Secret, Status => 429, Retry_After => "Tue, 02 Jan 2024 05:00:04 GMT"),
             Reply (Valid, 4.0)), Subdir => "retry");
   Run_Case ((Reply (Secret, Status => 429, Retry_After => "0x10", Rate_Reset => "+1704171604"),
             Reply (Valid, 1.0)), Subdir => "retry");
   Run_Case ((((Result => Transient, others => <>), Null_Unbounded_String, 0.0, 10.0), Reply (Valid, 11.0)),
             Config => Sim_Request (Run_Seconds => 15), Subdir => "retry", Last_Timeout => 4.0);
   Run_Case ((1 => ((Result => Transient, others => <>), Null_Unbounded_String, 0.0, 10.0)),
             "run deadline", Config => Sim_Request (Run_Seconds => 10), Last_Timeout => 10.0);
   Run_Case ((Reply (Secret, Status => 502), Reply (Secret, 1.0, Status => 503)), "attempt limit",
             Config => Sim_Request (Attempts => 2));
   Run_Case ((1 => Reply (Valid)), "cannot write normalized", Write_Hook => Block_Manifest'Access);
   Run_Case ((1 => Reply (Valid)), "without replacing", Subdir => "collision", Write_Hook => Collide'Access);
   Run_Case (Empty_Script, "outside a Git checkout", Location => Current_Directory & "/build/not-a-run");
   Run_Case (Empty_Script, "outside a Git checkout", Location => Output & "/into-checkout/new-child");
   Run_Case ((1 => Reply (Valid)), Subdir => "outside-link/new-parent/new-child/");
   --  Exact qualification request, but all numbers are invented and the
   --  transport is fake. Test the verifier against the collector's own files.
   declare
      Four_Days : constant String := Bar & ',' & Bar ("2024-01-03T05:00:00Z") & ',' &
        Bar ("2024-01-04T00:00:00-05:00", O => "123.4500000000") & ',' & Bar ("2024-01-05T05:00:00Z");
      Example_Query : constant String :=
        "symbols=AAPL%2CMSFT%2CSPY&timeframe=1Day&start=2024-01-02T05%3A00%3A00Z" &
        "&end=2024-01-06T04%3A59%3A59Z&feed=sip&adjustment=raw&asof=2024-01-05&currency=USD&sort=asc&limit=1000";
   begin
      Run_Case
        ((Reply (Page (Series (Four_Days, "AAPL") & ',' & Series (Four_Days, "MSFT"), Quote ("invented-next"))),
          Reply (Page (Series (Four_Days, "SPY"), Extra => ",""currency"":""USD"""), 1.0,
                 "&page_token=invented-next")),
         Config => Requests.Provenance (Requests.Load ("examples/alpaca-request.json")),
         Subdir => "qualification", Query => Example_Query, Expect_Missing => False);
   end;
   Put_Line (Standard_Error, "PASS: " & Image (Checks) & " Alpaca fake-transport checks");
end Test_Alpaca;