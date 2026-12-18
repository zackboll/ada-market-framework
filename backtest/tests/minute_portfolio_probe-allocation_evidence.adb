--  SPDX-License-Identifier: Apache-2.0
--  Test stream only. Verify provenance against the independently checked H records.
separate (Minute_Portfolio_Probe)
procedure Allocation_Evidence (Account : X.Account_Snapshot; Risk : A.Assessment; Plan : A.Allocation_Plan) is
   use type A.Assessment, A.Position_Risk, X.Closing_Mark, M.Release, Market.Backtest.Intraday.Target_Intent;
   T : constant A.Totals := A.Summary (Risk);
   function Bit (Flag : Boolean) return String is (if Flag then " 1" else " 0");
   function Intent (D : A.Target_View) return String is (if D.Present then D.Shares'Image else " -");
   function Commit (C : A.Commitments) return String is
     (C.Exposure'Image & C.Purchase_Cost'Image & Bit (C.Exposure_Known) & Bit (C.Cost_Known) &
      Bit (C.Uses_Stale_Marks) & Bit (C.Aggregate_Breach) & Bit (C.Cash_Breach));
begin
   pragma Assert (Risk = A.Before (Plan) and A.Information (Risk) = X.Information (Account)
                  and A.Information (Plan) = X.Information (Account)
                  and A.Instrument_Count (Plan) = X.Instrument_Count (Account)
                  and A.Instrument_Count (Risk) = X.Instrument_Count (Account));
   Put_Line ("T" & Metadata (A.Information (Plan)) & T.Cash'Image & T.Equity'Image & T.Market_Value'Image &
             T.Individual_Cap'Image & T.Aggregate_Cap'Image & T.Required_Reserve'Image & T.Effective_Ceiling'Image &
             T.Held_Exposure'Image & Bit (T.Held_Exposure_Known) & T.Exposure_Headroom'Image &
             T.Committed_Headroom'Image & Bit (T.Aggregate_Breach) & Bit (T.Reserve_Breach) &
             Commit (T.Outstanding) & Commit (A.Projected (Plan)));
   for J in 1 .. A.Instrument_Count (Plan) loop
      declare
         Row : constant A.Allocation_Row := A.Allocation_At (Plan, J);
         R : A.Position_Risk renames Row.Original;
         P : constant X.Position := X.Position_At (Account, J);
      begin
         pragma Assert (R = A.Risk_At (Risk, J) and R.Slot = J and R.Desired = P.Desired and
                        R.Unresolved = P.Unresolved and R.Mark = X.Mark_At (Account, J));
         Put ("R" & J'Image & R.Held'Image & R.Basis'Image & R.Market_Value'Image & Bit (R.Cash_Deferred) &
              (if R.Weight.Defined then R.Weight.Rate'Image else " -") & " " & R.Quality'Image &
              R.Pending_Buy'Image & R.Pending_Sell'Image & R.Held_Exposure'Image & R.Committed_Exposure'Image &
              R.Pending_Cost'Image & Bit (R.Pending_Cost_Known) & Bit (R.Individual_Breach) & Bit (R.Committed_Breach) &
              Bit (R.Share_Breach) & Bit (R.Committed_Share_Breach) & Intent (Row.Requested) & Row.Rank'Image &
              " " & Row.Outcome'Image & Intent (Row.Publish) & Intent (Row.Final_Target) & Row.Estimated_Cost'Image);
         for Reason in A.Reason loop
            if Row.Reasons (Reason) then
               Put (" " & Reason'Image);
            end if;
         end loop;
         New_Line;
      end;
   end loop;
end Allocation_Evidence;
