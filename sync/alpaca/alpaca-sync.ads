--  SPDX-License-Identifier: Apache-2.0

with Alpaca.Collector;
with Alpaca.Requests;
with Market.Collection.Intraday;
with Market.Storage;

package Alpaca.Sync is
   --  Incremental synchronization of daily or minute Alpaca bars into a
   --  `Market.Storage` database (`market-sync`, `market_sync.gpr`). `Load`
   --  reads a version 1 or 2 configuration and its session calendar; `Plan`
   --  and `Plan_Minutes` find missing labels offline with `Market.Collection`;
   --  `Synchronize` collects each missing window with `Alpaca.Collector`,
   --  verifies and imports each archive with `Alpaca.Storage_Import`, and
   --  rechecks coverage. The formats, bounds and recovery steps are
   --  described in `docs/incremental-collection.md`. This is an internal
   --  component of `market-sync`, not a supported library API.

   --  The provider-independent planner.
   package Planning renames Market.Collection;
   --  Provider-independent one-minute planner.
   package Minutes renames Market.Collection.Intraday;
   --  The storage contract.
   package Storage renames Market.Storage;

   --  A configuration, its calendar, or a request derived from them is
   --  invalid or cannot be read.
   Invalid_Configuration : exception;
   --  Largest `max_http_attempts` bound.
   Max_HTTP_Attempts : constant := 10_000;
   --  Largest `sync_timeout_seconds` bound: one hour.
   Max_Seconds : constant := 3_600;

   --  A validated synchronization configuration. Use Load before planning;
   --  keep settings and files stable throughout the invocation. Calendar and
   --  Plan_Bounds apply only to One_Day; Schedule, Lag and Minute_Bounds
   --  only to One_Minute. Values own their data; serialize changes.
   --  @field Calendar Sessions of the referenced calendar file.
   --  @field Targets Series to complete, one per configured symbol, all
   --  with the configured profile and `asof`.
   --  @field From_Date First date to cover.
   --  @field Through_Date Last date to cover, inclusive.
   --  @field Archive Absolute directory that receives the run archives.
   --  @field Plan_Bounds Planner limits: symbols, windows and sessions per
   --  window.
   --  @field Request_Bounds Collector limits of each window's request.
   --  @field Page_Limit `page_limit`: most bars per response page, 1 to
   --  10,000.
   --  @field Total_Attempts `max_http_attempts`: transport attempts for the
   --  whole synchronization, retries and continuation pages included.
   --  @field Total_Seconds `sync_timeout_seconds`: time for the whole
   --  synchronization, planning included.
   type Settings is record
      --  Request and synchronization schema selected by Load.
      Profile : Requests.Bar_Timeframe := Requests.One_Day;
      --  Explicit UTC trading spans for schema 2.
      Schedule : Minutes.Schedule;
      --  Whole seconds after completion for schema 2.
      Lag : Minutes.Delay_Seconds := 0;
      --  Resource ceilings for schema 2.
      Minute_Bounds : Minutes.Bounds;
      Calendar : Planning.Session_Calendar;
      Targets : Planning.Series_Lists.Vector;
      From_Date, Through_Date : Planning.Date;
      Archive : Storage.Text;
      Plan_Bounds : Planning.Bounds := (1, 1, 1);
      Request_Bounds : Requests.Limits;
      Page_Limit : Positive;
      Total_Attempts, Total_Seconds : Positive;
   end record;

   --  Reads and validates a configuration file (see
   --  `examples/sync-config.json` and `examples/sync-minute-config.json`),
   --  at most 16 KiB. V2 requires 1Min, a v2 calendar, explicit eligibility
   --  delay in seconds, and interval, planned-minute and query row limits.
   --  Minutes per window replace sessions per window with the same request
   --  capacity checks. V1 has exactly nine
   --  members: `schema_version` (1); `from_date` and `through_date`;
   --  `archive_directory`, an absolute path; `page_limit`; `series`, with
   --  exactly `provider` (`alpaca`), `feed` (`sip`), `adjustment` (`raw`),
   --  `sort` (`asc`), `timeframe`, `currency` and `asof`; `bounds`, with
   --  exactly the 13 planner, synchronization and collector limits;
   --  `symbols`, 1 to `max_symbols` distinct symbols; and
   --  `session_calendar`, a calendar path that is absolute or relative to
   --  the configuration's directory. Every window's request must pass
   --  `Alpaca.Requests.Parse`, so `timeframe` must be `1Day`, `currency`
   --  `USD`, and `max_sessions_per_window` at most `max_bars` and at most
   --  `page_limit` times `max_pages`. The calendar may have at most
   --  `max_calendar_sessions` sessions, and its declared span must contain
   --  the dates. Paths are 1 to 4,095 characters without control
   --  characters.
   --  @param Path Configuration file.
   --  @return The validated settings, with the calendar loaded.
   --  @exception Invalid_Configuration The configuration or calendar cannot
   --  be read or is invalid.
   function Load (Path : String) return Settings;
   --  Computes the daily collection plan offline: the eligible sessions of each
   --  target that DB lacks, grouped into windows. No network access.
   --  Storage exceptions raised while reading DB propagate.
   --  @param DB Database to inspect; it is only read.
   --  @param Config Settings from `Load`.
   --  @param Now_UTC Snapshot that decides eligibility, canonical UTC.
   --  @return The plan of `Market.Collection.Build`.
   --  @exception Invalid_Configuration Config is not valid.
   --  @exception Invalid_Input (Market.Collection.Invalid_Input) Now_UTC
   --  or the calendar range fails `Market.Collection.Build`'s checks.
   --  @exception Limit_Exceeded (Market.Collection.Limit_Exceeded) The plan
   --  exceeds its row or window limits.
   function Plan
     (DB : Storage.Database'Class; Config : Settings; Now_UTC : Planning.Timestamp) return Planning.Plan;
   --  Constructs an offline minute plan using one supplied UTC snapshot.
   --  Storage and cancellation errors propagate. No resources are retained.
   --  @param DB Open database implementing Timestamp_Reader; borrowed exclusively.
   --  @param Config Minute settings from Load.
   --  @param Now_UTC Canonical snapshot for the entire plan.
   --  @param Checkpoint Optional synchronous non-reentrant budget check.
   --  @return Ordered plan including deferred minutes and storage work.
   --  @exception Invalid_Configuration Unsupported database or settings.
   --  @exception Invalid_Input Invalid minute planner inputs.
   --  @exception Limit_Exceeded Planned minutes, windows, minimum attempts or minimum spacing exceed bounds.
   function Plan_Minutes
     (DB : Storage.Database'Class; Config : Settings; Now_UTC : Planning.Timestamp;
      Checkpoint : access procedure := null) return Minutes.Minute_Plan;

   --  Item must be a window from Plan for this configuration.
   --  Builds the collector request for one window: its symbol, from the UTC
   --  label of its first session to that of its last, with the configured
   --  page limit and collector bounds.
   --  @param Config Settings from `Load`.
   --  @param Item Window of one of Config's targets.
   --  @return The validated request.
   --  @exception Invalid_Configuration Item is empty, has more than
   --  `max_sessions_per_window` sessions, belongs to another series, or
   --  gives an invalid request.
   function Request_For (Config : Settings; Item : Planning.Window) return Requests.Request;

   --  Overall outcome of `Synchronize`.
   type Disposition is (
      --  Every eligible label of every target is stored.
      Complete,
      --  The plan had no window; nothing was collected.
      No_Work,
      --  Every window was processed, but labels are still missing
      --  because the provider returned no bar for them.
      Incomplete,
      --  A failure stopped the synchronization; see `Failure`.
      Failed);
   --  Why a synchronization failed. Every failure stops further windows.
   type Failure_Kind is (
      --  No failure.
      None,
      --  The preflight (`Before_Collect`) raised `Error`, for example for
      --  the credential or TLS environment.
      Environment_Rejected,
      --  The collector raised `Error`; no archive was published for the
      --  window.
      Collection_Failed,
      --  An archive's request differs from the window's, or a bar is not
      --  an eligible label in that window; nothing was imported.
      Unexpected_Observations,
      --  A published archive failed verification.
      Invalid_Archive,
      --  The archive conflicts with stored bars; its import was rolled
      --  back.
      Import_Conflict,
      --  The database was invalid, busy or failed, rejected the input, or
      --  the window's coverage could not be rechecked.
      Storage_Failure,
      --  The attempts or time of the whole synchronization ran out.
      Budget_Exhausted,
      --  Any other exception during a window, such as one raised by the
      --  preflight.
      Local_Failure);
   --  Aggregate report of a synchronization; it never contains bars,
   --  symbols or paths.
   --  @field Windows Windows in the plan.
   --  @field Completed_Archives Archives published, empty ones included.
   --  @field Imported_Datasets Archives registered as new datasets.
   --  @field Empty_Archives Published archives without bars; they are not
   --  imported.
   --  @field HTTP_Attempts Transport attempts used.
   type Result is record
      --  Overall outcome.
      Status : Disposition := Failed;
      --  Reason when `Status` is `Failed`, otherwise `None`.
      Failure : Failure_Kind := None;
      --  Coverage totals of the plan before any collection.
      Initial : Planning.Coverage;
      Windows, Completed_Archives, Imported_Datasets, Empty_Archives, HTTP_Attempts : Natural := 0;
      --  Bars stored that were not stored before.
      New_Bars : Storage.Count := 0;
      --  Eligible labels still missing after the processed windows.
      Remaining : Natural := 0;
      --  False when planning ran out of budget or a recheck failed; then
      --  `Remaining` is not reliable.
      Remaining_Known : Boolean := True;
   end record;

   --  Replan using one wall-clock snapshot. Each archive is independently
   --  imported; a failed window stops further collection. Before_Collect is
   --  optional production preflight (e.g. credential/TLS environment checks).
   --
   --  Plans with `Timer.Wall` as the snapshot, then handles the windows in
   --  plan order: calls Before_Collect, collects one archive (publishing
   --  it even without bars), imports it with
   --  `Alpaca.Storage_Import.Import_Run` after checking that its request and
   --  every bar belong to the window, and rechecks the window's coverage.
   --  Planning and all windows share one `Alpaca.Collector.Work_Budget` of
   --  `max_http_attempts` attempts and `sync_timeout_seconds` seconds. No
   --  window is collected twice. The first failure stops the loop; earlier
   --  imports and archives are kept. Running out of budget while planning
   --  is reported as `Budget_Exhausted`; any other planning exception,
   --  including a storage exception, propagates before any collection.
   --  Minute settings require a timestamp reader and recheck delay at the
   --  actual start. Initial.Expected counts eligible labels in either mode.
   --  Borrow all arguments synchronously; do not share DB, Client or Timer.
   --  @param DB Database to complete.
   --  @param Config Settings from `Load`.
   --  @param Client Transport for every window.
   --  @param Timer Clock for the snapshot, the budget and the collector.
   --  @param Before_Collect Check called before each window with the
   --  request text and the archive directory, or null.
   --  @return Counts and the outcome; failures during the windows are
   --  reported here, not raised.
   --  @exception Invalid_Configuration Config is not valid.
   --  @exception Invalid_Input (Market.Collection.Invalid_Input) Planning
   --  rejected an input.
   --  @exception Limit_Exceeded (Market.Collection.Limit_Exceeded) Planning
   --  exceeded its row or window limits.
   function Synchronize
     (DB : in out Storage.Database'Class; Config : Settings; Client : in out Collector.Transport'Class;
      Timer : in out Collector.Clock'Class;
      Before_Collect : access procedure (Provenance, Archive : String) := null) return Result;
end Alpaca.Sync;