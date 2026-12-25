--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Market.Backtest.Money;
with Market.Backtest.Performance;
with Market.Backtest.Portfolios;

package Market.Optimization.Analysis is
   --  Descriptive, offline analysis of completed portfolio summaries. Results
   --  own their data and retain the supplied experiment identity and settings.
   --  No result selects a configuration for trading. Serialize accesses to
   --  the same object; independent objects need no shared analysis state.

   --  Select a field from the existing portfolio report, except Total_Fills,
   --  which sums buy and sell fills (not round-trip trades).
   type Metric_Name is (
      --  Final marked equity in USD quanta.
      Final_Equity,
      --  Final equity minus starting capital in USD quanta.
      Net_Profit,
      --  Reported commission costs in USD quanta.
      Commissions,
      --  Modeled slippage in USD quanta.
      Slippage,
      --  Executed notional before fees in USD quanta.
      Executed_Notional,
      --  Executed buy fills.
      Buy_Fills,
      --  Executed sell fills.
      Sell_Fills,
      --  Exact sum of buy and sell fills.
      Total_Fills,
      --  Count of unfunded opening attempts.
      Cash_Deferrals,
      --  Count of unsatisfied targets at EOF.
      Unresolved_Targets,
      --  Valuations using retained marks.
      Stale_Valuations,
      --  Periods with no return because prior equity was zero.
      Undefined_Returns,
      --  Total return as a fraction.
      Total_Return,
      --  ACT/365 growth as a fraction, if defined.
      CAGR,
      --  Nonnegative maximum drawdown magnitude as a fraction.
      Maximum_Drawdown,
      --  Annualized sample dispersion as a fraction, if defined.
      Annualized_Volatility,
      --  Annualized zero-risk-free-rate Sharpe ratio, if defined.
      Sharpe);

   --  Storage class of an observation or threshold.
   type Value_Kind is (
      --  No observation, or a disabled threshold.
      Absent,
      --  Exact signed monetary amount.
      Monetary,
      --  Exact nonnegative count.
      Counter,
      --  Finite approximate portfolio ratio.
      Approximate);

   --  Count representation wide enough to sum two Natural fill counts exactly.
   subtype Exact_Count is Long_Long_Integer range 0 .. 2 * Long_Long_Integer (Natural'Last);

   --  Typed observation or threshold. Default initialization means absent.
   --  @field Kind Representation and availability.
   type Metric_Value (Kind : Value_Kind := Absent) is record
      case Kind is
         when Absent => null;
         when Monetary =>
            --  Signed count of 10^-8 USD quanta.
            Amount : Backtest.Money.Amount;
         when Counter =>
            --  Nonnegative exact count.
            Number : Exact_Count;
         when Approximate =>
            --  Approximate dimensionless ratio, not a percentage.
            Ratio : Backtest.Performance.Ratio;
      end case;
   end record;

   --  Obtain the required representation for an available value.
   --  @param Name Selected field.
   --  @return Monetary, Counter or Approximate; never Absent.
   function Kind_Of (Name : Metric_Name) return Value_Kind;

   --  A required approximate input or calculated adverse difference is nonfinite
   --  or outside the finite ratio range.
   Invalid_Metric : exception;

   --  Read one existing metric without changing its units or availability.
   --  @param Report Completed financial summary.
   --  @param Name Field to extract.
   --  @return Typed value, or Absent for an undefined optional ratio.
   --  @exception Invalid_Metric An available ratio is nonfinite.
   function Read (Report : Backtest.Portfolios.Report; Name : Metric_Name) return Metric_Value;

   --  Execution status and financial summary supplied by a completed-data reader.
   --  @field Executed False for a preflight exclusion.
   type Summary (Executed : Boolean := False) is record
      case Executed is
         when True =>
            --  Existing portfolio report; no financial history is required.
            Report : Backtest.Portfolios.Report;
         when False => null;
      end case;
   end record;

   --  An owned grid, axis metadata, experiment identity and projected metric rows.
   --  Default initialization is empty and carries no originating identity.
   type Summary_Set is private;

   --  Invalid objective list, incompatible threshold kind, invalid axis metadata,
   --  or equal selected axes in a rectangular slice.
   Invalid_Configuration : exception;

   --  Project preexisting summaries into owned analysis input. Calls each reader
   --  once per field/row in grid order on the caller task; propagates its exceptions.
   --  @param Geometry Validated Cartesian grid.
   --  @param Identity Originating completed-experiment identity (caller attests for manual imports).
   --  @param Row_At Synchronous reader by one-based raw ordinal; must not run a simulation.
   --  @param Field_At Synchronous reader by one-based axis, index zero for its name.
   --  The caller supplies stable canonical fields; Import checks text, not uniqueness.
   --  @return Summary set, independent of the readers and their inputs.
   --  @exception Invalid_Metric An available ratio is nonfinite.
   --  @exception Invalid_Configuration Axis text is not printable ASCII of length 1 .. Max_Text.
   function Import
     (Geometry : Grid; Identity : Digest;
      Row_At : not null access function (Ordinal : Positive) return Summary;
      Field_At : not null access function (Axis : Positive; Index : Natural) return String) return Summary_Set;

   --  Preference direction, used for both objectives and inclusive thresholds.
   type Direction is (
      --  Larger is better; a threshold is a minimum.
      Maximize,
      --  Smaller is better; a threshold is a maximum.
      Minimize);

   --  One inclusive condition. An absent bound disables the condition.
   type Constraint is record
      --  Select a minimum or maximum.
      Prefer : Direction := Maximize;
      --  Threshold in the metric's native kind and units; Absent disables it.
      Bound : Metric_Value;
   end record;

   --  At most one inclusive condition per metric; default initialization enables none.
   type Filters is array (Metric_Name) of Constraint;

   --  Per-metric set of reasons.
   type Metric_Flags is array (Metric_Name) of Boolean;

   --  Distinct execution, filtering and availability facts. An excluded row
   --  has no measured threshold failures or unavailable-metric flags.
   type Decision is record
      --  False if excluded before running a simulation.
      Executed : Boolean := False;
      --  Enabled constraints the observed value did not meet.
      Rejected : Metric_Flags := (others => False);
      --  Enabled constraints whose input metric was unavailable.
      Missing_Filter : Metric_Flags := (others => False);
      --  Selected objectives unavailable in this executed row (selection only).
      Missing_Objective : Metric_Flags := (others => False);
   end record;

   --  Test the execution and diagnostic flags together.
   --  @param Status Filter or selection decision for a raw ordinal.
   --  @return True if executed and no rejection or required absence was found.
   function Eligible (Status : Decision) return Boolean;

   --  Owned, evaluated eligibility and metric rows. Default object is empty.
   type Assessment is private;

   --  Apply independent inclusive constraints in O(candidate count), retaining all reasons.
   --  @param Input Completed summaries and their grid.
   --  @param Rules Explicit filters; all-disabled means every executed row passes.
   --  @return Independent assessment carrying Input's identity and Rules.
   --  @exception Invalid_Configuration An enabled bound uses the wrong metric representation.
   --  @exception Invalid_Metric An enabled ratio bound is nonfinite.
   function Evaluate (Input : Summary_Set; Rules : Filters) return Assessment;

   --  Inspect the owned origin and filtering configuration.
   --  @param Item Assessed summaries.
   --  @return Completed-experiment identity, not a digest of approximate ratios.
   function Origin (Item : Assessment) return Digest;

   --  Read the filters retained by an assessment.
   --  @param Item Assessed summaries.
   --  @return Copy of the inclusive thresholds and directions.
   function Rules_Of (Item : Assessment) return Filters;

   --  Read the geometry used for analysis, including excluded positions.
   --  @param Item Assessed summaries.
   --  @return Owned Cartesian shape.
   function Grid_Of (Item : Assessment) return Grid;

   --  Read the filter decision for a raw position.
   --  @param Item Assessed summaries.
   --  @param Ordinal Raw one-based grid position.
   --  @return Execution and filter diagnostics; objective flags are unset.
   --  @exception Constraint_Error Ordinal is outside the grid.
   function Status_At (Item : Assessment; Ordinal : Positive) return Decision;

   --  Read a value, independently of filtering status.
   --  @param Item Assessed summaries.
   --  @param Ordinal Raw one-based grid position.
   --  @param Name Metric to inspect.
   --  @return Absent for an excluded row or undefined metric, otherwise its value.
   --  @exception Constraint_Error Ordinal is outside the grid.
   function Value_At (Item : Assessment; Ordinal : Positive; Name : Metric_Name) return Metric_Value;

   --  One directed ranking or Pareto objective.
   type Objective is record
      --  Required metric.
      Name : Metric_Name;
      --  Whether larger or smaller observations are preferred.
      Prefer : Direction;
   end record;

   --  Maximum distinct objectives accepted by a ranking or frontier query.
   Max_Objectives : constant := Metric_Name'Pos (Metric_Name'Last) + 1;

   --  Maximum unordered candidate pairs visited in one Pareto call (8,386,560).
   Max_Pareto_Pairs : constant := Max_Candidates * (Max_Candidates - 1) / 2;

   --  Explicit objective list in priority order for ranking, or comparison
   --  order for Pareto. Supply 1 .. Max_Objectives distinct metrics.
   type Objectives is array (Positive range <>) of Objective;

   --  Operation used to produce an owned selection.
   type Selection_Kind is (
      --  Ordered lexicographic ranking.
      Lexicographic,
      --  First nondominated Pareto frontier.
      First_Frontier);

   --  Owned ordering or frontier, retaining assessment, objectives, and decisions.
   type Selection is private;

   --  Rank by ordered objectives in O(N log N) comparisons, with exact ties
   --  resolved by increasing raw ordinal. No epsilon or combined score.
   --  @param Item Assessed summaries, unchanged.
   --  @param By Explicit ordered objectives; each must be available to rank a row.
   --  @return Owned result, possibly empty.
   --  @exception Invalid_Configuration By is empty, exceeds Max_Objectives or repeats a metric.
   function Rank (Item : Assessment; By : Objectives) return Selection;

   --  Return the first nondominated frontier in ascending raw ordinal order.
   --  At most Max_Candidates*(Max_Candidates-1)/2 pairs are visited; work is
   --  O(N^2 * By'Length) time and O(N * By'Length) storage, without a dominance matrix.
   --  @param Item Assessed summaries, unchanged.
   --  @param By Distinct directed objectives; all must be available for a row.
   --  @return Owned result retaining objectively identical rows separately.
   --  @exception Invalid_Configuration By is empty, exceeds Max_Objectives or repeats a metric.
   function Pareto (Item : Assessment; By : Objectives) return Selection;

   --  Identify the operation used to build a result.
   --  @param Item Ranking or frontier.
   --  @return Lexicographic for Rank (or a default object), First_Frontier for Pareto.
   function Method (Item : Selection) return Selection_Kind;

   --  Read the originating identity without copying the assessment.
   --  @param Item Ranking or frontier.
   --  @return Completed-experiment identity, not a digest of approximate metrics.
   function Origin (Item : Selection) return Digest;

   --  Read the inclusive filtering configuration without copying candidate rows.
   --  @param Item Ranking or frontier.
   --  @return Owned copy of the filters used before objective eligibility.
   function Rules_Of (Item : Selection) return Filters;

   --  Inspect the configuration and metrics used, before objective eligibility.
   --  @param Item Ranking or frontier.
   --  @return Independent copy of its underlying assessment.
   function Assessed (Item : Selection) return Assessment;

   --  Inspect geometry without copying the assessment.
   --  @param Item Completed selection.
   --  @return Original mixed-radix grid, including excluded positions.
   function Grid_Of (Item : Selection) return Grid;

   --  Inspect retained canonical metadata without building a slice.
   --  @param Item Completed selection.
   --  @param Axis One-based dimension.
   --  @param Index Zero for its name or one-based value position.
   --  @return Original printable field.
   --  @exception Constraint_Error Invalid axis or index.
   function Axis_Field (Item : Selection; Axis : Positive; Index : Natural) return String;

   --  Read the effective parameter identity at a retained sweep position.
   --  @param Item Completed selection.
   --  @param Ordinal One-based raw candidate, including exclusions.
   --  @return Parameter digest or an empty string for manual imports.
   --  @exception Constraint_Error Ordinal is outside the grid.
   function Parameter_At (Item : Selection; Ordinal : Positive) return String;

   --  Inspect the objective configuration.
   --  @param Item Ranking or frontier.
   --  @return Ordered objective list with lower bound one.
   function Objectives_Of (Item : Selection) return Objectives;

   --  Read diagnostics including any missing objective values.
   --  @param Item Ranking or frontier.
   --  @param Ordinal Raw one-based grid position, not the result position.
   --  @return Combined execution, filter, and objective decision.
   --  @exception Constraint_Error Ordinal is outside the grid.
   function Status_At (Item : Selection; Ordinal : Positive) return Decision;

   --  Count selected rows for top-N or frontier traversal.
   --  @param Item Ranking or frontier.
   --  @return Number of selected positions.
   function Count (Item : Selection) return Natural;

   --  Resolve a position within an ordered result.
   --  @param Item Ranking or frontier.
   --  @param Position One-based result position.
   --  @return Original one-based raw candidate ordinal.
   --  @exception Constraint_Error Position exceeds Count (Item).
   function Ordinal_At (Item : Selection; Position : Positive) return Positive;

   --  Read any projected value without copying the assessment or its parameters.
   --  @param Item Ranking or frontier.
   --  @param Ordinal Raw one-based grid position.
   --  @param Name Metric to inspect.
   --  @return Value independent of membership, or Absent.
   --  @exception Constraint_Error Ordinal is outside the grid.
   function Value_At (Item : Selection; Ordinal : Positive; Name : Metric_Name) return Metric_Value;

   --  Test complete objective equality independently of the ordinal tie-breaker.
   --  @param Item Ranking or frontier.
   --  @param Left Raw ordinal of the first candidate.
   --  @param Right Raw ordinal of the second candidate.
   --  @return True only if both qualify and every objective value compares equal.
   --  @exception Constraint_Error Either ordinal is outside the grid.
   function Objectives_Equal (Item : Selection; Left, Right : Positive) return Boolean;

   --  Read an approximate inline storage estimate for qualification.
   --  @param Item Assessed summaries.
   --  @return Bytes for metric, parameter digest and decision vector capacity
   --  (not axis text or allocator overhead).
   function Retained_Bytes (Item : Assessment) return Long_Long_Integer;

   --  Read an approximate inline storage estimate for qualification.
   --  @param Item Ranking or frontier.
   --  @return Retained assessment row storage plus decision and ordinal vector capacity in bytes.
   function Retained_Bytes (Item : Selection) return Long_Long_Integer;

   --  Origin plus explicit filter and metric configuration of a grid query.
   type Context is record
      --  Completed-experiment identity, not an analysis digest.
      Identity : Digest;
      --  Inclusive filtering conditions used to label cells.
      Rules : Filters;
      --  Metric projected into the cells.
      Name : Metric_Name;
   end record;

   --  Cell in the original grid, or an immediate-neighbor boundary marker.
   type Cell is record
      --  Raw ordinal, or zero for a grid boundary.
      Ordinal : Natural := 0;
      --  True only for a completed simulation.
      Executed : Boolean := False;
      --  True only if executed and it passed the assessment filters.
      Filter_Eligible : Boolean := False;
      --  Selected metric, when available, even for a filtered-out candidate.
      Value : Metric_Value;
   end record;

   --  Two adjacent axis positions around a selected center, in caller-defined order.
   type Neighbor_Pair is record
      --  Origin and projection configuration.
      Source : Context;
      --  Raw ordinal of the center.
      Center : Positive;
      --  One-based axis number.
      Axis : Positive;
      --  Immediately preceding cell or a boundary marker.
      Before : Cell;
      --  Immediately following cell or a boundary marker.
      After : Cell;
   end record;

   --  Inspect the two immediate axis neighbors, without wrapping or skipping exclusions.
   --  @param Item Assessed grid.
   --  @param Center Raw center ordinal, which need not have executed.
   --  @param Axis One-based axis number.
   --  @param Name Metric projected into each cell.
   --  @return Independent pair in caller-defined axis order, not numerical distance.
   --  @exception Constraint_Error Center or Axis is outside the grid.
   function Neighbors
     (Item : Assessment; Center, Axis : Positive; Name : Metric_Name) return Neighbor_Pair;

   --  Owned ordered canonical axis text; use Ada.Strings.Unbounded.To_String on a field.
   type Text is array (Positive range <>) of Ada.Strings.Unbounded.Unbounded_String;

   --  Cells in axis order, indexed from one in returned slices.
   type Cells is array (Positive range <>) of Cell;

   --  Owned slice varying exactly one axis, including the center position.
   --  @field Length Number of ordered values on the axis.
   type Axis_Slice (Length : Natural) is record
      --  Origin and projection configuration.
      Source : Context;
      --  Raw ordinal of the center.
      Center : Positive;
      --  One-based axis number.
      Axis : Positive;
      --  Canonical axis name.
      Axis_Name : Ada.Strings.Unbounded.Unbounded_String;
      --  Canonical values in caller-defined order.
      Values : Text (1 .. Length);
      --  Parallel cells, including excluded and filtered cells.
      Data : Cells (1 .. Length);
   end record;

   --  Inspect a full one-axis slice without numerical differentiation.
   --  @param Item Assessed grid.
   --  @param Center Raw center ordinal, which need not have executed.
   --  @param Axis One-based axis number.
   --  @param Name Metric projected into each cell.
   --  @return Owned ordered slice with the other coordinates fixed at Center.
   --  @exception Constraint_Error Center or Axis is outside the grid.
   function Along (Item : Assessment; Center, Axis : Positive; Name : Metric_Name) return Axis_Slice;

   --  Rectangular cells indexed by selected axes, with the second varying fastest.
   type Cell_Rectangle is array (Positive range <>, Positive range <>) of Cell;

   --  Owned two-axis slice, including an empty rectangle if a selected axis is empty.
   --  @field First_Length Extent of the first selected axis.
   --  @field Second_Length Extent of the second selected axis.
   --  @field Fixed_Length Number of remaining axes.
   type Rectangle (First_Length, Second_Length, Fixed_Length : Natural) is record
      --  Origin and projection configuration.
      Source : Context;
      --  First selected one-based axis number.
      First_Axis : Positive;
      --  Second selected one-based axis number.
      Second_Axis : Positive;
      --  Coordinates of the remaining axes, in original grid order.
      Fixed : Coordinates (1 .. Fixed_Length);
      --  Canonical name of first selected axis.
      First_Name : Ada.Strings.Unbounded.Unbounded_String;
      --  Canonical name of second selected axis.
      Second_Name : Ada.Strings.Unbounded.Unbounded_String;
      --  Ordered canonical values on the first axis.
      First_Values : Text (1 .. First_Length);
      --  Ordered canonical values on the second axis.
      Second_Values : Text (1 .. Second_Length);
      --  Original grid positions at each selected coordinate pair.
      Data : Cell_Rectangle (1 .. First_Length, 1 .. Second_Length);
   end record;

   --  Resolve a rectangular grid slice; selected axes may be supplied in either order.
   --  @param Item Assessed grid.
   --  @param First First selected one-based axis number.
   --  @param Second Second selected one-based axis number.
   --  @param Fixed Positions on all unselected axes in original order; lower bound is ignored.
   --  @param Name Metric projected into each cell.
   --  @return Owned slice with at most Max_Candidates cells.
   --  @exception Invalid_Configuration First equals Second.
   --  @exception Constraint_Error Invalid axis number, fixed coordinate or coordinate count.
   function Slice (Item : Assessment; First, Second : Positive; Fixed : Coordinates; Name : Metric_Name)
                   return Rectangle;

   --  Exact nonnegative difference between any two supported USD amounts, in quanta.
   type Money_Difference is range 0 .. 2 * Backtest.Money.Amount'Pos (Backtest.Money.Amount'Last);

   --  Nonnegative adverse change in the selected metric's native units.
   --  @field Kind Representation or absence.
   type Adverse_Change (Kind : Value_Kind := Absent) is record
      case Kind is
         when Absent => null;
         when Monetary =>
            --  Exact magnitude in USD quanta.
            Amount : Money_Difference;
         when Counter =>
            --  Exact count difference.
            Number : Exact_Count;
         when Approximate =>
            --  Approximate ratio difference.
            Ratio : Backtest.Performance.Ratio;
      end case;
   end record;

   --  Descriptive coverage and values for the up-to-two immediate neighbors per axis.
   type Local_Statistics is record
      --  Origin, filters and selected metric.
      Source : Context;
      --  Raw center ordinal.
      Center : Positive;
      --  Direction used for adverse change and threshold comparison.
      Prefer : Direction;
      --  Inclusive test threshold, in native metric units.
      Threshold : Metric_Value;
      --  Center cell (may be excluded, filtered or missing a value).
      Center_Cell : Cell;
      --  In-bounds immediate positions, before execution or filter checks.
      Potential : Natural := 0;
      --  In-bounds executed neighbors.
      Executed : Natural := 0;
      --  Executed neighbors passing all configured filters.
      Eligible : Natural := 0;
      --  Executed neighbors with a value, including filtered ones.
      Available : Natural := 0;
      --  Neighbors that are both eligible and have an available value.
      Usable : Natural := 0;
      --  Usable positions satisfying the inclusive threshold.
      Meeting : Natural := 0;
      --  Minimum observed usable value, or Absent.
      Minimum : Metric_Value;
      --  Maximum observed usable value, or Absent.
      Maximum : Metric_Value;
      --  Approximate arithmetic mean over Usable in native units (money in quanta).
      Mean : Backtest.Performance.Metric;
      --  Worst adverse difference from the center (zero if all improve), absent
      --  if no neighbor is usable or the center's metric is absent.
      Maximum_Adverse : Adverse_Change;
      --  Usable neighbors meeting Threshold divided by Usable, absent if zero usable.
      Fraction_Meeting : Backtest.Performance.Metric;
   end record;

   --  Describe grid-local sensitivity; does not establish statistical or future robustness.
   --  @param Item Assessed grid.
   --  @param Center Raw center ordinal, which need not have executed.
   --  @param Target Metric and preferred direction.
   --  @param Threshold Required inclusive threshold; exact for money and counts.
   --  @return Owned descriptive statistics, with aggregates absent if no neighbor is usable.
   --  @exception Constraint_Error Center is outside the grid.
   --  @exception Invalid_Configuration Threshold is absent or has the wrong representation.
   --  @exception Invalid_Metric Threshold or a ratio adverse difference is nonfinite.
   function Neighborhood
     (Item : Assessment; Center : Positive; Target : Objective; Threshold : Metric_Value) return Local_Statistics;

private
   use Ada.Strings.Unbounded;
   --  Every metric of one executed row, read once from its report by Import.
   type Metric_Row is array (Metric_Name) of Metric_Value;
   --  One raw ordinal's projected summary; no report is retained.
   --  @field Executed False for a preflight exclusion.
   --  @field Values Read only for executed rows; all Absent otherwise.
   type Projected is record
      Executed : Boolean := False;
      Values : Metric_Row;
   end record;
   --  Projected rows indexed by raw ordinal.
   package Report_Rows is new Ada.Containers.Vectors (Positive, Projected);
   --  Optional effective parameter mapping from a completed sweep.
   package Mapping is new Ada.Containers.Vectors (Positive, Digest);
   --  One axis's canonical text: index 0 is its name, 1 .. N its values.
   package Text_Rows is new Ada.Containers.Vectors (Natural, Unbounded_String);
   --  Axis text by axis number; entries past the grid's dimensions stay empty.
   type Fields is array (Positive range 1 .. Max_Axes) of Text_Rows.Vector;
   --  Filled only by Import, which validates every axis field and reads every
   --  row once in grid order, and never changed afterwards; a default object
   --  is empty.
   --  @field Geometry Cartesian grid; the default has no candidates.
   --  @field Identity Originating experiment identity; all '0' by default.
   --  @field Axes Axis names and values, for the slices.
   --  @field Rows One projected row per raw ordinal.
   --  @field Parameters Effective parameter identities in raw order for sweeps.
   type Summary_Set is record
      Parameters : Mapping.Vector;
      Geometry : Grid := Create_Grid ([0]);
      Identity : Digest := (others => '0');
      Axes : Fields;
      Rows : Report_Rows.Vector;
   end record;
   --  Decisions indexed by raw ordinal.
   package Decision_Rows is new Ada.Containers.Vectors (Positive, Decision);
   --  An owned copy of the input with its filter decisions; the slice and
   --  neighborhood functions read cells from it.
   --  @field Input Copy of the evaluated summary set.
   --  @field Rules Filters as supplied, kept for Rules_Of and Context.
   --  @field Decisions One filter decision per raw ordinal, in order.
   type Assessment is record
      Input : Summary_Set;
      Rules : Filters;
      Decisions : Decision_Rows.Vector;
   end record;
   --  Raw ordinals in result order.
   package Ordinals is new Ada.Containers.Vectors (Positive, Positive);
   --  A ranking or frontier over an owned copy of its assessment.
   --  @field Base Copy of the assessment, for Assessed and the value readers.
   --  @field Mode The operation that built the result.
   --  @field Used Number of objectives; By (1 .. Used) holds them.
   --  @field By Objectives in the order given; entries past Used are unused.
   --  @field Decisions The assessment's decisions with Missing_Objective set
   --    for executed rows, one per raw ordinal.
   --  @field Order Raw ordinals: every eligible row, ranked, for
   --    Lexicographic; the undominated eligible rows in ascending order for
   --    First_Frontier.
   type Selection is record
      Base : Assessment;
      Mode : Selection_Kind := Lexicographic;
      Used : Natural range 0 .. Max_Objectives := 0;
      By : Objectives (1 .. Max_Objectives) := (others => (Metric_Name'First, Maximize));
      Decisions : Decision_Rows.Vector;
      Order : Ordinals.Vector;
   end record;
end Market.Optimization.Analysis;
