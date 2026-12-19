--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Market.Backtest.Intraday.Performance;
with Market.Backtest.Money;
with Market.Backtest.Intraday.Portfolios;
with Market.Replay.Intraday;
with Market.Strategies.Intraday;

generic
   --  Definite, independently copyable parameter value; no borrowed or mutable shared state.
   type Parameters is private;
   --  Caller-owned typed axis values and any constant strategy settings.
   type Axes (<>) is private;
   --  Ordered extents of Values, including any empty dimensions.
   --  @param Values Typed experiment axes.
   --  @return Shape passed to Create_Grid.
   with function Shape (Values : Axes) return Extents;
   --  Canonical, unique axis name (Index = 0) or canonical value text.
   --  @param Values Typed experiment axes.
   --  @param Axis One-based axis number, in Shape order.
   --  @param Index Zero for the name; otherwise the one-based value index.
   --  @return Nonempty printable ASCII, at most Max_Text bytes.
   with function Axis_Field (Values : Axes; Axis : Positive; Index : Natural) return String;
   --  Materialize one typed candidate, including any non-axis constraints.
   --  @param Values Typed experiment axes and constant settings.
   --  @param Indices One-based value index per axis in Shape order.
   --  @return Independent parameter value, including for excluded combinations.
   with function Build (Values : Axes; Indices : Coordinates) return Parameters;
   --  Encode all effective strategy parameters, including constant settings and
   --  portfolio constraints. Define an injective, versioned encoding for their
   --  effective semantics; equivalent configurations must use identical text.
   --  @param Item Typed parameters, possibly excluded.
   --  @return Nonempty printable ASCII, at most Max_Text bytes.
   with function Canonical (Item : Parameters) return String;
   --  Explicit admission rule: False deliberately excludes; exceptions fail.
   --  @param Item Typed candidate parameters.
   --  @param Settings Explicit financial assumptions of this experiment.
   --  @return True to run this candidate.
   with function Admit
     (Item : Parameters; Settings : Backtest.Intraday.Portfolios.Configuration) return Boolean;
package Market.Optimization.Intraday_Sweeps is
   --  All-or-nothing offline experiments over one borrowed immutable replay.
   --  Preflight runs on the caller task. Parallel factories, strategy calls,
   --  parameter copies and finalization may overlap across rows. Synchronize
   --  shared state and custom pools; do not abort tasks. Serialize access to
   --  each experiment. Callbacks must be deterministic, own independent state
   --  (including controlled components), and retain no borrowed references.
   --  Keep the replay alive and unchanged until the call exits.
   --  Do not reenter a sweep from callbacks. The library is not an Ada sandbox.
   --  @formal Parameters Independently copyable effective parameter value.
   --  @formal Axes Caller-owned typed axes and constant strategy settings.
   --  @formal Shape Ordered axis lengths, including any empty dimensions.
   --  @formal Axis_Field Canonical axis name at index zero, or value text.
   --  @formal Build Resolve coordinates to an independent typed candidate.
   --  @formal Canonical Encode the candidate's complete effective parameters.
   --  @formal Admit Return False for explicit exclusion, not on exceptions.

   --  Declared strategy and policy provenance, owned as text. Each field
   --  must be nonempty printable ASCII of at most Max_Text bytes.
   type Provenance is record
      --  Stable implementation name, not a source-code measurement.
      Strategy : Ada.Strings.Unbounded.Unbounded_String;
      --  Declared strategy and parameter/axis encoding version.
      Version : Ada.Strings.Unbounded.Unbounded_String;
      --  Declared identity and version of the validation/exclusion policy.
      Policy : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  Invalid canonical text, or a duplicate axis name, a canonical value
   --  repeated within one axis, or a duplicate admitted effective parameter
   --  configuration.
   Invalid_Definition : exception;

   --  Unexpected callback, construction, simulation or extraction failure.
   --  The message identifies the stage and raw ordinal (0 before enumeration)
   --  and underlying exception name, never the private exception message.
   --  Parallel row execution and ordered assembly both use stage execution.
   --  No partial experiment is returned.
   Candidate_Failure : exception;

   --  Native task creation or activation failed; no factory was invoked.
   Worker_Startup_Failure : exception;

   --  An explicit exclusion, or completed portfolio summary with exact trace identity.
   --  @field Executed True only for a successfully simulated candidate.
   type Outcome (Executed : Boolean := False) is record
      case Executed is
         when True =>
            --  Exact balances, coverage and settlement totals.
            Report : Backtest.Intraday.Portfolios.Statistics;
            --  Independent release and trading-session risk and return views.
            Performance : Backtest.Intraday.Performance.Summary;
            --  Starting capital in exact USD quanta.
            Starting_Capital : Backtest.Money.Amount;
            --  SHA-256 of the original portfolio trace bytes without a newline.
            Trace : Digest;
            --  Versioned execution identity, independent of ordinal and grid order.
            Identity : Digest;
         when False => null;
      end case;
   end record;

   --  Owned typed candidate and its terminal outcome, including exclusions.
   type Candidate is record
      --  One-based raw grid position; exclusions never shift later ordinals.
      Ordinal : Positive;
      --  Independent copy of the caller's effective typed parameters.
      Settings : Parameters;
      --  Versioned hash of the canonical parameter text.
      Parameter_ID : Digest;
      --  Versioned hash of parameters, provenance (implementation/version),
      --  fixed/account-aware mode, and financial assumptions.
      Configuration_ID : Digest;
      --  Explicit exclusion or fully validated simulation outcome.
      Result : Outcome;
   end record;

   --  Optional aggregate monotonic wall times in seconds; not hashed.
   type Timings is record
      --  True if the caller requested timings; otherwise times are zero.
      Measured : Boolean := False;
      --  Time in strategy construction/configuration, engine and instance cleanup.
      Simulation : Duration := 0.0;
      --  Time streaming the canonical financial trace into SHA-256.
      Trace_Hashing : Duration := 0.0;
      --  Time forming identity, summarizing both clocks and copying optional marks.
      Summary : Duration := 0.0;
   end record;

   --  Optional wall-clock execution measurements, separate from the summed
   --  per-candidate Profile and excluded from all identities.
   type Wall_Timings is record
      --  True when Measure was requested; durations and throughput are zero otherwise.
      Measured : Boolean := False;
      --  Monotonic seconds from entry into the executor to ordered identity completion.
      Total : Duration := 0.0;
      --  Monotonic seconds for validation, candidate preparation and admission.
      Preflight : Duration := 0.0;
      --  Completed candidates divided by Total in seconds, or zero if unavailable.
      Candidates_Per_Second : Long_Float := 0.0;
   end record;

   --  Native pool metadata, excluded from financial identities. Durations
   --  are zero without measurement or when no pool was started.
   type Worker_Timings is record
      --  Native workers activated, zero for no work or caller-task execution.
      --  Available even when Measure is False; Parallel (1) uses one for admitted work.
      Effective_Workers : Natural := 0;
      --  Elapsed seconds from pool creation through activation when measured.
      Worker_Startup : Duration := 0.0;
      --  Elapsed seconds from last row cleanup through join when measured.
      Worker_Shutdown : Duration := 0.0;
   end record;

   --  Owned, immutable completed experiment with typed summary rows and
   --  ordered Cartesian metadata. No replay, strategy, cursor, portfolio log
   --  or complete financial trace is retained.
   --  Finalization releases owned storage; no default construction or copying.
   type Experiment (<>) is limited private;

   --  Preflight the raw grid size without building parameters or executing a strategy.
   --  @param Values Ordered axes; only the Shape callback runs.
   --  @return Raw Cartesian count, including potential exclusions.
   --  @exception Limit_Exceeded Shape exceeds the grid limits.
   --  @exception Candidate_Failure Shape callback raised an exception.
   function Candidate_Count (Values : Axes) return Natural;

   --  Encode an independently supplied typed parameter value without admitting it.
   --  @param Item Typed settings passed to the canonical encoder.
   --  @return The same parameter identity as a sweep candidate with these settings.
   --  @exception Invalid_Definition Encoder returned invalid canonical text.
   --  @exception Candidate_Failure The encoder raised an exception.
   function Parameter_Identity (Item : Parameters) return Digest;

   --  Identify effective execution assumptions without running a candidate.
   --  @param Source Declared strategy implementation and encoding version.
   --  @param Settings Effective portfolio configuration; not validated here.
   --  @param Sessions_Per_Year Annualization assumption for sessions only.
   --  @param With_Account True for account-aware dispatch, False for fixed shares.
   --  @return Same financial assumption digest used by sweep configurations.
   --  @exception Invalid_Definition Strategy or version is invalid canonical text.
   function Assumption_Identity
     (Source : Provenance; Settings : Backtest.Intraday.Portfolios.Configuration; With_Account : Boolean;
      Sessions_Per_Year : Backtest.Intraday.Performance.Frequency) return Digest;

   --  Maximum admitted candidates times scheduled releases for capture.
   Max_Capture_Cells : constant := 1_000_000;

   --  Optional per-row capture, charged for every admitted candidate
   --  times all scheduled releases (including warm-up) before any factory.
   type Capture_Policy is record
      --  Retain evaluation equity, without affecting existing identities.
      Enabled : Boolean := False;
      --  Cumulative bound through Max_Capture_Cells; zero permits no charged cells.
      Max_Cells : Natural := 0;
   end record;

   --  Exact evaluation equity with original timing and both carried mark counts.
   subtype Mark is Backtest.Intraday.Performance.Observation;

   --  Run sequentially with Run, once per admitted ordinal, after complete preflight.
   --  @param Values Borrowed axes in slowest to fastest order.
   --  @param Source Strategy, version and exclusion policy copied before callbacks.
   --  @param Limits Raw count and total expected slots including exclusions and warm-up.
   --  @param Input Borrowed immutable minute replay supplying all clock information.
   --  @param Settings Exact financial configuration copied before callbacks.
   --  @param Sessions_Per_Year Annualization rate for session metrics only.
   --  @param Create Construct one fresh limited instance from typed parameters and frozen settings.
   --  @param Measure Collect monotonic timings without affecting identities.
   --  @param Capture Optional retention charged on admitted count times all releases.
   --  @return Detached immutable experiment including excluded parameters.
   --  @exception Not_Admitted Empty snapshot.
   --  @exception Invalid_Configuration Unsupported inputs or funding.
   --  @exception Invalid_Commission Invalid fixed commission.
   --  @exception Limit_Exceeded Grid, work or capture exceeds limits.
   --  @exception Invalid_Definition Invalid text, duplicate axes, values or admitted settings.
   --  @exception Candidate_Failure Callback, execution or extraction failed.
   function Run_Fixed
     (Values : Axes; Source : Provenance; Limits : Budget;
      Input : not null access constant Replay.Intraday.Snapshot;
      Settings : Backtest.Intraday.Portfolios.Configuration;
      Sessions_Per_Year : Backtest.Intraday.Performance.Frequency;
      Create : not null access function
        (Item : Parameters; Finance : Backtest.Intraday.Portfolios.Configuration) return Strategies.Intraday.Strategy'Class;
      Measure : Boolean := False; Capture : Capture_Policy := (others => <>)) return Experiment;

   --  Run under a frozen execution policy with Run, once per admitted ordinal, after complete preflight.
   --  @param Values Borrowed axes in slowest to fastest order.
   --  @param Source Strategy, version and exclusion policy copied before callbacks.
   --  @param Limits Raw count and total expected slots including exclusions and warm-up.
   --  @param Input Borrowed immutable minute replay supplying all clock information.
   --  @param Settings Exact financial configuration copied before callbacks.
   --  @param Sessions_Per_Year Annualization rate for session metrics only.
   --  @param Create Construct one fresh limited instance from typed parameters and frozen settings.
   --  @param Execution Sequential or bounded native workers; join before return or failure.
   --  @param Measure Collect monotonic timings without affecting identities.
   --  @param Capture Optional retention charged on admitted count times all releases.
   --  @return Detached immutable experiment including excluded parameters.
   --  @exception Not_Admitted Empty snapshot.
   --  @exception Invalid_Configuration Unsupported inputs or funding.
   --  @exception Invalid_Commission Invalid fixed commission.
   --  @exception Limit_Exceeded Grid, work or capture exceeds limits.
   --  @exception Invalid_Definition Invalid text, duplicate axes, values or admitted settings.
   --  @exception Candidate_Failure Callback, execution or extraction failed.
   --  @exception Invalid_Execution_Policy Admitted work cannot fit one snapshot.
   --  @exception Worker_Startup_Failure Worker creation or activation failed.
   function Run_Fixed
     (Values : Axes; Source : Provenance; Limits : Budget;
      Input : not null access constant Replay.Intraday.Snapshot;
      Settings : Backtest.Intraday.Portfolios.Configuration;
      Sessions_Per_Year : Backtest.Intraday.Performance.Frequency;
      Create : not null access function
        (Item : Parameters; Finance : Backtest.Intraday.Portfolios.Configuration) return Strategies.Intraday.Strategy'Class;
      Execution : Execution_Policy;
      Measure : Boolean := False; Capture : Capture_Policy := (others => <>)) return Experiment;

   --  Run sequentially with Run_With_Account, once per admitted ordinal, after complete preflight.
   --  @param Values Borrowed axes in slowest to fastest order.
   --  @param Source Strategy, version and exclusion policy copied before callbacks.
   --  @param Limits Raw count and total expected slots including exclusions and warm-up.
   --  @param Input Borrowed immutable minute replay supplying all clock information.
   --  @param Settings Exact financial configuration copied before callbacks.
   --  @param Sessions_Per_Year Annualization rate for session metrics only.
   --  @param Create Construct one fresh limited instance from typed parameters and frozen settings.
   --  @param Measure Collect monotonic timings without affecting identities.
   --  @param Capture Optional retention charged on admitted count times all releases.
   --  @return Detached immutable experiment including excluded parameters.
   --  @exception Not_Admitted Empty snapshot.
   --  @exception Invalid_Configuration Unsupported inputs or funding.
   --  @exception Invalid_Commission Invalid fixed commission.
   --  @exception Limit_Exceeded Grid, work or capture exceeds limits.
   --  @exception Invalid_Definition Invalid text, duplicate axes, values or admitted settings.
   --  @exception Candidate_Failure Callback, execution or extraction failed.
   function Run_Account
     (Values : Axes; Source : Provenance; Limits : Budget;
      Input : not null access constant Replay.Intraday.Snapshot;
      Settings : Backtest.Intraday.Portfolios.Configuration;
      Sessions_Per_Year : Backtest.Intraday.Performance.Frequency;
      Create : not null access function
        (Item : Parameters; Finance : Backtest.Intraday.Portfolios.Configuration) return Backtest.Intraday.Portfolios.Account_Strategy'Class;
      Measure : Boolean := False; Capture : Capture_Policy := (others => <>)) return Experiment;

   --  Run under a frozen execution policy with Run_With_Account, once per admitted ordinal, after complete preflight.
   --  @param Values Borrowed axes in slowest to fastest order.
   --  @param Source Strategy, version and exclusion policy copied before callbacks.
   --  @param Limits Raw count and total expected slots including exclusions and warm-up.
   --  @param Input Borrowed immutable minute replay supplying all clock information.
   --  @param Settings Exact financial configuration copied before callbacks.
   --  @param Sessions_Per_Year Annualization rate for session metrics only.
   --  @param Create Construct one fresh limited instance from typed parameters and frozen settings.
   --  @param Execution Sequential or bounded native workers; join before return or failure.
   --  @param Measure Collect monotonic timings without affecting identities.
   --  @param Capture Optional retention charged on admitted count times all releases.
   --  @return Detached immutable experiment including excluded parameters.
   --  @exception Not_Admitted Empty snapshot.
   --  @exception Invalid_Configuration Unsupported inputs or funding.
   --  @exception Invalid_Commission Invalid fixed commission.
   --  @exception Limit_Exceeded Grid, work or capture exceeds limits.
   --  @exception Invalid_Definition Invalid text, duplicate axes, values or admitted settings.
   --  @exception Candidate_Failure Callback, execution or extraction failed.
   --  @exception Invalid_Execution_Policy Admitted work cannot fit one snapshot.
   --  @exception Worker_Startup_Failure Worker creation or activation failed.
   function Run_Account
     (Values : Axes; Source : Provenance; Limits : Budget;
      Input : not null access constant Replay.Intraday.Snapshot;
      Settings : Backtest.Intraday.Portfolios.Configuration;
      Sessions_Per_Year : Backtest.Intraday.Performance.Frequency;
      Create : not null access function
        (Item : Parameters; Finance : Backtest.Intraday.Portfolios.Configuration) return Backtest.Intraday.Portfolios.Account_Strategy'Class;
      Execution : Execution_Policy;
      Measure : Boolean := False; Capture : Capture_Policy := (others => <>)) return Experiment;

   --  Read retained evaluation length, including stale releases.
   --  @param Item Completed experiment.
   --  @param Ordinal One-based raw row; raises Constraint_Error outside grid.
   --  @return Zero for summary-only, excluded or empty rows.
   function Mark_Count (Item : Experiment; Ordinal : Positive) return Natural;

   --  Copy compact evidence without executing the candidate again.
   --  @param Item Completed experiment.
   --  @param Ordinal Raw grid row.
   --  @param Index One-based evaluation position through Mark_Count.
   --  @return Original evaluation evidence.
   --  @exception Constraint_Error Either position is outside retained evidence.
   function Mark_At (Item : Experiment; Ordinal, Index : Positive) return Mark;

   --  Read original shared financial assumptions.
   --  @param Item Completed experiment.
   --  @return Configuration used by every executed candidate.
   function Finance_Of (Item : Experiment) return Backtest.Intraday.Portfolios.Configuration;

   --  Read the raw grid size, including exclusions.
   --  @param Item Completed experiment.
   --  @return Number of accessible ordinals.
   function Count (Item : Experiment) return Natural;

   --  Read the number of successful portfolio runs.
   --  @param Item Completed experiment.
   --  @return Executed count; Count minus Completed gives excluded count.
   function Completed (Item : Experiment) return Natural;

   --  Read one row without retaining a reference to the experiment.
   --  @param Item Completed experiment.
   --  @param Ordinal One-based raw Cartesian position.
   --  @return Copy of the candidate with its typed configuration and outcome.
   --  @exception Constraint_Error Ordinal is greater than Count (Item).
   function Candidate_At (Item : Experiment; Ordinal : Positive) return Candidate;

   --  Read the effective identity without copying the typed parameters.
   --  @param Item Completed sweep.
   --  @param Ordinal One-based raw grid index.
   --  @return Original canonical parameter digest, even for exclusions.
   --  @exception Constraint_Error Ordinal exceeds Count.
   function Parameter_At (Item : Experiment; Ordinal : Positive) return Digest;

   --  Read configuration provenance without copying caller-defined parameters.
   --  @param Item Completed experiment.
   --  @param Ordinal One-based raw grid position.
   --  @return Original configuration digest, including for exclusions.
   --  @exception Constraint_Error Ordinal exceeds Count.
   function Configuration_At (Item : Experiment; Ordinal : Positive) return Digest;

   --  Read the Cartesian shape without copying any candidate parameters.
   --  @param Item Completed experiment.
   --  @return Owned grid for Shape_Of, At_Ordinal and To_Ordinal, including exclusions.
   function Grid_Of (Item : Experiment) return Grid;

   --  Read one canonical field retained from definition framing.
   --  @param Item Completed experiment.
   --  @param Axis One-based axis number in definition order.
   --  @param Index Zero for the name; otherwise the one-based value position.
   --  @return Independent canonical text, available even for empty grids.
   --  @exception Constraint_Error Axis or value index is outside the grid.
   function Axis_Field_At (Item : Experiment; Axis : Positive; Index : Natural) return String;

   --  Read execution status and summary without copying typed parameters.
   --  @param Item Completed experiment; serialize calls borrowing this object.
   --  @param Ordinal One-based raw Cartesian position.
   --  @return Explicit exclusion or independent copy of the executed outcome.
   --  @exception Constraint_Error Ordinal is greater than Count (Item).
   function Outcome_At (Item : Experiment; Ordinal : Positive) return Outcome;

   --  Read declared provenance shared by every row.
   --  @param Item Completed experiment.
   --  @return Owned copy of strategy name, version and validation policy.
   function Declared_Source (Item : Experiment) return Provenance;

   --  Read the shared immutable input identity.
   --  @param Item Completed experiment.
   --  @return Unchanged market-replay-minute-v1 content digest.
   function Replay_ID (Item : Experiment) return Digest;

   --  Recover the annualization assumption even for empty grids.
   --  @param Item Completed experiment.
   --  @return Trading sessions per year.
   function Frequency_Of (Item : Experiment) return Backtest.Intraday.Performance.Frequency;

   --  Count explicit exclusions.
   --  @param Item Completed experiment.
   --  @return Raw count minus completed count.
   function Excluded (Item : Experiment) return Natural;

   --  Estimate retained observation payload, excluding container overhead.
   --  @param Item Completed experiment.
   --  @return Inline observation bytes; zero in summary-only mode.
   function Capture_Bytes (Item : Experiment) return Long_Long_Integer;

   --  Read the canonical definition identity, independent of run timings.
   --  @param Item Completed experiment.
   --  @return Digest of ordered axes, candidate configuration and policy outcomes,
   --  workload limits, replay and assumptions.
   function Definition_ID (Item : Experiment) return Digest;

   --  Read the ordered completed-experiment identity.
   --  @param Item Completed experiment.
   --  @return Digest committing to the definition and all ordered outcomes.
   function Result_ID (Item : Experiment) return Digest;

   --  Read optional sums of per-candidate monotonic durations in seconds.
   --  @param Item Completed experiment.
   --  @return Copy of timings; zero unless enabled by the caller.
   function Profile (Item : Experiment) return Timings;

   --  Read wall-clock profiling and throughput.
   --  @param Item Completed experiment.
   --  @return Optionally measured wall durations and throughput.
   function Execution_Statistics (Item : Experiment) return Wall_Timings;

   --  Read the pool size and optional monotonic wall-clock measurements.
   --  @param Item Completed experiment.
   --  @return Copy of worker count and startup and shutdown durations in seconds.
   function Worker_Statistics (Item : Experiment) return Worker_Timings;

   --  Estimate inline storage for retained rows, not allocator or descriptor overhead.
   --  @param Item Completed experiment.
   --  @return Bytes for Count records, including inline typed parameters but
   --  not any out-of-line storage owned by those parameters.
   function Summary_Bytes (Item : Experiment) return Long_Long_Integer;

private
   --  Contiguous rows for each raw candidate, empty for exclusions.
   package Curves is new Ada.Containers.Vectors (Positive, Mark, Backtest.Intraday.Performance."=");
   --  Indexed only when evidence capture is enabled.
   package Histories is new Ada.Containers.Vectors (Positive, Curves.Vector, Curves."=");
   --  Candidates indexed by raw ordinal.
   package Rows is new Ada.Containers.Vectors (Positive, Candidate);
   --  One axis's canonical text as framed in the definition identity: index
   --  0 is its name, 1 .. N its values.
   package Fields is new Ada.Containers.Vectors
     (Natural, Ada.Strings.Unbounded.Unbounded_String, Ada.Strings.Unbounded."=");
   --  Axis text by axis number; entries past the grid's dimensions stay empty.
   type Axis_List is array (Positive range 1 .. Max_Axes) of Fields.Vector;
   --  All vectors start empty before preflight acquires any storage.
   --  Data holds raw rows in Geometry order; Metadata owns axis fields.
   --  Finance, Rate and Source are frozen financial and policy inputs.
   --  Executed counts admitted rows. Evidence parallels Data only in
   --  capture mode. Replay_Hash identifies the input, Definition the plan
   --  and Identity the completed rows. Timing sums candidate phases while
   --  Wall measures preflight and elapsed time across all candidates.
   --  Pool records the native worker count and optional lifecycle durations.
   type Experiment is limited record
      Data : Rows.Vector;
      Finance : Backtest.Intraday.Portfolios.Configuration;
      Evidence : Histories.Vector;
      Rate : Backtest.Intraday.Performance.Frequency;
      Geometry : Grid := Create_Grid ([0]);
      Metadata : Axis_List;
      Executed : Natural := 0;
      Source : Provenance;
      Replay_Hash, Definition, Identity : Digest;
      Timing : Timings;
      Wall : Wall_Timings;
      Pool : Worker_Timings;
   end record;
end Market.Optimization.Intraday_Sweeps;
