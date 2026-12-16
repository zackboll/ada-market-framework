--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Indefinite_Vectors;
with Market.Backtest.Benchmarks;
with Market.Backtest.Money;
with Market.Backtest.Performance;
with Market.Backtest.Performance.Relative;
with Market.Backtest.Portfolios;
with Market.Collection;
private with GNAT.SHA256;

package Market.Validation.Statistics is
   --  Admit exact, completed evaluation equity to offline statistical analysis.
   --  No execution, replay, strategy or provider callbacks occur here. An
   --  admitted source owns its rows. Serialize accesses to each source copy.

   --  Type aliases for the existing exact money and approximate ratio contracts.
   package Performance renames Backtest.Performance;

   --  Lowercase hexadecimal SHA-256, as used by the comparison API.
   subtype Digest is Performance.Relative.Digest;

   --  Empty provenance marker for independently constructed series.
   No_Origin : constant Digest := (others => ' ');

   --  Required choice about release valuations containing retained marks.
   type Stale_Policy is (
      --  Reject any source with a retained mark in either series.
      Reject_Stale,
      --  Include these periods unchanged; no imputation or filtering.
      Allow_Stale);

   --  Exact monetary evidence and optional approximate return for one side.
   type Period_Return is record
      --  Prior equity, or original positive funding for the first row.
      Before : Backtest.Money.Amount;
      --  Current marked equity, nonnegative USD quanta.
      After : Backtest.Money.Amount;
      --  Exact change divided by prior equity, rounded to Performance.Ratio;
      --  absent at zero prior equity. A rounded -1 need not mean ruin.
      Change : Performance.Metric;
      --  Retained holdings for a ledger, or a 0/1 stale flag when the input
      --  exposes only a flag. Counts describe the current (not prior) mark.
      Stale_Marks : Natural;
   end record;

   --  A scheduled release. Both sides of a pair share the same chronology.
   --  @field Paired True when the release contains an aligned benchmark.
   type Observation (Paired : Boolean) is record
      --  Original one-based ordinal in the evaluation schedule (no warm-up).
      Ordinal : Positive;
      --  Original scoped ledger sequence including any warm-up offset for
      --  standalone capture; otherwise equal to Ordinal for the common clock.
      Sequence : Positive;
      --  Canonical Gregorian session date.
      Day : Collection.Date;
      --  Original modeled UTC availability.
      At_Time : Collection.Timestamp;
      --  Strategy evidence, never dropped from the sequence.
      Strategy : Period_Return;
      case Paired is
         when True =>
            --  Matched benchmark evidence under independent original funding.
            Benchmark : Period_Return;
         when False => null;
      end case;
   end record;

   --  Source-level diagnostics retained by the experiment.
   type Evidence is record
      --  Number of scheduled evaluation rows, without the funding baseline.
      Count : Positive;
      --  True when every row also has a matched benchmark.
      Paired : Boolean;
      --  Original shared modeled UTC funding time.
      Funding : Collection.Timestamp;
      --  Explicit periods per year; identical for paired input.
      Periods : Performance.Periods_Per_Year;
      --  Policy under which the source was captured.
      Stale : Stale_Policy;
      --  Strategy valuations with at least one stale mark.
      Strategy_Stale : Natural;
      --  Benchmark valuations with at least one stale mark, or zero unpaired.
      Benchmark_Stale : Natural;
      --  Aligned valuations stale on either side (counts each row once).
      Either_Stale : Natural;
      --  Rows with a zero denominator on at least one side.
      Undefined : Natural;
      --  Completed standalone ledger trace or comparison identity, if supplied.
      Parent : Digest;
      --  Optional identity of an enclosing completed continuous result, or a
      --  caller-supplied immutable provenance digest for an independent series.
      Origin : Digest;
      --  SHA-256 of versioned exact chronological source evidence and provenance.
      ID : Digest;
   end record;

   --  Owned, copyable, nonempty series. Cannot be default constructed.
   type Source (<>) is private;

   --  Invalid date, chronology, alignment, funding, equity or provenance.
   Invalid_Source : exception;

   --  Source contains a retained mark not allowed by the selected policy.
   Stale_Source : exception;

   --  An explicit admission ceiling would be exceeded.
   Limit_Exceeded : exception;

   --  Admit independently constructed chronological equity observations.
   --  @param Initial Positive exact original equity.
   --  @param Baseline_At Canonical modeled funding time before first availability.
   --  @param Items Nonempty chronological completed observations; ordinal is position in the array.
   --  @param Periods Scheduled periods per year, not inferred from dates.
   --  @param Policy Explicit retained-mark admission.
   --  @param Max_Source Maximum number of scheduled rows.
   --  @param Origin Optional lowercase hexadecimal provenance digest.
   --  @return Owned source, including (but not filling) undefined returns.
   --  @exception Invalid_Source Invalid evidence.
   --  @exception Stale_Source Policy rejects a flagged valuation.
   --  @exception Limit_Exceeded Count exceeds Max_Source or the schedule limit.
   function Capture
     (Initial : Backtest.Money.Amount; Baseline_At : Collection.Timestamp;
      Items : Performance.Observations; Periods : Performance.Periods_Per_Year;
      Policy : Stale_Policy; Max_Source : Natural; Origin : Digest := No_Origin) return Source;

   --  Admit two independently funded equity series with exactly matched releases.
   --  @param Strategy_Initial Positive exact original strategy equity.
   --  @param Benchmark_Initial Positive exact original benchmark equity.
   --  @param Baseline_At Common modeled funding time, before the first release.
   --  @param Strategy Nonempty strategy equity observations in chronological order.
   --  @param Benchmark Equity observations matching Strategy by count, date and modeled UTC release.
   --  @param Strategy_Periods Explicit strategy periods per year.
   --  @param Benchmark_Periods Explicit benchmark periods per year; must equal Strategy_Periods.
   --  @param Policy Explicit retained-mark admission.
   --  @param Max_Source Maximum number of paired scheduled rows.
   --  @param Origin Optional lowercase hexadecimal provenance digest.
   --  @return Owned matched source; no joins, missing-row removal or imputation.
   --  @exception Invalid_Source Invalid or incompatible evidence.
   --  @exception Stale_Source Policy rejects a flagged valuation.
   --  @exception Limit_Exceeded Count exceeds Max_Source or the schedule limit.
   function Capture_Paired
     (Strategy_Initial, Benchmark_Initial : Backtest.Money.Amount; Baseline_At : Collection.Timestamp;
      Strategy, Benchmark : Performance.Observations;
      Strategy_Periods, Benchmark_Periods : Performance.Periods_Per_Year;
      Policy : Stale_Policy; Max_Source : Natural; Origin : Digest := No_Origin) return Source;

   --  Read a completed ledger only (standalone, account-aware or continuous).
   --  @param Item Completed portfolio with at least one evaluation release.
   --  @param Policy Explicit retained-mark admission.
   --  @param Max_Source Maximum number of scheduled evaluation rows.
   --  @param Origin Optional enclosing continuous identity, lowercase hexadecimal.
   --  @return Owned source with the exact ledger trace digest as parent evidence.
   --  @exception Invalid_Source Empty ledger or invalid Origin.
   --  @exception Stale_Source Policy rejects a flagged valuation.
   --  @exception Limit_Exceeded Evaluation count exceeds Max_Source.
   function Capture
     (Item : Backtest.Portfolios.Result; Policy : Stale_Policy; Max_Source : Natural;
      Origin : Digest := No_Origin) return Source;

   --  Read a completed relative comparison without executing its passive policy.
   --  @param Item Completed comparison with at least one aligned release.
   --  @param Policy Explicit retained-mark admission.
   --  @param Max_Source Maximum number of paired scheduled rows.
   --  @param Origin Optional enclosing continuous comparison identity, lowercase hexadecimal.
   --  @return Owned source with the comparison digest as parent evidence.
   --  @exception Invalid_Source Empty comparison or invalid Origin.
   --  @exception Stale_Source Policy rejects a flagged valuation.
   --  @exception Limit_Exceeded Comparison count exceeds Max_Source.
   function Capture
     (Item : Backtest.Benchmarks.Result; Policy : Stale_Policy; Max_Source : Natural;
      Origin : Digest := No_Origin) return Source;

   --  Read exact source identity, conventions and availability counts.
   --  @param Item Admitted source.
   --  @return Independent evidence record.
   function Source_Evidence (Item : Source) return Evidence;

   --  Read one original evaluation observation.
   --  @param Item Admitted source.
   --  @param Index One-based evaluation ordinal.
   --  @return Owned exact and derived return evidence.
   --  @exception Constraint_Error Index exceeds the count.
   function At_Ordinal (Item : Source; Index : Positive) return Observation;

private
   --  Store release observations by common evaluation ordinal.
   package Rows is new Ada.Containers.Indefinite_Vectors (Positive, Observation);

   --  Retain the series without borrowing a ledger or caller array.
   --  @field Info Exact-evidence digest, chronology convention and diagnostics.
   --  @field Alignment Execution terms and opening schedule digest, absent for arrays.
   --  @field Data All admitted chronological rows.
   type Source is record
      Info : Evidence;
      Alignment : Digest := No_Origin;
      Data : Rows.Vector;
   end record;

   --  Compact adapter input shared with completed sweeps.
   --  @field Sequence Original index including warm-up.
   --  @field Day Session date.
   --  @field At_Time UTC release time.
   --  @field Equity USD quanta.
   --  @field Stale Number of retained marks.
   type Mark is record
      Sequence : Positive;
      Day : Collection.Date;
      At_Time : Collection.Timestamp;
      Equity : Backtest.Money.Amount;
      Stale : Natural;
   end record;

   --  Validate and own exact rows or raise Invalid_Source or Stale_Source.
   --  Count evaluation rows, Initial and Benchmark_Initial funding at Funding,
   --  Periods per year and Policy govern admission. Parent and Origin bind
   --  provenance; Strategy and optional Benchmark supply one Mark per Index.
   function Build
     (Count : Positive; Initial, Benchmark_Initial : Backtest.Money.Amount; Funding : Collection.Timestamp;
      Periods : Performance.Periods_Per_Year; Policy : Stale_Policy; Parent, Origin : Digest;
      Strategy : not null access function (Index : Positive) return Mark;
      Benchmark : access function (Index : Positive) return Mark := null) return Source
;

   --  Hash Settings costs and execution model with Count evaluation openings
   --  supplied by Read at each Index. Excludes strategy-specific share caps.
   function Contract
     (Settings : Backtest.Portfolios.Configuration; Count : Positive;
      Read : not null access function (Index : Positive) return Backtest.Session_Opening) return Digest;

   --  Append an unambiguous decimal length, colon and the field bytes.
   --  @param Hash Running SHA-256 state.
   --  @param Value Canonical field bytes.
   procedure Frame (Hash : in out GNAT.SHA256.Context; Value : String);
end Market.Validation.Statistics;