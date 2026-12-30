--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Market.Collection;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Replay;
with Market.Strategies;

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
     (Item : Parameters; Settings : Backtest.Portfolios.Configuration) return Boolean;
package Market.Optimization.Sweeps is
   --  All-or-nothing offline experiments over one borrowed immutable replay.
   --  Preflight callbacks run on the caller task. With parallel execution,
   --  factories, strategy lifecycles and parameter copies for different rows
   --  can overlap. Caller code must be deterministic, own independent state
   --  (including controlled components), and retain no borrowed references.
   --  Keep the replay and schedule alive and unchanged until the call exits.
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
   --  and underlying exception name. No partial experiment is returned.
   Candidate_Failure : exception;

   --  A worker could not be created or activated. The message gives the
   --  underlying exception name, not its message. No candidate starts and
   --  all successfully created workers are joined before propagation.
   Worker_Startup_Failure : exception;

   --  An explicit exclusion, or completed portfolio summary with exact trace identity.
   --  @field Executed True only for a successfully simulated candidate.
   type Outcome (Executed : Boolean := False) is record
      case Executed is
         when True =>
            --  Exact balances and execution totals, and optional approximate metrics.
            Report : Backtest.Portfolios.Report;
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
      --  Time copying the portfolio report and any captured marks, and forming the
      --  execution identity.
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
      --  Monotonic seconds from beginning pool setup to opening the work gate.
      Worker_Startup : Duration := 0.0;
      --  Monotonic seconds from last candidate cleanup to pool join on success.
      Worker_Shutdown : Duration := 0.0;
      --  Simultaneous execution ceiling: zero without admitted work, one for
      --  nonempty sequential execution, or the number of native workers started.
      Effective_Workers : Natural := 0;
      --  Completed candidates divided by Total in seconds, or zero if unavailable.
      Candidates_Per_Second : Long_Float := 0.0;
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
   --  @param With_Account True for account-aware dispatch, False for fixed shares.
   --  @return Same financial assumption digest used by sweep configurations.
   --  @exception Invalid_Definition Strategy or version is invalid canonical text.
   function Assumption_Identity
     (Source : Provenance; Settings : Backtest.Portfolios.Configuration; With_Account : Boolean) return Digest;

   --  Identify an ordered modeled opening schedule without validating it.
   --  @param Schedule Modeled opening dates and UTC times in release order.
   --  @return Canonical schedule digest; the array lower bound is not semantic.
   function Schedule_Digest (Schedule : Backtest.Execution_Schedule) return Digest;

   --  Optional sequential capture, charged for every admitted candidate
   --  times all scheduled releases (including warm-up) before any factory.
   type Capture_Policy is record
      --  Retain evaluation equity, without affecting existing identities.
      Enabled : Boolean := False;
      --  Cumulative release bound; zero permits no charged cells.
      Max_Cells : Natural := 0;
   end record;

   --  One original evaluation release, without positions or orders.
   type Mark is record
      --  Ledger index including warm-up.
      Sequence : Positive;
      --  Session date and modeled UTC opening.
      Opening : Backtest.Session_Opening;
      --  UTC completion availability.
      At_Time : Collection.Timestamp;
      --  Exact marked USD quanta.
      Equity : Backtest.Money.Amount;
      --  Number of retained marks at this close.
      Stale : Natural;
   end record;

   --  Run a fresh fixed-share strategy for each admitted candidate. The factory
   --  constructs and configures an owned limited object, not an access value.
   --  @param Values Ordered typed axes and constant strategy settings.
   --  @param Source Declared implementation/version and policy identity.
   --  @param Limits Ceilings checked before candidate callbacks or simulation.
   --  @param Input One admitted snapshot, borrowed for the call only.
   --  @param Schedule Exact next-open schedule, borrowed for the call only.
   --  @param Settings Explicit shared portfolio, cost and annualization settings.
   --  @param Create Synchronous borrowed factory. Construct a new instance
   --  from Item and Finance before the engine calls Start; use Ada finalization
   --  for owned resources, including if construction fails before Start.
   --  @param Measure Collect aggregate timings (no effect on identities).
   --  @return Independent experiment; zero completed candidates is valid.
   --  @exception Limit_Exceeded Grid or cumulative workload exceeds its limit.
   --  @exception Invalid_Definition Bad canonical text or duplicate configuration.
   --  @exception Candidate_Failure Unexpected callback or per-candidate failure.
   --  @exception Invalid_Configuration (Market.Backtest) Invalid input settings or schedule.
   --  @exception Invalid_Commission (Market.Backtest.Costs) Invalid fixed commission.
   --  @exception Not_Admitted (Market.Replay) Input is not admitted.
   function Run_Fixed
     (Values : Axes; Source : Provenance; Limits : Budget;
      Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Settings : Backtest.Portfolios.Configuration;
      Create : not null access function
        (Item : Parameters; Finance : Backtest.Portfolios.Configuration) return Strategies.Strategy'Class;
      Measure : Boolean := False) return Experiment;

   --  Run fixed-share strategies using an explicit execution policy. Parallel
   --  failures stop dispatch and join workers; of assigned candidates that
   --  fail, report the lowest ordinal. Already assigned callbacks must return
   --  for shutdown to complete. Results are assembled in raw ordinal order.
   --  @param Values Ordered typed axes and constant strategy settings.
   --  @param Source Declared implementation/version and policy identity.
   --  @param Limits Cumulative ceilings, including excluded candidates.
   --  @param Input Borrowed admitted snapshot, immutable during the call.
   --  @param Schedule Borrowed exact next-open schedule, immutable during the call.
   --  @param Settings Shared portfolio, cost and annualization assumptions.
   --  @param Create Borrowed factory for a fresh owned strategy. It and the
   --  instance's initialization, callbacks and finalization must support
   --  overlapping calls for distinct candidates in Parallel mode.
   --  @param Capture Optional equity retention; parallel capture raises Invalid_Execution_Policy.
   --  @param Execution Sequential or bounded native worker policy.
   --  @param Measure Collect monotonic timing observations, not hashed.
   --  @return Independent experiment; zero completed candidates is valid.
   --  @exception Limit_Exceeded Grid, cumulative workload or enabled capture exceeds its limit.
   --  @exception Invalid_Definition Bad canonical text or duplicate configuration.
   --  @exception Candidate_Failure Unexpected callback or per-candidate failure.
   --  @exception Invalid_Execution_Policy An admitted run cannot fit the concurrent capacity.
   --  @exception Worker_Startup_Failure Task creation or activation failed before dispatch.
   --  @exception Invalid_Configuration (Market.Backtest) Invalid input settings or schedule.
   --  @exception Invalid_Commission (Market.Backtest.Costs) Invalid fixed commission.
   --  @exception Not_Admitted (Market.Replay) Input is not admitted.
   function Run_Fixed
     (Values : Axes; Source : Provenance; Limits : Budget;
      Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Settings : Backtest.Portfolios.Configuration;
      Create : not null access function
        (Item : Parameters; Finance : Backtest.Portfolios.Configuration) return Strategies.Strategy'Class;
      Execution : Execution_Policy; Measure : Boolean := False;
      Capture : Capture_Policy := (others => <>)) return Experiment;

   --  Uses causal portfolio feedback with the same preflight and ownership rules.
   --  @param Values Ordered typed axes and constant strategy settings.
   --  @param Source Declared implementation/version and policy identity.
   --  @param Limits Ceilings checked before candidate callbacks or simulation.
   --  @param Input One admitted snapshot, borrowed for the call only.
   --  @param Schedule Exact next-open schedule, borrowed for the call only.
   --  @param Settings Explicit shared portfolio, cost and annualization settings.
   --  @param Create Synchronous borrowed factory. Construct a new account
   --  strategy from Item (including allocator constraints) and Finance before
   --  Start. Use Ada finalization for owned resources.
   --  @param Measure Collect aggregate timings (no effect on identities).
   --  @return Independent experiment; zero completed candidates is valid.
   --  @exception Limit_Exceeded Grid or cumulative workload exceeds its limit.
   --  @exception Invalid_Definition Bad canonical text or duplicate configuration.
   --  @exception Candidate_Failure Unexpected callback or per-candidate failure.
   --  @exception Invalid_Configuration (Market.Backtest) Invalid input settings or schedule.
   --  @exception Invalid_Commission (Market.Backtest.Costs) Invalid fixed commission.
   --  @exception Not_Admitted (Market.Replay) Input is not admitted.
   function Run_Account
     (Values : Axes; Source : Provenance; Limits : Budget;
      Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Settings : Backtest.Portfolios.Configuration;
      Create : not null access function
        (Item : Parameters; Finance : Backtest.Portfolios.Configuration) return Backtest.Portfolios.Account_Strategy'Class;
      Measure : Boolean := False) return Experiment;

   --  Run account-aware strategies with the same ordered publication,
   --  concurrency obligations and failure selection as explicit Run_Fixed.
   --  @param Values Ordered typed axes and constant strategy settings.
   --  @param Source Declared implementation/version and policy identity.
   --  @param Limits Cumulative ceilings, including excluded candidates.
   --  @param Input Borrowed admitted snapshot, immutable during the call.
   --  @param Schedule Borrowed exact next-open schedule, immutable during the call.
   --  @param Settings Shared portfolio, cost and annualization assumptions.
   --  @param Create Borrowed factory for a fresh owned account strategy.
   --  It and the entire instance lifecycle must be safe to run concurrently
   --  for distinct candidates in Parallel mode, including any sizing and allocation.
   --  @param Capture Optional equity retention; parallel capture raises Invalid_Execution_Policy.
   --  @param Execution Sequential or bounded native worker policy.
   --  @param Measure Collect monotonic timing observations, not hashed.
   --  @return Independent experiment; zero completed candidates is valid.
   --  @exception Limit_Exceeded Grid, cumulative workload or enabled capture exceeds its limit.
   --  @exception Invalid_Definition Bad canonical text or duplicate configuration.
   --  @exception Candidate_Failure Unexpected callback or per-candidate failure.
   --  @exception Invalid_Execution_Policy An admitted run cannot fit the concurrent capacity.
   --  @exception Worker_Startup_Failure Task creation or activation failed before dispatch.
   --  @exception Invalid_Configuration (Market.Backtest) Invalid input settings or schedule.
   --  @exception Invalid_Commission (Market.Backtest.Costs) Invalid fixed commission.
   --  @exception Not_Admitted (Market.Replay) Input is not admitted.
   function Run_Account
     (Values : Axes; Source : Provenance; Limits : Budget;
      Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Settings : Backtest.Portfolios.Configuration;
      Create : not null access function
        (Item : Parameters; Finance : Backtest.Portfolios.Configuration) return Backtest.Portfolios.Account_Strategy'Class;
      Execution : Execution_Policy; Measure : Boolean := False;
      Capture : Capture_Policy := (others => <>)) return Experiment;

   --  Read retained evaluation length, including stale releases.
   --  @param Item Completed experiment.
   --  @param Ordinal One-based raw row; raises Constraint_Error outside grid.
   --  @return Zero for summary-only, excluded or empty rows.
   function Mark_Count (Item : Experiment; Ordinal : Positive) return Natural;

   --  Copy compact evidence without executing the candidate again.
   --  @param Item Completed experiment.
   --  @param Ordinal Raw grid row.
   --  @param Index One-based evaluation position through Mark_Count.
   --  @return Original close and opening evidence.
   --  @exception Constraint_Error Either position is outside retained evidence.
   function Mark_At (Item : Experiment; Ordinal, Index : Positive) return Mark;

   --  Read original shared financial assumptions.
   --  @param Item Completed experiment.
   --  @return Configuration used by every executed candidate.
   function Finance_Of (Item : Experiment) return Backtest.Portfolios.Configuration;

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
   --  @return Unchanged market-replay-v1 content digest.
   function Replay_ID (Item : Experiment) return Digest;

   --  Read the shared execution schedule identity.
   --  @param Item Completed experiment.
   --  @return Unchanged market-opening-schedule-v1 digest.
   function Opening_ID (Item : Experiment) return Digest;

   --  Read the canonical definition identity, independent of run timings.
   --  @param Item Completed experiment.
   --  @return Digest of ordered axes, candidate configuration and policy outcomes,
   --  workload limits, replay, schedule and assumptions.
   function Definition_ID (Item : Experiment) return Digest;

   --  Read the ordered completed-experiment identity.
   --  @param Item Completed experiment.
   --  @return Digest committing to the definition and all ordered outcomes.
   function Result_ID (Item : Experiment) return Digest;

   --  Read optional sums of per-candidate monotonic durations in seconds.
   --  With parallel execution the sums may exceed the experiment wall time.
   --  @param Item Completed experiment.
   --  @return Copy of timings; zero unless enabled by the caller.
   function Profile (Item : Experiment) return Timings;

   --  Read wall-clock profiling and effective concurrency.
   --  @param Item Completed experiment.
   --  @return Effective worker count and optionally measured wall durations and throughput.
   function Execution_Statistics (Item : Experiment) return Wall_Timings;

   --  Estimate inline storage for retained rows, not allocator or descriptor overhead.
   --  @param Item Completed experiment.
   --  @return Bytes for Count records, including inline typed parameters but
   --  not any out-of-line storage owned by those parameters.
   function Summary_Bytes (Item : Experiment) return Long_Long_Integer;

private
   --  Contiguous rows for each raw candidate, empty for exclusions.
   package Curves is new Ada.Containers.Vectors (Positive, Mark);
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
   --  Built in place by the run functions and never changed afterwards; the
   --  vector owns every row.
   --  @field Data One row per raw ordinal, appended in order during
   --    preflight; executed outcomes are filled in after the runs.
   --  @field Finance Shared cost and annualization settings.
   --  @field Evidence Compact curves in raw order, empty when disabled.
   --  @field Geometry Grid created from the declared axis lengths, set before
   --    preflight; the default has no candidates.
   --  @field Metadata Axis names and values recorded while framing the
   --    definition identity, for Axis_Field_At and analysis import.
   --  @field Executed Number of executed candidates (all admitted ones).
   --  @field Source Declared provenance.
   --  @field Replay_Hash Replay digest (`Replay.Digest`).
   --  @field Opening_Hash Schedule digest.
   --  @field Definition Definition identity, complete before any run.
   --  @field Identity Completed-experiment identity.
   --  @field Timing Sums of per-candidate timings.
   --  @field Wall Wall-clock timings and effective workers.
   type Experiment is limited record
      Data : Rows.Vector;
      Finance : Backtest.Portfolios.Configuration;
      Evidence : Histories.Vector;
      Geometry : Grid := Create_Grid ([0]);
      Metadata : Axis_List;
      Executed : Natural := 0;
      Source : Provenance;
      Replay_Hash, Opening_Hash, Definition, Identity : Digest;
      Timing : Timings;
      Wall : Wall_Timings;
   end record;
end Market.Optimization.Sweeps;