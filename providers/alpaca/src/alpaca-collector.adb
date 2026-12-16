--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Indefinite_Ordered_Sets;
with Alpaca.Datasets;
with Alpaca.Pages;
with Alpaca.Times;
with Market.Fixtures;

package body Alpaca.Collector is
   use Ada.Real_Time;
   package Tokens is new Ada.Containers.Indefinite_Ordered_Sets (String);

   function Start_Budget (Timer : Clock'Class; Attempts, Seconds : Positive) return Work_Budget is
      Now : constant Time := Timer.Monotonic;
   begin
      return (Deadline => Now + Ada.Real_Time.Seconds (Seconds), Next_Request => Now,
              Limit => Attempts, Used => 0);
   end Start_Budget;

   function Attempts_Used (Budget : Work_Budget) return Natural is (Budget.Used);

   procedure Check_Budget (Budget : Work_Budget; Timer : Clock'Class) is
   begin
      if Timer.Monotonic >= Budget.Deadline then
         raise Work_Limit;
      end if;
   end Check_Budget;

   function Collect
     (Config : Requests.Request; Output_Dir : String; Client : in out Transport'Class;
      Timer : in out Clock'Class; Before_Write : access procedure (Path : String) := null;
      Budget : access Work_Budget := null; Allow_Empty : Boolean := False;
      Not_Before : String := "")
      return Completed_Run
   is
      Caps : constant Requests.Limits := Requests.Bounds (Config);
      Started : constant Times.Timestamp := Times.UTC_Image (Timer.Wall);
      Run_Deadline : constant Time := Timer.Monotonic + Seconds (Caps.Run_Seconds);
      Deadline : constant Time :=
        (if Budget = null or else Run_Deadline <= Budget.Deadline then Run_Deadline else Budget.Deadline);
      Spacing : constant Time_Span := Milliseconds (Caps.Interval_MS);
      Next_Request : Time := (if Budget = null then Timer.Monotonic else Budget.Next_Request);
      Writer : Datasets.Run (Before_Write);
      Rows : Pages.Symbol_Bars.Map;
      Seen : Tokens.Set;
      Token : Unbounded_String;
      Total : Natural := 0;
      Currency, Page_Currency : Boolean := False;
      Result : Completed_Run;

      procedure Check_Deadline is
      begin
         if Budget /= null then
            Check_Budget (Budget.all, Timer);
         end if;
         Require (Timer.Monotonic < Deadline, "run deadline exceeded");
      end Check_Deadline;

      function Fetch (Query : String) return Unbounded_String is
         Reply : Response;
         Request_Deadline : Time;
         Retry_Not_Before : Time := Next_Request;
      begin
         for Attempt in 1 .. Caps.Attempts loop
            declare
               Earliest : constant Time :=
                 (if Next_Request > Retry_Not_Before then Next_Request else Retry_Not_Before);
            begin
               if Budget /= null and then
                 (Budget.Used >= Budget.Limit or else Earliest >= Budget.Deadline)
               then
                  raise Work_Limit;
               end if;
               Require (Earliest < Deadline, "retry or request spacing exceeds run deadline");
               if Timer.Monotonic < Earliest then
                  Timer.Sleep_Until (Earliest);
               end if;
            end;
            Check_Deadline;
            declare
               Now : constant Time := Timer.Monotonic;
               Attempt_End : constant Time := Now + Seconds (Caps.Timeout_Seconds);
            begin
               Next_Request := Now + Spacing;
               Request_Deadline := (if Deadline < Attempt_End then Deadline else Attempt_End);
               Require (Now < Request_Deadline, "run deadline exceeded");
               if Budget /= null then
                  Budget.Used := Budget.Used + 1;
                  Budget.Next_Request := Next_Request;
               end if;
               begin
                  Client.Get (Query, To_Duration (Request_Deadline - Now), Caps.Response_Bytes, Reply);
               exception
                  --  The transport must return a classification, not external
                  --  exception text (which may include headers, URLs or bodies).
                  when others => raise Error with "transport failed unexpectedly";
               end;
            end;
            Check_Deadline;
            Require (Reply.Result /= Too_Large and then Length (Reply.Content) <= Caps.Response_Bytes,
                     "response byte limit exceeded");
            Require (Reply.Result /= Unsafe_Response, "unsafe response discarded");
            Require (Reply.Result /= Permanent, "permanent HTTPS transport failure");
            if Reply.Result = Received then
               Require (Reply.Status not in 300 .. 399, "HTTP redirect rejected");
               Require (Reply.Status /= 401, "HTTP 401: authentication rejected");
               Require (Reply.Status /= 403, "HTTP 403: SIP access refused; no feed fallback");
               Require (Reply.Status in 200 | 429 | 500 .. 599,
                        "unexpected Alpaca HTTP status " & Image (Reply.Status));
               if Reply.Status = 200 and then Timer.Monotonic < Request_Deadline then
                  return Reply.Content;
               end if;
            end if;

            Require (Attempt < Caps.Attempts,
                     (if Reply.Status in 429 | 500 .. 599 then
                         "attempt limit reached after HTTP " & Image (Reply.Status)
                      else "attempt limit reached after transport timeout or transient failure"));
            declare
               Backoff : constant Duration := Duration (2 ** (Attempt - 1));
               Hint : constant Duration :=
                 (if Reply.Result = Received and then Reply.Status in 429 | 500 .. 599 then
                     Times.Retry_Wait (To_String (Reply.Retry_After), To_String (Reply.Rate_Reset), Timer.Wall)
                  else 0.0);
            begin
               Retry_Not_Before := Timer.Monotonic + To_Time_Span (Duration'Max (Backoff, Hint));
            end;
         end loop;
         raise Program_Error; --  The final attempt either returns or raises.
      end Fetch;
   begin
      Check_Deadline;
      if Budget /= null and then Budget.Used >= Budget.Limit then
         raise Work_Limit;
      end if;
      Require (Started >= Not_Before, "request not yet eligible");
      Requests.Check_Completed (Config, Started);
      Datasets.Start (Writer, Output_Dir);
      for Symbol of Requests.Symbols (Config) loop
         Rows.Insert (Symbol, Market.Fixtures.Bar_Vectors.Empty_Vector);
      end loop;
      for Page_Number in 1 .. Caps.Pages loop
         Check_Deadline;
         declare
            Raw : constant String := To_String (Fetch (Requests.Query (Config, To_String (Token))));
         begin
            Pages.Decode (Raw, Config, Rows, Total, Token, Page_Currency);
            Currency := Currency or Page_Currency;
            if Length (Token) > 0 then
               Require (not Seen.Contains (To_String (Token)), "repeated continuation token");
               Require (Page_Number < Caps.Pages, "page limit exceeded before pagination completed");
               Seen.Insert (To_String (Token));
            end if;
            Check_Deadline;
            Datasets.Page (Writer, Raw);
         end;
         exit when Length (Token) = 0;
      end loop;
      Check_Deadline;
      Require (Total > 0 or else Allow_Empty, "dataset has no bars");
      Datasets.Finish (Writer, Config, Rows, Total, Started, Times.UTC_Image (Timer.Wall),
                       Currency, Result.Missing);
      Result.Directory := To_Unbounded_String (Datasets.Final_Path (Writer));
      Result.Bars := Total;
      Check_Deadline;
      Datasets.Publish (Writer);
      return Result;
   end Collect;
end Alpaca.Collector;