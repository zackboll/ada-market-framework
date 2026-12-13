--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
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
   --  Sequential, all-or-nothing offline experiments over one borrowed
   --  immutable replay. Callbacks must be deterministic, with no external
   --  side effects or retained references; serialize access to caller state
   --  and do not reenter a sweep from its callbacks. Not an Ada sandbox.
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

   --  Invalid canonical text, or a duplicate axis name, canonical axis value,
   --  or admitted effective parameter configuration.
   Invalid_Definition : exception;

   --  Unexpected callback, construction, simulation or extraction failure.
   --  The message identifies the stage and raw ordinal (0 before enumeration)
   --  and underlying exception name. No partial experiment is returned.
   Candidate_Failure : exception;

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
      --  Time copying the portfolio report and forming the execution identity.
      Summary : Duration := 0.0;
   end record;

   --  Owned, immutable completed experiment, including typed summary rows but
   --  no replay, strategy, cursor, portfolio log or complete financial trace.
   --  Finalization releases owned storage; no default construction or copying.
   type Experiment (<>) is limited private;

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

   --  Read optional aggregate timing observations.
   --  @param Item Completed experiment.
   --  @return Copy of timings; zero unless enabled by the caller.
   function Profile (Item : Experiment) return Timings;

   --  Estimate inline storage for retained rows, not allocator or descriptor overhead.
   --  @param Item Completed experiment.
   --  @return Bytes for Count records, including inline typed parameters but
   --  not any out-of-line storage owned by those parameters.
   function Summary_Bytes (Item : Experiment) return Long_Long_Integer;

private
   package Rows is new Ada.Containers.Vectors (Positive, Candidate);
   type Experiment is limited record
      Data : Rows.Vector;
      Executed : Natural := 0;
      Source : Provenance;
      Replay_Hash, Opening_Hash, Definition, Identity : Digest;
      Timing : Timings;
   end record;
end Market.Optimization.Sweeps;