--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Indefinite_Holders;
with Ada.Containers.Ordered_Maps;
with Ada.Containers.Vectors;
with Market.Backtest.Intraday.Performance;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Optimization.Intraday_Analysis;
with Market.Validation.Intraday.Windows;

package Market.Validation.Intraday.Stability is
   --  Owned diagnostics of completed minute training rankings: how often the
   --  effective winner changes, how far it moves on the grid, and how its
   --  neighbors perform. Nothing is executed, ranked again or recommended,
   --  and held-out results never influence a selection. Build reports with
   --  the Stability children of Walk_Forward and Continuous. Reports are
   --  copyable values; serialize access to each copy.

   --  Original minute ranking, metric and filter types.
   package A renames Optimization.Intraday_Analysis;

   --  Nonnegative admission units.
   subtype Work_Count is Long_Long_Integer range 0 .. Long_Long_Integer'Last;

   --  Diagnostic policy, independent of the original training objectives.
   type Policy is record
      --  Requested top-set size; actual sets can be smaller.
      K : Positive;
      --  Diagnostic metric and preferred direction.
      Target : A.Objective;
      --  Inclusive bound in the metric's native representation.
      Threshold : A.Metric_Value;
      --  One-based line axis; zero requests no line.
      Axis : Natural := 0;
      --  Distinct second axis of a plane; zero requests no plane.
      Second : Natural := 0;
   end record;

   --  Inclusive cumulative ceilings, also used to report actual charges.
   --  Folds without a winner are charged like the others.
   type Limits is record
      --  Scheduled folds.
      Folds : Work_Count := 1_024;
      --  Raw candidate rows across folds, including exclusions.
      Candidates : Work_Count := 262_144;
      --  Adjacent fold pairs, including gaps.
      Transitions : Work_Count := 1_023;
      --  One neighborhood, plus each requested line and plane, per fold.
      Queries : Work_Count := 3_072;
      --  Per fold: min (K, raw) top members, two neighbors per axis, line and
      --  plane cells, and two boundary positions per continuous instrument.
      Cells : Work_Count := 16_777_216;
   end record;

   --  Charge a history whose folds all share one grid, without allocation.
   --  @param Folds Scheduled folds, possibly far beyond any replay.
   --  @param Grid Training grid of every fold.
   --  @param Instruments Instruments of a continuous ledger; zero for independent funding.
   --  @param Rules Diagnostic policy.
   --  @param Bounds Ceilings to enforce.
   --  @return Exact charges.
   --  @exception Limit_Exceeded (Market.Validation) A product or sum exceeds
   --  its ceiling; the message is minute_stability_ and the field name.
   --  @exception Invalid_Configuration (Intraday_Analysis) Wrong threshold kind or axes.
   --  @exception Invalid_Metric (Intraday_Analysis) Nonfinite threshold.
   function Reserve
     (Folds : Work_Count; Grid : Optimization.Grid; Instruments : Natural; Rules : Policy; Bounds : Limits)
      return Limits;

   --  How the held-out folds were funded.
   type Funding_Mode is (
      --  Every fold starts a separate account with the original capital.
      Independent,
      --  One account runs through all folds.
      Continuous);

   --  One instrument at a continuous fold boundary.
   type Holding_State is record
      --  Shares, basis and targets.
      Holding : Backtest.Intraday.Portfolios.Position;
      --  Last live close, or absent.
      Mark : Backtest.Intraday.Portfolios.Closing_Mark;
      --  Whether the unresolved target met a cash refusal.
      Deferred : Boolean;
   end record;
   --  Boundary positions in canonical instrument order.
   package Holdings is new Ada.Containers.Vectors (Positive, Holding_State);

   --  Actual held-out financial evidence. Money is in USD quanta of 10^-8.
   --  @field Funding Selects the retained account evidence.
   type Outcome (Funding : Funding_Mode := Independent) is record
      --  Equity before the first and after the last held-out release.
      Opening_Equity, Closing_Equity : Backtest.Money.Amount := 0;
      --  Closing less opening equity.
      Profit : Backtest.Money.Amount := 0;
      --  Profit divided by opening equity; absent for zero opening equity.
      Change : Backtest.Intraday.Performance.Metric;
      --  Costs charged within this fold.
      Commissions, Slippage : Backtest.Money.Amount := 0;
      --  Cash refusals and missing openings within this fold.
      Cash_Deferrals, Missing_Openings : Natural := 0;
      --  Carried closes within this fold, on held and on flat positions.
      Stale_Held, Stale_Flat : Natural := 0;
      case Funding is
         when Independent =>
            --  Settlement totals of the separate test account.
            Report : Backtest.Intraday.Portfolios.Statistics;
            --  Release and session views of the separate test account.
            Performance : Backtest.Intraday.Performance.Summary;
            --  Test trace and execution identities.
            Trace, Execution_ID : Optimization.Digest;
         when Continuous =>
            --  Balances inherited at entry and carried out at exit.
            Opening, Closing : Backtest.Intraday.Portfolios.Balances;
            --  Positions after the previous targets retired, and at exit.
            Incoming, Outgoing : Holdings.Vector;
            --  Unresolved targets retired at this exit.
            Cancelled : Natural := 0;
            --  Digest of the warm-up and evaluation slice.
            Lifecycle_ID : Optimization.Digest;
      end case;
   end record;
   --  Outcomes in fold order.
   package Outcomes is new Ada.Containers.Vectors (Positive, Outcome);

   --  Every training metric of a winner, absent where unavailable.
   type Metric_Values is array (A.Metric_Name) of A.Metric_Value;
   --  Actual eligible raw ordinals in rank order.
   package Membership is new Ada.Containers.Vectors (Positive, Positive);
   --  Owned optional line through the winner.
   package Lines is new Ada.Containers.Indefinite_Holders (A.Axis_Slice, A."=");
   --  Owned optional plane through the winner.
   package Planes is new Ada.Containers.Indefinite_Holders (A.Rectangle, A."=");

   --  Exact signed difference of any two exact amounts, in USD quanta.
   type Money_Change is range -4 * (10 ** 37 - 1) .. 4 * (10 ** 37 - 1);
   --  Signed difference in the metric's native units.
   --  @field Kind Absent when either operand is unavailable.
   type Difference (Kind : A.Value_Kind := A.Absent) is record
      case Kind is
         when A.Absent => null;
         when A.Monetary =>
            --  Exact USD quanta.
            Amount : Money_Change;
         when A.Counter =>
            --  Exact count difference.
            Number : Long_Long_Integer;
         when A.Approximate =>
            --  Approximate fractional difference.
            Value : A.Ratio;
      end case;
   end record;

   --  One scheduled fold, retained even when no candidate qualified.
   --  @field Selected True when training selected a winner.
   type Fold (Selected : Boolean := False) is record
      --  One-based chronological fold number.
      Ordinal : Positive;
      --  Original inclusive release coordinates of training and testing.
      Window : Windows.Fold;
      --  Training slice, selection-v2 and grid mapping digests.
      Training_ID, Selection_ID, Grid_ID : Optimization.Digest;
      --  Raw rows, and those simulated, excluded before simulation and ranked.
      Raw, Executed, Excluded, Eligible : Natural := 0;
      --  Candidates sharing the winner's objective values, including the
      --  winner, before the ordinal tie-break; zero without a winner.
      Tied : Natural := 0;
      --  Unchanged ranking with its metrics, decisions, filters and objectives.
      Ranking : A.Selection;
      --  First min (K, Eligible) raw ordinals.
      Top : Membership.Vector;
      case Selected is
         when True =>
            --  Winning raw ordinal.
            Winner : Positive;
            --  Effective parameter and complete configuration identities.
            Parameter_ID, Configuration_ID : Optimization.Digest;
            --  Winner's training metrics.
            Training : Metric_Values;
            --  Actual held-out result; never used by a selection or comparison.
            Held_Out : Outcome;
            --  Coverage and values of the immediate grid neighbors.
            Local : A.Local_Statistics;
            --  Diagnostic metric of the second-ranked candidate, or absent.
            Runner_Up : A.Metric_Value;
            --  Winner minus runner-up on the diagnostic metric; can be adverse.
            Lead : Difference;
            --  Requested line, otherwise empty.
            Line : Lines.Holder;
            --  Requested plane, otherwise empty.
            Plane : Planes.Holder;
         when False => null;
      end case;
   end record;
   --  Folds indexed by ordinal.
   package History is new Ada.Containers.Vectors (Positive, Fold);

   --  Whether two training windows can be compared on the grid.
   type Availability is (
      --  At least one side has no winner.
      Gap,
      --  Both have winners, but the ordered axes or the parameter identity at
      --  some ordinal differ, or an import has no verified mapping.
      Incompatible,
      --  Both rankings use the same grid and effective parameters.
      Comparable);

   --  Movement from one training window to the next. Grid distances count
   --  positions, not economic parameter differences.
   type Transition is record
      --  Only Known and Changed are meaningful unless this is Comparable.
      Status : Availability := Gap;
      --  Whether both winners have an effective parameter identity.
      Known : Boolean := False;
      --  Whether known identities differ, even on incompatible grids.
      Changed : Boolean := False;
      --  Axes moved, sum of absolute position steps, and largest axis step.
      Axes, Manhattan, Maximum : Natural := 0;
      --  Candidates eligible in both windows.
      Shared : Natural := 0;
      --  Actual top-set sizes and their intersection.
      Left_Top, Right_Top, Overlap : Natural := 0;
      --  Overlap over the smaller top set, and over the union.
      Fraction, Jaccard : Backtest.Intraday.Performance.Metric;
      --  Previous winner's current rank; zero when not ranked, see Decision.
      Rank : Natural := 0;
      --  Previous winner's current execution, filter and metric status.
      Decision : A.Decision;
   end record;
   --  Element I compares folds I and I + 1.
   package Pairs is new Ada.Containers.Vectors (Positive, Transition);
   --  Selection counts by effective parameter identity.
   package Frequencies is new Ada.Containers.Ordered_Maps (Optimization.Digest, Positive);

   --  Complete owned report. Digests attest unmodified values.
   type Report is record
      --  Completed validation or scenario result identity.
      Parent : Optimization.Digest;
      --  Funding of every held-out fold.
      Funding : Funding_Mode;
      --  Digest of the policy and ordered training evidence, without the parent.
      Evidence_ID : Optimization.Digest;
      --  market-intraday-parameter-stability-v1 identity.
      ID : Optimization.Digest;
      --  Diagnostic policy as supplied.
      Rules : Policy;
      --  Exact admission charges.
      Used : Limits;
      --  Scheduled folds, and those with and without a winner.
      Scheduled, Selected, Missing : Natural := 0;
      --  Distinct winners and the highest selection count, zero without winners.
      Distinct, Mode_Count : Natural := 0;
      --  Adjacent pairs with two winners, and those whose identity changed.
      Adjacent, Changes : Natural := 0;
      --  Longest unchanged run of consecutive folds; a missing winner ends it.
      Longest : Natural := 0;
      --  Changes over Adjacent; absent when Adjacent is zero.
      Change_Rate : Backtest.Intraday.Performance.Metric;
      --  Selections by parameter identity.
      Frequency : Frequencies.Map;
      --  Every scheduled fold.
      Rows : History.Vector;
      --  Every adjacent pair, including gaps.
      Edges : Pairs.Vector;
   end record;

   --  Test whether a parameter has the highest selection count, ties included.
   --  @param Item Completed report.
   --  @param Parameter_ID Effective parameter identity.
   --  @return False for an identity that was never selected.
   function Is_Mode (Item : Report; Parameter_ID : Optimization.Digest) return Boolean;

   --  Compare two completed rankings exactly as adjacent folds are compared.
   --  @param Left Earlier training ranking.
   --  @param Right Later training ranking.
   --  @param K Requested top-set size per side.
   --  @param Max_Rows Maximum combined raw rows.
   --  @return Transition; manual imports are never Comparable.
   --  @exception Limit_Exceeded (Market.Validation) Combined rows exceed Max_Rows.
   --  @exception Invalid_Configuration (Intraday_Analysis) A selection is a Pareto frontier.
   function Compare (Left, Right : A.Selection; K : Positive; Max_Rows : Natural) return Transition;

   --  Selections at one axis position among folds sharing a grid.
   type Value_Count is record
      --  Winners on the grid, those at the value, and those at either end.
      Selections, Matches, Endpoints : Natural := 0;
   end record;

   --  Count winners at an axis position in linear time.
   --  @param Item Completed report.
   --  @param Index Fold whose grid is used.
   --  @param Axis One-based axis.
   --  @param Value One-based position on the axis.
   --  @return Counts over folds with the same grid digest.
   --  @exception Constraint_Error Index, Axis or Value is out of range.
   function Frequency_At (Item : Report; Index, Axis, Value : Positive) return Value_Count;

   --  Estimate owned storage for capacity planning.
   --  @param Item Completed report.
   --  @return Bytes of rows, transitions, rankings, slices and holdings,
   --  without axis text, map nodes or allocator overhead.
   function Retained_Bytes (Item : Report) return Long_Long_Integer;
end Market.Validation.Intraday.Stability;
