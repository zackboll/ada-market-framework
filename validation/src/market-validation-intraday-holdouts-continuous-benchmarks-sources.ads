--  SPDX-License-Identifier: Apache-2.0

with Market.Validation.Statistics;

generic
package Market.Validation.Intraday.Holdouts.Continuous.Benchmarks.Sources is
   --  Capture a completed passive comparison for paired session statistics.
   --  Both continuously funded sides are read from the comparison's own
   --  session view; neither portfolio runs again. A paired bootstrap then
   --  samples the same session ordinal for both sides.

   --  Capture one paired observation per represented held-out trading day.
   --  @param Item Completed comparison, including one of a cost scenario;
   --  borrowed only for this call.
   --  @param Policy Explicit choice about held instruments with a carried
   --  close at a session endpoint of either side.
   --  @param Max_Source Maximum number of sessions, checked before allocation.
   --  @return Owned paired source, usable after Item is finalized. Its parent
   --  is Financial_ID and its origin is Identity, so the benchmark policy and
   --  scenario costs stay distinct even for equal equity paths.
   --  @exception Stale_Source (Market.Validation.Statistics) Policy rejects an endpoint.
   --  @exception Limit_Exceeded (Market.Validation.Statistics) Session count
   --  exceeds Max_Source.
   --  @exception Invalid_Source (Market.Validation.Statistics) Session groups disagree.
   function Capture
     (Item : Comparison; Policy : Validation.Statistics.Stale_Policy; Max_Source : Natural)
      return Validation.Statistics.Source;
end Market.Validation.Intraday.Holdouts.Continuous.Benchmarks.Sources;
