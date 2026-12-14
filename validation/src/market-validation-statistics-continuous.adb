--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Indefinite_Holders;
with Market.Backtest.Portfolios;

package body Market.Validation.Statistics.Continuous is
   function Capture (Item : Completed.Result; Policy : Stale_Policy; Max_Source : Natural) return Source is
      package Owned is new Ada.Containers.Indefinite_Holders (Source);
      Data : Owned.Holder;
      procedure Capture_Visit (Ledger : Backtest.Portfolios.Result) is
      begin
         Data.Replace_Element (Statistics.Capture (Ledger, Policy, Max_Source, Completed.Identity (Item)));
      end Capture_Visit;
   begin
      Completed.Visit_Portfolio (Item, Capture_Visit'Access);
      return Data.Element;
   end Capture;

   function Capture (Item : Comparisons.Result; Policy : Stale_Policy; Max_Source : Natural) return Source is
   begin
      if Comparisons.Scheduled_Count (Item) > Max_Source then
         raise Limit_Exceeded with "continuous_source_count";
      end if;
      return Statistics.Capture (Comparisons.Whole (Item), Policy, Max_Source, Comparisons.Identity (Item));
   end Capture;
end Market.Validation.Statistics.Continuous;