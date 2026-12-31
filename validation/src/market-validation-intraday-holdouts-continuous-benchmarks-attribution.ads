--  SPDX-License-Identifier: Apache-2.0
with Market.Validation.Intraday.Regimes.Analysis;
with Market.Validation.Statistics;

generic
package Market.Validation.Intraday.Holdouts.Continuous.Benchmarks.Attribution is
   --  Borrow completed evidence, including a visited sensitivity scenario.
   --  Serialize access to the input. No factories or execution are invoked.

   --  Preserve enclosing identity and uninterrupted funding.
   --  @param Item Completed continuous result.
   --  @param Clock Matching evaluation timeline, excluding warm-up.
   --  @param Budget Explicit release, session, bucket and episode bounds.
   --  @param Scenario Optional cost outcome ID from the matching experiment;
   --  callers must ensure correspondence. Blank for non-scenario results.
   --  @exception Invalid_Source Statistics.Invalid_Source for a malformed Scenario.
   --  @return Owned session report independent of Item and Clock.
   --  @exception Misaligned Regimes.Analysis.Misaligned for different clocks.
   --  @exception Limit_Exceeded Insufficient budget; no partial report.
   function Attribute
     (Item : Comparison; Clock : Regimes.Timeline; Budget : Regimes.Analysis.Limits;
      Scenario : Market.Validation.Statistics.Digest := Market.Validation.Statistics.No_Origin)
      return Regimes.Analysis.Report;
end Market.Validation.Intraday.Holdouts.Continuous.Benchmarks.Attribution;
