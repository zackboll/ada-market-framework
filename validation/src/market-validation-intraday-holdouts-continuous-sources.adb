--  SPDX-License-Identifier: Apache-2.0

with Market.Validation.Statistics.Intraday;

package body Market.Validation.Intraday.Holdouts.Continuous.Sources is
   function Capture
     (Item : Result; Policy : Validation.Statistics.Stale_Policy; Max_Source : Natural)
      return Validation.Statistics.Source is
     (Validation.Statistics.Intraday.Capture (Item.Ledger.all, Item.Rate, Policy, Max_Source, Item.ID));
end Market.Validation.Intraday.Holdouts.Continuous.Sources;
