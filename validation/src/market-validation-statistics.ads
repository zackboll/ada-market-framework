--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Indefinite_Vectors;
with Market.Backtest.Benchmarks;
with Market.Backtest.Money;
with Market.Backtest.Performance;
with Market.Backtest.Performance.Relative;
with Market.Backtest.Portfolios;
with Market.Collection;
private with Ada.Containers.Vectors;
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

   --  A scheduled release, or the final evaluation of an intraday session.
   --  Both sides of a pair share the same chronology.
   --  @field Paired True when the release contains an aligned benchmark.
   type Observation (Paired : Boolean) is record
      --  Original one-based ordinal in the evaluation schedule (no warm-up).
      --  Intraday sources number represented sessions.
      Ordinal : Positive;
      --  Original scoped ledger sequence including any warm-up offset for
      --  standalone capture; otherwise equal to Ordinal for the common clock.
      --  Intraday sources give the session endpoint's evaluation ordinal.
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

   --  Staleness of one side over one intraday session. Only Stale_Held
   --  describes the captured equity; the other counts are diagnostics.
   type Session_Side is record
      --  Endpoint sequence in this side's own ledger, including its warm-up.
      Sequence : Natural := 0;
      --  Endpoint interval ordinal in this side's own schedule.
      Interval : Natural := 0;
      --  Held instruments with a carried close at the endpoint.
      Stale_Held : Natural := 0;
      --  Flat instruments with a carried close at the endpoint; no equity effect.
      Stale_Flat : Natural := 0;
      --  Releases of the session with at least one stale held instrument.
      Held_Releases : Natural := 0;
      --  Releases of the session with at least one stale flat instrument.
      Flat_Releases : Natural := 0;
      --  Fewest carried closes (held plus flat) at any release. It equals the
      --  instrument count only if no instrument had a fresh observation;
      --  instruments that never had a close are not counted.
      Minimum_Carried : Natural := 0;
   end record;

   --  Original evaluation group behind one captured intraday session.
   type Session_Evidence is record
      --  First one-based evaluation of the session, excluding warm-up.
      First_Evaluation : Positive := 1;
      --  Endpoint evaluation whose valuation was captured.
      Last_Evaluation : Positive := 1;
      --  UTC opening label of the endpoint minute, before its availability.
      Label : Collection.Timestamp := (others => ' ');
      --  Strategy diagnostics.
      Strategy : Session_Side;
      --  Benchmark diagnostics, all zero for an unpaired source.
      Benchmark : Session_Side;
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
   --  @exception Limit_Exceeded Count exceeds Max_Source or Market.Replay.Max_Sessions (4,096).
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
   --  @exception Limit_Exceeded Count exceeds Max_Source or Market.Replay.Max_Sessions (4,096).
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

   --  Count retained intraday session diagnostics.
   --  @param Item Admitted source.
   --  @return The observation count for sources captured by
   --  Statistics.Intraday, otherwise zero.
   function Session_Count (Item : Source) return Natural;

   --  Read the evaluation group and staleness behind one intraday session.
   --  @param Item Source captured by Statistics.Intraday.
   --  @param Index One-based session ordinal, as for At_Ordinal.
   --  @return Owned diagnostics; never part of the source digest.
   --  @exception Constraint_Error Index exceeds Session_Count.
   function Session_At (Item : Source; Index : Positive) return Session_Evidence;

   --  Measure the storage owned by a source. It grows with the observation
   --  count, never with the releases inside intraday sessions.
   --  @param Item Admitted source.
   --  @return Inline, reserved and element bytes, excluding allocator overhead.
   function Retained_Bytes (Item : Source) return Long_Long_Integer;

private
   --  Store release observations by common evaluation ordinal.
   package Rows is new Ada.Containers.Indefinite_Vectors (Positive, Observation);

   --  Store one intraday diagnostic per captured session.
   package Session_Rows is new Ada.Containers.Vectors (Positive, Session_Evidence);

   --  Retain the series without borrowing a ledger or caller array.
   --  @field Info Exact-evidence digest, chronology convention and diagnostics.
   --  @field Alignment Execution terms and opening schedule digest, absent for arrays.
   --  @field Data All admitted chronological rows.
   --  @field Sessions Intraday diagnostics by session, empty for other sources.
   type Source is record
      Info : Evidence;
      Alignment : Digest := No_Origin;
      Data : Rows.Vector;
      Sessions : Session_Rows.Vector;
   end record;

   --  Admit a row count before anything is allocated for the rows.
   --  @param Count Number of evaluation rows to admit.
   --  @param Max_Source Caller ceiling on Count; zero admits nothing.
   --  @exception Invalid_Source Count is zero.
   --  @exception Limit_Exceeded Count exceeds Max_Source or Replay.Max_Sessions.
   procedure Check_Count (Count, Max_Source : Natural);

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

   --  Validate and own exact chronological rows. Callers admit the row count
   --  first. Those with an execution contract then set Alignment on the result;
   --  Statistics.Intraday also sets Sessions.
   --  @param Count Number of evaluation rows, already admitted by the caller.
   --  @param Initial Positive exact strategy funding.
   --  @param Benchmark_Initial Exact benchmark funding, positive when Benchmark is
   --  supplied; adapters without a benchmark pass zero. Always part of the digest.
   --  @param Funding Canonical UTC funding time, strictly before the first release.
   --  @param Periods Explicit scheduled periods per year.
   --  @param Policy Retained-mark admission applied to both sides.
   --  @param Parent Ledger trace or comparison digest, or No_Origin; not validated.
   --  @param Origin Enclosing identity in lowercase hexadecimal, or No_Origin.
   --  @param Strategy Supplies one Mark per index. Called once per index in ascending
   --  order, before Benchmark; Statistics.Intraday relies on this order.
   --  @param Benchmark Supplies the matching Mark, or null for an unpaired source.
   --  @return Owned source with its identity and No_Origin as Alignment.
   --  @exception Invalid_Source Invalid funding, origin, time, order, equity or pairing.
   --  @exception Stale_Source Policy rejects a retained mark.
   function Build
     (Count : Positive; Initial, Benchmark_Initial : Backtest.Money.Amount; Funding : Collection.Timestamp;
      Periods : Performance.Periods_Per_Year; Policy : Stale_Policy; Parent, Origin : Digest;
      Strategy : not null access function (Index : Positive) return Mark;
      Benchmark : access function (Index : Positive) return Mark := null) return Source
;

   --  Hash the financial terms that comparable daily sources must share: execution
   --  model, slippage, both commission parts and every evaluation opening. Share
   --  ceilings, funding and annualization are excluded.
   --  @param Settings Portfolio configuration supplying the model and costs.
   --  @param Count Number of evaluation openings.
   --  @param Read Supplies the opening at each index in 1 .. Count, in order.
   --  @return Lowercase hexadecimal SHA-256 used as the source's Alignment.
   function Contract
     (Settings : Backtest.Portfolios.Configuration; Count : Positive;
      Read : not null access function (Index : Positive) return Backtest.Session_Opening) return Digest;

   --  Append an unambiguous decimal length, colon and the field bytes.
   --  @param Hash Running SHA-256 state.
   --  @param Value Canonical field bytes.
   procedure Frame (Hash : in out GNAT.SHA256.Context; Value : String);
end Market.Validation.Statistics;