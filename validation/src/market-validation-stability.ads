--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Indefinite_Holders;
with Ada.Containers.Ordered_Maps;
with Ada.Containers.Vectors;
with Market.Backtest.Money;
with Market.Optimization.Analysis;
with Market.Optimization.Sweeps;
with Market.Validation.Continuous;
with Market.Validation.Regimes;
with Market.Validation.Walk_Forward;
with Market.Validation.Windows;

generic
   --  Typed grid and candidate definitions, never invoked to build new candidates.
   with package Sweep is new Market.Optimization.Sweeps (<>);
   --  Completed independent resets using Sweep.
   with package Reset is new Market.Validation.Walk_Forward (Sweep);
   --  Continuously funded validation using Sweep.
   with package Funded is new Market.Validation.Continuous (Sweep);
package Market.Validation.Stability is
   --  Owned chronological training diagnostics. No recommendation, execution
   --  or held-out ranking. Serialize use of each input and report copy.
   --  @formal Sweep Original typed sweep.
   --  @formal Reset Independent validation instance.
   --  @formal Funded Continuous validation instance, including visited scenarios.

   --  Original ranking, metric and filter types.
   package A renames Optimization.Analysis;
   --  Approximate ratios and optional returns.
   package Perf renames Regimes.Perf;

   --  Diagnostic policy, independent of the original training objectives.
   type Policy is record
      --  Maximum eligible ordinal membership per fold.
      K : Positive;
      --  Secondary metric and preferred direction for local queries.
      Target : A.Objective;
      --  Inclusive bound in Target's native representation.
      Threshold : A.Metric_Value;
      --  Optional one-based line axis; zero disables the line.
      Axis : Natural := 0;
      --  Optional distinct second axis for a rectangle through the winner.
      Second : Natural := 0;
   end record;

   --  Cumulative admission across the whole history.
   type Limits is record
      --  Maximum scheduled folds including unsuccessful selections.
      Folds : Natural;
      --  Maximum raw training positions across folds including exclusions.
      Candidates : Natural;
      --  Reserve one neighborhood and each requested slice per scheduled fold.
      Queries : Natural;
      --  Maximum evaluation rows inspected for optional composition.
      Evaluation : Natural;
      --  Maximum adjacent transition records including gaps.
      Transitions : Natural;
   end record;

   --  Actual eligible raw ordinals in rank order.
   package Membership is new Ada.Containers.Vectors (Positive, Positive);
   --  Owned optional axis slice.
   package Lines is new Ada.Containers.Indefinite_Holders (A.Axis_Slice, A."=");
   --  Owned optional pair slice.
   package Planes is new Ada.Containers.Indefinite_Holders (A.Rectangle, A."=");

   --  Signed difference between supported amounts in exact USD quanta.
   type Wide is range -(2 * 10 ** 37) .. 2 * 10 ** 37;
   --  Winner minus runner-up, not necessarily favorable.
   --  @field Kind Absent when either metric or the second rank is missing.
   type Difference (Kind : A.Value_Kind := A.Absent) is record
      case Kind is
         when A.Monetary =>
            --  Exact signed USD quanta.
            Amount : Wide;
         when A.Counter =>
            --  Exact signed count difference.
            Number : Long_Long_Integer;
         when A.Approximate =>
            --  Signed approximate fractional difference.
            Ratio : Perf.Ratio;
         when A.Absent => null;
      end case;
   end record;

   --  Evidence retained even when no candidate qualified.
   --  @field Selected True only for a completed held-out evaluation.
   type Fold (Selected : Boolean := False) is record
      --  Original training and held-out scheduled boundaries.
      Window : Windows.Fold;
      --  Training-only selection digest and canonical coordinate mapping.
      Selection_ID, Grid_ID : Optimization.Digest;
      --  Training row denominators and number tied at first before ordinal resolution.
      Raw, Executed, Excluded, Eligible, Tied : Natural := 0;
      --  Original objectives, statuses, metrics and eligible order, never reranked.
      Ranking : A.Selection;
      --  First min(K, Eligible) raw positions.
      Top : Membership.Vector;
      case Selected is
         when True =>
            --  Frozen typed settings, identities, ordinal and training outcome.
            Winner : Sweep.Candidate;
            --  Executed only for resets; no synthetic ledger for funded folds.
            Held_Out : Sweep.Outcome;
            --  Actual held-out equity change in exact USD quanta.
            Profit : Backtest.Money.Amount;
            --  Actual held-out return, absent for zero entry equity.
            Change : Perf.Metric;
            --  Coverage and values over immediate in-bounds positions.
            Local : A.Local_Statistics;
            --  Secondary metric at rank two, absent if unavailable.
            Runner : A.Metric_Value;
            --  Signed difference on the secondary metric.
            Gap : Difference;
            --  Optional requested line and plane through the winner.
            Line : Lines.Holder;
            --  Empty unless both axes requested.
            Plane : Planes.Holder;
            --  Evaluation sessions by label; all zero unless Has_Clock.
            Composition : Regimes.Counts := [others => 0];
         when False => null;
      end case;
   end record;

   --  Whether adjacent coordinates may be compared.
   type Availability is (
      --  At least one side without a selection.
      Gap,
      --  Both selected but axis metadata or effective mapping differs.
      Incompatible,
      --  Common ordered coordinate system with two winners.
      Comparable);

   --  Transition into one scheduled fold. Both Top vectors and eligible
   --  counts are retained in the adjacent Fold records, not copied here.
   type Transition is record
      --  Coordinate statistics below are meaningful only when Comparable.
      Status : Availability := Gap;
      --  Effective change using parameter IDs; meaningful only for sweep
      --  rankings with winners on both sides, even on incompatible grids.
      Changed : Boolean := False;
      --  Axes moved, sum and maximum of absolute index steps.
      Axes, Manhattan, Maximum : Natural := 0;
      --  Shared eligible coordinates and intersection of actual top sets.
      Shared, Overlap : Natural := 0;
      --  Intersection divided by smaller top size and union respectively.
      Fraction, Jaccard : Perf.Metric;
      --  Prior winner's rank now; zero means unranked, not worst rank.
      Rank : Natural := 0;
      --  Execution, filter and missing-objective status at that position.
      Decision : A.Decision;
   end record;

   --  Copyable per-fold evidence, indexed from one.
   package History is new Ada.Containers.Vectors (Positive, Fold);
   --  Pair I compares folds I and I+1.
   package Pairs is new Ada.Containers.Vectors (Positive, Transition);
   --  Counts keyed by effective parameter identity, not coordinate.
   package Frequencies is new Ada.Containers.Ordered_Maps (Optimization.Digest, Positive);

   --  Owned report. Read only completed values returned by Describe.
   type Report is record
      --  Input validation identity and derived analysis identity.
      Parent, ID : Optimization.Digest;
      --  Explicit neighborhood and ranking observation policy.
      Rules : Policy;
      --  True only for funded folds with aligned evaluation classifications.
      Has_Clock : Boolean;
      --  Scheduled, selected and unevaluable fold counts.
      Scheduled, Selected, Missing : Natural := 0;
      --  Distinct effective winners and highest selection count (zero if none).
      Distinct, Mode_Count : Natural := 0;
      --  Adjacent selected pairs, effective changes and longest unchanged run.
      Adjacent, Changes, Longest : Natural := 0;
      --  Changes divided by Adjacent; absent without a denominator.
      Change_Rate : Perf.Metric;
      --  Full frequencies; all keys with Mode_Count are tied modes.
      Frequency : Frequencies.Map;
      --  Chronological rows including no-winner folds.
      Rows : History.Vector;
      --  Adjacent selection and coordinate comparisons, including gaps.
      Edges : Pairs.Vector;
   end record;

   --  Compare completed rankings only, with identical semantics to Edges.
   --  @param Left Earlier training ranking.
   --  @param Right Later training ranking.
   --  @param K Requested eligible top size per side.
   --  @param Max_Rows Maximum combined raw positions.
   --  @return Coordinate persistence; manual imports lack a verified mapping.
   --  @exception Limit_Exceeded Combined size exceeds Max_Rows.
   --  @exception Invalid_Configuration (Market.Optimization.Analysis) A selection is a
   --  Pareto frontier.
   function Compare (Left, Right : A.Selection; K : Positive; Max_Rows : Natural) return Transition;

   --  Analyze completed independently funded folds, including no-winner rows.
   --  @param Item Completed validation, borrowed synchronously.
   --  @param Rules Top membership and local metric policy.
   --  @param Budget Cumulative work and storage ceilings.
   --  @return Owned training and held-out summaries, not daily attribution.
   --  @exception Limit_Exceeded A ceiling was exceeded.
   --  @exception Invalid_Configuration (Market.Optimization.Analysis) Invalid axes or
   --  threshold type.
   --  @exception Invalid_Metric (Market.Optimization.Analysis) Nonfinite ratio or
   --  unrepresentable difference.
   function Describe (Item : Reset.Result; Rules : Policy; Budget : Limits) return Report;

   --  Analyze a completed continuous run, including a visited sensitivity baseline.
   --  @param Item Completed continuous result.
   --  @param Rules Top membership and local metric policy.
   --  @param Budget Cumulative work and storage ceilings.
   --  @param Clock Optional exact evaluation clock, borrowed only during analysis.
   --  @return Owned history with actual fold changes and optional regime counts.
   --  @exception Limit_Exceeded A ceiling was exceeded.
   --  @exception Invalid_Configuration (Market.Optimization.Analysis) Invalid axes or
   --  threshold type.
   --  @exception Invalid_Metric (Market.Optimization.Analysis) Nonfinite ratio or
   --  unrepresentable difference.
   --  @exception Invalid_Reference (Market.Validation.Regimes) Mismatched classification timeline.
   function Describe (Item : Funded.Result; Rules : Policy; Budget : Limits;
                      Clock : access constant Regimes.Timeline := null) return Report;

   --  Describe a selected position across all folds sharing its grid.
   type Value_Count is record
      --  Selected folds on this grid, endpoint selections and matches to value.
      Selections, Endpoints, Matches : Natural := 0;
   end record;

   --  Count selections at any axis position in the indicated grid.
   --  @param Item Completed history.
   --  @param Index Fold identifying the grid.
   --  @param Axis One-based axis.
   --  @param Value One-based ordered position on that axis.
   --  @return Explicit denominator, endpoint and value frequencies.
   --  @exception Constraint_Error Invalid fold, axis or value.
   function Frequency_At (Item : Report; Index, Axis, Value : Positive) return Value_Count;
end Market.Validation.Stability;
