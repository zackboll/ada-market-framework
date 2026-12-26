--  SPDX-License-Identifier: Apache-2.0

with Market.Validation.Intraday.Stability_Builder;

package body Market.Validation.Intraday.Holdouts.Continuous.Stability is
   function Width (Item : Result) return Natural is (Natural (Item.Data (1).Incoming.Length));

   --  Boundary counters are cumulative, so Changes supplies the fold's share.
   function Outcome_At (Item : Result; Index : Positive) return Common.Outcome is
      L : Lifecycle renames Item.Data.Constant_Reference (Index).Element.all;

      function Copy (Source : States.Vector) return Common.Holdings.Vector is
      begin
         return Target : Common.Holdings.Vector do
            Target.Reserve_Capacity (Source.Length);
            for X of Source loop
               Target.Append (Common.Holding_State'(X.Holding, X.Mark, X.Deferred));
            end loop;
         end return;
      end Copy;
   begin
      return
        (Funding => Common.Continuous,
         Opening_Equity => L.Opening.Equity, Closing_Equity => L.Closing.Equity,
         Profit => L.Changes.Net_Profit, Change => L.Period_Return,
         Commissions => L.Changes.Commissions, Slippage => L.Changes.Slippage,
         Cash_Deferrals => L.Changes.Cash_Deferrals, Missing_Openings => L.Changes.Missing_Openings,
         Stale_Held => L.Changes.Stale_Held, Stale_Flat => L.Changes.Stale_Flat,
         Opening => L.Opening, Closing => L.Closing, Incoming => Copy (L.Incoming), Outgoing => Copy (L.Outgoing),
         Cancelled => L.Cancelled, Lifecycle_ID => L.Lifecycle_ID);
   end Outcome_At;

   function Describe (Item : Result; Rules : Common.Policy; Bounds : Common.Limits := (others => <>)) return Analysis is
      function Grid_At (Index : Positive) return Optimization.Grid is
        (Optimization.Intraday_Analysis.Grid_Of (Item.Frozen.Data (Index).Ranking));

      function Read (Index : Positive) return Common.Fold is
         S : Selection renames Item.Frozen.Data.Constant_Reference (Index).Element.all;
      begin
         return F : Common.Fold (True) do
            F.Ordinal := Index;
            F.Window := S.Geometry;
            F.Training_ID := S.Training_ID;
            F.Selection_ID := S.Selection_ID;
            F.Ranking := S.Ranking;
            F.Winner := S.Winner.Ordinal;
            F.Parameter_ID := S.Winner.Parameter_ID;
            F.Configuration_ID := S.Winner.Configuration_ID;
            F.Held_Out := Outcome_At (Item, Index);
         end return;
      end Read;
   begin
      return Output : Analysis do
         Output.Report := Stability_Builder.Build
           (Item.ID, Common.Continuous, Count (Item), Width (Item), Rules, Bounds, Grid_At'Access, Read'Access);
         Output.Schedule_ID := Schedule_Digest (Item);
         Output.Chosen.Reserve_Capacity (Item.Data.Length);
         for S of Item.Frozen.Data loop
            Output.Chosen.Append (S.Winner);
         end loop;
      end return;
   end Describe;

   function Scenario
     (Base : Analysis; Item : Result; Bounds : Common.Limits := (others => <>)) return Scenario_Evidence
   is
      Used : constant Common.Limits :=
        Stability_Builder.Reserve_Financial (Common.Work_Count (Count (Item)), Width (Item), Bounds);
   begin
      if Schedule_Digest (Item) /= Base.Schedule_ID then
         raise Schedule_Mismatch;
      end if;
      return Output : Scenario_Evidence do
         Output.Parent := Item.ID;
         Output.Evidence_ID := Base.Report.Evidence_ID;
         Output.ID := Stability_Builder.Report_ID (Common.Continuous, Item.ID, Base.Report.Evidence_ID);
         Output.Used := Used;
         Output.Folds.Reserve_Capacity (Item.Data.Length);
         for Index in 1 .. Count (Item) loop
            Output.Folds.Append (Outcome_At (Item, Index));
         end loop;
      end return;
   end Scenario;
end Market.Validation.Intraday.Holdouts.Continuous.Stability;
