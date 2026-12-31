--  SPDX-License-Identifier: Apache-2.0
package body Market.Validation.Intraday.Holdouts.Continuous.Benchmarks.Attribution is
   function Attribute
     (Item : Comparison; Clock : Regimes.Timeline; Budget : Regimes.Analysis.Limits;
      Scenario : Market.Validation.Statistics.Digest := Market.Validation.Statistics.No_Origin)
      return Regimes.Analysis.Report is
     (Regimes.Analysis.Attribute (Item.Financial.all, Clock, Budget, Item.ID, Scenario));
end Market.Validation.Intraday.Holdouts.Continuous.Benchmarks.Attribution;
