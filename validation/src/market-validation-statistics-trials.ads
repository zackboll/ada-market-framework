--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Indefinite_Holders;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Market.Backtest.Portfolios;

package Market.Validation.Statistics.Trials is
   --  Owned campaign register and strictly aligned evidence. Use one family
   --  per evaluation clock, return definition and financial contract. Serialize
   --  use of each copy. Ordinals are one-based positions including exclusions.

   --  Approximate dimensionless period ratios.
   subtype Real is Performance.Ratio;
   --  Owned caller declarations, never inferred from portfolio outcomes.
   subtype Text is Ada.Strings.Unbounded.Unbounded_String;
   --  Convert nonempty provenance or purpose text to owned storage.
   --  @param Value Caller-supplied bytes (checked during admission).
   --  @return Independent string.
   function Own (Value : String) return Text renames Ada.Strings.Unbounded.To_Unbounded_String;

   --  What the caller claims to have enumerated.
   type History is (
      --  Every tested configuration in the declared campaign.
      Complete,
      --  Just this sweep or other named subset.
      Subset,
      --  Additional known tests lack results.
      Historical,
      --  Prior search extent is unknown.
      Unknown);
   --  Definition used throughout a matrix and its analyses.
   type Basis is (
      --  Zero risk-free net portfolio return.
      Absolute_Return,
      --  Strategy minus benchmark, for information-ratio diagnostics.
      Active_Return);
   --  Terminal research status independent of observed profitability.
   type Status is (
      --  Admission declined before simulation.
      Excluded,
      --  Executed but no dated series retained.
      Summary_Only,
      --  Executed with admitted equity; some returns may still be undefined.
      Recorded);
   --  Optional owned completed equity, empty unless Recorded.
   package Sources is new Ada.Containers.Indefinite_Holders (Source);
   --  Optional completed ledger summary even when time series are absent.
   package Reports is new Ada.Containers.Indefinite_Holders
     (Backtest.Portfolios.Report, Backtest.Portfolios."=");
   --  One raw scheduled position. Digests identify declared immutable inputs.
   type Trial is record
      --  Implementation name, version and intended research use.
      Strategy, Version, Purpose : Text;
      --  Effective parameters, configuration and original experiment digests.
      Parameters, Configuration, Experiment : Digest;
      --  Training (including explicit no-training) and evaluation interval IDs.
      Training, Evaluation : Digest;
      --  Caller-certified common execution and cost policy for this series.
      Assumptions : Digest;
      --  Admission and execution evidence.
      State : Status;
      --  Exact source, not reconstructed from a summary.
      Data : Sources.Holder;
      --  Original portfolio performance if retained.
      Summary : Reports.Holder;
   end record;
   --  Raw rows in stable caller order; indices must start at one.
   type Register is array (Positive range <>) of Trial;
   --  Admission ceilings checked before copying any evidence.
   type Limits is record
      --  Scheduled plus additional historical positions.
      Trials : Natural;
      --  Evaluation sessions per source.
      Sessions : Natural;
      --  Total retained source observations.
      Cells : Natural;
   end record;
   --  Campaign accounting; counts do not depend on later scoring success.
   type Accounting is record
      --  Caller assertion, not independently verifiable.
      Scope : History;
      --  Common period return definition.
      Definition : Basis;
      --  Raw register length and explicitly excluded rows.
      Scheduled, Skipped : Natural := 0;
      --  Actually run, historical additions and their sum.
      Executed, Additional, Declared : Natural := 0;
      --  Complete defined curves and executed rows without such curves.
      Aligned, Missing : Natural := 0;
      --  Evaluation length and total retained observations including undefined.
      Sessions, Cells : Natural := 0;
      --  Family and ordered aligned evidence identities. Exact summary
      --  evidence includes drawdown presence and, for a loss, UTC peak then
      --  trough. Computed ratios, including loss magnitude, are excluded.
      ID, Matrix_ID : Digest;
   end record;
   --  Immutable, nondefaultable register including all scheduled rows.
   type Family (<>) is private;

   --  Admit an entire campaign or fail without publishing a prefix.
   --  @param Items Nonempty one-based register, with nonempty provenance.
   --    All recorded sources must share the first recorded stale policy;
   --    individual stale counts need not agree under Allow_Stale.
   --  @param Scope Explicit historical coverage.
   --  @param Additional Positive exactly for Historical, zero otherwise.
   --  @param Definition Active_Return requires matched benchmark curves.
   --  @param Budget Independent row, clock and evidence ceilings.
   --  @return Owned family, including missing and excluded positions.
   --  @exception Invalid_Source Inconsistent provenance, status or alignment.
   --  @exception Limit_Exceeded A ceiling is exceeded.
   function Admit (Items : Register; Scope : History; Additional : Natural;
                   Definition : Basis; Budget : Limits) return Family;
   --  Read the full accounting, including unobserved experimentation.
   --  @param Item Completed campaign.
   --  @return Owned counts and versioned identities.
   function Counts (Item : Family) return Accounting;
   --  Copy complete evidence for a scheduled position.
   --  @param Item Admitted family.
   --  @param Ordinal Raw position; outside it raises Constraint_Error.
   --  @return Owned row including provenance and exact source when supplied.
   function Row (Item : Family; Ordinal : Positive) return Trial;
   --  Map dense aligned positions back to original trial identities.
   --  @param Item Admitted family.
   --  @param Index One-based aligned index; out of range raises Constraint_Error.
   --  @return Raw trial ordinal.
   function Original (Item : Family; Index : Positive) return Positive;
   --  Compare exact paths within this common-funded matrix only.
   --  @param Item Owned family.
   --  @param Index Aligned position; invalid indices raise Constraint_Error.
   --  @return Digest of ordered equity, excluding trial-specific provenance.
   function Path_ID (Item : Family; Index : Positive) return Digest;
   --  Read a return, optionally relative to this trial's first observation.
   --  @param Item Admitted family.
   --  @param Ordinal Original trial position with defined returns.
   --  @param Session One-based scheduled evaluation position.
   --  @param Centered Subtract first return before rounding small differences.
   --  @return Approximate net or arithmetic active ratio per period.
   --  @exception Constraint_Error Invalid position or unavailable curve.
   function Value (Item : Family; Ordinal, Session : Positive;
                   Centered : Boolean := False) return Real;
   --  Subtract two period returns using exact cross-products before rounding.
   --  Unlike the full-sample centered cache, no third session contributes.
   --  @param Item Admitted absolute or active family.
   --  @param Ordinal Raw trial with complete aligned evidence.
   --  @param Session One-based session whose return is the minuend.
   --  @param Anchor One-based session whose return is subtracted.
   --  @return Approximate signed per-period difference.
   --  @exception Constraint_Error Invalid position or unavailable curve.
   function Return_Difference (Item : Family; Ordinal, Session, Anchor : Positive) return Real;
   --  Encode finite floating policy inputs without decimal display rounding.
   --  @param X Approximate input on the GNAT binary floating grid.
   --  @return Signed exponent and exact binary significand, zero normalized.
   --  @exception Invalid_Source Nonfinite value.
   function Canonical (X : Real) return String;
private
   --  Compact random access for repeated pair and partition calculations.
   package Numbers is new Ada.Containers.Vectors (Positive, Real, Performance."=");
   --  Dense-to-raw mapping; never reorder the register.
   package Positions is new Ada.Containers.Vectors (Positive, Positive);
   --  Cache derived returns only for fully defined sources.
   --  @field Raw Original metadata, status and exact evidence.
   --  @field Path Equal for equal realized paths under shared funding.
   --  @field Values Approximate period observations.
   --  @field Deviations Differences from first return for dispersion.
   type Cached is record
      Raw : Trial;
      Path : Digest := No_Origin;
      Values, Deviations : Numbers.Vector;
   end record;
   --  Every scheduled position, including pre-execution exclusions.
   package Entries is new Ada.Containers.Vectors (Positive, Cached);
   --  Fully owned ordered evidence.
   --  @field Info Completion and availability counts.
   --  @field Data Original and derived rows.
   --  @field Selected Complete aligned positions only.
   type Family is record
      Info : Accounting;
      Data : Entries.Vector;
      Selected : Positions.Vector;
   end record;
end Market.Validation.Statistics.Trials;
