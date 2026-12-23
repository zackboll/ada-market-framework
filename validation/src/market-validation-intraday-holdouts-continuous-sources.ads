--  SPDX-License-Identifier: Apache-2.0

with Market.Validation.Statistics;

generic
package Market.Validation.Intraday.Holdouts.Continuous.Sources is
   --  Capture a completed continuous validation for session-level statistics.
   --  The one continuously funded held-out ledger is read in place: no
   --  factory, training, portfolio or replay runs, and folds are neither
   --  refunded nor treated as sessions. Pass the source to
   --  Market.Validation.Statistics.Bootstrap.

   --  Capture one observation per represented held-out trading day.
   --  @param Item Completed validation, or a cost scenario borrowed through
   --  Sensitivity.Visit; borrowed only for this call.
   --  @param Policy Explicit choice about held instruments with a carried
   --  close at a session endpoint.
   --  @param Max_Source Maximum number of sessions, checked before allocation.
   --  @return Owned source, usable after Item is finalized. Its parent is the
   --  ledger trace digest and its origin is this validation's identity, which
   --  is specific to the scenario's costs.
   --  @exception Stale_Source (Market.Validation.Statistics) Policy rejects an endpoint.
   --  @exception Limit_Exceeded (Market.Validation.Statistics) Session count
   --  exceeds Max_Source.
   function Capture
     (Item : Result; Policy : Validation.Statistics.Stale_Policy; Max_Source : Natural)
      return Validation.Statistics.Source;
end Market.Validation.Intraday.Holdouts.Continuous.Sources;
