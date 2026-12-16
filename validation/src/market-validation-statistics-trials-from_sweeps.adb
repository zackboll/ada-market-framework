--  SPDX-License-Identifier: Apache-2.0

package body Market.Validation.Statistics.Trials.From_Sweeps is
   function Capture (Item : Sweep.Experiment; Purpose : String; Training, Evaluation : Digest;
                     Scope : History; Additional : Natural; Policy : Stale_Policy;
                     Budget : Limits) return Family is
      N : constant Natural := Sweep.Count (Item);
      Finance : constant Backtest.Portfolios.Configuration := Sweep.Finance_Of (Item);
      Provenance : constant Sweep.Provenance := Sweep.Declared_Source (Item);
      Remaining : Natural := Budget.Cells;
   begin
      if N > Budget.Trials - Additional then
         raise Limit_Exceeded;
      end if;
      for I in 1 .. N loop
         declare
            L : constant Natural := Sweep.Mark_Count (Item, I);
         begin
            if L > Budget.Sessions or else L > Remaining then
               raise Limit_Exceeded;
            end if;
            Remaining := Remaining - L;
         end;
      end loop;
      declare
         Items : Register (1 .. N);
      begin
         for I in Items'Range loop
            declare
               C : constant Sweep.Outcome := Sweep.Outcome_At (Item, I);
               T : Trial renames Items (I);
               L : constant Natural := Sweep.Mark_Count (Item, I);
               function Opening (Index : Positive) return Backtest.Session_Opening is
                 (Sweep.Mark_At (Item, I, Index).Opening);
               function Read (Index : Positive) return Mark is
                  V : constant Sweep.Mark := Sweep.Mark_At (Item, I, Index);
               begin
                  return (V.Sequence, V.Opening.Day, V.At_Time, V.Equity, V.Stale);
               end Read;
            begin
               T := (Provenance.Strategy, Provenance.Version, Own (Purpose), Sweep.Parameter_At (Item, I),
                     Sweep.Configuration_At (Item, I), Sweep.Result_ID (Item), Training, Evaluation,
                     Sweep.Definition_ID (Item), Excluded, others => <>);
               if C.Executed then
                  T.State := Summary_Only;
                  T.Summary.Replace_Element (C.Report);
                  if L > 0 then
                     declare
                        Data : Source := Build (L, Finance.Starting_Capital, 0, Opening (1).Opens_At,
                          Finance.Periods, Policy, C.Trace, C.Identity, Read'Access);
                     begin
                        Data.Alignment := Contract (Finance, L, Opening'Access);
                        T.Data.Replace_Element (Data);
                        T.State := Recorded;
                     end;
                  end if;
               end if;
            end;
         end loop;
         return Admit (Items, Scope, Additional, Absolute_Return, Budget);
      end;
   end Capture;
end Market.Validation.Statistics.Trials.From_Sweeps;
