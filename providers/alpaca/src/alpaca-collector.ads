--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar;
with Ada.Real_Time;
with Ada.Strings.Unbounded;
with Alpaca.Requests;

package Alpaca.Collector is
   --  Collection of one request into a private run archive. `Collect` pages
   --  through `Endpoint` with an injected `Transport` and `Clock`, retries
   --  within the request's limits, decodes and checks every page, and
   --  publishes the archive only when the whole run succeeded. Production
   --  uses `Alpaca.HTTPS.Client` and the system clocks; tests use doubles.
   use Ada.Strings.Unbounded;

   --  How one transport attempt ended.
   type Outcome is (
      --  A complete HTTP response; `Status` says which.
      Received,
      --  A timeout or a retryable network failure; the attempt may be
      --  repeated.
      Transient,
      --  A failure that retrying cannot fix, such as a certificate error or
      --  an unusable credential or TLS environment.
      Permanent,
      --  The body exceeded the byte limit; it takes precedence over the
      --  status.
      Too_Large,
      --  The request was refused before it was sent (an unsafe query, or
      --  credential text in it), or a response containing credential text
      --  was discarded.
      Unsafe_Response);
   --  Result of one transport attempt. The default value is a `Permanent`
   --  failure.
   --  @field Content Body of an HTTP 200 response, byte for byte; empty
   --  otherwise.
   --  @field Retry_After `Retry-After` header value, or empty.
   --  @field Rate_Reset `X-RateLimit-Reset` header value, or empty.
   type Response is record
      --  How the attempt ended.
      Result : Outcome := Permanent;
      --  HTTP status when `Result` is `Received`, otherwise 0.
      Status : Natural := 0;
      Content, Retry_After, Rate_Reset : Unbounded_String;
   end record;

   --  Sends one request to `Endpoint`. Implemented by `Alpaca.HTTPS.Client`
   --  and by test doubles.
   type Transport is limited interface;
   --  One request only, with no automatic retry or redirect. Implementations
   --  must bound receipt and honor the monotonic timeout passed by Collect.
   --  They report every failure through Reply; an exception from Get makes
   --  `Collect` fail with a fixed message, so no exception text (which could
   --  hold headers, URLs or bodies) reaches the caller.
   --  @param Client Transport to use.
   --  @param Query Query string from `Alpaca.Requests.Query`.
   --  @param Timeout Time left for this attempt, connection included.
   --  @param Max_Bytes Largest body to accept.
   --  @param Reply Outcome, status, body and retry hints.
   procedure Get
     (Client : in out Transport; Query : String; Timeout : Duration;
      Max_Bytes : Positive; Reply : out Response) is abstract;

   --  Time source of a collection: a monotonic clock for deadlines and
   --  spacing, and the wall clock for manifest times and HTTP dates.
   type Clock is limited interface;
   --  Current monotonic time.
   --  @param Timer Clock to read.
   --  @return The time.
   function Monotonic (Timer : Clock) return Ada.Real_Time.Time is abstract;
   --  Current wall-clock time.
   --  @param Timer Clock to read.
   --  @return The time.
   function Wall (Timer : Clock) return Ada.Calendar.Time is abstract;
   --  Waits until a monotonic time.
   --  @param Timer Clock to use.
   --  @param Until_Time Monotonic time to wait for.
   procedure Sleep_Until (Timer : in out Clock; Until_Time : Ada.Real_Time.Time) is abstract;

   --  A shared `Work_Budget` ran out of attempts or time.
   Work_Limit : exception;
   --  Attempt and time budget shared by several `Collect` calls, such as
   --  the windows of one synchronization. It also carries the spacing of
   --  the last attempt into the next run.
   type Work_Budget is limited private;
   --  Starts a budget.
   --  @param Timer Clock that every run using the budget must also use.
   --  @param Attempts Most transport attempts in total.
   --  @param Seconds Time from now until the budget expires.
   --  @return A budget with no attempts used.
   function Start_Budget (Timer : Clock'Class; Attempts, Seconds : Positive) return Work_Budget;
   --  Number of transport attempts made against Budget.
   --  @param Budget Budget to inspect.
   --  @return The attempts used so far.
   function Attempts_Used (Budget : Work_Budget) return Natural;
   --  Checks that Budget has not expired.
   --  @param Budget Budget to check.
   --  @param Timer Clock of the budget.
   --  @exception Work_Limit The budget's deadline has passed.
   procedure Check_Budget (Budget : Work_Budget; Timer : Clock'Class);

   --  A published run archive.
   --  @field Directory Path of the published `run-XXXXXX` directory.
   --  @field Missing Requested symbols with no bars, in ascending order.
   --  @field Bars Number of bars in the archive.
   type Completed_Run is record
      Directory : Unbounded_String;
      Missing : Strings.Vector;
      Bars : Natural;
   end record;

   --  The optional hook is for offline fault injection. It runs immediately
   --  before a file is created, with its temporary path, never on publication.
   --  A shared budget uses the same clock across runs and retains the previous
   --  attempt's spacing. Allow_Empty publishes valid zero-row responses.
   --
   --  Collects Config into a new archive under Output_Dir. The run ends at
   --  `run_timeout_seconds` or at the budget's deadline, whichever is
   --  first; attempts start at least `min_request_interval_milliseconds`
   --  apart, and each may take `request_timeout_seconds`. Each page is
   --  fetched with up to `max_attempts_per_page` attempts: an HTTP 200
   --  completes it unless it arrived after the attempt's deadline, when it
   --  counts as a timeout; HTTP 429, 5xx and `Transient` are retried after the
   --  longer of an exponential backoff (1, 2 seconds) and the server's
   --  hint (`Alpaca.Times.Retry_Wait`); anything else fails the run. Pages
   --  follow `next_page_token` until it is null, at most `max_pages`, and
   --  a token may not repeat. Every page is decoded by `Alpaca.Pages` and
   --  kept as raw bytes; `Alpaca.Datasets` then writes `bars.csv` and the
   --  manifest and publishes the directory without replacing anything. On
   --  failure nothing is published and the temporary directory is removed
   --  (best effort). An intraday request's last inclusive label must have
   --  completed at the run's initial wall time, before any transport attempt.
   --  @param Config Validated request.
   --  @param Output_Dir Directory for the archive, outside any Git checkout.
   --  @param Client Transport for the attempts.
   --  @param Timer Clock for deadlines, spacing and manifest times.
   --  @param Before_Write Test hook, or null.
   --  @param Budget Shared budget, or null for a standalone run.
   --  @param Not_Before Optional canonical UTC acquisition floor. A start
   --  earlier than this instant raises Error before publication or transport.
   --  @param Allow_Empty Publish a run that received no bars.
   --  @return The published directory, the symbols without bars and the
   --  bar count.
   --  @exception Error A limit or deadline was reached, a response was
   --  rejected (HTTP 3xx, 401, 403 or another unexpected status, too
   --  large, unsafe, a permanent failure or an invalid page), the run has
   --  no bars and Allow_Empty is false, the requested minute has not ended,
   --  the wall clock moved before the recorded intraday start, or a file
   --  could not be written or published.
   --  @exception Work_Limit Budget has no attempts or time left.
   function Collect
     (Config : Requests.Request; Output_Dir : String; Client : in out Transport'Class;
      Timer : in out Clock'Class; Before_Write : access procedure (Path : String) := null;
      Budget : access Work_Budget := null; Allow_Empty : Boolean := False;
      Not_Before : String := "")
      return Completed_Run;

private
   --  Updated by `Collect` before each transport attempt, so an attempt
   --  counts even if its request fails.
   --  @field Deadline Monotonic time at which the budget expires.
   --  @field Next_Request Earliest time of the next attempt, after the
   --    request spacing of the last one; carried into the next run.
   --  @field Limit Most attempts in total.
   --  @field Used Attempts made so far.
   type Work_Budget is limited record
      Deadline, Next_Request : Ada.Real_Time.Time;
      Limit : Positive := 1;
      Used : Natural := 0;
   end record;
end Alpaca.Collector;