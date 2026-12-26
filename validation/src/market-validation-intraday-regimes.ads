--  SPDX-License-Identifier: Apache-2.0

private with Ada.Containers.Vectors;
with Market.Collection;
with Market.Storage;
with Market.Validation.Regimes;

package Market.Validation.Intraday.Regimes is
   --  Offline pre-opening classification of represented trading days. Each
   --  result owns its evidence; serialize access to each input and result.

   --  Daily labels, policy, readiness and coverage have session semantics.
   package Daily renames Validation.Regimes;
   --  Admitted minute replay coordinates.
   package Minute renames Replay.Intraday;
   --  Refuse to imply an official close. Use the last scheduled minute of
   --  each represented Day, including an explicitly supplied sliced history.
   type Endpoint_Policy is (
      --  A represented endpoint may precede the exchange close.
      Last_Represented);

   --  Independent ceilings, with no implicit truncation.
   type Budget is record
      --  All reference releases, including history and unused suffix.
      Source : Natural;
      --  Represented trading days through evaluation, including history.
      Sessions : Natural;
      --  Maximum consecutive closes (one more than the larger lag).
      Lookback : Natural;
      --  Maximum retained evaluation sessions.
      Rows : Natural;
      --  Maximum adjacency cells (49 required).
      Transitions : Natural;
   end record;

   --  A scheduled window, with absent coordinates before sufficient history.
   type Reading is record
      --  Independent component readiness, in daily priority order.
      Status : Daily.Reason := Daily.Insufficient_History;
      --  Approximate fractional change or scaled deviation, only when ready.
      Value : Daily.Perf.Metric;
      --  Inclusive endpoint minutes with modeled UTC publication, even for gaps.
      First, Last : Minute.Release;
   end record;

   --  Evidence for one possibly clipped evaluation day.
   type Classification is record
      --  One-based evaluation session.
      Ordinal : Positive;
      --  First evaluated minute (Label is the exclusive cutoff) and last
      --  evaluated minute. Both use the original reference coordinates.
      Opening, Closing : Minute.Release (True);
      --  Independent trend and volatility windows ending on the prior day.
      Change, Sigma : Reading;
      --  Exact basis-point comparison, or Unclassified.
      Trend : Daily.Direction := Daily.Unclassified;
      --  Computed sample dispersion band, or Unmeasured.
      Risk : Daily.Volatility := Daily.Unmeasured;
      --  Joint label; Unknown if either component is absent.
      Label : Daily.Regime := Daily.Unknown;
   end record;

   --  Owned nonempty sequence; no replay handle survives classification.
   type Timeline (<>) is private;

   --  Classify once per Day before consuming any close of that Day.
   --  @param Input Admitted raw USD one-minute snapshot, borrowed for the call.
   --  @param Slot One-based canonical reference slot, traded or not.
   --  @param First First evaluated reference sequence; earlier days are history.
   --  @param Last Inclusive final evaluated sequence, at least First.
   --  @param Endpoints Explicit convention for partially represented days.
   --  @param Rules Fixed trading-session windows, thresholds and scaling.
   --  @param Limits Caller ceilings, checked before variable allocation.
   --  @return All scheduled evaluation sessions, including Unknown.
   --  @exception Invalid_Reference Daily.Invalid_Reference for invalid input,
   --  slot, key or interval.
   --  @exception Limit_Exceeded Insufficient budget.
   function Classify
     (Input : not null access constant Minute.Snapshot; Slot, First, Last : Positive;
      Endpoints : Endpoint_Policy; Rules : Daily.Policy; Limits : Budget) return Timeline;

   --  Original replay identity and canonical selection, independent of storage.
   type Provenance is record
      --  Full admitted series including provider and mapping date.
      Key : Storage.Series;
      --  Canonical one-based slot.
      Slot : Positive;
      --  Whole snapshot digest and ordered evaluation clock digest.
      Replay_ID, Clock_ID : Optimization.Digest;
      --  Fixed ex ante policy in session units.
      Rules : Daily.Policy;
      --  Interpretation of clipped history.
      Endpoints : Endpoint_Policy;
   end record;
   --  Copy the complete reference contract.
   --  @param Item Classified timeline.
   --  @return Owned reference key, policy and digests.
   function Reference (Item : Timeline) return Provenance;

   --  Identify source, schedule, policy and ordered labels and readiness.
   --  @param Item Completed timeline.
   --  @return Versioned SHA-256 evidence, excluding approximate coordinates.
   function Identity (Item : Timeline) return Optimization.Digest;

   --  Count evaluation sessions.
   --  @param Item Completed timeline.
   --  @return Denominator including Unknown.
   function Count (Item : Timeline) return Positive;

   --  Copy one evaluation row.
   --  @param Item Completed timeline.
   --  @param Index One-based evaluation ordinal.
   --  @return Original classification with component evidence.
   --  @exception Constraint_Error Index exceeds Count.
   function Row (Item : Timeline; Index : Positive) return Classification;

   --  Describe episodes and adjacency.
   --  @param Item Completed timeline.
   --  @param Label Joint label of interest.
   --  @return Daily.Coverage including zero counts for absent labels.
   function Summary (Item : Timeline; Label : Daily.Regime) return Daily.Coverage;

   --  Count sessions with either component in a specified nonready state.
   --  @param Item Completed timeline.
   --  @param Why Missing reason; Ready counts fully classified sessions.
   --  @return Sessions, not windows; distinct reasons may overlap.
   function Frequency (Item : Timeline; Why : Daily.Reason) return Natural;

private
   --  Heap-backed chronological evaluation rows.
   package Rows is new Ada.Containers.Vectors (Positive, Classification);
   --  One fixed summary per possible label.
   type Summaries is array (Daily.Regime) of Daily.Coverage;
   --  Number of sessions affected by each condition.
   type Reasons is array (Daily.Reason) of Natural;
   --  No default object escapes the classifier.
   --  @field Key Explicit reference instrument.
   --  @field Data Scheduled classifications.
   --  @field Stats Episode summaries.
   --  @field Totals Readiness counters.
   --  @field ID Versioned evidence digest.
   type Timeline is record
      Key : Provenance;
      Data : Rows.Vector;
      Stats : Summaries;
      Totals : Reasons := [others => 0];
      ID : Optimization.Digest;
   end record;
end Market.Validation.Intraday.Regimes;
