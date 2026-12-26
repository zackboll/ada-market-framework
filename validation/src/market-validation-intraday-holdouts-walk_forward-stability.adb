--  SPDX-License-Identifier: Apache-2.0

with Market.Validation.Intraday.Stability_Builder;

package body Market.Validation.Intraday.Holdouts.Walk_Forward.Stability is
   function Describe (Item : Result; Rules : Common.Policy; Bounds : Common.Limits := (others => <>)) return Analysis is
      function Grid_At (Index : Positive) return Optimization.Grid is
        (Optimization.Intraday_Analysis.Grid_Of (Item.Data (Index).Evidence.Ranking));

      function Read (Index : Positive) return Common.Fold is
         Source : Entry_Data renames Item.Data.Constant_Reference (Index).Element.all;
         Runs : Evaluation renames Source.Evidence.Result;
      begin
         return F : Common.Fold (Runs.Eligible) do
            F.Ordinal := Index;
            F.Window := (Source.First, Source.Evidence.Bounds);
            F.Training_ID := Source.Evidence.Training_ID;
            F.Selection_ID := Source.Evidence.Selection_ID;
            F.Ranking := Source.Evidence.Ranking;
            if Runs.Eligible then
               F.Winner := Runs.Winner.Ordinal;
               F.Parameter_ID := Runs.Winner.Parameter_ID;
               F.Configuration_ID := Runs.Winner.Configuration_ID;
               declare
                  Test : Sweep.Outcome renames Runs.Testing;
               begin
                  F.Held_Out :=
                    (Funding => Common.Independent,
                     Opening_Equity => Test.Starting_Capital, Closing_Equity => Test.Report.Final.Equity,
                     Profit => Test.Report.Net_Profit, Change => (True, Test.Performance.Releases.Total_Return),
                     Commissions => Test.Report.Final.Commissions, Slippage => Test.Report.Final.Slippage,
                     Cash_Deferrals => Test.Report.Cash_Deferrals, Missing_Openings => Test.Report.Missing_Openings,
                     Stale_Held => Test.Report.Stale_Held, Stale_Flat => Test.Report.Stale_Flat,
                     Report => Test.Report, Performance => Test.Performance,
                     Trace => Test.Trace, Execution_ID => Test.Identity);
               end;
            end if;
         end return;
      end Read;
   begin
      return Output : Analysis do
         Output.Report := Stability_Builder.Build
           (Item.ID, Common.Independent, Count (Item), 0, Rules, Bounds, Grid_At'Access, Read'Access);
         Output.Winners.Reserve_Capacity (Item.Data.Length);
         for Row of Item.Data loop
            if Row.Evidence.Result.Eligible then
               Output.Winners.Append (Choice'(True, Row.Evidence.Result.Winner));
            else
               Output.Winners.Append (Choice'(Selected => False));
            end if;
         end loop;
      end return;
   end Describe;
end Market.Validation.Intraday.Holdouts.Walk_Forward.Stability;
