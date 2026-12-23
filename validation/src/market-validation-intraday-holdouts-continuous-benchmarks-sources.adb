--  SPDX-License-Identifier: Apache-2.0

with Market.Validation.Statistics.Intraday;

package body Market.Validation.Intraday.Holdouts.Continuous.Benchmarks.Sources is
   function Capture
     (Item : Comparison; Policy : Validation.Statistics.Stale_Policy; Max_Source : Natural)
      return Validation.Statistics.Source is
     (Validation.Statistics.Intraday.Capture (Item.Financial.all, Policy, Max_Source, Item.ID));
end Market.Validation.Intraday.Holdouts.Continuous.Benchmarks.Sources;
