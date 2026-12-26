--  SPDX-License-Identifier: Apache-2.0
package body Market.Validation.Intraday.Holdouts.Continuous.Attribution is
   function Attribute
     (Item : Result; Clock : Regimes.Timeline; Budget : Regimes.Analysis.Limits;
      Scenario : Market.Validation.Statistics.Digest := Market.Validation.Statistics.No_Origin)
      return Regimes.Analysis.Report is
     (Regimes.Analysis.Attribute (Item.Ledger.all, Clock, Budget, Item.Rate, Item.ID, Scenario));
end Market.Validation.Intraday.Holdouts.Continuous.Attribution;
